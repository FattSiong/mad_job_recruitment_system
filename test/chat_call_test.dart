import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/chat_call_model.dart';

void main() {
  group('CC - chat voice calls', () {
    Map<String, dynamic> row({String status = 'ringing', String? answeredAt, String? endedAt}) => {
          'callID': 'c1',
          'roomID': 'r1',
          'callerID': 'u1',
          'receiverID': 'u2',
          'status': status,
          'createdAt': '2026-11-29T01:00:00Z',
          'answeredAt': answeredAt,
          'endedAt': endedAt,
        };

    test('CC-01 a call row', () {
      final call = ChatCall.fromJson(row());
      expect(call.callID, 'c1');
      expect(call.roomID, 'r1');
      expect(call.status, ChatCallStatus.ringing);
      expect(call.status.isLive, isTrue);
      expect(call.answeredAt, isNull);
      expect(call.createdAt.isUtc, isFalse); // shown in local time
      expect(call.channelName, 'chat_call_c1');
    });

    test('CC-02 caller and other person', () {
      final call = ChatCall.fromJson(row());
      expect(call.isCaller('u1'), isTrue);
      expect(call.isCaller('u2'), isFalse);
      expect(call.otherUserID('u1'), 'u2');
      expect(call.otherUserID('u2'), 'u1');
    });

    test('CC-03 statuses', () {
      for (final s in ['accepted', 'declined', 'cancelled', 'missed', 'ended']) {
        expect(ChatCallStatus.fromValue(s).name, s);
      }
      expect(ChatCallStatus.fromValue(' Accepted ').isLive, isTrue);
      expect(ChatCallStatus.fromValue('declined').isLive, isFalse);
      expect(ChatCallStatus.fromValue('something_else'), ChatCallStatus.ended); // unknown = over
      expect(ChatCallStatus.fromValue(null), ChatCallStatus.ended);
    });

    test('CC-04 answered and ended times', () {
      final call = ChatCall.fromJson(row(
        status: 'ended',
        answeredAt: '2026-11-29T01:00:05Z',
        endedAt: '2026-11-29T01:02:20Z',
      ));
      expect(call.status.isLive, isFalse);
      expect(call.endedAt!.difference(call.answeredAt!), const Duration(minutes: 2, seconds: 15));
    });

    test('CC-05 call length like the call log', () {
      expect(ChatCallFormat.duration(Duration.zero), '00:00');
      expect(ChatCallFormat.duration(const Duration(seconds: 75)), '01:15');
      expect(ChatCallFormat.duration(const Duration(minutes: 59, seconds: 59)), '59:59');
      expect(ChatCallFormat.duration(const Duration(hours: 1, minutes: 2, seconds: 5)), '1:02:05');
      expect(ChatCallFormat.duration(const Duration(seconds: -3)), '00:00');
    });
  });
}
