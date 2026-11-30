import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/foundation.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../../core/constants/agora_constants.dart';
import '../../../core/utils/safe_notifier.dart';
import '../../../models/chat_room_model.dart';
import '../../../models/chat_call_model.dart';
import '../../../services/chat_call_service.dart';
import '../../../services/push_service.dart';

/// What the call screen shows.
enum ChatCallPhase {
  /// Caller: the call is being created.
  starting,

  /// Caller: the other phone is ringing.
  ringing,

  /// Receiver: someone is calling (Accept / Decline).
  incoming,

  /// Answered; the voices are being connected.
  connecting,

  /// Talking.
  active,

  /// Over ([ChatCallController.endMessage] says how).
  ended,
}

/// One voice call from start to end, for [ChatCallScreen]: the call row
/// (through [ChatCallService]), its live changes, and the Agora channel
/// "chat_call_<callID>".
///
/// It starts as a voice call; either person can turn their camera on and
/// off during the call (the other then sees them on video).
///
/// The caller joins the channel while it rings, so the voices connect as
/// soon as the other person answers. The receiver joins after answering.
/// The talk time starts when both are in the channel.
class ChatCallController extends ChangeNotifier with SafeNotifier {
  /// A call the current user makes to [otherUser] in chat [roomID].
  ChatCallController.outgoing({required this.roomID, required this.otherUser})
      : isCaller = true,
        _autoAccept = false,
        _phase = ChatCallPhase.starting;

  /// A call ringing the current user. With [autoAccept] ("Answer" tapped on
  /// the notification) it is answered as soon as the screen opens.
  ChatCallController.incoming({
    required ChatCall call,
    required this.otherUser,
    bool autoAccept = false,
  })  : isCaller = false,
        roomID = call.roomID,
        _call = call,
        _autoAccept = autoAccept,
        _phase = ChatCallPhase.incoming;

  /// The caller hangs up after this (the database then saves it as missed).
  static const Duration ringTimeout = Duration(seconds: 45);

  /// Answered, but the voices didn't connect in this time: give up.
  static const Duration connectTimeout = Duration(seconds: 20);

  final bool isCaller;
  final String roomID;
  final ChatParticipant otherUser;
  final bool _autoAccept;

  ChatCall? _call;
  ChatCallPhase _phase;
  String _endMessage = '';
  bool _canCallAgain = false;
  bool _muted = false;
  bool _speakerOn = false;
  bool _answering = false; // Accept was tapped, waiting for the database
  bool _begun = false;
  Duration _talkTime = Duration.zero;
  bool _cameraOn = false; // this phone sends video
  bool _cameraBusy = false; // the camera is being turned on / off
  bool _otherCameraOn = false; // the other person's video is coming in
  int? _otherUid; // the other person in the Agora channel
  String? _notice; // a short message for the screen (e.g. no camera access)

  RtcEngine? _engine;
  bool _inChannel = false; // this phone joined the channel
  StreamSubscription<ChatCall?>? _callSubscription;
  Timer? _ringTimer;
  Timer? _connectTimer;
  Timer? _ticker;
  final Stopwatch _talkClock = Stopwatch();

  String? get callID => _call?.callID;
  ChatCallPhase get phase => _phase;
  bool get isOver => _phase == ChatCallPhase.ended;

  /// How the call ended, e.g. "No answer" or "Call ended · 02:15".
  String get endMessage => _endMessage;

  /// The caller may try again (no answer, declined, busy, failed).
  bool get canCallAgain => _canCallAgain;
  bool get isMuted => _muted;
  bool get isSpeakerOn => _speakerOn;

  /// Accept is being sent (the buttons wait).
  bool get isAnswering => _answering;
  Duration get talkTime => _talkTime;

  /// This phone's camera is on (sent to the other person).
  bool get isCameraOn => _cameraOn;

  /// The other person's camera is on.
  bool get isOtherCameraOn => _otherCameraOn && _otherUid != null;

  /// The other person in the Agora channel (for their video view).
  int? get otherUid => _otherUid;

  /// For the video views; null when there is no channel (yet / any more).
  RtcEngine? get engine => isOver ? null : _engine;

  /// The Agora channel name, once the call exists.
  String? get channelName => _call?.channelName;

  /// The camera button works (during the call, once the channel is set up).
  bool get canUseCamera =>
      !_cameraBusy &&
      _engine != null &&
      (_phase == ChatCallPhase.ringing || _phase == ChatCallPhase.connecting || _phase == ChatCallPhase.active);

  /// A message the screen shows once, then clears with [clearNotice].
  String? get notice => _notice;
  void clearNotice() => _notice = null;

  /// The line under the name.
  String get statusText => switch (_phase) {
        ChatCallPhase.starting => 'Calling…',
        ChatCallPhase.ringing => 'Ringing…',
        ChatCallPhase.incoming => _answering ? 'Connecting…' : 'Incoming voice call',
        ChatCallPhase.connecting => 'Connecting…',
        ChatCallPhase.active => ChatCallFormat.duration(_talkTime),
        ChatCallPhase.ended => _endMessage,
      };

  // ---------------------------------------------------------------------
  // Starting
  // ---------------------------------------------------------------------

  /// Starts the call (caller) or watches the ringing call (receiver).
  /// Called once when the screen opens.
  Future<void> begin() async {
    if (_begun) return;
    _begun = true;
    if (isCaller) {
      await _startOutgoing();
    } else {
      _listen(_call!.callID);
      if (_autoAccept) await accept();
    }
  }

  Future<void> _startOutgoing() async {
    if (!await _microphoneAllowed()) {
      _finish('Microphone access is needed for calls. Please allow it in Settings.');
      return;
    }
    if (isOver || isDisposed) return;

    final call = await _createCall();
    if (call == null) return;
    _call = call;
    if (isOver || isDisposed) {
      // Hung up (or the screen closed) while the call was being created
      unawaited(ChatCallService.end(call.callID));
      return;
    }

    _phase = ChatCallPhase.ringing;
    notifySafely();
    _listen(call.callID);
    _ringTimer = Timer(ringTimeout, () {
      if (_phase == ChatCallPhase.ringing) hangUp(message: 'No answer', callAgain: true);
    });
    await _joinChannel();
  }

  /// The new call, or null after showing why it couldn't be made.
  Future<ChatCall?> _createCall() async {
    try {
      return await ChatCallService.start(roomID);
    } on ChatCallException catch (e) {
      final busy = e.code == 'busy';
      _finish(
        busy ? '${otherUser.displayName} is on another call.' : e.message,
        callAgain: busy || e.code == 'failed',
      );
      return null;
    }
  }

  /// Follows the call row: answered, declined, cancelled, missed, ended.
  void _listen(String callID) {
    _callSubscription?.cancel();
    _callSubscription = ChatCallService.watch(callID).listen(
      (call) {
        if (call != null) _onCallChanged(call);
      },
      onError: (Object e) => debugPrint('Call $callID stream error: $e'),
    );
  }

  void _onCallChanged(ChatCall call) {
    if (isOver) return;
    _call = call;
    final name = otherUser.displayName;
    switch (call.status) {
      case ChatCallStatus.ringing:
        return;
      case ChatCallStatus.accepted:
        if (isCaller && _phase == ChatCallPhase.ringing) {
          _ringTimer?.cancel();
          _phase = ChatCallPhase.connecting;
          _startConnectTimer();
          notifySafely();
        } else if (!isCaller && _phase == ChatCallPhase.incoming && !_answering) {
          // The same account answered on another phone
          _finish('Answered on another device');
        }
        return;
      case ChatCallStatus.declined:
        _finish(isCaller ? '$name declined the call.' : 'Call declined', callAgain: true);
        return;
      case ChatCallStatus.cancelled:
        _finish(isCaller ? 'Call cancelled' : 'Missed call');
        return;
      case ChatCallStatus.missed:
        _finish(isCaller ? 'No answer' : 'Missed call', callAgain: true);
        return;
      case ChatCallStatus.ended:
        _finish(_endedText());
        return;
    }
  }

  // ---------------------------------------------------------------------
  // Answering, declining, hanging up
  // ---------------------------------------------------------------------

  /// Receiver: picks up.
  Future<void> accept() async {
    final call = _call;
    if (call == null || _phase != ChatCallPhase.incoming || _answering) return;
    _answering = true;
    notifySafely();
    unawaited(CallNotifications.cancel(call.callID)); // stop ringing

    if (!await _microphoneAllowed()) {
      _answering = false;
      _finish('Microphone access is needed for calls. Please allow it in Settings.');
      unawaited(ChatCallService.decline(call.callID)); // don't leave the caller ringing
      return;
    }

    final result = await ChatCallService.answer(call.callID);
    _answering = false;
    if (isOver) return;
    if (result == null) {
      _finish('Unable to answer the call. Please check your connection.');
      return;
    }
    _call = result;
    if (result.status != ChatCallStatus.accepted) {
      _onCallChanged(result); // too late: cancelled or missed
      return;
    }
    _phase = ChatCallPhase.connecting;
    _startConnectTimer();
    notifySafely();
    await _joinChannel();
  }

  /// Receiver: turns the call down.
  Future<void> decline() async {
    final call = _call;
    if (call == null || _phase != ChatCallPhase.incoming || _answering) return;
    _finish('Call declined');
    await ChatCallService.decline(call.callID);
  }

  /// Hangs up: the caller cancels a ringing call, the receiver declines
  /// it, or the conversation ends. [message] replaces the usual end text.
  Future<void> hangUp({String? message, bool callAgain = false}) async {
    if (isOver) return;
    final call = _call;
    final String text;
    if (message != null) {
      text = message;
    } else if (_phase == ChatCallPhase.active) {
      text = _endedText();
    } else {
      text = isCaller ? 'Call cancelled' : 'Call declined';
    }
    _finish(text, callAgain: callAgain);
    if (call == null) return; // still being created: _startOutgoing ends it

    if (await ChatCallService.end(call.callID) == null) {
      // No connection: one more try (a ringing call also expires on its own)
      await Future<void>.delayed(const Duration(seconds: 2));
      await ChatCallService.end(call.callID);
    }
  }

  /// "Call ended · 02:15" (talk time on this phone, else the server's).
  String _endedText() {
    var length = _talkClock.elapsed;
    final answered = _call?.answeredAt;
    final ended = _call?.endedAt;
    if (length == Duration.zero && answered != null && ended != null) {
      length = ended.difference(answered);
    }
    return length > Duration.zero ? 'Call ended · ${ChatCallFormat.duration(length)}' : 'Call ended';
  }

  void _finish(String message, {bool callAgain = false}) {
    if (isOver) return;
    _phase = ChatCallPhase.ended;
    _endMessage = message;
    _canCallAgain = isCaller && callAgain;
    _ringTimer?.cancel();
    _connectTimer?.cancel();
    _ticker?.cancel();
    _talkClock.stop();
    _callSubscription?.cancel();
    _callSubscription = null;
    final id = _call?.callID;
    if (!isCaller && id != null) unawaited(CallNotifications.cancel(id));
    unawaited(_leaveChannel());
    notifySafely();
  }

  void _startConnectTimer() {
    _connectTimer?.cancel();
    _connectTimer = Timer(connectTimeout, () {
      if (_phase == ChatCallPhase.connecting) {
        hangUp(message: 'Unable to connect the call.', callAgain: true);
      }
    });
  }

  // ---------------------------------------------------------------------
  // Voice and video (Agora)
  // ---------------------------------------------------------------------

  Future<void> _joinChannel() async {
    final call = _call;
    if (call == null || _engine != null || isOver || isDisposed) return;
    final engine = createAgoraRtcEngine();
    _engine = engine;
    try {
      await engine.initialize(const RtcEngineContext(
        appId: AgoraConstants.appId,
        channelProfile: ChannelProfileType.channelProfileCommunication,
      ));
      engine.registerEventHandler(RtcEngineEventHandler(
        onJoinChannelSuccess: (connection, elapsed) {
          _inChannel = true;
          _applyMediaSettings();
        },
        onUserJoined: (connection, remoteUid, elapsed) {
          _otherUid = remoteUid;
          _onOtherJoined();
        },
        onUserOffline: (connection, remoteUid, reason) {
          _otherUid = null;
          _otherCameraOn = false;
          _onOtherLeft(reason);
          notifySafely();
        },
        onRemoteVideoStateChanged: (connection, remoteUid, state, reason, elapsed) {
          // Their camera turned on / off (frozen video keeps its last picture)
          if (state == RemoteVideoState.remoteVideoStateStarting ||
              state == RemoteVideoState.remoteVideoStateDecoding) {
            _otherUid = remoteUid;
            _otherCameraOn = true;
          } else if (state == RemoteVideoState.remoteVideoStateStopped ||
              state == RemoteVideoState.remoteVideoStateFailed) {
            _otherCameraOn = false;
          }
          notifySafely();
        },
        onConnectionStateChanged: (connection, state, reason) {
          if (state == ConnectionStateType.connectionStateFailed) {
            hangUp(message: 'Call ended · connection lost');
          }
        },
        onError: (err, msg) => debugPrint('Agora error: $err $msg'),
      ));
      await engine.enableAudio();
      await engine.enableVideo(); // ready for the camera, which starts off
      await engine.enableLocalVideo(false);
      await engine.setDefaultAudioRouteToSpeakerphone(false); // earpiece, like a phone call
      if (!identical(_engine, engine)) return; // the call ended meanwhile
      await engine.joinChannel(
        token: '',
        channelId: call.channelName,
        uid: 0,
        options: const ChannelMediaOptions(
          clientRoleType: ClientRoleType.clientRoleBroadcaster,
          channelProfile: ChannelProfileType.channelProfileCommunication,
          publishMicrophoneTrack: true,
          publishCameraTrack: false,
          autoSubscribeAudio: true,
          autoSubscribeVideo: true,
        ),
      );
    } catch (e) {
      debugPrint('Joining the voice channel failed: $e');
      if (identical(_engine, engine)) {
        await hangUp(message: 'Unable to connect the call. Please try again.', callAgain: true);
      }
    }
  }

  /// The other person is in the channel: talking starts.
  void _onOtherJoined() {
    if (isOver) return;
    // The caller can hear the answer before the database change arrives
    if (_phase == ChatCallPhase.ringing || _phase == ChatCallPhase.connecting) {
      _ringTimer?.cancel();
      _connectTimer?.cancel();
      _phase = ChatCallPhase.active;
      _talkClock
        ..reset()
        ..start();
      _ticker?.cancel();
      _ticker = Timer.periodic(const Duration(seconds: 1), (_) {
        _talkTime = _talkClock.elapsed;
        notifySafely();
      });
      notifySafely();
    }
  }

  /// The other person left the channel (hung up, or their connection dropped).
  void _onOtherLeft(UserOfflineReasonType reason) {
    if (_phase != ChatCallPhase.active) return;
    hangUp(
      message: reason == UserOfflineReasonType.userOfflineDropped
          ? 'Call ended · connection lost'
          : _endedText(),
    );
  }

  /// Mute, loudspeaker and camera, once this phone is in the channel.
  Future<void> _applyMediaSettings() async {
    final engine = _engine;
    if (engine == null || !_inChannel) return;
    try {
      await engine.muteLocalAudioStream(_muted);
      await engine.setEnableSpeakerphone(_speakerOn);
      await engine.updateChannelMediaOptions(ChannelMediaOptions(publishCameraTrack: _cameraOn));
    } catch (e) {
      debugPrint('Call media settings failed: $e');
    }
  }

  Future<void> _leaveChannel() async {
    final engine = _engine;
    final cameraWasOn = _cameraOn;
    _engine = null;
    _inChannel = false;
    _cameraOn = false;
    _otherCameraOn = false;
    _otherUid = null;
    if (engine == null) return;
    if (cameraWasOn) {
      try {
        await engine.stopPreview();
      } catch (_) {}
    }
    try {
      await engine.leaveChannel();
    } catch (_) {}
    try {
      await engine.release();
    } catch (_) {}
  }

  /// Mutes / unmutes this phone's microphone.
  void toggleMute() {
    if (isOver) return;
    _muted = !_muted;
    notifySafely();
    _applyMediaSettings();
  }

  /// Loudspeaker on / off (off = earpiece).
  void toggleSpeaker() {
    if (isOver) return;
    _speakerOn = !_speakerOn;
    notifySafely();
    _applyMediaSettings();
  }

  /// Turns this phone's camera on / off. Turning it on also switches to the
  /// loudspeaker (easier while looking at the screen; it can be turned off).
  Future<void> toggleCamera() async {
    final engine = _engine;
    if (!canUseCamera || engine == null) return;
    final turnOn = !_cameraOn;
    if (turnOn && !await _cameraAllowed()) {
      _notice = 'Camera access is needed to turn on video. Please allow it in Settings.';
      notifySafely();
      return;
    }
    if (isOver || !identical(_engine, engine)) return;

    _cameraBusy = true;
    notifySafely();
    try {
      if (turnOn) {
        await engine.enableLocalVideo(true);
        await engine.startPreview();
        _speakerOn = true;
      } else {
        await engine.enableLocalVideo(false);
        await engine.stopPreview();
      }
      _cameraOn = turnOn;
      await _applyMediaSettings();
    } catch (e) {
      debugPrint('Camera ${turnOn ? 'on' : 'off'} failed: $e');
      _notice = 'Unable to ${turnOn ? 'turn on' : 'turn off'} the camera.';
    } finally {
      _cameraBusy = false;
      notifySafely();
    }
  }

  /// Front / back camera.
  Future<void> switchCamera() async {
    final engine = _engine;
    if (engine == null || !_cameraOn || isOver) return;
    try {
      await engine.switchCamera();
    } catch (e) {
      debugPrint('Switching camera failed: $e');
    }
  }

  static Future<bool> _microphoneAllowed() async {
    try {
      return (await Permission.microphone.request()).isGranted;
    } catch (e) {
      debugPrint('Microphone permission check failed: $e');
      return false;
    }
  }

  static Future<bool> _cameraAllowed() async {
    try {
      return (await Permission.camera.request()).isGranted;
    } catch (e) {
      debugPrint('Camera permission check failed: $e');
      return false;
    }
  }

  @override
  void dispose() {
    _ringTimer?.cancel();
    _connectTimer?.cancel();
    _ticker?.cancel();
    _callSubscription?.cancel();
    final call = _call;
    if (!isOver && call != null) {
      // The screen closed while the call was still on: hang up
      unawaited(ChatCallService.end(call.callID));
      if (!isCaller) unawaited(CallNotifications.cancel(call.callID));
    }
    unawaited(_leaveChannel());
    super.dispose();
  }
}
