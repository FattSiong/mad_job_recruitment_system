// Admin moderation: helpers shared by both admin controllers.
// Run: flutter test test/moderation_query_utils_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/modules/admin/controllers/moderation_query_utils.dart';

void main() {
  group('MQ - moderation query helpers', () {
    test('MQ-01 search text: filter characters become spaces, spaces squeezed', () {
      expect(cleanModerationSearch('tip, (number) "2*'), 'tip number 2');
      expect(cleanModerationSearch("o'reilly: 50%"), 'o reilly 50');
      expect(cleanModerationSearch('  Siti   Aminah  '), 'Siti Aminah');
      expect(cleanModerationSearch(',,()'), '');
    });

    test('MQ-02 note: empty or spaces only is null, otherwise trimmed', () {
      expect(cleanModerationNote(null), isNull);
      expect(cleanModerationNote('   '), isNull);
      expect(cleanModerationNote('  Spam link '), 'Spam link');
    });

    test('MQ-03 IDs are split into groups of at most 100, nothing lost', () {
      final ids = [for (var i = 0; i < 250; i++) 'id$i'];
      final chunks = chunkIds(ids).toList();
      expect(chunks.map((c) => c.length), [100, 100, 50]);
      expect(chunks.expand((c) => c).toList(), ids);
      expect(chunkIds(const []).toList(), isEmpty);
    });

    test('MQ-04 reported IDs: each once, in order of the newest report', () {
      final rows = [
        {'jobID': 'b'},
        {'jobID': 'a'},
        {'jobID': 'b'},
        {'jobID': 'c'},
        {'jobID': 'a'},
      ];
      expect(uniqueIdsInOrder(rows, 'jobID'), ['b', 'a', 'c']);
      expect(uniqueIdsInOrder(const [], 'jobID'), isEmpty);
    });
  });
}
