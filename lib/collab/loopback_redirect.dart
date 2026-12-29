import 'dart:async';
import 'dart:io';

import '../l10n/language.dart';

/// What a sign-in on a computer waits for (see [LoopbackRedirect]; a test puts its own).
abstract interface class RedirectListener {
  int get port;
  Future<Uri> get redirect;
  Future<void> close();
}

/// The return address of a sign-in on a computer, for services that do not allow an address of the app's own (Google: a "Desktop app"
/// client has to return to `http://127.0.0.1:<port>`): listens on this device only, for one request, answers it with a small page that
/// says the person may go back to the app, and hands the address that was asked for to whoever waits for [redirect]. It is closed after
/// that, or after [wait].
class LoopbackRedirect implements RedirectListener {
  final HttpServer _server;
  final String? _expectedState;
  final _done = Completer<Uri>();
  bool _handled = false;
  Timer? _timer;

  LoopbackRedirect._(this._server, Duration wait, {String? expectedState}) : _expectedState = expectedState {
    _timer = Timer(wait, () => close());
    _server.listen(_handle, onError: (_) {}, cancelOnError: false);
  }

  /// Listens on a free port of the loopback address.
  static Future<LoopbackRedirect> start({Duration wait = const Duration(minutes: 5), String? expectedState}) async =>
      LoopbackRedirect._(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), wait, expectedState: expectedState);

  @override
  int get port => _server.port;

  /// The address the browser came back to (with `code` and `state`, or `error`). Never completes when closed without an answer.
  @override
  Future<Uri> get redirect => _done.future;

  /// Whether [uri] (path and query of a request) is a return of a sign-in: the service sends `code` or `error` and always the `state`.
  static bool isReturn(Uri uri) =>
      uri.path == '/' && uri.queryParameters.containsKey('state') && (uri.queryParameters.containsKey('code') || uri.queryParameters.containsKey('error'));

  /// Whether an HTTP `Host` header refers to the loopback interface (`127.0.0.1`, `localhost`, `[::1]`, or `::1`, with optional port).
  static bool isLoopbackHost(String? hostHeader) {
    if (hostHeader == null) return false;
    final raw = hostHeader.trim().toLowerCase();
    if (raw.isEmpty) return false;
    String host;
    if (raw.startsWith('[')) {
      final close = raw.indexOf(']');
      if (close < 0) return false;
      host = raw.substring(0, close + 1);
      final rest = raw.substring(close + 1);
      if (rest.isNotEmpty && !(rest.startsWith(':') && int.tryParse(rest.substring(1)) != null)) return false;
    } else if (raw == '::1') {
      host = '::1';
    } else {
      final colon = raw.lastIndexOf(':');
      if (colon >= 0) {
        if (int.tryParse(raw.substring(colon + 1)) == null) return false;
        host = raw.substring(0, colon);
      } else {
        host = raw;
      }
    }
    return host == '127.0.0.1' || host == 'localhost' || host == '[::1]' || host == '::1';
  }

  Future<void> _handle(HttpRequest request) async {
    final response = request.response;
    response.headers
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..set('Content-Security-Policy', "default-src 'none'");
    if (!isLoopbackHost(request.headers.value(HttpHeaders.hostHeader))) {
      response.statusCode = HttpStatus.forbidden;
      await response.close();
      return;
    }
    if (request.method != 'GET' || !isReturn(request.uri) || _handled || _done.isCompleted) {
      response.statusCode = HttpStatus.notFound;
      await response.close();
      return;
    }
    if (_expectedState != null) {
      final states = request.uri.queryParametersAll['state'];
      if (states == null || states.length != 1 || states.single != _expectedState) {
        response.statusCode = HttpStatus.badRequest;
        await response.close();
        return;
      }
    }
    _handled = true;
    final failed = request.uri.queryParameters['error'] != null;
    response
      ..statusCode = HttpStatus.ok
      ..headers.contentType = ContentType.html
      ..write('<!doctype html><meta charset="utf-8"><title>Notation</title>'
          '<body style="font-family:sans-serif;margin:3em"><p>'
          '${failed ? _escape(tr('Signing in failed: {why}', {'why': request.uri.queryParameters['error_description'] ?? request.uri.queryParameters['error']})) : _escape(tr('You are signed in. You can close this tab and go back to Notation.'))}'
          '</p></body>');
    await response.close();
    _done.complete(Uri.parse('http://127.0.0.1:$port').resolveUri(request.uri));
    await close();
  }

  static String _escape(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

  @override
  Future<void> close() async {
    _timer?.cancel();
    await _server.close(force: true);
  }
}
