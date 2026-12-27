/// The requests of the web search that are not for the AI service: Wikipedia and the pages a search found. Addresses of this device
/// and of private networks are refused (also after a redirect), nothing but the one address is loaded, no cookie and no referrer is
/// sent, and size and time are limited.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../ai/text_provider.dart' show AiCancel;
import '../l10n/language.dart';
import '../util/public_host.dart';

/// What a server answered.
class WebReply {
  final int status;
  final String contentType;

  /// Where it sends on to.
  final String? location;

  /// How long it asks to be left alone (`Retry-After`, in seconds), when it says so.
  final Duration? retryAfter;
  final Uint8List bytes;

  const WebReply(this.status, this.bytes, {this.contentType = '', this.location, this.retryAfter});

  String get text {
    final charset = RegExp(r'charset=([\w-]+)', caseSensitive: false).firstMatch(contentType)?.group(1)?.toLowerCase();
    if (charset == 'iso-8859-1' || charset == 'latin1' || charset == 'windows-1252') return latin1.decode(bytes);
    return utf8.decode(bytes, allowMalformed: true);
  }
}

/// One GET that follows nothing. Tests pass a fake.
typedef WebGet = Future<WebReply> Function(Uri url, {required Map<String, String> headers, required int maxBytes, AiCancel? cancel});

/// The most that is taken from one address.
const maxWebBytes = 3 << 20;

const _webTime = Duration(seconds: 20);

Future<WebReply> webGet(Uri url, {required Map<String, String> headers, required int maxBytes, AiCancel? cancel}) async {
  final dio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 10),
    receiveTimeout: _webTime,
    followRedirects: false,
    validateStatus: (_) => true,
    responseType: ResponseType.stream,
    headers: headers,
  ));
  if (!kIsWeb) dio.httpClientAdapter = IOHttpClientAdapter(createHttpClient: () => publicPinnedHttpClient());
  final token = CancelToken();
  void giveUp() {
    if (!token.isCancelled) token.cancel();
  }

  // (a server that sends a little now and then is not waited for longer than this)
  final deadline = Timer(_webTime, giveUp);
  final watcher = cancel == null
      ? null
      : Timer.periodic(const Duration(milliseconds: 50), (_) {
          if (cancel.cancelled) giveUp();
        });
  try {
    final response = await dio.getUri<ResponseBody>(url, cancelToken: token);
    final bytes = BytesBuilder(copy: false);
    await for (final chunk in response.data!.stream) {
      if (token.isCancelled) throw StateError(tr('The page took too long.'));
      bytes.add(chunk);
      if (bytes.length > maxBytes) throw StateError(tr('The page is too big.'));
    }
    final wait = int.tryParse(response.headers.value('retry-after')?.trim() ?? '');
    return WebReply(response.statusCode ?? 0, bytes.takeBytes(),
        contentType: response.headers.value('content-type') ?? '',
        location: response.headers.value('location'),
        retryAfter: wait == null || wait < 0 ? null : Duration(seconds: wait));
  } on DioException catch (e) {
    throw StateError(tr('Could not reach {host}: {error}', {'host': url.host, 'error': e.message ?? e.error ?? e.type.name}));
  } finally {
    deadline.cancel();
    watcher?.cancel();
    dio.close(force: true);
  }
}

/// The page at [url], sent on to at most 5 times, each address checked before it is asked.
Future<WebReply> fetchWebPage(Uri url, {WebGet get = webGet, HostResolver? lookup, AiCancel? cancel}) async {
  var at = url;
  for (var hop = 0;; hop++) {
    if ((at.scheme != 'http' && at.scheme != 'https') || at.userInfo.isNotEmpty) throw StateError(tr('That address is not a web page.'));
    await checkPublicHost(at, lookup: lookup);
    if (cancel?.cancelled ?? false) throw StateError(tr('(stopped)'));
    // (nothing of the person or of this device: the same for everybody)
    final reply = await get(at, headers: const {'User-Agent': 'Mozilla/5.0 (compatible; Notation)', 'Accept': 'text/html,application/xhtml+xml,text/plain'}, maxBytes: maxWebBytes, cancel: cancel);
    final next = reply.location;
    if (reply.status >= 300 && reply.status < 400 && next != null) {
      if (hop >= 5) throw StateError(tr('The page sends on too many times.'));
      at = at.resolve(next);
      continue;
    }
    if (reply.status < 200 || reply.status >= 300) throw StateError(tr('The page could not be opened ({status}).', {'status': reply.status}));
    final type = reply.contentType.toLowerCase();
    if (type.isNotEmpty && !type.contains('html') && !type.contains('xml') && !type.startsWith('text/')) throw StateError(tr('That address is not a web page.'));
    return reply;
  }
}
