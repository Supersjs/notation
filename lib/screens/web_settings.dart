/// "Web search" in the AI settings: whether the assistant has the button at all, and where it looks.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/text.dart';
import '../web_search/web_search.dart';
import '../web_search/web_search_settings.dart';
import '../widgets/paper.dart';

class WebSearchSection extends StatelessWidget {
  final WebSearchSettings settings;
  const WebSearchSection({super.key, required this.settings});

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: settings,
        builder: (context, _) {
          final theme = Theme.of(context);
          final scheme = theme.colorScheme;
          final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
          final line = BorderSide(color: scheme.outlineVariant);
          Widget choice(WebChoice value, String title, String under) {
            final on = settings.choice == value;
            return MergeSemantics(
              child: Semantics(
                inMutuallyExclusiveGroup: true,
                checked: on,
                child: InkWell(
                  key: ValueKey('web-choice-${value.name}'),
                  onTap: () => settings.choice = value,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 44),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(border: Border(bottom: line)),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Icon(on ? Symbols.radio_button_checked : Symbols.radio_button_unchecked, size: 20),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [Text(title, style: theme.textTheme.bodyMedium), Text(under, style: quiet)])),
                    ]),
                  ),
                ),
              ),
            );
          }

          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('Web search', style: PaperSection.style(context)),
            const SizedBox(height: 8),
            Text('The assistant searches only for a question where you switched Web on. You see the search words before they are sent, unless you let it search freely for that question.', style: quiet),
            const SizedBox(height: 10),
            Divider(height: 1, color: scheme.outlineVariant),
            choice(WebChoice.automatic, 'Your AI service, else Wikipedia', settings.serviceCanSearch ? 'Your AI service can search' : 'Your AI service cannot search: Wikipedia is used'),
            choice(WebChoice.wikipedia, 'Wikipedia only', 'Works without setup, in the language of the app'),
            const SizedBox(height: 10),
            Text('Pages are opened directly from your device, so their sites see your internet address. The text the assistant reads goes to your AI service with the question.', style: quiet),
            SwitchListTile.adaptive(
              key: const ValueKey('web-offered'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Offer Web in the assistant'),
              subtitle: const Text('Off: the button is hidden and nothing is ever searched'),
              value: settings.offered,
              onChanged: (v) => settings.offered = v,
            ),
          ]);
        },
      );
}
