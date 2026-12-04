// Profile & resume: links, record sorting, resume files, skill gap readiness.
// Run: flutter test test/profile_logic_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/core/utils/file_picker_helper.dart';
import 'package:mad_job_recruitment_system/core/utils/link_helper.dart';
import 'package:mad_job_recruitment_system/models/education_model.dart';
import 'package:mad_job_recruitment_system/models/job_seeker_model.dart';
import 'package:mad_job_recruitment_system/models/profile_check.dart';
import 'package:mad_job_recruitment_system/models/resume_review_model.dart';
import 'package:mad_job_recruitment_system/models/skill_gap_model.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/screens/qr_scanner_screen.dart';

Map<String, dynamic> edu(String degree, String start, String? end, {bool current = false}) => {
      'educationID': degree,
      'seekerID': 's1',
      'institutionName': 'UM',
      'degree': degree,
      'startDate': start,
      'endDate': end,
      'isCurrent': current,
    };

Map<String, dynamic> work(String title, String start, String? end, {bool current = false}) => {
      'experienceID': title,
      'seekerID': 's1',
      'companyName': 'ABC',
      'jobTitle': title,
      'startDate': start,
      'endDate': end,
      'isCurrent': current,
    };

void main() {
  group('PL - profile links (LinkedIn / GitHub)', () {
    test('PL-01 adds https:// to a typed link', () {
      expect(LinkHelper.toWebUri('linkedin.com/in/aisyah').toString(), 'https://linkedin.com/in/aisyah');
      final typed = LinkHelper.toWebUri('HTTP://github.com/ali')!; // keeps the scheme the user typed
      expect(typed.scheme, 'http');
      expect(typed.host, 'github.com');
    });
    test('PL-02 rejects text that is not a web address', () {
      expect(LinkHelper.toWebUri('my linkedin'), isNull);
      expect(LinkHelper.toWebUri('http://'), isNull);
      expect(LinkHelper.toWebUri('abc'), isNull);
      expect(LinkHelper.toWebUri('   '), isNull);
    });
    test('PL-04 profile QR codes: only real profile links are opened', () {
      const id = '11111111-2222-4333-8444-555555555555';
      expect(QRScannerScreen.seekerIdFrom('profile:$id'), id);
      expect(QRScannerScreen.seekerIdFrom('https://app.example.com/profile/$id/'), id);
      expect(QRScannerScreen.seekerIdFrom('https://app.example.com/profile/$id?ref=qr'), id);
      expect(QRScannerScreen.seekerIdFrom('https://shop.example.com/profile/abc'), isNull);
      expect(QRScannerScreen.seekerIdFrom('WIFI:S:Cafe;T:WPA;P:1234;;'), isNull);
      expect(QRScannerScreen.seekerIdFrom('profile:'), isNull);
    });

    test('PL-03 link must be on the right site (blocks look-alike sites)', () {
      String? v(String s) => LinkHelper.validateSiteLink(s, site: 'linkedin.com', name: 'LinkedIn');
      expect(v(''), isNull); // optional
      expect(v('www.linkedin.com/in/aisyah'), isNull);
      expect(v('linkedin.com/in/aisyah'), isNull);
      expect(v('linkedin.com.fake.site/in/aisyah'), 'Use a linkedin.com link');
      expect(v('github.com/aisyah'), 'Use a linkedin.com link');
      expect(v('not a link'), 'Enter a valid LinkedIn link');
    });
  });

  group('PS - education / work experience order (newest first)', () {
    test('PS-01 current first, then latest start date, then latest end date', () {
      final seeker = JobSeekerModel.fromJson({
        'seekerID': 's1',
        'fullName': 'Ali',
        'Education': [
          edu('Diploma', '2019-07-01', '2022-06-30'),
          edu('Degree', '2022-09-01', null, current: true),
          edu('Foundation', '2019-07-01', '2020-06-30'),
        ],
        'WorkExperience': [
          work('Intern', '2024-06-01', '2024-09-01'),
          work('Part-time', '2025-01-01', '2025-03-01'),
        ],
      });
      expect(seeker.education.map((e) => e.degree), ['Degree', 'Diploma', 'Foundation']);
      expect(seeker.workExperience.map((w) => w.jobTitle), ['Part-time', 'Intern']);
    });
    test('PS-02 a current entry is saved without an end date', () {
      final e = EducationModel(
        institutionName: 'UM',
        degree: 'BSc',
        startDate: DateTime(2022, 9, 1),
        endDate: DateTime(2026, 6, 30),
        isCurrent: true,
      );
      expect(e.toJson()['endDate'], isNull);
      expect(e.toJson()['startDate'], '2022-09-01');
    });
    test('PS-03 profile checklist items are in the shown order', () {
      expect(ProfileCheck.values.first, ProfileCheck.photo);
      expect(ProfileCheck.values.length, 9);
      expect(ProfileCheck.careerGoal.label, 'Career goal');
    });
  });

  group('RF - resume files', () {
    test('RF-01 only PDF and Word (.docx) resumes are allowed', () {
      expect(FileLimits.isAllowedResume('/tmp/My CV.PDF'), isTrue);
      expect(FileLimits.isAllowedResume('cv.docx'), isTrue);
      expect(FileLimits.isAllowedResume('cv.doc'), isFalse);
      expect(FileLimits.isAllowedResume('photo.png'), isFalse);
    });
    test('RF-02 skill gap analysis can run with only a readable resume', () {
      const url = 'https://abc.supabase.co/storage/v1/object/public/resumes/s1/1730000000_My%20CV.pdf?token=x';
      final r = SkillGapReadiness(skillCount: 0, educationCount: 0, experienceCount: 0, resumeURL: url);
      expect(r.resumeFileName, 'My CV.pdf');
      expect(r.canAnalyse, isTrue);
    });
    test('RF-03 nothing to analyse: no profile data and no readable resume (use case A1)', () {
      final r = SkillGapReadiness(skillCount: 0, educationCount: 0, experienceCount: 0, resumeURL: 'x/s1/photo.png');
      expect(r.resumeReadable, isFalse);
      expect(r.canAnalyse, isFalse);
      expect(SkillGapReadiness(skillCount: 1, educationCount: 0, experienceCount: 0).canAnalyse, isTrue);
    });
    test('RF-05 uploaded file names are made safe for storage', () {
      expect(FilePickerHelper.storageSafeName('Resume #2 (Final).PDF'), 'Resume _2 (Final).pdf');
      expect(FilePickerHelper.storageSafeName('\u7b80\u5386.pdf'), 'file.pdf'); // Chinese name
      expect(FilePickerHelper.storageSafeName('Re\u0301sume\u0301 50%.docx'), 'Re_sume_ 50_.docx');
      expect(FilePickerHelper.storageSafeName('My CV.pdf'), 'My CV.pdf');
      expect(FilePickerHelper.storageSafeName('noext'), 'noext');
      expect(FilePickerHelper.storageSafeName('${'a' * 120}.pdf').length, 84);
    });

    test('RF-04 AI Resume Assistant offers only resumes it can read', () {
      final s = ResumeReviewSources(uploadedURL: 'x/s1/1730000000_cv.docx', hasBuiltResume: false);
      expect(s.uploadedFileName, 'cv.docx');
      expect(s.isAvailable(ResumeReviewSource.uploaded), isTrue);
      expect(s.isAvailable(ResumeReviewSource.builder), isFalse);
      expect(ResumeReviewSources(uploadedURL: '  ', hasBuiltResume: true).isAvailable(ResumeReviewSource.uploaded), isFalse);
    });
  });
}
