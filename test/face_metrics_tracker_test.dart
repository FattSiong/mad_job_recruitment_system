import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/face_metrics.dart';
import 'package:mad_job_recruitment_system/modules/job_seeker/controllers/face_metrics_tracker.dart';

/// A frame every 333 ms (what FaceCueAnalyzer checks).
Duration t(int i) => Duration(milliseconds: i * 333);

FaceSample face(int i, {double yaw = 0, double pitch = 0, double smile = 0.1, int count = 1}) =>
    FaceSample(at: t(i), faceCount: count, yaw: yaw, pitch: pitch, smilingProbability: smile);

void main() {
  group('FaceMetricsTracker.summarize', () {
    test('too few frames gives no result (camera on for a moment)', () {
      final samples = List.generate(4, (i) => face(i));
      expect(FaceMetricsTracker.summarize(samples), isNull);
      expect(FaceMetricsTracker.summarize([]), isNull);
    });

    test('looking at the camera the whole time', () {
      final m = FaceMetricsTracker.summarize(List.generate(30, (i) => face(i)))!;
      expect(m.sampleCount, 30);
      expect(m.facePresentPercent, 100);
      expect(m.eyeContactPercent, 100);
      expect(m.smilePercent, 0);
      expect(m.lookAwayCount, 0);
    });

    test('phone below the face: the resting angle is calibrated away', () {
      // Head always tilted 18 degrees down and turned 10 degrees: still facing the phone
      final m = FaceMetricsTracker.summarize(
        List.generate(30, (i) => face(i, yaw: 10, pitch: -18)),
      )!;
      expect(m.eyeContactPercent, 100);
      expect(m.lookAwayCount, 0);
    });

    test('one long look to the side counts once, short glances do not', () {
      final samples = [
        for (var i = 0; i < 10; i++) face(i), // facing
        for (var i = 10; i < 16; i++) face(i, yaw: 40), // away ~2 s
        for (var i = 16; i < 20; i++) face(i), // facing
        face(20, yaw: 40), // glance 0.33 s (not a look-away)
        for (var i = 21; i < 30; i++) face(i),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      expect(m.lookAwayCount, 1);
      expect(m.eyeContactPercent, 77); // 23 of 30 facing
    });

    test('looking down at notes (pitch) counts as away', () {
      final samples = [
        for (var i = 0; i < 6; i++) face(i),
        for (var i = 6; i < 30; i++) face(i, pitch: -35),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      expect(m.eyeContactPercent, 20); // 6 of 30
      expect(m.lookAwayCount, 1); // a run that lasts until the end
    });

    test('leaving the frame lowers face present and counts as a look-away', () {
      final samples = [
        for (var i = 0; i < 10; i++) face(i),
        for (var i = 10; i < 20; i++) FaceSample.noFace(t(i)),
        for (var i = 20; i < 30; i++) face(i),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      expect(m.facePresentPercent, 67); // 20 of 30
      expect(m.eyeContactPercent, 100); // of the frames with a face
      expect(m.lookAwayCount, 1);
    });

    test('face almost never in view: eye contact and smile unknown', () {
      final samples = [
        for (var i = 0; i < 20; i++) FaceSample.noFace(t(i)),
        for (var i = 20; i < 24; i++) face(i),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      expect(m.facePresentPercent, 17);
      expect(m.eyeContactPercent, isNull);
      expect(m.smilePercent, isNull);
    });

    test('smile share uses ML Kit smilingProbability > 0.5', () {
      final samples = [
        for (var i = 0; i < 5; i++) face(i, smile: 0.9),
        for (var i = 5; i < 20; i++) face(i, smile: 0.2),
      ];
      expect(FaceMetricsTracker.summarize(samples)!.smilePercent, 25);
    });

    test('looking away at the very start does not break calibration', () {
      // The first 1.5 s are turned 60 degrees. The resting angle is limited to 25,
      // so the rest of the answer (yaw 12, 13 degrees from 25) still counts as facing.
      final samples = [
        for (var i = 0; i < 5; i++) face(i, yaw: 60),
        for (var i = 5; i < 30; i++) face(i, yaw: 12),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      // yaw 12 vs baseline 25 -> 13 degrees -> facing; yaw 60 vs 25 -> away
      expect(m.eyeContactPercent, 83); // 25 of 30
    });

    test('uses the first frames with a face when the start had none', () {
      final samples = [
        for (var i = 0; i < 6; i++) FaceSample.noFace(t(i)),
        for (var i = 6; i < 30; i++) face(i, pitch: -15),
      ];
      final m = FaceMetricsTracker.summarize(samples)!;
      expect(m.eyeContactPercent, 100);
    });

    test('order of samples does not matter', () {
      final samples = List.generate(30, (i) => face(i, yaw: i >= 10 && i < 16 ? 40 : 0));
      final shuffled = [...samples.reversed];
      final a = FaceMetricsTracker.summarize(samples)!;
      final b = FaceMetricsTracker.summarize(shuffled)!;
      expect(b.toJson(), a.toJson());
    });
  });

  group('FaceMetricsTracker (stateful)', () {
    test('reset starts a new answer', () {
      final tracker = FaceMetricsTracker();
      for (var i = 0; i < 10; i++) {
        tracker.add(face(i));
      }
      expect(tracker.result(), isNotNull);
      tracker.reset();
      expect(tracker.sampleCount, 0);
      expect(tracker.result(), isNull);
    });
  });

  test('toJson matches what the server expects', () {
    const m = FaceMetrics(
      sampleCount: 30,
      facePresentPercent: 90,
      eyeContactPercent: 75,
      smilePercent: null,
      lookAwayCount: 2,
    );
    expect(m.toJson(), {
      'sampleCount': 30,
      'facePresentPercent': 90,
      'eyeContactPercent': 75,
      'smilePercent': null,
      'lookAwayCount': 2,
    });
  });
}
