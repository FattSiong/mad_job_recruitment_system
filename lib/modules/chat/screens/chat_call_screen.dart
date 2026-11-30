import 'dart:async';

import 'package:agora_rtc_engine/agora_rtc_engine.dart';
import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';
import '../../../core/utils/snackbar_helper.dart';
import '../../../shared_widgets/confirm_dialog.dart';
import '../../../shared_widgets/user_avatar.dart';
import '../controllers/chat_call_controller.dart';

/// Full-screen call: ringing (out or in), connecting, talking, and how it
/// ended. During the call either person can turn their camera on: the
/// other person's video fills the screen, your own camera shows in a small
/// box (tap it to switch between the front and back camera).
/// Opened by [ChatCallCoordinator]; owns its controller.
class ChatCallScreen extends StatefulWidget {
  final ChatCallController controller;

  const ChatCallScreen({super.key, required this.controller});

  /// Returned when the caller taps "Call again".
  static const String callAgainResult = 'call_again';

  static Route<String> route(ChatCallController controller) => MaterialPageRoute<String>(
        builder: (_) => ChatCallScreen(controller: controller),
        fullscreenDialog: true,
      );

  @override
  State<ChatCallScreen> createState() => _ChatCallScreenState();
}

class _ChatCallScreenState extends State<ChatCallScreen> with SingleTickerProviderStateMixin {
  static const Color _acceptGreen = Color(0xFF2EBD6B);
  static const Color _background = Color(0xFF0B1E33);

  late final AnimationController _pulse =
      AnimationController(vsync: this, duration: const Duration(milliseconds: 1200))
        ..repeat(reverse: true);
  Timer? _closeTimer;
  VideoViewController? _localView;
  VideoViewController? _remoteView;

  ChatCallController get _call => widget.controller;

  @override
  void initState() {
    super.initState();
    _call.addListener(_onCallChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) => _call.begin());
  }

  void _onCallChanged() {
    final notice = _call.notice;
    if (notice != null && mounted) {
      _call.clearNotice();
      SnackBarHelper.showError(context, notice, duration: const Duration(seconds: 3));
    }
    if (!_call.isOver) return;
    // Over: close after a moment, unless "Call again" is offered
    _pulse.stop();
    if (!_call.canCallAgain) {
      _closeTimer ??= Timer(const Duration(seconds: 2), _close);
    }
  }

  void _close([String? result]) {
    _closeTimer?.cancel();
    if (mounted) Navigator.of(context).pop(result);
  }

  /// Back button: close when over, decline when ringing in, otherwise ask.
  Future<void> _onBack() async {
    if (_call.isOver) {
      _close();
    } else if (_call.phase == ChatCallPhase.incoming) {
      await _call.decline();
    } else {
      final end = await showConfirmDialog(
        context,
        title: 'End the call?',
        message: 'Your call with ${_call.otherUser.displayName} will end.',
        confirmLabel: 'End call',
      );
      if (end) await _call.hangUp();
    }
  }

  @override
  void dispose() {
    _closeTimer?.cancel();
    _call.removeListener(_onCallChanged);
    _pulse.dispose();
    _call.dispose();
    super.dispose();
  }

  // ---------------------------------------------------------------------
  // Video views (made once per engine / person, so the picture doesn't
  // restart every time the timer ticks)
  // ---------------------------------------------------------------------

  VideoViewController _local(RtcEngine engine) {
    final view = _localView;
    if (view != null && identical(view.rtcEngine, engine)) return view;
    return _localView = VideoViewController(rtcEngine: engine, canvas: const VideoCanvas(uid: 0));
  }

  VideoViewController _remote(RtcEngine engine, int uid, String channel) {
    final view = _remoteView;
    if (view != null && identical(view.rtcEngine, engine) && view.canvas.uid == uid) return view;
    return _remoteView = VideoViewController.remote(
      rtcEngine: engine,
      canvas: VideoCanvas(uid: uid),
      connection: RtcConnection(channelId: channel),
    );
  }

  // ---------------------------------------------------------------------
  // Layout
  // ---------------------------------------------------------------------

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _call,
      builder: (context, _) {
        final engine = _call.engine;
        final otherUid = _call.otherUid;
        final channel = _call.channelName;
        final showOtherVideo = engine != null && otherUid != null && channel != null && _call.isOtherCameraOn;
        final showMyVideo = engine != null && _call.isCameraOn;

        return PopScope(
          canPop: _call.isOver,
          onPopInvokedWithResult: (didPop, _) {
            if (!didPop) _onBack();
          },
          child: Scaffold(
            backgroundColor: _background,
            body: Stack(
              children: [
                Positioned.fill(
                  child: showOtherVideo
                      ? AgoraVideoView(controller: _remote(engine!, otherUid!, channel!))
                      : const DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [AppColors.primary, _background],
                            ),
                          ),
                        ),
                ),
                if (showOtherVideo) ..._videoShades(),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                    child: Column(
                      children: [
                        _buildTopLabel(),
                        if (showOtherVideo) ...[
                          // Their face is on screen: name and timer stay small at the top
                          const SizedBox(height: 12),
                          _buildNameAndStatus(compact: true),
                          const Spacer(),
                        ] else ...[
                          const Spacer(),
                          _buildAvatar(),
                          const SizedBox(height: 24),
                          _buildNameAndStatus(compact: false),
                          const Spacer(flex: 2),
                        ],
                        _buildActions(),
                        const SizedBox(height: 24),
                      ],
                    ),
                  ),
                ),
                if (showMyVideo)
                  Positioned(
                    right: 16,
                    top: MediaQuery.paddingOf(context).top + (showOtherVideo ? 110 : 56),
                    child: _buildMyVideo(engine!),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  /// Dark edges over the video, so the white text and buttons stay readable.
  List<Widget> _videoShades() => const [
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: 180,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Color(0x99000000), Color(0x00000000)],
              ),
            ),
          ),
        ),
        Positioned(
          bottom: 0,
          left: 0,
          right: 0,
          height: 240,
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Color(0xB3000000), Color(0x00000000)],
              ),
            ),
          ),
        ),
      ];

  /// Your own camera, small; tap to switch between front and back.
  Widget _buildMyVideo(RtcEngine engine) {
    return GestureDetector(
      onTap: _call.switchCamera,
      child: Container(
        width: 108,
        height: 152,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white54, width: 1.5),
          color: Colors.black,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: Stack(
            children: [
              Positioned.fill(child: AgoraVideoView(controller: _local(engine))),
              const Positioned(
                right: 6,
                bottom: 6,
                child: Icon(Icons.cameraswitch_rounded, color: Colors.white, size: 20),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopLabel() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Icon(Icons.lock_outline_rounded, size: 14, color: Colors.white54),
        const SizedBox(width: 6),
        Text(
          _call.isCameraOn || _call.isOtherCameraOn ? 'Video call' : 'Voice call',
          style: const TextStyle(color: Colors.white54, fontSize: 13, letterSpacing: 0.3),
        ),
      ],
    );
  }

  /// The photo, pulsing while it rings.
  Widget _buildAvatar() {
    final ringing = _call.phase == ChatCallPhase.starting ||
        _call.phase == ChatCallPhase.ringing ||
        _call.phase == ChatCallPhase.incoming;
    final avatar = Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(52),
        border: Border.all(color: Colors.white24, width: 2),
      ),
      child: UserAvatar(user: _call.otherUser, size: 128),
    );
    if (!ringing) return avatar;
    return ScaleTransition(
      scale: Tween<double>(begin: 1, end: 1.06).animate(
        CurvedAnimation(parent: _pulse, curve: Curves.easeInOut),
      ),
      child: avatar,
    );
  }

  Widget _buildNameAndStatus({required bool compact}) {
    final talking = _call.phase == ChatCallPhase.active;
    return Column(
      children: [
        Text(
          _call.otherUser.displayName,
          textAlign: TextAlign.center,
          maxLines: compact ? 1 : 2,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(color: Colors.white, fontSize: compact ? 20 : 26, fontWeight: FontWeight.w700),
        ),
        if (!compact) ...[
          const SizedBox(height: 4),
          Text(
            _call.otherUser.roleLabel,
            style: const TextStyle(color: Colors.white54, fontSize: 13),
          ),
        ],
        SizedBox(height: compact ? 4 : 14),
        Text(
          _call.statusText,
          textAlign: TextAlign.center,
          style: TextStyle(
            color: talking ? Colors.white : Colors.white70,
            fontSize: talking && !compact ? 20 : 16,
            fontWeight: talking ? FontWeight.w600 : FontWeight.w400,
          ),
        ),
      ],
    );
  }

  Widget _buildActions() {
    switch (_call.phase) {
      case ChatCallPhase.incoming:
        final waiting = _call.isAnswering;
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _CallButton(
              icon: Icons.call_end_rounded,
              label: 'Decline',
              color: AppColors.errorRed,
              onTap: waiting ? null : _call.decline,
            ),
            _CallButton(
              icon: Icons.call_rounded,
              label: 'Accept',
              color: _acceptGreen,
              onTap: waiting ? null : _call.accept,
            ),
          ],
        );
      case ChatCallPhase.ended:
        if (!_call.canCallAgain) return const SizedBox(height: 92);
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _CallButton(
              icon: Icons.close_rounded,
              label: 'Close',
              color: Colors.white24,
              onTap: _close,
            ),
            _CallButton(
              icon: Icons.call_rounded,
              label: 'Call again',
              color: _acceptGreen,
              onTap: () => _close(ChatCallScreen.callAgainResult),
            ),
          ],
        );
      case ChatCallPhase.starting:
      case ChatCallPhase.ringing:
      case ChatCallPhase.connecting:
      case ChatCallPhase.active:
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _CallButton(
              icon: _call.isCameraOn ? Icons.videocam_rounded : Icons.videocam_off_rounded,
              label: 'Camera',
              color: _call.isCameraOn ? Colors.white : Colors.white12,
              iconColor: _call.isCameraOn ? AppColors.primary : Colors.white,
              onTap: _call.canUseCamera ? _call.toggleCamera : null,
            ),
            _CallButton(
              icon: _call.isSpeakerOn ? Icons.volume_up_rounded : Icons.volume_down_rounded,
              label: 'Speaker',
              color: _call.isSpeakerOn ? Colors.white : Colors.white12,
              iconColor: _call.isSpeakerOn ? AppColors.primary : Colors.white,
              onTap: _call.toggleSpeaker,
            ),
            _CallButton(
              icon: _call.isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
              label: _call.isMuted ? 'Unmute' : 'Mute',
              color: _call.isMuted ? Colors.white : Colors.white12,
              iconColor: _call.isMuted ? AppColors.primary : Colors.white,
              onTap: _call.toggleMute,
            ),
            _CallButton(
              icon: Icons.call_end_rounded,
              label: 'End',
              color: AppColors.errorRed,
              onTap: () => _call.hangUp(),
            ),
          ],
        );
    }
  }
}

/// A round call button with its label underneath.
class _CallButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final Color iconColor;
  final VoidCallback? onTap;

  const _CallButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.iconColor = Colors.white,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Semantics(
      button: true,
      label: label,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Opacity(
            opacity: enabled ? 1 : 0.5,
            child: Material(
              color: color,
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: onTap,
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: Icon(icon, color: iconColor, size: 28),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(label, style: const TextStyle(color: Colors.white70, fontSize: 12)),
        ],
      ),
    );
  }
}
