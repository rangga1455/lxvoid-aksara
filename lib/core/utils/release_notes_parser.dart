/// Turns GitHub release notes (a small subset of Markdown) into simple blocks
/// the update dialog can render, instead of showing raw `###` and `**`.
///
/// Supported: `#`–`######` headings, `-`/`*`/`+` and `1.` list items,
/// paragraphs, `**bold**`, `*italic*`/`_italic_`, `` `code` `` and
/// `[text](url)` (shown as text). Everything from the first horizontal rule
/// (`---`, `***`, `___`) on is dropped: that part of a release note is the
/// download hint for GitHub visitors, not news for people already in the app.
library;

enum ReleaseNoteBlockType { heading, bullet, paragraph }

class ReleaseNoteSpan {
  const ReleaseNoteSpan(
    this.text, {
    this.bold = false,
    this.italic = false,
    this.code = false,
  });

  final String text;
  final bool bold;
  final bool italic;
  final bool code;

  @override
  String toString() =>
      '${bold ? 'B' : ''}${italic ? 'I' : ''}${code ? 'C' : ''}($text)';
}

class ReleaseNoteBlock {
  const ReleaseNoteBlock(this.type, this.spans);

  final ReleaseNoteBlockType type;
  final List<ReleaseNoteSpan> spans;

  String get plainText => spans.map((s) => s.text).join();
}

final RegExp _rule = RegExp(r'^\s{0,3}([-*_])(\s*\1){2,}\s*$');
final RegExp _heading = RegExp(r'^\s{0,3}#{1,6}\s+(.*?)\s*#*\s*$');
final RegExp _bullet = RegExp(r'^\s*(?:[-*+]|\d+[.)])\s+(.*)$');
final RegExp _link = RegExp(r'\[([^\]]+)\]\([^)]*\)');

List<ReleaseNoteBlock> parseReleaseNotes(String markdown) {
  final blocks = <ReleaseNoteBlock>[];
  final paragraph = <String>[];

  void flushParagraph() {
    if (paragraph.isEmpty) return;
    blocks.add(
      ReleaseNoteBlock(
        ReleaseNoteBlockType.paragraph,
        parseInline(paragraph.join(' ')),
      ),
    );
    paragraph.clear();
  }

  for (final raw in markdown.replaceAll('\r\n', '\n').split('\n')) {
    final line = raw.trimRight();
    if (_rule.hasMatch(line)) break;
    if (line.trim().isEmpty) {
      flushParagraph();
      continue;
    }
    final h = _heading.firstMatch(line);
    if (h != null) {
      flushParagraph();
      final text = h.group(1)!.trim();
      if (text.isNotEmpty) {
        blocks.add(
          ReleaseNoteBlock(ReleaseNoteBlockType.heading, parseInline(text)),
        );
      }
      continue;
    }
    final b = _bullet.firstMatch(line);
    if (b != null) {
      flushParagraph();
      blocks.add(
        ReleaseNoteBlock(ReleaseNoteBlockType.bullet, parseInline(b.group(1)!)),
      );
      continue;
    }
    // An indented line right after a list item continues that item.
    if (raw.startsWith('  ') &&
        paragraph.isEmpty &&
        blocks.isNotEmpty &&
        blocks.last.type == ReleaseNoteBlockType.bullet) {
      final last = blocks.removeLast();
      blocks.add(
        ReleaseNoteBlock(
          ReleaseNoteBlockType.bullet,
          [...last.spans, const ReleaseNoteSpan(' '), ...parseInline(line.trim())],
        ),
      );
      continue;
    }
    paragraph.add(line.trim());
  }
  flushParagraph();
  return blocks;
}

/// Splits one line into styled spans. Unmatched markers stay as plain text.
List<ReleaseNoteSpan> parseInline(String input) {
  final text = input.replaceAllMapped(_link, (m) => m.group(1)!);
  final spans = <ReleaseNoteSpan>[];
  final buf = StringBuffer();
  var bold = false;
  var italic = false;
  var i = 0;

  void flush({bool code = false}) {
    if (buf.isEmpty) return;
    spans.add(
      ReleaseNoteSpan(buf.toString(), bold: bold, italic: italic, code: code),
    );
    buf.clear();
  }

  bool hasClosing(String marker, int from) => text.indexOf(marker, from) >= 0;

  while (i < text.length) {
    final ch = text[i];
    if (ch == '`') {
      final end = text.indexOf('`', i + 1);
      if (end > i + 1) {
        flush();
        buf.write(text.substring(i + 1, end));
        flush(code: true);
        i = end + 1;
        continue;
      }
    }
    if (text.startsWith('**', i) || text.startsWith('__', i)) {
      final marker = text.substring(i, i + 2);
      if (bold || hasClosing(marker, i + 2)) {
        flush();
        bold = !bold;
        i += 2;
        continue;
      }
    }
    if (ch == '*' || ch == '_') {
      // Underscores inside words (snake_case) are not emphasis.
      final prevIsWord = i > 0 && RegExp(r'\w').hasMatch(text[i - 1]);
      final nextIsWord =
          i + 1 < text.length && RegExp(r'\w').hasMatch(text[i + 1]);
      final inWord = ch == '_' && prevIsWord && nextIsWord;
      if (!inWord && (italic || hasClosing(ch, i + 1))) {
        flush();
        italic = !italic;
        i += 1;
        continue;
      }
    }
    buf.write(ch);
    i++;
  }
  flush();
  return spans;
}
