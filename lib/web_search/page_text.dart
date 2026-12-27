import '../ai/text_provider.dart' show AiCancel;
import '../capture/article.dart';
import '../l10n/language.dart';
import '../util/public_host.dart';
import 'web_fetch.dart';
import 'web_search.dart';

/// How much of one page is read.
const maxPageText = 20000;

/// Less than this is a wall or an empty frame, not the page.
const _least = 200;

final _links = RegExp(r'!?\[([^\]\n]*)\]\([^)\n]*\)');
final _addresses = RegExp(r'\bhttps?://\S+');

/// The words of [hit]'s page; when it cannot be opened (blocked, behind a payment, not allowed from a browser), the excerpt the search
/// gave. Throws when there is neither.
Future<WebPage> readWebPage(WebHit hit, {WebGet get = webGet, HostResolver? lookup, AiCancel? cancel, DateTime Function() now = DateTime.now}) async {
  Object failure;
  try {
    final reply = await fetchWebPage(hit.url, get: get, lookup: lookup, cancel: cancel);
    final source = reply.text;
    final article = reply.contentType.toLowerCase().startsWith('text/plain') ? null : extractArticle(source, url: hit.url, maxChars: maxPageText);
    var text = article?.markdown ?? (reply.contentType.toLowerCase().startsWith('text/plain') ? source : '');
    // (the addresses on a page are of no use to anybody: only results of a search are ever opened)
    text = text.replaceAllMapped(_links, (m) => m[1]!).replaceAll(_addresses, '').trim();
    if (text.length >= _least) return WebPage(hit, text.length > maxPageText ? text.substring(0, maxPageText) : text, now());
    failure = StateError(tr('The page has no text that can be read.'));
  } catch (e) {
    failure = e;
  }
  if (cancel?.cancelled ?? false) throw const WebStopped();
  final excerpt = hit.excerpt.trim();
  if (excerpt.isEmpty) throw failure;
  return WebPage(hit, excerpt, now(), excerptOnly: true);
}
