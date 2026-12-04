// Career advisory: reading saved reports (skill gap, resume review, interview, guidance list).
// Run: flutter test test/career_advisory_models_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/guidance_report_model.dart';
import 'package:mad_job_recruitment_system/models/mock_interview_model.dart';
import 'package:mad_job_recruitment_system/models/resume_review_model.dart';
import 'package:mad_job_recruitment_system/models/skill_gap_model.dart';

void main() {
  test('CM-01 skill gap analysis row (as saved by the server)', () {
    final a = SkillGapAnalysisModel.fromJson({
      'analysisID': 'a1',
      'seekerID': 's1',
      'targetJobRole': 'Junior Data Analyst',
      'matchScore': 56,
      'jobSampleSize': 2,
      'createdAt': '2026-11-09T01:00:00Z',
      'userSkills': [{'skill': 'SQL', 'source': 'profile'}],
      'marketRequiredSkills': [
        {'skill': 'Excel', 'importance': 'low', 'status': 'missing', 'gap': 'Basic'},
        {'skill': 'SQL', 'importance': 'high', 'status': 'matched'},
        {'skill': 'Python', 'importance': 'medium', 'status': 'missing'},
        {'skill': 'Power BI', 'importance': 'high', 'status': 'missing', 'gap': 'No BI tool'},
        {'skill': 'Tableau', 'importance': 'high', 'status': 'missing'},
      ],
      'aiFeedback': {
        'summary': 'Good base.',
        'marketInsights': {'demandLevel': 'High', 'typicalSalary': 'RM 3,500 - RM 5,000 (estimate)'},
        'actionPaths': [{'title': 'Learn Power BI', 'steps': ['a', 'b']}],
        'resumeTips': ['Add numbers'],
        'resumeAnalysed': true,
        'resumeNote': 'Analysed cv.pdf',
      },
    });
    expect(a.matchScore, 56);
    // Lists come from marketRequiredSkills: most important first, AI order otherwise
    expect(a.matching.map((s) => s.skill), ['SQL']);
    expect(a.missing.map((s) => s.skill), ['Power BI', 'Tableau', 'Python', 'Excel']);
    expect(a.missing.first.gap, 'No BI tool');
    expect(a.partial, isEmpty);
    expect(a.marketInsights.demandLevel, 'High');
    expect(a.marketInsights.commonRequirements, isEmpty); // missing list -> empty, no crash
    expect(a.actionPaths.single.priority, 'medium'); // default
    expect(a.resumeAnalysed, isTrue);
  });

  test('CM-02 skill gap row with missing AI fields does not crash', () {
    final a = SkillGapAnalysisModel.fromJson({
      'analysisID': 'a1', 'seekerID': 's1', 'createdAt': '2026-11-09T01:00:00Z',
    });
    expect(a.matchScore, 0);
    expect(a.requiredSkills, isEmpty);
    expect(a.summary, '');
  });

  test('CM-03 resume review row: label, role and rewrites', () {
    final r = ResumeReviewModel.fromJson({
      'reviewID': 'r1',
      'seekerID': 's1',
      'source': 'builder',
      'targetJobRole': '   ',
      'overallScore': 74,
      'createdAt': '2026-11-09T01:00:00Z',
      'aiFeedback': {
        'detectedRole': 'Data Analyst',
        'categories': [{'key': 'impact', 'label': 'Impact & Achievements', 'score': 60.4}],
        'improvements': [
          {'priority': 'high', 'issue': 'Duties not results', 'before': 'Built dashboards', 'after': 'Built 5 dashboards'},
          {'priority': 'low', 'issue': 'Group skills', 'before': '', 'after': ''},
        ],
        'strengths': ['Clear', '  '],
      },
    });
    expect(r.source, ResumeReviewSource.builder);
    expect(r.targetJobRole, isNull);
    expect(r.roleLabel, 'Data Analyst');
    expect(r.scoreLabel, 'Good'); // worked out from the score when not saved
    expect(r.categories.single.score, 60);
    expect(r.highPriorityCount, 1);
    expect(r.improvements.first.hasRewrite, isTrue);
    expect(r.improvements.last.hasRewrite, isFalse);
    expect(r.strengths, ['Clear']); // blank items dropped
  });

  test('CM-04 resume score bands match the server', () {
    expect(ResumeReviewModel.labelFor(85), 'Excellent');
    expect(ResumeReviewModel.labelFor(70), 'Good');
    expect(ResumeReviewModel.labelFor(50), 'Fair');
    expect(ResumeReviewModel.labelFor(49), 'Needs work');
    expect(ResumeReviewSource.fromName(null), ResumeReviewSource.uploaded);
  });

  test('CM-05 interview scorecard: answers in order, speech and body language', () {
    final rec = MockInterviewSessionModel.fromJson({
      'sessionID': 'm1',
      'seekerID': 's1',
      'targetJobRole': 'Dev',
      'status': 'completed',
      'questionCount': 2,
      'questions': [
        {'index': 2, 'question': 'Q2', 'type': 'technical'},
        {'index': 0, 'question': 'Intro', 'type': 'introduction'},
        {'index': 1, 'question': 'Q1', 'type': 'behavioural'},
      ],
      'overallScore': 74,
      'eyeContactPercent': 81,
      'smilePercent': 33,
      'aiFeedback': {
        'readiness': 'Almost ready',
        'speech': {'averageWordsPerMinute': 132},
        'bodyLanguage': {'answersWithCamera': 1, 'totalLookAways': 1},
      },
      'createdAt': '2026-11-09T01:00:00Z',
      'MockInterviewAnswer': [
        {'answerID': 'b', 'sessionID': 'm1', 'questionIndex': 1, 'speechMetrics': <String, dynamic>{},
         'faceMetrics': null},
        {'answerID': 'a', 'sessionID': 'm1', 'questionIndex': 0,
         'faceMetrics': {'eyeContactPercent': 81, 'facePresentPercent': 96, 'lookAwayCount': 1},
         'speechMetrics': {'wordsPerMinute': '132.5', 'paceLabel': 'good', 'fillerWordCount': 3, 'wordCount': 60},
         'aiFeedback': {'bodyLanguageFeedback': 'Good eye contact.'}},
      ],
    });
    expect(rec.questions.map((q) => q.index), [0, 1, 2]);
    expect(rec.questions.first.isIntroduction, isTrue);
    expect(rec.questions.last.typeLabel, 'Technical');
    expect(rec.answers.map((a) => a.questionIndex), [0, 1]);
    expect(rec.answers.first.wordsPerMinute, 132.5); // a number sent as text still reads
    expect(rec.answers.first.fillerWordCount, 3);
    expect(rec.answers.first.paceLabel, 'good');
    expect(rec.answers.first.bodyLanguageFeedback, 'Good eye contact.');
    expect(rec.answers.last.wordsPerMinute, isNull);
    expect(rec.answers.last.paceLabel, '');
    expect(rec.answers.first.hasBodyLanguage, isTrue);
    expect(rec.answers.last.hasBodyLanguage, isFalse);
    expect(rec.answersWithCamera, 1);
    expect(rec.eyeContactPercent, 81);
    expect(rec.bodyLanguage['totalLookAways'], 1);
    expect(rec.readiness, 'Almost ready');
  });

  test('CM-06 guidance report list item', () {
    final g = GuidanceReportItem.fromJson({
      'reportID': 'x', 'seekerID': 's1', 'type': 'skill_gap', 'targetJobRole': 'Dev',
      'score': 56.6, 'createdAt': '2026-11-09T01:00:00Z',
    });
    expect(g.isSkillGap, isTrue);
    expect(g.typeLabel, 'Skill Gap Analysis');
    expect(g.score, 57);
  });
}
