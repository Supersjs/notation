import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

import '../net/extra_roots.dart';

/// 国内可用的 Hugging Face 镜像节点（按优先级排列）。
/// 每个节点都不改变原仓库路径与固定 commit（见 lib/llm/model_pins.dart），
/// 因此官方 SHA-256 固定校验依然完全生效。
///
/// 轮换规则：从上次成功的节点开始依次尝试；任一节点连接失败、超时、
/// 返回错误页或中断，都会自动切换到下一个节点重新下载，直到全部成功或全部失败。
/// 最后一个节点是 Hugging Face 原站，供已经在海外网络环境下的设备兜底。
const List<String> hfMirrors = <String>[
  'https://hf-mirror.com',
  'https://hf-mirror.net',
  'https://aifasthub.com',
  'https://huggingface.co',
];

const String _hfOrigin = 'https://huggingface.co/';

/// 上次下载成功的镜像下标；成功即记住，便于下次优先使用可用线路。
int _preferredMirror = 0;

/// 把面向 Hugging Face 的下载地址展开为按优先级排列的镜像候选列表。
/// 非 Hugging Face 地址（如 GitHub Release 加速源）原样返回，不参与替换。
List<String> mirrorCandidates(String url) {
  if (!url.startsWith(_hfOrigin)) return <String>[url];
  final rest = url.substring(_hfOrigin.length);
  final candidates = <String>[];
  for (var i = 0; i < hfMirrors.length; i++) {
    final index = (_preferredMirror + i) % hfMirrors.length;
    candidates.add('${hfMirrors[index]}/$rest');
  }
  return candidates;
}

/// 某些镜像或代理在出错时会返回 200 + 一段 HTML 错误页，而不是模型文件。
/// SHA-256 校验虽能事后拦住它，但这里提前识别，好立即轮换到下一个镜像。
bool _looksLikeHtmlError(String path) {
  final f = File(path);
  if (!f.existsSync()) return false;
  final raf = f.openSync();
  try {
    final head = raf.readSync(32);
    final s = String.fromCharCodes(head).trimLeft().toLowerCase();
    return s.startsWith('<!doctype html') || s.startsWith('<html');
  } finally {
    raf.closeSync();
  }
}

/// Downloads [url] to [path], saying how far it got (0 to 1) when the size is known.
///
/// Hugging Face 模型地址会自动在多个国内镜像间轮换：某个镜像不可用（连接失败、
/// 超时、返回 HTML 错误页、传输中断）时，自动切换到下一个镜像重新下载整个文件。
/// 下载仍受 model_pins.dart 的固定 commit 与 SHA-256 校验保护。
/// In a browser there is no download to a file: the bytes are fetched and written to the file (in memory, kept in IndexedDB; see
/// lib/web/web_files_web.dart). The browser's own request has no "quiet for a minute" timer, so it only gets an overall one there.
/// Only servers that allow it can be fetched from a page (CORS): Hugging Face does, GitHub's release files do not.
Future<void> downloadToFile(String url, String path,
    [void Function(double)? progress]) async {
  void onProgress(int got, int total) {
    if (total > 0) progress?.call(got / total);
  }

  final candidates = mirrorCandidates(url);
  final failures = <String>[];
  var lastError = '';

  for (var i = 0; i < candidates.length; i++) {
    final candidate = candidates[i];
    final host = Uri.tryParse(candidate)?.host ?? candidate;
    try {
      if (!kIsWeb) {
        await trustBundledRoots();
        final dio = Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(minutes: 1)));
        // a certificate that is not accepted is still refused, but said who it was: that is what tells a machine that lacks a root from
        // a program or a network that puts its own certificate in the way (an antivirus that scans secure connections, a proxy)
        String? refused;
        dio.httpClientAdapter = IOHttpClientAdapter(
          createHttpClient: () => HttpClient()
            ..badCertificateCallback = (cert, h, port) {
              refused =
                  '$h:$port presented a certificate for "${cert.subject}" issued by "${cert.issuer}"';
              return false;
            },
        );
        try {
          progress?.call(0);
          await dio.download(candidate, path, onReceiveProgress: onProgress);
        } on DioException catch (e) {
          if (refused != null && e.error is HandshakeException) {
            throw HandshakeException(
                '${(e.error as HandshakeException).message}\nThe certificate was refused: $refused');
          }
          rethrow;
        } finally {
          dio.close();
        }
        // 200 + HTML 错误页不是模型文件：当作该镜像不可用，立即轮换
        if (_looksLikeHtmlError(path)) {
          throw const FormatException(
              'mirror returned an HTML error page instead of the file');
        }
      } else {
        final dio = Dio(BaseOptions(
            connectTimeout: const Duration(seconds: 15),
            receiveTimeout: const Duration(hours: 1)));
        try {
          progress?.call(0);
          final r = await dio.get<List<int>>(candidate,
              options: Options(responseType: ResponseType.bytes),
              onReceiveProgress: onProgress);
          final data = r.data ?? const <int>[];
          await File(path).writeAsBytes(
              data is Uint8List ? data : Uint8List.fromList(data),
              flush: true);
        } finally {
          dio.close();
        }
      }
      // 成功：记住该镜像，下次优先使用
      _preferredMirror = (i + _preferredMirror) % hfMirrors.length;
      return;
    } catch (e) {
      // 清理半成品，避免下一个镜像追加或覆盖出损坏文件
      try {
        if (await File(path).exists()) await File(path).delete();
      } catch (_) {}
      lastError = e.toString();
      failures.add('$host: $lastError');
      // 非镜像地址或仅一个候选时没有可轮换节点，直接抛错
      if (candidates.length == 1) rethrow;
    }
  }
  throw StateError(
      '所有镜像均不可用（已依次尝试 ${failures.length} 条线路）：\n${failures.join('\n')}\n'
      'All model mirrors failed. Please check your network and try again.');
}
