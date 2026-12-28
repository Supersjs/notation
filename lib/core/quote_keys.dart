/// The settings keys of what a person said about quotes (see `QuoteStore`), and which of them hold words of a note: those go into the
/// encrypted block of a locked note and out of the settings while it is put away (see `LockedStudy`).
library;

/// The headings a note's quotes were put under: heading titles of that note. The note's id follows.
const quoteHeadingsPrefix = 'quote_headings:';

/// The words typed where a scan could not be read: words of the PDF of the note whose id follows, then "/" and the mark's id.
const quoteTextPrefix = 'quote_text:';

/// The note whose content the setting [key] holds; null when it holds none.
String? quoteContentNote(String key) {
  if (key.startsWith(quoteHeadingsPrefix)) return key.substring(quoteHeadingsPrefix.length);
  if (!key.startsWith(quoteTextPrefix)) return null;
  final rest = key.substring(quoteTextPrefix.length), slash = rest.indexOf('/');
  return slash < 0 ? rest : rest.substring(0, slash);
}
