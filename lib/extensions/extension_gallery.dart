import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';

import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import 'extension_host.dart' show ExtensionError;
import 'pinned_connection.dart';
import '../llm/download.dart' show mirrorCandidates;

/// One extension in the gallery: what it is, and where its package is with the checksum it has to have.
class GalleryEntry {
  final String id, name, version, description, author, url, sha256;
  final List<String> permissions;
  final int size;
  const GalleryEntry({required this.id, required this.name, required this.version, required this.description, required this.author, required this.url, required this.sha256, required this.permissions, required this.size});

  static GalleryEntry? tryParse(Object? json) {
    if (json is! Map) return null;
    String text(String k) => json[k] is String ? json[k] as String : '';
    final perms = json['permissions'];
    final entry = GalleryEntry(
      id: text('id'),
      name: text('name'),
      version: text('version'),
      description: text('description'),
      author: text('author'),
      url: text('url'),
      sha256: text('sha256').toLowerCase(),
      permissions: perms is List ? [for (final p in perms) '$p'] : const [],
      size: json['size'] is int ? json['size'] as int : 0,
    );
    final valid = entry.id.isNotEmpty && entry.name.isNotEmpty && entry.version.isNotEmpty && Uri.tryParse(entry.url)?.scheme == 'https' && RegExp(r'^[0-9a-f]{64}$').hasMatch(entry.sha256);
    return valid ? entry : null;
  }
}

/// Why the gallery could not be read or an extension could not be had from it, in words for a person.
class GalleryException implements Exception {
  final String message;
  GalleryException(this.message);
  @override
  String toString() => message;
}

/// Whether version [a] is newer than [b] (numbers separated by dots; what is not a number counts as 0).
bool versionIsNewer(String a, String b) {
  List<int> parts(String v) => [for (final p in v.split(RegExp(r'[.+-]'))) int.tryParse(p) ?? 0];
  final x = parts(a), y = parts(b);
  for (var i = 0; i < (x.length > y.length ? x.length : y.length); i++) {
    final p = i < x.length ? x[i] : 0, q = i < y.length ? y[i] : 0;
    if (p != q) return p > q;
  }
  return false;
}

/// The gallery of extensions: a list (`index.json`) that lives in a repository as a plain file, no server of ours. Each entry names a
/// package and its SHA-256; what is downloaded is only used when it has exactly that checksum, and only from the host the list
/// itself came from. What it contains is then shown to the person (the permissions it asks for) before it is installed, like any
/// other extension, so the gallery adds a place to look, not any trust.
class ExtensionGallery {
  static const defaultIndex = 'https://raw.githubusercontent.com/nfa04/notation/main/extensions/index.json';

  final Uri index;
  final Future<List<int>> Function(Uri url, {int limit}) _get;

  ExtensionGallery({String? indexUrl, Future<List<int>> Function(Uri url, {int limit})? get})
      : index = Uri.parse(indexUrl ?? defaultIndex),
        _get = get ?? _download;

  static Future<List<int>> _download(Uri url, {int limit = 8 * 1024 * 1024}) async {
    if (url.scheme != 'https') throw GalleryException('Only https addresses are used.');
    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 10)));
    // (connects only to an address that was looked up and checked, see pinned_connection.dart)
    if (!kIsWeb) dio.httpClientAdapter = IOHttpClientAdapter(createHttpClient: () => pinnedHttpClient());
    try {
      await checkedAddress(url.host);
      final response = await dio.get<ResponseBody>(
        url.toString(),
        // 镜像站点常用 302 跳到自己的 CDN；每一跳仍由 pinnedHttpClient 解析并校验公网地址，所以允许有限次重定向，
        // 这样国内镜像（gh-proxy 等）才能正常提供 index.json 与扩展包。
        options: Options(responseType: ResponseType.stream, followRedirects: true, maxRedirects: 5, validateStatus: (_) => true, receiveTimeout: const Duration(seconds: 30)),
      );
      if (response.statusCode != 200) throw GalleryException('The gallery answered with ${response.statusCode}.');
      final bytes = <int>[];
      await for (final chunk in response.data!.stream) {
        bytes.addAll(chunk);
        if (bytes.length > limit) throw GalleryException('The answer is too big.');
      }
      return bytes;
    } on ExtensionError catch (e) {
      throw GalleryException(e.message);
    } on DioException catch (e) {
      throw GalleryException('Could not reach the gallery: ${e.message ?? e.type.name}');
    } finally {
      dio.close(force: true);
    }
  }

  /// The extensions in the gallery, by name.
  ///
  /// 依次尝试 gallery 的原始地址与国内镜像（见 [mirrorCandidates]：gh-proxy、ghfast、raw.gitmirror、jsDelivr 等），
  /// 某个镜像超时、报错或返回的不是扩展清单时，自动换下一个；全部失败才报错。
  Future<List<GalleryEntry>> list() async {
    Object? failure;
    for (final candidate in mirrorCandidates(index.toString())) {
      try {
        final json = jsonDecode(utf8.decode(await _get(Uri.parse(candidate), limit: 1024 * 1024), allowMalformed: true));
        final raw = json is Map ? json['extensions'] : null;
        if (raw is! List) throw GalleryException('The gallery is not a list of extensions.');
        final out = <GalleryEntry>[];
        for (final e in raw) {
          final entry = GalleryEntry.tryParse(e);
          // a package from another host than the list is not taken: the list could otherwise point anywhere
          if (entry != null && Uri.parse(entry.url).host == index.host) out.add(entry);
        }
        out.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        return out;
      } on GalleryException catch (e) {
        failure = e;
      } on FormatException {
        failure = GalleryException('The gallery is not a list of extensions.');
      } catch (e) {
        failure = GalleryException('Could not reach the gallery: $e');
      }
    }
    throw failure is GalleryException ? failure : GalleryException('Could not reach the gallery.');
  }

  /// The zip of [entry], checked against its checksum.
  ///
  /// 同样按镜像候选顺序尝试：每个候选下载到的内容都必须通过 SHA-256 校验才算成功，
  /// 校验不符或网络失败的候选会被丢弃并自动尝试下一个镜像。
  Future<List<int>> download(GalleryEntry entry) async {
    final uri = Uri.parse(entry.url);
    if (uri.host != index.host) throw GalleryException('The package is not on the same website as the gallery.');
    GalleryException? failure;
    for (final candidate in mirrorCandidates(entry.url)) {
      try {
        final bytes = await _get(Uri.parse(candidate), limit: 8 * 1024 * 1024);
        if (sha256.convert(bytes).toString() != entry.sha256) {
          failure = GalleryException('The package does not match its checksum: it was not installed.');
          continue;
        }
        return bytes;
      } on GalleryException catch (e) {
        failure = e;
      } catch (e) {
        failure = GalleryException('Could not reach the gallery: $e');
      }
    }
    throw failure ?? GalleryException('The package could not be downloaded.');
  }
}
