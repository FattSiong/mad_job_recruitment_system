import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../core/constants/table_constants.dart';
import '../models/chat_call_model.dart';

/// A call action that could not be done, with a message to show.
class ChatCallException implements Exception {
  /// busy | user_blocked | not_member | failed
  final String code;
  final String message;

  ChatCallException(this.code, this.message);

  @override
  String toString() => message;
}

/// Database side of chat voice calls. The "Call" table can only be read by
/// the app; every change goes through the database functions (they check
/// the chat, blocks and "already on a call", and write the call log).
class ChatCallService {
  ChatCallService._();

  static SupabaseClient get _db => Supabase.instance.client;

  /// Rings the other person of [roomID]. Throws [ChatCallException].
  static Future<ChatCall> start(String roomID) async {
    try {
      final row = await _db.rpc('start_chat_call', params: {'p_room_id': roomID});
      return ChatCall.fromJson(Map<String, dynamic>.from(row as Map));
    } on PostgrestException catch (e) {
      debugPrint('start_chat_call failed: ${e.code} ${e.message}');
      final message = e.message.toLowerCase();
      if (message.contains('busy')) {
        throw ChatCallException('busy', 'They are on another call. Please try again later.');
      }
      if (message.contains('user_blocked')) {
        throw ChatCallException('user_blocked', 'You can\'t call in this chat.');
      }
      if (message.contains('not_member')) {
        throw ChatCallException('not_member', 'This chat is not available.');
      }
      throw ChatCallException('failed', 'Unable to start the call. Please try again.');
    } catch (e) {
      debugPrint('start_chat_call failed: $e');
      throw ChatCallException('failed', 'Unable to start the call. Please check your connection and try again.');
    }
  }

  /// Picks up a ringing call. The returned status says if it was too late
  /// (cancelled / missed). Null when it couldn't be reached.
  static Future<ChatCall?> answer(String callID) => _change('answer_chat_call', callID);

  /// Turns down a ringing call. Null when it couldn't be reached.
  static Future<ChatCall?> decline(String callID) => _change('decline_chat_call', callID);

  /// Hangs up (cancels, declines or ends, as the database decides).
  /// Null when it couldn't be reached.
  static Future<ChatCall?> end(String callID) => _change('end_chat_call', callID);

  static Future<ChatCall?> _change(String function, String callID) async {
    try {
      final row = await _db.rpc(function, params: {'p_call_id': callID});
      if (row is! Map) return null;
      return ChatCall.fromJson(Map<String, dynamic>.from(row));
    } catch (e) {
      debugPrint('$function failed: $e');
      return null;
    }
  }

  /// When the app starts: ends calls this phone can no longer be in
  /// (answered ones, and ones it was ringing out on). Failures are logged.
  static Future<void> endMyStaleCalls() async {
    try {
      await _db.rpc('end_my_stale_calls');
    } catch (e) {
      debugPrint('end_my_stale_calls failed: $e');
    }
  }

  /// The call as it is now, or null (gone, not yours, or no connection).
  static Future<ChatCall?> fetch(String callID) async {
    try {
      final row = await _db.from(TableConstants.call).select().eq('callID', callID).maybeSingle();
      return row == null ? null : ChatCall.fromJson(row);
    } catch (e) {
      debugPrint('Loading call $callID failed: $e');
      return null;
    }
  }

  /// Live changes of one call (answered, declined, hung up ...).
  static Stream<ChatCall?> watch(String callID) => _db
      .from(TableConstants.call)
      .stream(primaryKey: ['callID'])
      .eq('callID', callID)
      .map((rows) => rows.isEmpty ? null : ChatCall.fromJson(rows.first));

  /// Calls ringing [userID] right now (live; looks at their newest calls).
  static Stream<List<ChatCall>> watchIncoming(String userID) => _db
      .from(TableConstants.call)
      .stream(primaryKey: ['callID'])
      .eq('receiverID', userID)
      .order('createdAt', ascending: false)
      .limit(10)
      .map((rows) => rows
          .map(ChatCall.fromJson)
          .where((c) => c.status == ChatCallStatus.ringing)
          .toList());
}
