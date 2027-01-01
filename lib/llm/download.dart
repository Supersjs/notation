import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:dio/dio.dart';
import 'package:dio/io.dart';
import 'package:flutter/foundation.dart' show debugPrint, kIsWeb;

import '../net/extra_roots.dart';

/// 国内可用的 GitHub 文件加速镜像（前缀型：镜像地址直接拼在完整的 GitHub 链接前面）。
///
/// 这些镜像覆盖 GitHub Release 资产、raw.githubusercontent.com 原始文件等；按实测可用性排序。
/// 每一个候选都会经过与官方地址完全相同的 SHA-256 固定校验，镜像只能加速传输，不能替换内容。
/// 列表末尾的官方地址由 [mirrorCandidates] 自动补上，用于在海外网络环境或镜像全部失效时兜底。
const List<String> githubMirrors = <String>[
  'https://gh-proxy.com/',
  'https://ghproxy.net/',
  'https://tvv.tw/',
  'https://fastgit.cc/',
  'https://github.ednovas.xyz/',
  'https://ghfast.top/',
  'https://ghproxy.homeboyc.cn/',
];

/// 国内可用的 Hugging Face 镜像（替换主机名，路径与固定 commit 保持不变）。
const List<String> hfMirrors = <String>[
  'https://hf-mirror.com/',
  'https://hf-mirror.net/',
  'https://aifasthub.com/',
];

const String _hfOrigin = 'https://huggingface.co/';

/// 上次从哪个主机下载成功：同一来源（Hugging Face 或 GitHub）的文件下次先试这个主机，
/// 已在国内测通的线路不用每次都从第一个重新摸索。
final Map<String, String> _lastGoodHost = <String, String>{};

/// 最近失败过的主机与时间：冷却期内把它排到可用线路后面，但不删除（全部失效时仍然会试）。
final Map<String, DateTime> _failedAt = <String, DateTime>{};
const Duration _failureCooldown = Duration(minutes: 5);

/// 把原始下载地址展开为候选地址列表：国内镜像在前，官方地址最后。
///
/// * Hugging Face：`huggingface.co/...` -> `hf-mirror.com/...`、`hf-mirror.net/...`、`aifasthub.com/...`，
///   已托管到 ModelScope 的仓库再补一个 `modelscope.cn/models/.../resolve/master/...` 候选（不存在时自动跳过）。
/// * GitHub Release / 源码包：`github.com/...` -> 各前缀镜像 + 官方地址。
/// * GitHub Raw：`raw.githubusercontent.com/owner/repo/branch/path` -> 前缀镜像、`raw.gitmirror.com`、
///   jsDelivr `cdn.jsdelivr.net/gh/owner/repo@branch/path` + 官方地址。
/// * 其它地址原样返回，不参与替换。
///
/// 浏览器里官方地址排在最前：Hugging Face 与 jsDelivr 允许跨站读取（CORS），其它镜像不一定允许；
/// 官方不可达时仍会自动尝试后面的镜像。桌面与移动端则国内镜像优先（官方 GitHub 与 Hugging Face 在内地常不可达）。
List<String> mirrorCandidates(String url) {
  final uri = Uri.tryParse(url);
  if (uri == null || !uri.hasScheme) return <String>[url];
  final host = uri.host.toLowerCase();
  final out = <String>[];
  void add(String u) {
    if (!out.contains(u)) out.add(u);
  }

  if (host == 'huggingface.co') {
    final rest = url.substring(_hfOrigin.length);
    if (kIsWeb) add(url);
    for (final base in hfMirrors) {
      add('$base$rest');
    }
    // ModelScope（阿里魔搭）对常见的开源模型提供同内容镜像；路径布局不同，用 resolve/master 拼接。
    // 若模型没有同步到 ModelScope，该候选会 404/超时，随后自动轮换到下一个，不影响正常下载。
    final m = RegExp(r'^([^/]+)/([^/]+)/resolve/[^/]+/(.+)$').firstMatch(rest);
    if (m != null) {
      add('https://www.modelscope.cn/models/${m.group(1)}/${m.group(2)}/resolve/master/${m.group(3)}');
    }
    add(url);
    return out;
  }

  if (host == 'raw.githubusercontent.com') {
    if (kIsWeb) add(url);
    for (final base in githubMirrors) {
      add('$base$url');
    }
    final rest = uri.path.startsWith('/') ? uri.path.substring(1) : uri.path;
    if (rest.isNotEmpty) {
      final seg = rest.split('/');
      // jsDelivr 只镜像仓库里的普通文件（不镜像 Release 资产）：gh/owner/repo@branch/path；对 raw 文本最快
      if (seg.length >= 4) {
        add('https://cdn.jsdelivr.net/gh/${seg[0]}/${seg[1]}@${seg[2]}/${seg.sublist(3).join('/')}');
      }
      add('https://raw.gitmirror.com/$rest');
    }
    add(url);
    return out;
  }

  if (host == 'github.com' && (uri.path.contains('/releases/download/') || uri.path.contains('/archive/') || uri.path.contains('/raw/'))) {
    if (kIsWeb) add(url);
    for (final base in githubMirrors) {
      add('$base$url');
    }
    add(url);
    return out;
  }

  return <String>[url];
}

/// Orders [mirrorCandidates] so that the last working host is tried first and recently failed hosts last.
List<String> orderedMirrorCandidates(String url) {
  final all = mirrorCandidates(url);
  if (all.length < 2) return all;
  final key = Uri.tryParse(url)?.host;
  final good = key == null ? null : _lastGoodHost[key];
  final now = DateTime.now();
  int rank(String candidate) {
    final host = Uri.tryParse(candidate)?.host;
    if (good != null && host == good) return 0;
    final failed = host == null ? null : _failedAt[host];
    if (failed != null && now.difference(failed) < _failureCooldown) return 2;
    return 1;
  }

  final indexed = all.asMap().entries.toList()..sort((a, b) {
      final r = rank(a.value).compareTo(rank(b.value));
      return r != 0 ? r : a.key.compareTo(b.key);
    });
  return [for (final e in indexed) e.value];
}

/// 某些镜像出错时会返回 200 + 一段 HTML 错误页（或一小段 JSON 报错），而不是模型/压缩包文件。
/// SHA-256 校验虽然能事后拦住它，但在这里提前识别，好立刻换下一个镜像。
bool _looksLikeErrorPage(String path) {
  try {
    final f = File(path);
    if (!f.existsSync()) return true;
    final raf = f.openSync();
    try {
      final head = raf.readSync(512);
      final s = String.fromCharCodes(head).replaceFirst('\uFEFF', '').trimLeft().toLowerCase();
      if (s.isEmpty) return true;
      return s.startsWith('<!doctype') ||
          s.startsWith('<html') ||
          s.startsWith('<head') ||
          s.startsWith('<body') ||
          s.startsWith('<script') ||
          s.startsWith('{"error') ||
          s.startsWith('{"message') ||
          s.startsWith('{"code"');
    } finally {
      raf.closeSync();
    }
  } catch (_) {
    return true;
  }
}

bool _bytesLookLikeErrorPage(List<int> bytes) {
  final head = bytes.length > 512 ? bytes.sublist(0, 512) : bytes;
  final s = String.fromCharCodes(head).replaceFirst('\uFEFF', '').trimLeft().toLowerCase();
  if (s.isEmpty) return true;
  return s.startsWith('<!doctype') || s.startsWith('<html') || s.startsWith('<head') || s.startsWith('<body') || s.startsWith('<script') || s.startsWith('{"error') || s.startsWith('{"message') || s.startsWith('{"code"');
}

Future<String> _sha256OfFile(String path) async => (await sha256.bind(File(path).openRead()).first).toString();

/// Downloads [url] to [path] from the first mirror that works (see [mirrorCandidates]), saying how far it got (0 to 1) when the
/// size is known.
///
/// 国内镜像失败（连接失败、超时、返回 HTML 错误页、内容为空、SHA-256 不符）时，会自动清理半成品并切换到下一个候选地址；
/// 全部失败才报错，错误里列出每条线路的原因。成功的主机会被记住，下次优先使用。
///
/// [expectedSha256] 非空时，每个候选下载完成后都要通过校验；不符则视为该镜像不可用并继续轮换。
/// 返回值是实际下载成功的那个候选地址。
///
/// A connection that gets nowhere, or one that goes quiet half way, ends with an error instead of a progress bar that never moves.
/// In a browser there is no download to a file: the bytes are fetched and written to the file (in memory, kept in IndexedDB; see
/// lib/web/web_files_web.dart). The browser's own request has no "quiet for a minute" timer, so it only gets an overall one there.
/// Only servers that allow it can be fetched from a page (CORS): Hugging Face does, GitHub's release files do not.
Future<String> downloadMirrored(
  String url,
  String path, {
  void Function(double)? progress,
  String? expectedSha256,
}) async {
  final candidates = orderedMirrorCandidates(url);
  final want = expectedSha256?.toLowerCase();
  final failures = <String>[];
  final originKey = Uri.tryParse(url)?.host;

  for (final candidate in candidates) {
    final host = Uri.tryParse(candidate)?.host ?? candidate;
    try {
      await _downloadOnce(candidate, path, progress, want);
      if (originKey != null) _lastGoodHost[originKey] = host;
      _failedAt.remove(host);
      if (candidate != url) debugPrint('[download] $url -> $host');
      return candidate;
    } catch (e) {
      _failedAt[host] = DateTime.now();
      // 清理半成品，避免下一个镜像追加或覆盖出损坏文件
      try {
        final f = File(path);
        if (await f.exists()) await f.delete();
      } catch (_) {}
      // 证书被拒绝这类问题与镜像无关，但换一个镜像主机仍可能成功（证书问题只针对该主机），所以也轮换。
      final reason = e is DioException ? '${e.type.name}${e.response?.statusCode != null ? ' ${e.response!.statusCode}' : ''}' : '$e';
      failures.add('$host: $reason');
      debugPrint('[download] $host failed for $url: $reason');
      progress?.call(0);
    }
  }

  final summary = 'All ${candidates.length} download mirrors failed for $url (全部 ${candidates.length} 个下载源均失败)：\n${failures.join('\n')}';
  throw StateError(summary.length > 800 ? '${summary.substring(0, 799)}…' : summary);
}

/// 尝试单个候选地址：校验 HTTP 状态、文件非空、不是错误页面；(可选) SHA-256 与发布值一致后才留在 [path]。
Future<void> _downloadOnce(String url, String path, void Function(double)? progress, String? expectedSha256) async {
  void onProgress(int got, int total) {
    if (total > 0) progress?.call(got / total);
  }

  if (!kIsWeb) {
    await trustBundledRoots();
    final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(minutes: 1)));
    // a certificate that is not accepted is still refused, but said who it was: that is what tells a machine that lacks a root from
    // a program or a network that puts its own certificate in the way (an antivirus that scans secure connections, a proxy)
    String? refused;
    dio.httpClientAdapter = IOHttpClientAdapter(
      createHttpClient: () => HttpClient()
        ..badCertificateCallback = (cert, host, port) {
          refused = '$host:$port presented a certificate for "${cert.subject}" issued by "${cert.issuer}"';
          return false;
        },
    );
    try {
      progress?.call(0);
      await dio.download(url, path, onReceiveProgress: onProgress);
    } on DioException catch (e) {
      if (refused != null && e.error is HandshakeException) throw HandshakeException('${(e.error as HandshakeException).message}\nThe certificate was refused: $refused');
      rethrow;
    } finally {
      dio.close();
    }
    final f = File(path);
    if (!await f.exists() || await f.length() == 0) throw StateError('empty file');
    if (_looksLikeErrorPage(path)) throw StateError('mirror returned an error page instead of the file');
    if (expectedSha256 != null && await _sha256OfFile(path) != expectedSha256) throw StateError('SHA-256 mismatch');
    return;
  }

  final dio = Dio(BaseOptions(connectTimeout: const Duration(seconds: 20), receiveTimeout: const Duration(hours: 1)));
  try {
    progress?.call(0);
    final r = await dio.get<List<int>>(url, options: Options(responseType: ResponseType.bytes), onReceiveProgress: onProgress);
    final data = r.data ?? const <int>[];
    if (data.isEmpty) throw StateError('empty file');
    if (_bytesLookLikeErrorPage(data)) throw StateError('mirror returned an error page instead of the file');
    if (expectedSha256 != null && sha256.convert(data).toString() != expectedSha256) throw StateError('SHA-256 mismatch');
    await File(path).writeAsBytes(data is Uint8List ? data : Uint8List.fromList(data), flush: true);
  } finally {
    dio.close();
  }
}

/// Downloads [url] to [path] from the first mirror that works. Keeps the original signature for the many callers that do not need
/// the chosen address or a checksum (they verify the file afterwards in [ModelFilesService]).
Future<void> downloadToFile(String url, String path, [void Function(double)? progress]) async {
  await downloadMirrored(url, path, progress: progress);
}
