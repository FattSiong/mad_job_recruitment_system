// TextCut: shortening text without breaking emoji.
// Run: flutter test test/text_cut_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/core/utils/text_cut.dart';

void main() {
  group('TextCut', () {
    test('TC-01 short text is unchanged', () {
      expect(TextCut.take('Hello', 10), 'Hello');
      expect(TextCut.withEllipsis('Hello', 5), 'Hello');
    });

    test('TC-02 long text is cut with an ellipsis', () {
      expect(TextCut.withEllipsis('Hello world', 5), 'Hello…');
    });

    test('TC-03 never cuts an emoji in half', () {
      // "ab😀" is 4 code units; cutting at 3 would keep half of the emoji
      const text = 'ab\u{1F600}cd';
      final cut = TextCut.take(text, 3);
      expect(cut, 'ab');
      expect(cut.runes.every((r) => r < 0xD800 || r > 0xDFFF), isTrue);
    });

    test('TC-04 keeps a whole emoji that fits', () {
      expect(TextCut.take('ab\u{1F600}cd', 4), 'ab\u{1F600}');
    });
  });
}
