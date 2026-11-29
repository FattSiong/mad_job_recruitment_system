import 'dart:async';

import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/utils/snackbar_helper.dart';
import '../../models/chat_call_model.dart';
import '../../models/chat_room_model.dart';
import '../../services/chat_call_service.dart';
import '../../services/notification_service.dart';
import '../../services/push_service.dart';
import '../../services/user_directory.dart';
import 'controllers/chat_call_controller.dart';
import 'screens/chat_call_screen.dart';

/// The app-wide side of chat voice calls:
/// - starts a call from a chat (one call at a time),
/// - opens the incoming-call screen, whether the call was noticed live
///   (app open) or through the ringing notification (push),
/// - answers "Decline" tapped on the notification.
///
/// [attach] is called once at app start (PushService.initialize).
class ChatCallCoordinator {
  ChatCallCoordinator._();

  static final ChatCallCoordinator instance = ChatCallCoordinator._();

  ChatCallController? _current; // the call on screen
  final Set<String> _openedCallIDs = {}; // incoming calls already shown
  StreamSubscription<AuthState>? _authSubscription;
  StreamSubscription<List<ChatCall>>? _incomingSubscription;
  String? _listeningFor;
  Timer? _resubscribeTimer;

  /// A call screen is open.
  bool get isInCall => _current != null;

  // ---------------------------------------------------------------------
  // Listening for incoming calls
  // ---------------------------------------------------------------------

  /// Listens for calls to whoever is signed in (and stops on sign-out).
  void attach() {
    if (_authSubscription != null) return;
    final auth = Supabase.instance.client.auth;
    _authSubscription = auth.onAuthStateChange.listen(
      (state) => _listenFor(state.session?.user.id),
      onError: (Object e) => debugPrint('ChatCallCoordinator auth error: $e'),
    );
    _listenFor(auth.currentUser?.id);
  }

  void _listenFor(String? userID) {
    if (userID == _listeningFor) return;
    _listeningFor = userID;
    _resubscribeTimer?.cancel();
    _incomingSubscription?.cancel();
    _incomingSubscription = null;
    if (userID == null) return;

    // Nothing can still be going on from this phone after a restart
    unawaited(ChatCallService.endMyStaleCalls());
    _subscribe(userID);
  }

  void _subscribe(String userID) {
    _incomingSubscription?.cancel();
    _incomingSubscription = ChatCallService.watchIncoming(userID).listen(
      (calls) {
        for (final call in calls) {
          showIncoming(call.callID, call: call);
        }
      },
      onError: (Object e) {
        // Lost the live connection: try again shortly (pushes still ring)
        debugPrint('Incoming call stream error: $e');
        _resubscribeTimer?.cancel();
        _resubscribeTimer = Timer(const Duration(seconds: 5), () {
          if (_listeningFor == userID) _subscribe(userID);
        });
      },
    );
  }

  // ---------------------------------------------------------------------
  // Outgoing
  // ---------------------------------------------------------------------

  /// Calls [otherUser] from chat [roomID]; returns when the call screen closes.
  Future<void> startCall(
    BuildContext context, {
    required String roomID,
    required ChatParticipant otherUser,
  }) async {
    if (_current != null) {
      SnackBarHelper.showError(context, 'You are already in a call.');
      return;
    }
    await _show(
      Navigator.of(context),
      ChatCallController.outgoing(roomID: roomID, otherUser: otherUser),
    );
  }

  // ---------------------------------------------------------------------
  // Incoming
  // ---------------------------------------------------------------------

  /// Opens the ringing screen for [callID] once (later calls for the same
  /// call are ignored, except [autoAccept] on the screen already open).
  /// [delay] gives the login screen time to open the dashboard when the
  /// app was started by the notification.
  Future<void> showIncoming(
    String callID, {
    ChatCall? call,
    bool autoAccept = false,
    Duration delay = Duration.zero,
  }) async {
    if (callID.isEmpty) return;
    final current = _current;
    if (current != null && current.callID == callID) {
      if (autoAccept) unawaited(current.accept()); // "Answer" on the notification
      return;
    }
    if (!_openedCallIDs.add(callID)) return;

    if (delay > Duration.zero) await Future<void>.delayed(delay);
    final navigator = await _navigatorWhenSignedIn();
    if (navigator == null) {
      _openedCallIDs.remove(callID);
      return;
    }

    // Still ringing, and for this user? (The caller may have hung up.)
    final me = Supabase.instance.client.auth.currentUser?.id;
    final latest = await ChatCallService.fetch(callID) ?? call;
    if (latest == null || latest.status != ChatCallStatus.ringing || latest.receiverID != me) {
      unawaited(CallNotifications.cancel(callID));
      return;
    }
    if (_current != null) return; // already on another call

    final caller = await UserDirectory.fetchOne(latest.callerID);
    if (_current != null) return;
    await _show(
      navigator,
      ChatCallController.incoming(call: latest, otherUser: caller, autoAccept: autoAccept),
    );
  }

  /// "Decline" tapped on the ringing notification (the app may have just started).
  Future<void> declineFromNotification(String callID) async {
    if (callID.isEmpty) return;
    for (var i = 0; i < 20 && Supabase.instance.client.auth.currentUser == null; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    final current = _current;
    if (current != null && current.callID == callID) {
      await current.decline();
      return;
    }
    _openedCallIDs.add(callID); // don't open its ringing screen any more
    await ChatCallService.decline(callID);
  }

  // ---------------------------------------------------------------------
  // Helpers
  // ---------------------------------------------------------------------

  /// Shows the call screen; "Call again" starts a new call to the same person.
  Future<void> _show(NavigatorState navigator, ChatCallController controller) async {
    var next = controller;
    while (true) {
      _current = next;
      final result = await navigator.push(ChatCallScreen.route(next));
      if (identical(_current, next)) _current = null;
      if (result != ChatCallScreen.callAgainResult) return;
      next = ChatCallController.outgoing(roomID: next.roomID, otherUser: next.otherUser);
    }
  }

  /// The app's navigator once someone is signed in (waits up to ~10 s).
  Future<NavigatorState?> _navigatorWhenSignedIn() async {
    for (var i = 0; i < 20; i++) {
      final navigator = NotificationService.navigatorKey.currentState;
      if (navigator != null && Supabase.instance.client.auth.currentUser != null) return navigator;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }
}
