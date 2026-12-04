// My Jobs > Applied: how an application is shown (AppliedJob).
// Run: flutter test test/applied_job_model_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/applied_job_model.dart';
import 'package:mad_job_recruitment_system/models/job_applicant_model.dart';

JobApplicantModel _app(String status, {String? salary, String? letter}) => JobApplicantModel(
      applicantID: 'a1',
      jobID: 'j1',
      seekerID: 's1',
      submittedResumeURL: 'r.pdf',
      applicationStatus: status,
      appliedAt: DateTime(2026, 11, 3, 9),
      offerSalary: salary,
      offerLetterURL: letter,
    );

void main() {
  group('AppliedJob', () {
    test('AP-01 deleted job: badge, title and subtitle say so', () {
      final a = AppliedJob(application: _app('pending'), job: null, isJobDeleted: true, isJobInactive: false);
      expect(a.isUnavailable, isTrue);
      expect(a.badgeStatus, 'deleted');
      expect(a.badgeLabel, 'JOB DELETED');
      expect(a.title, 'Deleted Job Post');
      expect(a.subtitle, 'This posting is no longer available');
    });

    test('AP-02 inactive job before an offer is unavailable', () {
      final a = AppliedJob(application: _app('Pending'), job: null, isJobDeleted: false, isJobInactive: true);
      expect(a.isUnavailable, isTrue);
      expect(a.badgeStatus, 'inactive');
      expect(a.badgeLabel, 'JOB INACTIVE');
      expect(a.subtitle, 'This job posting is inactive');
    });

    test('AP-03 inactive job after an offer stays visible with the offer label', () {
      final a = AppliedJob(application: _app('accepted'), job: null, isJobDeleted: false, isJobInactive: true);
      expect(a.isUnavailable, isFalse);
      expect(a.badgeStatus, 'accepted');
      expect(a.badgeLabel, 'OFFER ACCEPTED');
    });

    test('AP-04 offer labels and offer details', () {
      final offered = AppliedJob(application: _app('offered'), job: null, isJobDeleted: false, isJobInactive: false);
      expect(offered.isOffered, isTrue);
      expect(offered.badgeLabel, 'OFFER RECEIVED');
      expect(offered.hasOfferDetails, isTrue);

      final pending = AppliedJob(application: _app('pending'), job: null, isJobDeleted: false, isJobInactive: false);
      expect(pending.badgeLabel, 'PENDING');
      expect(pending.hasOfferDetails, isFalse);

      final withLetter = AppliedJob(
        application: _app('offer_declined', letter: 'offer.pdf'),
        job: null,
        isJobDeleted: false,
        isJobInactive: false,
      );
      expect(withLetter.badgeLabel, 'OFFER DECLINED');
      expect(withLetter.hasOfferDetails, isTrue);
    });

    test('AP-05 applied date as d MMM yyyy', () {
      final a = AppliedJob(application: _app('pending'), job: null, isJobDeleted: false, isJobInactive: false);
      expect(a.appliedDateText, '3 Nov 2026');
    });
  });
}
