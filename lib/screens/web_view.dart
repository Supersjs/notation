/// The screens of "Web, for one question": the switch, the card with the search words, what is being read, and where an answer's words
/// from the web come from. Nothing is sent from here but by a tap on a button of the card, or Enter in its field.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:flutter/services.dart' show FilteringTextInputFormatter;
import 'package:material_symbols_icons/symbols.dart';

import '../l10n/language.dart';
import '../l10n/text.dart';
import '../style/job_colors.dart';
import '../style/paper_tokens.dart';
import '../web_search/web_search.dart';
import '../widgets/open_link.dart';
import '../widgets/settings_link.dart';

/// [words] as the field shows them: on one line, and without the characters that cannot be seen (control, zero width, direction and tag
/// characters), in which a model could put what the person would send without reading it.
String visibleWords(String words) => words
    // (line breaks first: they would go with the control characters and join two words)
    .replaceAll(RegExp(r'[\s\u2028\u2029]+'), ' ')
    .replaceAll(RegExp(r'[\u0000-\u001f\u007f-\u009f\u00ad\u034f\u061c\u115f\u1160\u17b4\u17b5\u180b-\u180f\u200b-\u200f\u202a-\u202e\u2060-\u206f\u3164\ufe00-\ufe0f\ufeff\uffa0\ufff0-\ufff8\u{e0000}-\u{e0fff}]', unicode: true), '')
    .replaceAll(RegExp(' {2,}'), ' ')
    .trim();

/// The switch of Web for one question, beside the tutor.
class WebButton extends StatelessWidget {
  final bool on;
  final VoidCallback? onTap;
  const WebButton({super.key, required this.on, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final color = on ? scheme.primary : scheme.onSurfaceVariant;
    return Tooltip(
      message: on ? tr('The next question may be looked up on the web. Tap to switch it off.') : tr('Look up the next question on the web.'),
      child: Semantics(
        button: true,
        toggled: on,
        child: InkWell(
          key: const ValueKey('assistant-web'),
          borderRadius: BorderRadius.circular(Paper.radius),
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 40),
            child: Center(
              widthFactor: 1,
              heightFactor: 1,
              child: Container(
                constraints: const BoxConstraints(minHeight: 32),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(border: Border.all(color: on ? scheme.primary : scheme.outlineVariant), borderRadius: BorderRadius.circular(Paper.radius)),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  Icon(Symbols.language, size: 18, color: color),
                  const SizedBox(width: 6),
                  Flexible(child: Text('Web', style: Theme.of(context).textTheme.labelLarge?.copyWith(color: color))),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The card with the words that would be sent, to read, change and approve. [field] holds them: it is the panel's, so that what the
/// person typed stays while the conversation is drawn again.
class WebWordsCard extends StatefulWidget {
  final WebAsk ask;
  final TextEditingController field;
  const WebWordsCard({super.key, required this.ask, required this.field});

  @override
  State<WebWordsCard> createState() => _WebWordsCardState();
}

class _WebWordsCardState extends State<WebWordsCard> {
  /// The card was answered: a second tap does nothing.
  bool _answered = false;

  void _search({bool freely = false}) {
    final words = widget.field.text;
    if (_answered || words.trim().isEmpty) return;
    setState(() => _answered = true);
    widget.ask.searchWeb(words, freely: freely);
  }

  void _skip() {
    if (_answered) return;
    setState(() => _answered = true);
    widget.ask.skipWeb();
  }

  @override
  Widget build(BuildContext context) {
    final ask = widget.ask;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final phone = MediaQuery.sizeOf(context).width < 600;
    final wikipedia = ask.goesTo == 'Wikipedia';
    final title = ask.nothingFound ? tr('{name} has nothing for these words', {'name': ask.goesTo}) : tr('Search the web for');
    return ValueListenableBuilder(
      valueListenable: widget.field,
      builder: (context, value, _) {
        final can = !_answered && value.text.trim().isNotEmpty;
        final buttons = <Widget>[
          FilledButton(
            key: const ValueKey('web-search'),
            onPressed: can ? _search : null,
            child: Text(ask.fallback ? 'Search Wikipedia' : (ask.nothingFound ? 'Search again' : 'Search')),
          ),
          if (ask.canSearchFreely) OutlinedButton(key: const ValueKey('web-search-freely'), onPressed: can ? () => _search(freely: true) : null, child: const Text('Search freely for this question')),
          OutlinedButton(key: const ValueKey('web-skip'), onPressed: _answered ? null : _skip, child: Text(ask.nothingFound ? 'Use my notes only' : 'Don’t search')),
        ];
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Container(
            key: const ValueKey('web-card'),
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
            decoration: BoxDecoration(border: Border.all(color: scheme.primary), borderRadius: BorderRadius.circular(Paper.radiusPage)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 10, children: [
              // (read out when the card comes, with the words it proposes)
              Semantics(
                container: true,
                liveRegion: true,
                label: '$title: ${visibleWords(ask.words)}',
                excludeSemantics: true,
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Icon(ask.nothingFound ? Symbols.search_off : Symbols.search, size: 20, color: scheme.primary),
                  const SizedBox(width: 8),
                  Expanded(child: Text.verbatim(title, style: theme.textTheme.titleSmall)),
                ]),
              ),
              if (ask.problem case final problem?) Text.verbatim(problem, key: const ValueKey('web-problem'), style: theme.textTheme.bodySmall?.copyWith(color: scheme.error)),
              TextField(
                key: const ValueKey('web-words'),
                controller: widget.field,
                // (all of the words are in sight, however long: what is sent has been seen)
                minLines: 1,
                maxLines: null,
                keyboardType: TextInputType.text,
                inputFormatters: [FilteringTextInputFormatter.singleLineFormatter],
                textInputAction: TextInputAction.search,
                onSubmitted: (_) => _search(),
                decoration: InputDecoration(
                  labelText: tr('Search words'),
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(key: const ValueKey('web-words-clear'), tooltip: tr('Clear'), icon: const Icon(Symbols.close, size: 18), onPressed: widget.field.clear),
                ),
              ),
              if (ask.instead case final instead? when value.text == visibleWords(ask.words))
                Column(key: const ValueKey('web-instead'), crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('These words do not seem to fit your question.', style: theme.textTheme.bodySmall),
                  // (only put in the field: sending them takes a tap of its own)
                  TextButton(
                    key: const ValueKey('web-use-instead'),
                    onPressed: _answered ? null : () => widget.field.text = instead,
                    child: Text.verbatim(tr('Use “{words}”', {'words': instead})),
                  ),
                ]),
              Text.verbatim(
                [tr('Only these words go to {name}. Nothing of your note is sent there.', {'name': ask.goesTo}), if (ask.costs) tr('The service charges for a search.')].join(' '),
                key: const ValueKey('web-goes-to'),
                style: quiet,
              ),
              if (phone) Column(crossAxisAlignment: CrossAxisAlignment.stretch, spacing: 6, children: buttons) else Wrap(spacing: 8, runSpacing: 6, children: buttons),
              if (ask.canSearchFreely)
                Text.verbatim(
                  [
                    tr('Search freely: the assistant then picks the later words itself, and they may hold something from your notes. Up to {n} searches in all.', {'n': maxFreeSearches}),
                    if (ask.costs) tr('Each one costs something at {name}.', {'name': ask.goesTo}),
                  ].join(' '),
                  key: const ValueKey('web-freely-line'),
                  style: quiet,
                ),
            ]),
          ),
          if (ask.nothingFound && wikipedia) ...[
            Text('Wikipedia covers general knowledge. For other pages, use an AI service that can search.', style: quiet),
            Align(alignment: AlignmentDirectional.centerStart, child: SettingsLink(tab: 'AI and models', label: tr('Web search settings'))),
          ],
        ]);
      },
    );
  }
}

/// What an approved search is doing, the earlier searches of the answer above it.
class WebProgressView extends StatelessWidget {
  final WebProgress progress;
  final String name;
  const WebProgressView({super.key, required this.progress, required this.name});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant);
    final line = BorderSide(color: scheme.outlineVariant);
    Widget search(WebProgress s, {required bool now}) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 8),
            child: Semantics(
              liveRegion: now,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                // (an earlier search may have gone elsewhere, when the AI service failed: it is not named)
                Text.verbatim(
                  now ? tr(s.pages.isEmpty ? 'Searching {name} for “{words}”' : 'Searched {name} for “{words}”', {'name': name, 'words': s.words}) : tr('Searched for “{words}”', {'words': s.words}),
                  style: theme.textTheme.titleSmall,
                ),
                if (now) Text.verbatim(tr('Reads up to {n} of the pages it found', {'n': maxWebPages}), style: quiet),
              ]),
            ),
          ),
          if (s.pages.isNotEmpty) Divider(height: 1, color: scheme.outlineVariant),
          for (final page in s.pages) _page(context, page.hit, page.state, line),
        ]);
    return Padding(
      key: const ValueKey('web-progress'),
      padding: const EdgeInsets.only(bottom: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        for (final s in progress.earlier) search(s, now: false),
        search(progress, now: true),
        const SizedBox(height: 8),
        Text('It opens only pages from this list, never an address from your note or from another page.', style: quiet),
      ]),
    );
  }

  Widget _page(BuildContext context, WebHit hit, WebReadState state, BorderSide line) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final (icon, color, said) = switch (state) {
      WebReadState.read => (Symbols.check_circle, doneColor(context), tr('Read')),
      WebReadState.reading => (Symbols.progress_activity, scheme.primary, tr('Reading')),
      WebReadState.waiting => (Symbols.radio_button_unchecked, scheme.outline, tr('Not read yet')),
      WebReadState.failed => (Symbols.error, scheme.error, tr('Could not be read')),
    };
    return MergeSemantics(
      child: Container(
        constraints: const BoxConstraints(minHeight: Paper.rowHeight),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(border: Border(bottom: line)),
        child: Row(children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text.verbatim(hit.title, style: theme.textTheme.bodyMedium?.copyWith(color: state == WebReadState.waiting ? scheme.onSurfaceVariant : null)),
              Text.verbatim('$said · ${hit.site}', style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant)),
            ]),
          ),
        ]),
      ),
    );
  }
}

/// The line the searches of an answer fold into: how often, and how many pages were opened.
String webFoldLine(int searches, List<WebSource> sources, String? name) {
  // (a page that was only given by the service was not opened)
  final read = sources.where((s) => !s.excerpt).length;
  if (searches > 1) {
    if (read == 0) return tr('Searched {n} times', {'n': searches});
    return tr(read == 1 ? 'Searched {n} times, read 1 page' : 'Searched {n} times, read {pages} pages', {'n': searches, 'pages': read});
  }
  final where = name ?? tr('the web');
  if (read == 0) return tr('Searched {name}', {'name': where});
  return tr(read == 1 ? 'Searched {name}, read 1 page' : 'Searched {name}, read {n} pages', {'name': where, 'n': read});
}

/// Where an answer's words from the web come from: apart from the notes, each with the server it is on.
class WebSourceList extends StatelessWidget {
  final List<WebSource> sources;

  /// Which answer (for the keys).
  final int index;
  const WebSourceList({super.key, required this.sources, required this.index});

  String _read(BuildContext context, WebSource s) {
    final words = MaterialLocalizations.of(context);
    final at = s.readAt, now = DateTime.now();
    final time = words.formatTimeOfDay(TimeOfDay.fromDateTime(at), alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context));
    final when = at.year == now.year && at.month == now.month && at.day == now.day ? tr('today, {time}', {'time': time}) : '${words.formatShortDate(at)}, $time';
    return [
      if (!s.used) tr('Read, not used in the answer') else tr('Read {when}', {'when': when}),
      if (s.excerpt) tr('Only an excerpt of the page'),
    ].join(' · ');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final small = (theme.textTheme.bodySmall ?? const TextStyle()).copyWith(color: scheme.onSurfaceVariant);
    return Padding(
      key: ValueKey('web-sources-$index'),
      padding: const EdgeInsets.only(top: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text.verbatim(tr('From the web'), style: small.copyWith(fontWeight: FontWeight.w500)),
        const SizedBox(height: 4),
        Divider(height: 1, color: scheme.outlineVariant),
        for (final s in sources)
          Container(
            key: ValueKey('web-source-$index-${s.number}'),
            padding: const EdgeInsets.symmetric(vertical: 8),
            decoration: BoxDecoration(border: Border(bottom: BorderSide(color: scheme.outlineVariant))),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: MediaQuery.textScalerOf(context).scale(26), child: Text.verbatim('W${s.number}', style: small.copyWith(fontWeight: FontWeight.w500))),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text.verbatim('${s.title.isEmpty ? s.site : s.title}, ${s.site}', style: theme.textTheme.bodyMedium),
                  Text.verbatim(_read(context, s), style: small),
                  TextButton(
                    key: ValueKey('web-open-$index-${s.number}'),
                    style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(44, 40), alignment: AlignmentDirectional.centerStart),
                    onPressed: () => confirmOpenLink(context, s.url),
                    child: const Text('Open page'),
                  ),
                ]),
              ),
            ]),
          ),
      ]),
    );
  }
}
