// Admin > Jobs: reported job posts.
// Run: flutter test test/admin_job_moderation_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/chat_room_model.dart';
import 'package:mad_job_recruitment_system/models/job_moderation_item_model.dart';
import 'package:mad_job_recruitment_system/models/notification_model.dart';
import 'package:mad_job_recruitment_system/models/reported_job_model.dart';

const employer = ChatParticipant(userID: 'e1', displayName: 'Tan Wei Ming', role: 'employer');

Map<String, dynamic> jobRow({
  String id = 'j1',
  String title = 'Earn RM5000 a week from home',
  String status = 'active',
  String? expiresAt,
}) =>
    {
      'jobID': id,
      'companyID': 'c1',
      'employerID': 'e1',
      'title': title,
      'description': 'No experience needed. Pay a small deposit first.',
      'salaryRange': 'RM 5000',
      'status': status,
      'createdAt': '2026-11-16T03:00:00Z',
      'jobType': 'Part-time',
      'locationName': 'Kuala Lumpur',
      'workplaceType': 'Remote',
      'expiresAt': expiresAt,
      'vacancies': 3,
      'Company': {'name': 'Acme Sdn Bhd'},
    };

ContentReport report(String reporter, String category, {String at = '2026-11-17T01:00:00Z', String? details}) =>
    ContentReport.fromJson({
      'reportID': 'r-$reporter-$category',
      'reporterID': reporter,
      'reportCategory': category,
      'additionalDetails': details,
      'reportedAt': at,
    }, idColumn: 'reportID');

void main() {
  group('AJ - admin job moderation', () {
    test('AJ-01 job row with its company: title, company, employer, where and how', () {
      final item = JobModerationItem.fromJson(jobRow(), employer: employer);
      expect(item.id, 'j1');
      expect(item.companyName, 'Acme Sdn Bhd');
      expect(item.employer.displayName, 'Tan Wei Ming');
      expect(item.workSummary, 'Kuala Lumpur · Remote · Part-time');
      expect(item.statusLabel, 'ACTIVE');
      expect(item.isRemoved, isFalse);
      expect(item.isReported, isFalse);
    });

    test('AJ-02 status labels: expired, inactive, removed', () {
      expect(JobModerationItem.fromJson(jobRow(expiresAt: '2020-01-01T00:00:00Z'), employer: employer).statusLabel,
          'EXPIRED');
      expect(JobModerationItem.fromJson(jobRow(status: 'inactive'), employer: employer).statusLabel, 'INACTIVE');
      final removed = JobModerationItem.fromJson(jobRow(status: 'deleted'), employer: employer);
      expect(removed.isRemoved, isTrue);
      expect(removed.statusLabel, 'REMOVED');
    });

    test('AJ-03 reports: report ID column, people counted once, reasons most given first', () {
      final item = JobModerationItem.fromJson(jobRow(), employer: employer, reports: [
        report('s1', 'Scam'),
        report('s2', 'Misleading Information'),
        report('s2', 'Scam'),
      ]);
      expect(item.reports.first.reportID, 'r-s1-Scam');
      expect(item.reporterCount, 2);
      expect(item.categoryCounts.first.key, 'Scam');
      expect(item.categoryCounts.first.value, 2);
      expect(item.withoutReports().isReported, isFalse);
    });

    test('AJ-04 search: title, description, company, employer, place, report details', () {
      final item = JobModerationItem.fromJson(jobRow(), employer: employer,
          reports: [report('s1', 'Scam', details: 'asked for a deposit')]);
      for (final q in ['rm5000', 'DEPOSIT FIRST', 'acme', 'wei ming', 'kuala', 'asked for', 'scam']) {
        expect(JobModerationItem.searchAndSortReported([item], q, ModerationSort.newest), [item], reason: q);
      }
      expect(JobModerationItem.searchAndSortReported([item], 'developer', ModerationSort.newest), isEmpty);
    });

    test('AJ-05 sort: newest report, waiting longest, most reported', () {
      final a = JobModerationItem.fromJson(jobRow(id: 'a'), employer: employer,
          reports: [report('s1', 'Scam', at: '2026-11-17T05:00:00Z')]);
      final b = JobModerationItem.fromJson(jobRow(id: 'b'), employer: employer, reports: [
        report('s1', 'Scam', at: '2026-11-17T03:00:00Z'),
        report('s2', 'Scam', at: '2026-11-16T01:00:00Z'),
      ]);
      final c = JobModerationItem.fromJson(jobRow(id: 'c'), employer: employer,
          reports: [report('s3', 'Scam', at: '2026-11-16T09:00:00Z')]);
      List<String> order(ModerationSort s) =>
          JobModerationItem.searchAndSortReported([a, b, c], '', s).map((i) => i.id).toList();
      expect(order(ModerationSort.newest), ['a', 'b', 'c']);
      expect(order(ModerationSort.oldest), ['b', 'c', 'a']);
      expect(order(ModerationSort.mostReported), ['b', 'a', 'c']);
    });

    test('AJ-06 ReportedJobModel reads and writes the real key column', () {
      final m = ReportedJobModel.fromJson({
        'reportID': 'r1', 'jobID': 'j1', 'reporterID': 's1', 'reportCategory': 'Scam',
      });
      expect(m.reportID, 'r1');
      expect(m.toJson()['reportID'], 'r1');
      expect(m.toJson().containsKey('reportJobID'), isFalse); // old column name
    });

    test('AJ-07 bell: employer notice opens nothing, applicant notice goes to My Jobs', () {
      NotificationModel n(String type) => NotificationModel.fromJson(
          {'notificationID': 'n', 'userID': 'u', 'type': type, 'title': 't', 'body': 'b', 'createdAt': '2026-11-18T00:00:00Z'});
      expect(n('job_removed').isModerationNotice, isTrue);
      expect(n('community_post_removed').isModerationNotice, isTrue);
      expect(n('applied_job_removed').isModerationNotice, isFalse);
      expect(n('applied_job_removed').isEmployerEvent, isFalse);
      expect(n('job_removed').isEmployerEvent, isFalse);
    });
  });
}
