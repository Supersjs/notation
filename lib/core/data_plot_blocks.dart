/// The blocks that say how a data plot is drawn are settings, not words of the note: what is read of a note as prose (search, the
/// assistant, cards, study plans) leaves them out.
library;

final _block = RegExp(r'^ {0,3}(`{3,}|~{3,})[ \t]*dataplot[ \t]*\r?\n[\s\S]*?^ {0,3}\1[`~]*[ \t]*$', multiLine: true, caseSensitive: false);

/// [text] with every such block blanked: as long as it was, with its lines where they were, so that places in it stay right.
String withoutDataPlots(String text) => text.contains('dataplot') ? text.replaceAllMapped(_block, (m) => m[0]!.replaceAll(RegExp(r'[^\r\n]'), ' ')) : text;
