// Chat: unsent messages are kept and resent (NF-REL-02).
// Run: flutter test test/chat_outbox_test.dart
import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:mad_job_recruitment_system/models/message_model.dart';
import 'package:mad_job_recruitment_system/modules/chat/chat_outbox.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

MessageModel msg(String id, {String type = 'text', String content = 'Hello'}) => MessageModel(
      messageID: id,
      roomID: 'r1',
      senderID: 'me',
      content: content,
      isRead: false,
      sentAt: DateTime(2026, 11, 16, 14, 30),
      mediaType: type,
    );

void main() {
  group('CO - chat outbox', () {
    test('CO-01 failed messages are kept, oldest first, until confirmed', () {
      final box = ChatOutbox()
        ..add(OutboxItem(msg('a')))
        ..add(OutboxItem(msg('b')))
        ..add(OutboxItem(msg('c')));
      box['a']!.status = OutboxStatus.failed;
      box['c']!.status = OutboxStatus.failed;
      box['b']!.status = OutboxStatus.sent;

      expect(box.hasFailed, isTrue);
      expect(box.failed.map((i) => i.id), ['a', 'c']);
      expect(box.isFailed('a'), isTrue);
      expect(box.isFailed('b'), isFalse);

      // The server now has b and a: only c is left (still "Not sent").
      box.removeConfirmed(['b', 'a']);
      expect(box.items.map((i) => i.id), ['c']);
      expect(box.contains('a'), isFalse);
    });

    test('CO-02 a resend keeps the same message ID (no double messages)', () {
      final item = OutboxItem(msg('same-id'));
      item.status = OutboxStatus.failed;
      item.failures++;
      item.status = OutboxStatus.sending; // resent
      expect(item.id, 'same-id');
      expect(item.message.toJson()['messageID'], 'same-id');
      // The server already has that ID (an earlier try got through): counts as sent.
      expect(ChatOutbox.isAlreadySaved(PostgrestException(message: 'dup', code: '23505')), isTrue);
      expect(ChatOutbox.isAlreadySaved(PostgrestException(message: 'x', code: '42501')), isFalse);
    });

    test('CO-03 connection problems are resent; refusals are not', () {
      expect(ChatOutbox.isRetryable(SocketException('no internet')), isTrue);
      expect(ChatOutbox.isRetryable(TimeoutException('slow')), isTrue);
      expect(ChatOutbox.isRetryable(PostgrestException(message: 'busy', code: '503')), isTrue);
      expect(ChatOutbox.isRetryable(PostgrestException(message: 'jwt', code: 'PGRST301')), isTrue);
      expect(ChatOutbox.isRetryable(StorageException('server', statusCode: '500')), isTrue);
      expect(ChatOutbox.isRetryable(StorageException('timeout', statusCode: '408')), isTrue);

      expect(ChatOutbox.isRetryable(PostgrestException(message: 'rls', code: '42501')), isFalse);
      expect(ChatOutbox.isRetryable(PostgrestException(message: 'check', code: '23514')), isFalse);
      expect(ChatOutbox.isRetryable(PostgrestException(message: 'bad', code: '22P02')), isFalse);
      expect(ChatOutbox.isRetryable(StorageException('too big', statusCode: '413')), isFalse);
      expect(ChatOutbox.isRetryable(StorageException('denied', statusCode: '403')), isFalse);
      // the photo was deleted from the phone before it could be resent
      expect(ChatOutbox.isRetryable(const FileSystemException('gone', 'a.jpg')), isFalse);
    });

    test('CO-04 automatic resend waits longer each round, up to a minute', () {
      expect(ChatOutbox.retryDelay(0), const Duration(seconds: 5));
      expect(ChatOutbox.retryDelay(1), const Duration(seconds: 10));
      expect(ChatOutbox.retryDelay(2), const Duration(seconds: 20));
      expect(ChatOutbox.retryDelay(3), const Duration(seconds: 40));
      expect(ChatOutbox.retryDelay(4), const Duration(seconds: 60));
      expect(ChatOutbox.retryDelay(50), const Duration(seconds: 60));
    });

    test('CO-05 a file is uploaded once; a resend reuses its link', () {
      final file = File('voice.m4a');
      final item = OutboxItem(
        msg('v1', type: 'audio', content: 'Voice Message (12s)'),
        file: file,
        fileName: 'voice.m4a',
        deleteFileWhenSent: true,
      );
      final box = ChatOutbox()..add(item);
      expect(item.hasFile, isTrue);
      expect(box.isUploading, isTrue); // sending and not uploaded yet

      item.markUploaded('https://x.supabase.co/storage/v1/object/public/chat_attachments/chats/r1/1_voice.m4a');
      expect(item.uploadedURL, isNotNull);
      expect(item.message.mediaURL, item.uploadedURL);
      expect(item.message.messageID, 'v1');
      expect(item.message.content, 'Voice Message (12s)');
      expect(box.isUploading, isFalse);

      item.status = OutboxStatus.failed; // the save failed after the upload
      expect(box.isUploading, isFalse); // a resend only saves the message
    });

    test('CO-06 removing a message takes it out of the chat', () {
      final box = ChatOutbox()..add(OutboxItem(msg('x')));
      box['x']!.status = OutboxStatus.failed;
      expect(box.remove('x')?.id, 'x');
      expect(box.hasFailed, isFalse);
      expect(box.items, isEmpty);
      expect(box.remove('x'), isNull);
    });
  });
}
