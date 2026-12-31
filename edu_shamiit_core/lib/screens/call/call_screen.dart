import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import '../../services/call_service.dart';
import '../../utils/js_helper.dart';

/// Enterprise WhatsApp-Style WebRTC Call Screen.
/// - Mounts remote RTCVideoView in both audio & video modes so Web Audio ALWAYS plays cleanly.
/// - Supports live Voice <-> Video switching, bidirectional Screen Sharing, Mute, Flip Camera & Speakerphone.
class CallScreen extends StatefulWidget {
  const CallScreen({super.key});

  @override
  State<CallScreen> createState() => _CallScreenState();
}

class _CallScreenState extends State<CallScreen> with TickerProviderStateMixin {
  final _callService = CallService.instance;

  final RTCVideoRenderer _localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer _remoteRenderer = RTCVideoRenderer();

  bool _renderersInitialized = false;
  Timer? _durationTimer;
  int _callDurationSecs = 0;

  late AnimationController _pulseController;
  late Animation<double> _pulseAnimation;

  @override
  void initState() {
    super.initState();
    _pulseController = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);
    _pulseAnimation = Tween<double>(begin: 0.92, end: 1.08).animate(
      CurvedAnimation(parent: _pulseController, curve: Curves.easeInOut),
    );

    _initRenderers();
    _bindCallService();
    if (kIsWeb) {
      unlockWebAudio();
    }
  }

  void _safeMute(RTCVideoRenderer renderer, bool mute) {
    if (renderer.srcObject == null) return;
    try {
      renderer.muted = mute;
    } catch (_) {}
  }

  Future<void> _initRenderers() async {
    await _localRenderer.initialize();
    await _remoteRenderer.initialize();
    if (!mounted) return;
    setState(() => _renderersInitialized = true);

    _callService.localRenderer = _localRenderer;
    _callService.remoteRenderer = _remoteRenderer;

    if (_callService.activeLocalPreviewStream != null) {
      _localRenderer.srcObject = _callService.activeLocalPreviewStream;
      _safeMute(_localRenderer, true);
    }
    if (_callService.remoteStream != null) {
      _remoteRenderer.srcObject = _callService.remoteStream;
      _safeMute(_remoteRenderer, false);
      if (_callService.activeCall.value?.state == CallState.active) {
        _startDurationTimer();
      }
    }

    _callService.onLocalStream = (stream) {
      if (mounted) {
        _localRenderer.srcObject = stream;
        _safeMute(_localRenderer, true);
        setState(() {});
      }
    };
    _callService.onRemoteStream = (stream) {
      if (mounted) {
        _remoteRenderer.srcObject = stream;
        _safeMute(_remoteRenderer, false);
        if (_callService.activeCall.value?.state == CallState.active) {
          _startDurationTimer();
        }
        setState(() {});
      }
    };
  }

  void _bindCallService() {
    _callService.onCallStateChanged = () {
      if (!mounted) return;
      final activeCall = _callService.activeCall.value;
      if (activeCall == null) {
        Navigator.of(context).maybePop();
      } else {
        if (activeCall.state == CallState.active && _durationTimer == null) {
          _startDurationTimer();
        }
        setState(() {});
      }
    };
    _callService.onScreenShareChanged = (_) {
      if (mounted) setState(() {});
    };
  }

  void _startDurationTimer() {
    if (_durationTimer != null) return;
    final connectedAt = _callService.callConnectedAt;
    _callDurationSecs = connectedAt != null
        ? DateTime.now().difference(connectedAt).inSeconds.clamp(0, 86400)
        : 0;
    _durationTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) {
        final ts = _callService.callConnectedAt;
        setState(() {
          _callDurationSecs = ts != null
              ? DateTime.now().difference(ts).inSeconds.clamp(0, 86400)
              : _callDurationSecs + 1;
        });
      }
    });
  }

  @override
  void dispose() {
    _durationTimer?.cancel();
    _pulseController.dispose();
    _callService.onCallStateChanged = null;
    _callService.onLocalStream = null;
    _callService.onRemoteStream = null;
    _callService.onScreenShareChanged = null;
    _callService.localRenderer = null;
    _callService.remoteRenderer = null;
    if (_renderersInitialized) {
      _localRenderer.dispose();
      _remoteRenderer.dispose();
    }
    super.dispose();
  }

  String _formatDuration(int secs) {
    final m = (secs ~/ 60).toString().padLeft(2, '0');
    final s = (secs % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ActiveCallInfo?>(
      valueListenable: _callService.activeCall,
      builder: (context, call, _) {
        if (call == null) {
          return const Scaffold(
            backgroundColor: Color(0xFF0A0E21),
            body: Center(
              child: CircularProgressIndicator(color: Color(0xFF10B981)),
            ),
          );
        }

        return ValueListenableBuilder<RemoteMediaState>(
          valueListenable: _callService.remoteMediaState,
          builder: (context, remoteState, __) {
            final hasLiveRemoteTrack = _callService.hasActiveRemoteVideo;
            final showRemoteVideo = _renderersInitialized &&
                (hasLiveRemoteTrack ||
                    ((_callService.remoteStream?.getVideoTracks().isNotEmpty == true ||
                            remoteState.hasRemoteVideoTrack ||
                            remoteState.isScreenSharing) &&
                        (!remoteState.isCameraOff || remoteState.isScreenSharing)));

            final previewStream = _callService.activeLocalPreviewStream;
            final showLocalPreview = _renderersInitialized &&
                (_callService.isScreenSharing ||
                    (!_callService.isCameraOff &&
                        (previewStream?.getVideoTracks().isNotEmpty == true)));

            final isCallingOrRinging =
                call.state == CallState.calling || call.state == CallState.ringing;
            final isActive = call.state == CallState.active;
            final initials =
                call.peerName.isNotEmpty ? call.peerName[0].toUpperCase() : '?';

            final statusLabel = switch (call.state) {
              CallState.calling => 'Calling...',
              CallState.ringing =>
                call.isOutgoing ? 'Ringing...' : 'Incoming call...',
              CallState.connecting => 'Connecting...',
              CallState.active => 'Connected • ${_formatDuration(_callDurationSecs)}',
              CallState.ended => _callService.callEndReason ?? 'Call Ended',
              CallState.idle => 'Starting call...',
            };

            return Scaffold(
              backgroundColor: const Color(0xFF0A0E21),
              body: SafeArea(
                child: Stack(
                  children: [
                    // Always keep ONE remote RTCVideoView permanently mounted so WebAudio & video never tear down on toggle
                    if (_renderersInitialized)
                      Positioned.fill(
                        key: const ValueKey('remote_rtc_video_layer'),
                        child: RTCVideoView(
                          _remoteRenderer,
                          objectFit: remoteState.isScreenSharing
                              ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                              : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                        ),
                      ),

                    if (!showRemoteVideo)
                      _buildAudioBackground(
                        isCallingOrRinging,
                        initials,
                        call.peerName,
                        call.peerAvatarUrl,
                        statusLabel,
                      ),

                    // Local Camera / Screen Share PiP Preview
                    if (showLocalPreview)
                      Positioned(
                        top: 16,
                        right: 16,
                        child: Container(
                          width: 128,
                          height: 180,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: _callService.isScreenSharing
                                  ? Colors.blueAccent
                                  : Colors.white30,
                              width: 2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.55),
                                blurRadius: 14,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          clipBehavior: Clip.antiAlias,
                          child: RTCVideoView(
                            _localRenderer,
                            mirror: !_callService.isScreenSharing,
                            objectFit: _callService.isScreenSharing
                                ? RTCVideoViewObjectFit.RTCVideoViewObjectFitContain
                                : RTCVideoViewObjectFit.RTCVideoViewObjectFitCover,
                          ),
                        ),
                      ),

                    // Top Status Header
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(20, 16, 20, 24),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.8),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Text(
                              call.peerName,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 22,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.3,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 4),
                              decoration: BoxDecoration(
                                color: isActive
                                    ? Colors.green.withValues(alpha: 0.2)
                                    : Colors.blue.withValues(alpha: 0.2),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: isActive
                                      ? Colors.greenAccent
                                      : Colors.blueAccent,
                                  width: 1,
                                ),
                              ),
                              child: Text(
                                statusLabel,
                                style: TextStyle(
                                  color: isActive
                                      ? Colors.greenAccent
                                      : Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.6,
                                ),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 8,
                              runSpacing: 6,
                              alignment: WrapAlignment.center,
                              children: [
                                if (_callService.isScreenSharing)
                                  _statusChip(Icons.screen_share_rounded,
                                      'You are sharing screen', Colors.blueAccent),
                                if (remoteState.isScreenSharing)
                                  _statusChip(Icons.present_to_all_rounded,
                                      '${call.peerName} is sharing screen', Colors.cyanAccent),
                                if (remoteState.isMuted)
                                  _statusChip(Icons.mic_off_rounded,
                                      '${call.peerName} is muted', Colors.orangeAccent),
                                ValueListenableBuilder<String?>(
                                  valueListenable: _callService.statusHint,
                                  builder: (_, hint, ___) => hint == null
                                      ? const SizedBox.shrink()
                                      : _statusChip(Icons.info_outline_rounded,
                                          hint, Colors.amberAccent),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Bottom Control Bar (Voice <-> Video + Screen Share always available!)
                    Positioned(
                      bottom: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        padding: const EdgeInsets.fromLTRB(16, 22, 16, 30),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.9),
                              Colors.transparent,
                            ],
                          ),
                        ),
                        child: Center(
                          child: Wrap(
                            spacing: 18,
                            runSpacing: 14,
                            alignment: WrapAlignment.center,
                            children: [
                              _buildControlButton(
                                icon: _callService.isMuted
                                    ? Icons.mic_off_rounded
                                    : Icons.mic_rounded,
                                label: _callService.isMuted ? 'Unmute' : 'Mute',
                                color: _callService.isMuted
                                    ? Colors.redAccent
                                    : Colors.white,
                                background: _callService.isMuted
                                    ? Colors.redAccent.withValues(alpha: 0.25)
                                    : Colors.white.withValues(alpha: 0.15),
                                onTap: () =>
                                    setState(() => _callService.toggleMute()),
                              ),
                              _buildControlButton(
                                icon: _callService.isCameraOff
                                    ? Icons.videocam_off_rounded
                                    : Icons.videocam_rounded,
                                label: _callService.isCameraOff
                                    ? 'Video On'
                                    : 'Video Off',
                                color: _callService.isCameraOff
                                    ? Colors.white70
                                    : Colors.greenAccent,
                                background: !_callService.isCameraOff
                                    ? Colors.greenAccent.withValues(alpha: 0.22)
                                    : Colors.white.withValues(alpha: 0.15),
                                onTap: _callService.toggleCamera,
                              ),
                              _buildControlButton(
                                icon: _callService.isScreenSharing
                                    ? Icons.stop_screen_share_rounded
                                    : Icons.screen_share_rounded,
                                label: _callService.isScreenSharing
                                    ? 'Stop Share'
                                    : 'Share Screen',
                                color: _callService.isScreenSharing
                                    ? Colors.blueAccent
                                    : Colors.white,
                                background: _callService.isScreenSharing
                                    ? Colors.blueAccent.withValues(alpha: 0.28)
                                    : Colors.white.withValues(alpha: 0.15),
                                onTap: () {
                                  if (_callService.isScreenSharing) {
                                    _callService.stopScreenShare();
                                  } else {
                                    _callService.startScreenShare();
                                  }
                                },
                              ),
                              if (!_callService.isCameraOff && !kIsWeb)
                                _buildControlButton(
                                  icon: Icons.flip_camera_ios_rounded,
                                  label: 'Flip',
                                  color: Colors.white,
                                  background:
                                      Colors.white.withValues(alpha: 0.15),
                                  onTap: _callService.switchCamera,
                                ),
                              if (!kIsWeb)
                                _buildControlButton(
                                  icon: _callService.isSpeakerOn
                                      ? Icons.volume_up_rounded
                                      : Icons.hearing_rounded,
                                  label: _callService.isSpeakerOn
                                      ? 'Speaker'
                                      : 'Earpiece',
                                  color: Colors.white,
                                  background:
                                      Colors.white.withValues(alpha: 0.15),
                                  onTap: _callService.toggleSpeaker,
                                ),
                              _buildHangupButton(context),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _statusChip(IconData icon, String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.8)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 13),
          const SizedBox(width: 5),
          Text(
            text,
            style: TextStyle(
              color: color,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAudioBackground(bool isRinging, String initials, String name,
      String? avatarUrl, String statusLabel) {
    return Positioned.fill(
      child: Container(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF1E1B4B), Color(0xFF0F172A), Color(0xFF0A0E21)],
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            ScaleTransition(
              scale: isRinging
                  ? _pulseAnimation
                  : const AlwaysStoppedAnimation(1.0),
              child: Container(
                width: 130,
                height: 130,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      Theme.of(context).colorScheme.primary,
                      const Color(0xFF1E1B4B),
                    ],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.5),
                      blurRadius: 36,
                      spreadRadius: 8,
                    ),
                  ],
                  border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.8),
                    width: 3.5,
                  ),
                ),
                child: avatarUrl != null &&
                        AppConfig.resolveUrl(avatarUrl).isNotEmpty
                    ? ClipOval(
                        child: Image.network(
                          AppConfig.resolveUrl(avatarUrl),
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => Center(
                            child: Text(
                              initials,
                              style: const TextStyle(
                                fontSize: 48,
                                color: Colors.white,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      )
                    : Center(
                        child: Text(
                          initials,
                          style: const TextStyle(
                            fontSize: 48,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
              ),
            ),
            const SizedBox(height: 24),
            Text(
              name,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 20,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              statusLabel,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.7),
                fontSize: 13,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required String label,
    required Color color,
    required Color background,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 54,
            height: 54,
            decoration: BoxDecoration(
              color: background,
              shape: BoxShape.circle,
              border: Border.all(color: color.withValues(alpha: 0.3), width: 1),
            ),
            child: Icon(icon, color: color, size: 25),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: TextStyle(
              color: color.withValues(alpha: 0.9),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHangupButton(BuildContext context) {
    return GestureDetector(
      onTap: () async {
        await _callService.hangUp();
      },
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 58,
            height: 58,
            decoration: const BoxDecoration(
              color: Colors.redAccent,
              shape: BoxShape.circle,
              boxShadow: [
                BoxShadow(
                  color: Colors.red,
                  blurRadius: 16,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: const Icon(Icons.call_end_rounded,
                color: Colors.white, size: 27),
          ),
          const SizedBox(height: 6),
          const Text(
            'End Call',
            style: TextStyle(
              color: Colors.redAccent,
              fontSize: 11,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}
