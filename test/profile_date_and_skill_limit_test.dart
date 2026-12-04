// Malaysian date format (profile sheets) and the skill limit.
// Run: flutter test test/profile_date_and_skill_limit_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/controllers/skill_controller.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/widgets/profile/profile_sheet_helpers.dart';

void main() {
  group('Malaysian date format in profile sheets', () {
    test('PD-01 day/month/year with leading zeros', () {
      expect(formatProfileDate(DateTime(2026, 3, 5)), '05/03/2026');
    });

    test('PD-02 day comes before month', () {
      expect(formatProfileDate(DateTime(2026, 11, 18)), '18/11/2026');
    });

    test('PD-03 date range on the cards is unchanged (month year)', () {
      expect(formatProfileDateRange(DateTime(2024, 1, 10), null, true), 'Jan 2024 - Present');
    });
  });

  group('Profile sheet date checks', () {
    final today = DateTime(2026, 11, 18);

    test('PD-04 start date is required', () {
      final r = validateProfileDates(start: null, end: null, isCurrent: false, today: today);
      expect(r.start, 'Required');
      expect(r.end, isNull);
    });

    test('PD-05 end date required unless still there; not before the start', () {
      expect(validateProfileDates(start: DateTime(2024), end: null, isCurrent: false, today: today).end, 'Required');
      expect(validateProfileDates(start: DateTime(2024), end: null, isCurrent: true, today: today).end, isNull);
      expect(
        validateProfileDates(start: DateTime(2024, 5), end: DateTime(2024, 1), isCurrent: false, today: today).end,
        'Invalid end date',
      );
    });

    test('PD-06 work (noFuture): neither date after today; today itself is fine', () {
      final future = validateProfileDates(
        start: DateTime(2026, 12, 1),
        end: DateTime(2027, 1, 1),
        isCurrent: false,
        noFuture: true,
        today: today,
      );
      expect(future.start, "Can't be in the future");
      expect(future.end, "Can't be in the future");
      final ok = validateProfileDates(start: today, end: today, isCurrent: false, noFuture: true, today: today);
      expect(ok.start, isNull);
      expect(ok.end, isNull);
    });

    test('PD-07 education: an end date in the future is allowed (expected graduation)', () {
      final r = validateProfileDates(start: DateTime(2024, 9), end: DateTime(2028, 6), isCurrent: false, today: today);
      expect(r.start, isNull);
      expect(r.end, isNull);
    });
  });

  group('Skill limit', () {
    test('SK-01 limit is 20 and the message names it', () {
      expect(SkillController.maxSkills, 20);
      expect(SkillController.limitMessage, contains('20 skills'));
    });
  });
}
