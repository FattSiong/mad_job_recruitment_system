// Jobs & applications: search filters, salary rule, job model, map distances.
// Run: flutter test test/jobs_logic_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/core/constants/job_filter_options.dart';
import 'package:mad_job_recruitment_system/core/utils/job_search_helper.dart';
import 'package:mad_job_recruitment_system/core/utils/salary_utils.dart';
import 'package:mad_job_recruitment_system/models/job_model.dart';
import 'package:mad_job_recruitment_system/models/nearby_job_model.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/controllers/location_controller.dart';

Map<String, dynamic> jobJson({Object? expiresAt, double? lat, double? lng}) => {
      'jobID': 'j1',
      'companyID': 'c1',
      'employerID': 'e1',
      'title': 'Junior Data Analyst',
      'description': null,
      'salaryRange': '3,000 - 4,500',
      'status': 'active',
      'createdAt': '2026-11-01T02:00:00Z',
      'Company': {'name': 'Acme Sdn Bhd'},
      'expiresAt': expiresAt,
      'latitude': lat,
      'longitude': lng,
    };

void main() {
  group('JS - salary filter (minimum salary)', () {
    test('JS-01 range meets the minimum when its top is high enough', () {
      expect(SalaryUtils.meetsMinimum('3,000 - 4,500', 'RM4000'), isTrue);
      expect(SalaryUtils.meetsMinimum('RM 2,500', 'RM3000'), isFalse);
    });
    test('JS-02 "Any" or empty filter matches every job', () {
      expect(SalaryUtils.meetsMinimum('Negotiable', JobFilterOptions.anySalary), isTrue);
      expect(SalaryUtils.meetsMinimum('Negotiable', null), isTrue);
      expect(SalaryUtils.minimumFromFilter('  '), isNull);
    });
    test('JS-03 jobs without a number do not match a minimum', () {
      expect(SalaryUtils.meetsMinimum('Negotiable', 'RM1000'), isFalse);
    });
    test('JS-04 hourly part-time pay and spaced filter values', () {
      expect(SalaryUtils.meetsMinimum('15', 'RM10'), isTrue);
      expect(SalaryUtils.minimumFromFilter('RM 3500'), 3500);
      expect(SalaryUtils.numbers('RM1,234.50 - RM2,000'), [1234.5, 2000]);
    });
  });

  group('JS - keyword search and date posted', () {
    test('JS-05 keyword is cleaned so it cannot break the database filter', () {
      expect(JobSearchHelper.sanitizeKeyword('Flutter (Dart), Senior.'), 'Flutter Dart Senior');
      expect(JobSearchHelper.sanitizeKeyword('C++ / C#'), 'C++ / C#');
      expect(JobSearchHelper.sanitizeKeyword('  ,(). '), '');
    });
    test('JS-06 search covers title, description and matching companies, never expired jobs', () {
      final f = JobSearchHelper.notExpiredAndKeyword('flutter', ['c1', 'c2']);
      expect(f, startsWith('and(or(expiresAt.is.null,expiresAt.gt.'));
      expect(f, contains('or(title.ilike.%flutter%,description.ilike.%flutter%,companyID.in.(c1,c2))'));
      expect(JobSearchHelper.notExpiredAndKeyword('', []), isNot(contains('ilike')));
    });
    test('JS-07 "Date posted" windows are in UTC', () {
      final since = JobSearchHelper.postedSinceUtc('Last 3 days')!;
      expect(since.isUtc, isTrue);
      final hours = DateTime.now().toUtc().difference(since).inMinutes / 60;
      expect(hours, closeTo(72, 0.1));
      expect(JobSearchHelper.postedSinceUtc(JobFilterOptions.anyDate), isNull);
    });
    test('JS-08 "All" job type does not filter', () {
      expect(JobSearchHelper.isJobTypeFilter('All'), isFalse);
      expect(JobSearchHelper.isJobTypeFilter(null), isFalse);
      expect(JobSearchHelper.isJobTypeFilter('Part-time'), isTrue);
    });
  });

  group('JM - job model', () {
    test('JM-01 reads a job with its company name and defaults', () {
      final job = JobModel.fromJson(jobJson());
      expect(job.companyName, 'Acme Sdn Bhd');
      expect(job.description, '');
      expect(job.jobType, 'Full-time');
      expect(job.workplaceType, 'On-site');
      expect(job.qualification, 'No Minimum');
      expect(job.isExpired, isFalse);
    });
    test('JM-02 a job past its expiry date is expired', () {
      final past = DateTime.now().toUtc().subtract(const Duration(minutes: 1)).toIso8601String();
      expect(JobModel.fromJson(jobJson(expiresAt: past)).isExpired, isTrue);
    });
    test('JM-03 expiry is saved in UTC and jobID/createdAt are left to the database', () {
      final job = JobModel.fromJson(jobJson(expiresAt: '2026-12-01T00:00:00+08:00'));
      final json = job.toJson();
      expect(json['expiresAt'], '2026-11-30T16:00:00.000Z');
      expect(json.containsKey('jobID'), isFalse);
      expect(json.containsKey('createdAt'), isFalse);
    });
  });

  group('MP - job map', () {
    test('MP-01 distance between two points (haversine)', () {
      // 1 degree of latitude is about 111.2 km
      expect(LocationController.distanceMeters(0, 0, 1, 0), closeTo(111195, 1));
      expect(LocationController.distanceMeters(3.14, 101.69, 3.14, 101.69), 0);
    });
    test('MP-02 search box contains the whole radius (with 1% margin)', () {
      final box = LocationController.boundingBox(3.14, 101.69, 10000);
      expect(box.maxLat - 3.14, closeTo(10100 / 111194.93, 1e-5));
      expect(box.minLng, lessThan(101.69 - (box.maxLat - 3.14))); // wider in longitude away from the equator
      final edge = LocationController.distanceMeters(3.14, 101.69, box.maxLat, 101.69);
      expect(edge, greaterThan(10000));
    });
    test('MP-03 distance labels', () {
      NearbyJob at(double km) => NearbyJob(job: JobModel.fromJson(jobJson(lat: 3.1, lng: 101.6)), distanceKm: km);
      expect(at(0.35).distanceLabel, '350 m');
      expect(at(2.44).distanceLabel, '2.4 km');
      expect(at(12.6).distanceLabel, '13 km');
    });
    test('MP-04 jobs at the same office share one pin ("1 of 3 here")', () {
      NearbyJob at(double lat, double lng) =>
          NearbyJob(job: JobModel.fromJson(jobJson(lat: lat, lng: lng)), distanceKm: 1);
      expect(at(3.1234561, 101.6543211).spotKey, at(3.1234564, 101.6543209).spotKey); // < 1 m apart
      expect(at(3.12345, 101.65432).spotKey, isNot(at(3.12355, 101.65432).spotKey)); // ~11 m apart
      expect(at(3.1234567, 101.1234567).spotKey, '3.12346,101.12346');
    });
  });
}
