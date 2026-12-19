import 'package:flutter_test/flutter_test.dart';
import 'package:komiflow/core/utils/release_notes_parser.dart';

void main() {
  // The real v1.1.0 release body as GitHub returns it.
  const v110 = '''
### Baru
- **Sumber Lain**: tombol di detail komik untuk melihat komik yang sama.
- Cari berdasarkan genre saja tanpa mengetik judul.

### Perbaikan
- Notifikasi kecil (snackbar) tidak lagi menumpuk.


---

**Unduh:** pilih `arm64-v8a` untuk hampir semua HP modern.
''';

  test('headings and bullets lose their Markdown markers', () {
    final blocks = parseReleaseNotes(v110);
    expect(blocks.map((b) => b.type), [
      ReleaseNoteBlockType.heading,
      ReleaseNoteBlockType.bullet,
      ReleaseNoteBlockType.bullet,
      ReleaseNoteBlockType.heading,
      ReleaseNoteBlockType.bullet,
    ]);
    expect(blocks.first.plainText, 'Baru');
    expect(blocks[3].plainText, 'Perbaikan');
    for (final b in blocks) {
      expect(b.plainText, isNot(contains('**')));
      expect(b.plainText, isNot(startsWith('#')));
      expect(b.plainText, isNot(startsWith('- ')));
    }
  });

  test('everything after a horizontal rule is dropped', () {
    final text = parseReleaseNotes(v110).map((b) => b.plainText).join('\n');
    expect(text, isNot(contains('Unduh')));
    expect(text, isNot(contains('---')));
  });

  test('bold, italic, code and links become styled spans', () {
    final spans = parseInline(
      '**Sumber Lain**: lihat *semua* source, `arm64` dan [rilis](https://x.y)',
    );
    expect(spans.first.text, 'Sumber Lain');
    expect(spans.first.bold, isTrue);
    expect(spans.where((s) => s.italic).single.text, 'semua');
    expect(spans.where((s) => s.code).single.text, 'arm64');
    expect(spans.map((s) => s.text).join(), contains('rilis'));
    expect(spans.map((s) => s.text).join(), isNot(contains('https')));
  });

  test('unmatched markers and snake_case stay as plain text', () {
    expect(parseInline('5 * 3 = 15').map((s) => s.text).join(), '5 * 3 = 15');
    final snake = parseInline('setting last_seen_version aman');
    expect(snake.map((s) => s.text).join(), 'setting last_seen_version aman');
    expect(snake.any((s) => s.italic), isFalse);
  });

  test('plain paragraphs and numbered lists work', () {
    final blocks = parseReleaseNotes('Rilis kecil.\nBaris kedua.\n\n1. Satu\n2. Dua');
    expect(blocks.first.type, ReleaseNoteBlockType.paragraph);
    expect(blocks.first.plainText, 'Rilis kecil. Baris kedua.');
    expect(
      blocks.skip(1).map((b) => b.plainText),
      ['Satu', 'Dua'],
    );
  });
}
