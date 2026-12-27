import 'package:flutter/material.dart' hide Text;

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../util/open_in_browser.dart';
import '../web_search/web_search.dart';

/// Asks before a link of an answer is opened: its words may say anything (a model or a web page wrote them), so the server it leads to
/// is shown first, and the whole address under it.
Future<void> confirmOpenLink(BuildContext context, Uri link) async {
  final url = webAddress(link);
  if (url == null) return;
  final theme = Theme.of(context);
  final site = WebHit(title: '', url: url).site;
  final open = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      key: const ValueKey('open-link'),
      scrollable: true,
      title: Text.verbatim(tr('Open {site}?', {'site': site})),
      content: SelectableText('$url', key: const ValueKey('open-link-address'), style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant)),
      actions: [
        TextButton(key: const ValueKey('open-link-cancel'), onPressed: () => Navigator.pop(context, false), child: const Text('Cancel')),
        FilledButton(key: const ValueKey('open-link-open'), onPressed: () => Navigator.pop(context, true), child: const Text('Open page')),
      ],
    ),
  );
  if (open == true) await openInBrowser(url);
}
