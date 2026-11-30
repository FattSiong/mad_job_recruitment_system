/// Where a chat voice call is (the "status" of a "Call" row).
///
///   ringing -> accepted -> ended
///           -> declined   (the receiver said no)
///           -> cancelled  (the caller hung up before an answer)
///           -> missed     (nobody answered in time)
enum ChatCallStatus {
  ringing,
  accepted,
  declined,
  cancelled,
  missed,
  ended;

  /// The status saved in the database ('ringing', ...); anything unknown
  /// counts as ended.
  static ChatCallStatus fromValue(String? value) => ChatCallStatus.values.firstWhere(
        (s) => s.name == value?.trim().toLowerCase(),
        orElse: () => ChatCallStatus.ended,
      );

  /// Still going on (ringing or answered).
  bool get isLive => this == ringing || this == accepted;
}

/// One voice call between the two people of a chat room ("Call" table).
/// Rows are written only by the database functions in
/// migration 20261129000000_chat_call.sql.
class ChatCall {
  final String callID;
  final String roomID;
  final String callerID;
  final String receiverID;
  final ChatCallStatus status;
  final DateTime createdAt;
  final DateTime? answeredAt;
  final DateTime? endedAt;

  const ChatCall({
    required this.callID,
    required this.roomID,
    required this.callerID,
    required this.receiverID,
    required this.status,
    required this.createdAt,
    this.answeredAt,
    this.endedAt,
  });

  /// True if [userID] started this call.
  bool isCaller(String userID) => callerID == userID;

  /// The other person of the call, seen from [userID].
  String otherUserID(String userID) => callerID == userID ? receiverID : callerID;

  /// The Agora voice channel both phones join.
  String get channelName => 'chat_call_$callID';

  factory ChatCall.fromJson(Map<String, dynamic> json) {
    DateTime? time(String key) => DateTime.tryParse(json[key]?.toString() ?? '')?.toLocal();
    return ChatCall(
      callID: json['callID'].toString(),
      roomID: json['roomID']?.toString() ?? '',
      callerID: json['callerID']?.toString() ?? '',
      receiverID: json['receiverID']?.toString() ?? '',
      status: ChatCallStatus.fromValue(json['status']?.toString()),
      createdAt: time('createdAt') ?? DateTime.now(),
      answeredAt: time('answeredAt'),
      endedAt: time('endedAt'),
    );
  }
}

/// Text helpers for the call screen.
class ChatCallFormat {
  ChatCallFormat._();

  /// "00:42", or "1:02:05" for an hour or more (same as the call log).
  static String duration(Duration d) {
    final total = d.inSeconds < 0 ? 0 : d.inSeconds;
    String two(int n) => n.toString().padLeft(2, '0');
    final hours = total ~/ 3600;
    final minutes = (total % 3600) ~/ 60;
    final seconds = total % 60;
    return hours > 0 ? '$hours:${two(minutes)}:${two(seconds)}' : '${two(minutes)}:${two(seconds)}';
  }
}
