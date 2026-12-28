/// The quotes of a note and of its course, beside the note (a sheet on a narrow screen): filtered by colour, source and "not used yet",
/// searched, shown under the note's headings, by source or by colour.
library;

import 'package:flutter/material.dart' hide Text;
import 'package:material_symbols_icons/symbols.dart';
import 'package:notation_content/models/pdf_models.dart' show highlightColors;

import '../citations/source.dart';
import '../l10n/language.dart';
import '../l10n/text.dart';
import '../review/quotes.dart';
import '../style/paper_tokens.dart';

/// What the panel shows.
class QuotesData {
  final List<Quote> quotes;

  /// What the colours mean in the course, by colour (see [quoteColor]).
  final Map<int, String> names;

  /// The heading each quote was put under, by its anchor.
  final Map<String, String> under;

  /// How a file is named in a row ("Kant 1785"), by its key; the file's name when it is not here.
  final Map<String, String> sources;

  const QuotesData({this.quotes = const [], this.names = const {}, this.under = const {}, this.sources = const {}});
}

/// What a colour is called where the course gave it no meaning.
String quoteColorName(int color, Map<int, String> names) {
  if (names[color] case final meaning?) return meaning;
  for (final (name, c) in highlightColors) {
    if (quoteColor(c.toARGB32()) == color) return tr(name);
  }
  return tr('Other colour');
}

String quoteSourceName(Quote q, Map<String, String> sources) => sources[q.fileKey] ?? q.fileName.replaceAll(RegExp(r'\.pdf$', caseSensitive: false), '');

/// A source as a row names it: who and when, else its title.
String quoteSourceLabel(CitationSource s) {
  final who = s.authors.isEmpty ? '' : s.authors.first.family;
  final label = [if (who.isNotEmpty) who, if (s.year != null) '${s.year}'].join(' ');
  return label.isEmpty ? s.title : label;
}

/// Asks for the meaning of each of [colours]; null when it was shut without keeping.
Future<Map<int, String>?> showColourNames(BuildContext context, List<int> colours, Map<int, String> names) =>
    showDialog<Map<int, String>>(context: context, builder: (context) => _ColourNames(colours, names));

class _ColourNames extends StatefulWidget {
  final List<int> colours;
  final Map<int, String> names;
  const _ColourNames(this.colours, this.names);

  @override
  State<_ColourNames> createState() => _ColourNamesState();
}

class _ColourNamesState extends State<_ColourNames> {
  late final _fields = {for (final c in widget.colours) c: TextEditingController(text: widget.names[c] ?? '')};

  @override
  void dispose() {
    for (final f in _fields.values) {
      f.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        scrollable: true,
        title: Text(tr('What the colours mean')),
        content: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final c in widget.colours)
            Row(children: [
              _Swatch(c),
              const SizedBox(width: Paper.gapM),
              Expanded(
                child: TextField(
                  key: ValueKey('colour-name-$c'),
                  controller: _fields[c],
                  decoration: InputDecoration(isDense: true, hintText: quoteColorName(c, const {})),
                ),
              ),
            ]),
        ]),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(
            key: const ValueKey('colour-names-keep'),
            onPressed: () => Navigator.pop(context, {for (final e in _fields.entries) if (e.value.text.trim().isNotEmpty) e.key: e.value.text.trim()}),
            child: Text(tr('Keep')),
          ),
        ],
      );
}

enum _Order { heading, source, colour }

class QuotesPanel extends StatefulWidget {
  /// Reads the quotes: of the note, or with [course] of every note of its course.
  final Future<QuotesData> Function(bool course) load;

  /// The written text of the note and a sign that it changed: a quote is used while its words stand there.
  final Listenable? changes;
  final String Function() document;

  /// Changes when marks were added or taken away: the quotes are read again.
  final int revision;

  /// The name of the course (or folder) whose quotes can be shown too; null: the note has none.
  final String? courseName;
  final VoidCallback? onClose;
  final void Function(Quote) onGo;

  /// Puts the quote into the note, under [heading] when it has one. Null: nothing can be put in.
  final Future<void> Function(Quote, String? heading)? onInsert;

  /// Keeps what the person typed for a place that could not be read.
  final Future<void> Function(Quote, String text)? onType;

  /// Sorts a quote under a heading of the note (null: under none).
  final Future<void> Function(Quote, String? heading)? onPutUnder;
  final Future<void> Function(Quote)? onMakeCard;

  /// Shows the heading [title] of the note.
  final void Function(String title)? onGoHeading;

  /// Opens the meanings of the colours.
  final Future<void> Function(List<Quote>)? onNameColours;

  /// What stands below the quotes (the look over the argument).
  final Widget Function(BuildContext, QuotesData)? below;

  /// The scrolling of the sheet the panel is in.
  final ScrollController? scroll;

  const QuotesPanel({
    super.key,
    required this.load,
    required this.document,
    required this.onGo,
    this.changes,
    this.revision = 0,
    this.courseName,
    this.onClose,
    this.onInsert,
    this.onType,
    this.onPutUnder,
    this.onGoHeading,
    this.onMakeCard,
    this.onNameColours,
    this.below,
    this.scroll,
  });

  @override
  State<QuotesPanel> createState() => _QuotesPanelState();
}

class _QuotesPanelState extends State<QuotesPanel> {
  QuotesData? _data;
  bool _course = false, _unused = false;
  _Order _order = _Order.source;
  int? _colour;
  String? _source;
  final _search = TextEditingController();
  int _asked = 0;

  @override
  void initState() {
    super.initState();
    _order = headingsOf(widget.document()).isEmpty ? _Order.source : _Order.heading;
    widget.changes?.addListener(_changed);
    _reload();
  }

  @override
  void didUpdateWidget(QuotesPanel old) {
    super.didUpdateWidget(old);
    if (old.changes != widget.changes) {
      old.changes?.removeListener(_changed);
      widget.changes?.addListener(_changed);
    }
    if (old.revision != widget.revision) _reload();
  }

  // what the document says about the quotes, worked out again only when it or the quotes are others
  String? _workedOn;
  QuotesData? _workedFor;
  Set<String> _used = const {};
  Map<String, String> _quotedUnder = const {};

  void _workOut(String document, QuotesData data) {
    if (document == _workedOn && identical(data, _workedFor)) return;
    _workedOn = document;
    _workedFor = data;
    final plain = plainQuote(document);
    _used = {for (final q in data.quotes) if (isUsed(q, plain)) q.anchor};
    _quotedUnder = headingsOfQuotes(data.quotes, document);
  }

  @override
  void dispose() {
    widget.changes?.removeListener(_changed);
    _search.dispose();
    super.dispose();
  }

  String? _seen;

  void _changed() {
    // (only when the text is another: a moving caret is no change)
    final now = widget.document();
    if (now != _seen && mounted) setState(() => _seen = now);
  }

  Future<void> _reload() async {
    final ask = ++_asked;
    final data = await widget.load(_course);
    if (mounted && ask == _asked) setState(() => _data = data);
  }

  Future<void> _then(Future<void> done) async {
    await done;
    if (mounted) await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final document = widget.document();
    final headings = [for (final h in headingsOf(document)) h.title];

    final children = <Widget>[];
    if (data == null) {
      children.add(const Padding(padding: EdgeInsets.all(Paper.gapL), child: Center(child: CircularProgressIndicator())));
    } else {
      _workOut(document, data);
      final used = _used;
      final query = plainQuote(_search.text);
      final colours = {for (final q in data.quotes) q.color};
      final sources = {for (final q in data.quotes) q.fileKey: quoteSourceName(q, data.sources)};
      final shown = [
        for (final q in data.quotes)
          if ((_colour == null || q.color == _colour) &&
              (_source == null || q.fileKey == _source) &&
              (!_unused || !used.contains(q.anchor)) &&
              (query.isEmpty || plainQuote('${q.text} ${q.comment} ${sources[q.fileKey]}').contains(query)))
            q,
      ];
      String? headingOf(Quote q) => _quotedUnder[q.anchor] ?? (headings.contains(data.under[q.anchor]) ? data.under[q.anchor] : null);

      final count = trCount(data.quotes.length, '{n} highlight', '{n} highlights');
      final files = trCount(sources.length, '{n} PDF', '{n} PDFs');
      children.add(Text.verbatim(data.quotes.isEmpty ? tr('Nothing is highlighted yet.') : tr('{highlights} from {pdfs}', {'highlights': count, 'pdfs': files}), style: muted));
      children.add(const SizedBox(height: Paper.gapM));
      children.add(Wrap(spacing: Paper.gapS, runSpacing: Paper.gapS, children: [
        for (final (order, label) in [if (headings.isNotEmpty) (_Order.heading, 'By heading'), (_Order.source, 'By source'), (_Order.colour, 'By colour')])
          ChoiceChip(key: ValueKey('quotes-order-${order.name}'), label: Text(tr(label)), selected: _order == order, showCheckmark: false, onSelected: (_) => setState(() => _order = order)),
        FilterChip(key: const ValueKey('quotes-unused'), label: Text(tr('Not used yet')), selected: _unused, onSelected: (v) => setState(() => _unused = v)),
        if (widget.courseName != null)
          FilterChip(
            key: const ValueKey('quotes-course'),
            label: Text.verbatim(tr('All of {course}', {'course': widget.courseName})),
            selected: _course,
            onSelected: (v) {
              setState(() {
                _course = v;
                _source = null;
                _data = null;
              });
              _reload();
            },
          ),
      ]));
      if (colours.length > 1 || (widget.onNameColours != null && colours.isNotEmpty)) {
        children.add(Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          for (final c in colours)
            IconButton(
              key: ValueKey('quotes-colour-$c'),
              tooltip: quoteColorName(c, data.names),
              isSelected: _colour == c,
              icon: _Swatch(c, chosen: _colour == c),
              onPressed: () => setState(() => _colour = _colour == c ? null : c),
            ),
          if (widget.onNameColours != null)
            TextButton(key: const ValueKey('quotes-name-colours'), onPressed: () => _then(widget.onNameColours!(data.quotes)), child: Text(tr('Name the colours'))),
        ]));
      }
      if (sources.length > 1) {
        children.add(DropdownButton<String?>(
          key: const ValueKey('quotes-source'),
          isExpanded: true,
          value: sources.containsKey(_source) ? _source : null,
          items: [
            DropdownMenuItem<String?>(value: null, child: Text(tr('Every source'))),
            for (final e in sources.entries) DropdownMenuItem<String?>(value: e.key, child: Text.verbatim(e.value, overflow: TextOverflow.ellipsis)),
          ],
          onChanged: (v) => setState(() => _source = v),
        ));
      }
      if (data.quotes.isNotEmpty) {
        children.add(TextField(
          key: const ValueKey('quotes-search'),
          controller: _search,
          decoration: InputDecoration(isDense: true, prefixIcon: const Icon(Symbols.search, size: 18), hintText: tr('Search')),
          onChanged: (_) => setState(() {}),
        ));
      }

      Widget row(Quote q) => _QuoteRow(
            key: ValueKey('quote-${q.anchor}'),
            quote: q,
            data: data,
            used: used.contains(q.anchor),
            headings: headings,
            panel: widget,
            then: _then,
          );
      Widget head(String text, {String? heading, bool drop = false}) {
        Widget label = Padding(padding: const EdgeInsets.only(top: Paper.gapL, bottom: Paper.gapS), child: Text.verbatim(text, style: muted?.copyWith(letterSpacing: 0.6)));
        if (heading != null && widget.onGoHeading != null) label = InkWell(onTap: () => widget.onGoHeading!(heading), child: label);
        if (!drop || widget.onPutUnder == null) return label;
        return DragTarget<Quote>(
          onAcceptWithDetails: (d) => _then(widget.onPutUnder!(d.data, heading)),
          builder: (context, over, _) => Container(width: double.infinity, color: over.isEmpty ? null : theme.hoverColor, child: label),
        );
      }

      switch (_order) {
        case _Order.heading when headings.isNotEmpty:
          final by = <String?, List<Quote>>{};
          for (final q in shown) {
            (by[headingOf(q)] ??= []).add(q);
          }
          for (final h in headings) {
            children.add(head(tr('Under “{heading}”', {'heading': h}), heading: h, drop: true));
            children.addAll([for (final q in by[h] ?? const <Quote>[]) row(q)]);
          }
          children.add(head(tr('Not sorted yet'), drop: true));
          children.addAll([for (final q in by[null] ?? const <Quote>[]) row(q)]);
        case _Order.colour:
          for (final c in colours) {
            final of = [for (final q in shown) if (q.color == c) q];
            if (of.isEmpty) continue;
            children.add(head(quoteColorName(c, data.names)));
            children.addAll(of.map(row));
          }
        default:
          final keys = sources.keys.toList()..sort((a, b) => sources[a]!.toLowerCase().compareTo(sources[b]!.toLowerCase()));
          for (final key in keys) {
            final of = [for (final q in shown) if (q.fileKey == key) q];
            if (of.isEmpty) continue;
            children.add(head(sources[key]!));
            children.addAll(of.map(row));
          }
      }
      if (widget.below case final below?) children.add(below(context, data));
    }

    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(Paper.gapL, Paper.gapM, Paper.gapS, 0),
        child: Row(children: [
          Expanded(child: Text(tr('Quotes'), style: theme.textTheme.titleLarge)),
          if (widget.onClose != null) IconButton(key: const ValueKey('quotes-close'), tooltip: tr('Close'), icon: const Icon(Symbols.close, size: 20), onPressed: widget.onClose),
        ]),
      ),
      Expanded(
        child: ListView(
          key: const ValueKey('quotes-list'),
          controller: widget.scroll,
          padding: const EdgeInsets.fromLTRB(Paper.gapL, Paper.gapS, Paper.gapL, Paper.gapL),
          children: children,
        ),
      ),
    ]);
  }
}

class _Swatch extends StatelessWidget {
  final int color;
  final bool chosen;
  const _Swatch(this.color, {this.chosen = false});

  @override
  Widget build(BuildContext context) => Container(
        width: chosen ? 18 : 14,
        height: chosen ? 18 : 14,
        decoration: BoxDecoration(
          color: Color(0xFF000000 | color),
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: chosen ? Theme.of(context).colorScheme.onSurface : Theme.of(context).dividerColor, width: chosen ? 2 : 1),
        ),
      );
}

class _QuoteRow extends StatelessWidget {
  final Quote quote;
  final QuotesData data;
  final bool used;
  final List<String> headings;
  final QuotesPanel panel;
  final Future<void> Function(Future<void>) then;

  const _QuoteRow({super.key, required this.quote, required this.data, required this.used, required this.headings, required this.panel, required this.then});

  Future<void> _type(BuildContext context) async {
    final text = TextEditingController();
    final typed = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Type what is marked')),
        content: TextField(key: const ValueKey('quote-typed'), controller: text, autofocus: true, maxLines: 5, minLines: 2),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(key: const ValueKey('quote-typed-keep'), onPressed: () => Navigator.pop(context, text.text), child: Text(tr('Keep'))),
        ],
      ),
    );
    // (the dialog still shows the field while it goes)
    WidgetsBinding.instance.addPostFrameCallback((_) => Future<void>.delayed(const Duration(seconds: 1), text.dispose));
    if (typed != null && typed.trim().isNotEmpty) await then(panel.onType!(quote, typed));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final place = [
      '${quoteSourceName(quote, data.sources)}, ${tr('p. {page}', {'page': quote.pageLabel})}',
      if (quote.noteTitle.isNotEmpty) quote.noteTitle,
    ].join(' · ');
    final row = Container(
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.dividerColor))),
      padding: const EdgeInsets.symmetric(vertical: Paper.gapM),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          _Swatch(quote.color),
          const SizedBox(width: Paper.gapM),
          Expanded(child: Text.verbatim(quoteColorName(quote.color, data.names), style: muted)),
          if (used) Text(tr('Used'), style: muted),
        ]),
        const SizedBox(height: Paper.gapS),
        if (quote.text.isEmpty)
          Text(tr('The text here could not be read.'), style: muted)
        else
          Text.verbatim('“${quote.text}”', style: theme.textTheme.bodyMedium),
        if (quote.comment.isNotEmpty) Text.verbatim(quote.comment, style: muted?.copyWith(fontStyle: FontStyle.italic)),
        Text.verbatim(place, style: muted),
        Wrap(crossAxisAlignment: WrapCrossAlignment.center, children: [
          TextButton(key: ValueKey('quote-go-${quote.anchor}'), onPressed: () => panel.onGo(quote), child: Text(tr('Go to it'))),
          if (quote.text.isEmpty && panel.onType != null) TextButton(key: ValueKey('quote-type-${quote.anchor}'), onPressed: () => _type(context), child: Text(tr('Type it'))),
          if (quote.text.isNotEmpty && !used && panel.onInsert != null)
            TextButton(key: ValueKey('quote-insert-${quote.anchor}'), onPressed: () => then(panel.onInsert!(quote, data.under[quote.anchor])), child: Text(tr('Insert'))),
          if (quote.text.isNotEmpty && panel.onMakeCard != null)
            TextButton(key: ValueKey('quote-card-${quote.anchor}'), onPressed: () => then(panel.onMakeCard!(quote)), child: Text(tr('Make a card'))),
          if (headings.isNotEmpty && panel.onPutUnder != null)
            PopupMenuButton<int>(
              key: ValueKey('quote-under-${quote.anchor}'),
              tooltip: tr('Put under a heading'),
              icon: const Icon(Symbols.low_priority, size: 18),
              onSelected: (i) => then(panel.onPutUnder!(quote, i < 0 ? null : headings[i])),
              itemBuilder: (_) => [
                for (final (i, h) in headings.indexed) PopupMenuItem(value: i, child: Text.verbatim(h)),
                PopupMenuItem(value: -1, child: Text(tr('Not sorted yet'))),
              ],
            ),
        ]),
      ]),
    );
    if (quote.text.isEmpty || (panel.onInsert == null && panel.onPutUnder == null)) return row;
    return LongPressDraggable<Quote>(
      data: quote,
      // (where the finger or pointer is, not where the picture of the quote starts: that is the line it goes to)
      dragAnchorStrategy: pointerDragAnchorStrategy,
      feedback: Material(
        shape: RoundedRectangleBorder(side: BorderSide(color: Theme.of(context).colorScheme.outlineVariant), borderRadius: BorderRadius.circular(Paper.radius)),
        child: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 260), child: Padding(padding: const EdgeInsets.all(Paper.gapM), child: Text.verbatim('“${quote.text}”', maxLines: 3, overflow: TextOverflow.ellipsis))),
      ),
      child: row,
    );
  }
}
