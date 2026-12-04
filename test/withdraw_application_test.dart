import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/controllers/applied_jobs_controller.dart';

void main() {
  test('WA-01 only a pending application can be withdrawn', () {
    expect(AppliedJobsController.canWithdraw('pending'), isTrue);
    expect(AppliedJobsController.canWithdraw(' Pending '), isTrue);
    for (final s in ['scheduled', 'interviewed', 'offered', 'accepted', 'offer_declined', 'rejected', 'withdrawn', '']) {
      expect(AppliedJobsController.canWithdraw(s), isFalse, reason: s);
    }
  });
}
