import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import '../models/broadcast_models.dart';
import '../providers/broadcast_provider.dart';

class LiveStreamPlayer extends StatefulWidget {
  final BroadcastProvider provider;
  final LiveBroadcastItem? activeBroadcast;
  final BroadcastLiveSessionItem? linkedSession;
  final List<BroadcastDestinationItem> destinations;
  final String formattedDuration;
  final int activeViewerCount;
  final VoidCallback? onPlayPauseTap;
  final VoidCallback? onLikeTap;
  final ValueChanged<String>? onQualitySelected;
  final VoidCallback? onFullscreenTap;
  final bool isFullscreenView;

  const LiveStreamPlayer({
    super.key,
    required this.provider,
    this.activeBroadcast,
    this.linkedSession,
    this.destinations = const [],
    required this.formattedDuration,
    required this.activeViewerCount,
    this.onPlayPauseTap,
    this.onLikeTap,
    this.onQualitySelected,
    this.onFullscreenTap,
    this.isFullscreenView = false,
  });

  @override
  State<LiveStreamPlayer> createState() => _LiveStreamPlayerState();
}

class _LiveStreamPlayerState extends State<LiveStreamPlayer> {
  bool _showStageOverlay = true;
  String _wbTool = 'pen'; // 'pen', 'highlighter', 'line', 'rect', 'eraser'
  Color _wbColor = const Color(0xFFFFFFFF);
  final double _wbWidth = 3.2;
  StudioWhiteboardStroke? _activeStroke;

  void _showMediaErrorIfAny(BuildContext context) {
    final err = widget.provider.sfuError;
    if (err != null && err.isNotEmpty && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(err),
          backgroundColor: const Color(0xFFDC2626),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final p = widget.provider;
    final b = widget.activeBroadcast;
    final status = (b?.status ?? 'idle').toLowerCase();
    final isLive = status == 'live';
    final isPaused = status == 'paused';
    final isOfflineMeeting = p.selectedMeetingMode == 'offline';

    final title = (b != null && b.title.isNotEmpty)
        ? b.title
        : (p.titleController.text.trim().isNotEmpty
            ? p.titleController.text.trim()
            : 'Ready to Broadcast');

    final hostName = b?.hostName ??
        widget.linkedSession?.hostName ??
        'Class Studio Host';
    final hostInitials = hostName
        .split(' ')
        .where((s) => s.isNotEmpty)
        .take(2)
        .map((s) => s[0].toUpperCase())
        .join();

    final badgeColor = isLive
        ? const Color(0xFFE11D48)
        : (isPaused ? const Color(0xFFD97706) : const Color(0xFF475569));
    final badgeText = isLive
        ? 'LIVE ${widget.formattedDuration}'
        : (isPaused ? 'PAUSED ${widget.formattedDuration}' : 'STUDIO PREVIEW');

    final camTrack = p.activeCameraTrack;
    final screenTrack = p.activeScreenTrack;
    final srcMode = p.selectedSourceMode;
    final showWhiteboard =
        srcMode == 'whiteboard' || srcMode == 'camera_whiteboard';
    final showScreen = srcMode == 'screen' || srcMode == 'screen_camera';
    final showPipCam = (srcMode == 'camera_whiteboard' ||
            srcMode == 'screen_camera') &&
        camTrack != null;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 560;
        final playerHeight = widget.isFullscreenView
            ? constraints.maxHeight
            : (isCompact ? 300.0 : 410.0);

        return Container(
          height: playerHeight,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isLive
                  ? const Color(0xFFE11D48).withValues(alpha: 0.75)
                  : cs.outlineVariant.withValues(alpha: 0.8),
              width: isLive ? 1.6 : 1,
            ),
            color: const Color(0xFF0F172A),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.14),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. REAL PRIMARY STAGE CONTENT
              if (showWhiteboard)
                _buildInteractiveWhiteboardStage(cs, isCompact)
              else if (showScreen)
                _buildScreenShareStage(context, cs, screenTrack, isCompact)
              else
                _buildCameraStage(
                  context,
                  cs,
                  camTrack,
                  title,
                  b,
                  isOfflineMeeting,
                  isCompact,
                ),

              // 2. PICTURE-IN-PICTURE CAMERA OVERLAY (for Whiteboard/Screen + Cam PiP)
              if (showPipCam)
                Positioned(
                  right: 14,
                  bottom: 64,
                  width: isCompact ? 110 : 168,
                  height: isCompact ? 76 : 108,
                  child: Container(
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: cs.primary, width: 2),
                      color: const Color(0xFF0F172A),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 10,
                        ),
                      ],
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        lk.VideoTrackRenderer(
                          camTrack,
                          fit: lk.VideoViewFit.cover,
                          mirrorMode: lk.VideoViewMirrorMode.mirror,
                        ),
                        Positioned(
                          left: 6,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              hostName.split(' ').first,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              // 3. TOP-LEFT LIVE / MEETING MODE BADGES
              Positioned(
                top: 10,
                left: 10,
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: badgeColor,
                        borderRadius: BorderRadius.circular(8),
                        boxShadow: [
                          BoxShadow(
                            color: badgeColor.withValues(alpha: 0.4),
                            blurRadius: 8,
                          ),
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: const BoxDecoration(
                              color: Colors.white,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            badgeText,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                            color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isOfflineMeeting
                                ? Icons.meeting_room_outlined
                                : Icons.cast_for_education_rounded,
                            color: cs.primaryContainer,
                            size: 13,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            isOfflineMeeting
                                ? 'Offline Class'
                                : (widget.linkedSession != null
                                    ? widget.linkedSession!.title
                                    : 'Online Class'),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                            overflow: TextOverflow.ellipsis,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // 4. TOP-RIGHT SFU / AUDIENCE TELEMETRY PILL
              Positioned(
                top: 10,
                right: 10,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (!isCompact)
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.65),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 6,
                              height: 6,
                              decoration: BoxDecoration(
                                color: p.isSfuConnected
                                    ? const Color(0xFF4ADE80)
                                    : (p.isConnectingSfu
                                        ? const Color(0xFFFBBF24)
                                        : const Color(0xFF94A3B8)),
                                shape: BoxShape.circle,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Text(
                              p.isSfuConnected
                                  ? 'WebRTC SFU · ${b?.resolution ?? '1080p'}'
                                  : (p.isConnectingSfu
                                      ? 'Connecting SFU...'
                                      : '${b?.resolution ?? '1080p'} Preview'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    const SizedBox(width: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 9, vertical: 5),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.65),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.visibility_outlined,
                              color: Colors.white, size: 13),
                          const SizedBox(width: 5),
                          Text(
                            '${math.max(widget.activeViewerCount, p.isSfuConnected ? p.liveSfuParticipantCount : 0)} watching',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),

              // 5. HOST FLOATING TAG (when not blocking whiteboard bottom tools)
              if (_showStageOverlay && !showWhiteboard)
                Positioned(
                  left: 12,
                  bottom: 60,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(5, 4, 10, 4),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CircleAvatar(
                          radius: 11,
                          backgroundColor: cs.primary,
                          child: Text(
                            hostInitials.isNotEmpty ? hostInitials : 'H',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 9.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 7),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 160),
                          child: Text(
                            hostName,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Icon(
                          p.isMicOn ? Icons.mic : Icons.mic_off,
                          color: p.isMicOn
                              ? const Color(0xFF4ADE80)
                              : const Color(0xFFF87171),
                          size: 13.5,
                        ),
                      ],
                    ),
                  ),
                ),

              // 6. BOTTOM REAL MEDIA CAPTURE & TRANSPORT BAR
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        Colors.black.withValues(alpha: 0.35),
                        Colors.black.withValues(alpha: 0.88),
                      ],
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                    ),
                  ),
                  child: Row(
                    children: [
                      // Play / Pause Broadcast
                      _dockIconBtn(
                        icon: isLive
                            ? Icons.pause_rounded
                            : Icons.play_arrow_rounded,
                        tooltip: isLive
                            ? 'Pause Stream'
                            : (isPaused ? 'Resume Stream' : 'Go Live Now'),
                        isActive: isLive,
                        activeColor: const Color(0xFFE11D48),
                        onTap: widget.onPlayPauseTap,
                      ),
                      const SizedBox(width: 4),
                      // Real Microphone Toggle
                      _dockIconBtn(
                        icon: p.isMicOn ? Icons.mic : Icons.mic_off_rounded,
                        tooltip:
                            p.isMicOn ? 'Mute Microphone' : 'Unmute Microphone',
                        isActive: p.isMicOn,
                        activeColor: cs.primary,
                        onTap: () async {
                          await p.toggleMicrophone();
                          if (context.mounted) _showMediaErrorIfAny(context);
                        },
                      ),
                      const SizedBox(width: 4),
                      // Real Camera Toggle
                      _dockIconBtn(
                        icon: p.isCamOn
                            ? Icons.videocam_rounded
                            : Icons.videocam_off_rounded,
                        tooltip:
                            p.isCamOn ? 'Turn Off Camera' : 'Turn On Camera',
                        isActive: p.isCamOn,
                        activeColor: cs.primary,
                        onTap: () async {
                          await p.toggleCamera();
                          if (context.mounted) _showMediaErrorIfAny(context);
                        },
                      ),
                      const SizedBox(width: 4),
                      // Real Screen Share Toggle
                      _dockIconBtn(
                        icon: p.isScreenSharing
                            ? Icons.stop_screen_share_rounded
                            : Icons.screen_share_rounded,
                        tooltip: p.isScreenSharing
                            ? 'Stop Screen Share'
                            : 'Share Screen / Window',
                        isActive: p.isScreenSharing,
                        activeColor: cs.primary,
                        onTap: () async {
                          await p.toggleScreenShare();
                          if (context.mounted) _showMediaErrorIfAny(context);
                        },
                      ),
                      const SizedBox(width: 4),
                      // Real Whiteboard Source Toggle
                      _dockIconBtn(
                        icon: Icons.draw_rounded,
                        tooltip: showWhiteboard
                            ? 'Switch Back to Camera'
                            : 'Open Live Whiteboard',
                        isActive: showWhiteboard,
                        activeColor: cs.primary,
                        onTap: () {
                          if (showWhiteboard) {
                            p.setSourceMode(
                                p.isScreenSharing ? 'screen' : 'camera');
                          } else {
                            p.setSourceMode(p.isCamOn
                                ? 'camera_whiteboard'
                                : 'whiteboard');
                          }
                        },
                      ),
                      const SizedBox(width: 8),
                      // Source Mode Selector Chips (Desktop/Tablet)
                      if (!isCompact)
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _sourceChip(cs, 'Cam', 'camera', srcMode),
                                _sourceChip(cs, 'Screen', 'screen', srcMode),
                                _sourceChip(
                                    cs, 'Whiteboard', 'whiteboard', srcMode),
                                _sourceChip(cs, 'Board + Cam',
                                    'camera_whiteboard', srcMode),
                                _sourceChip(cs, 'Screen + Cam',
                                    'screen_camera', srcMode),
                              ],
                            ),
                          ),
                        )
                      else
                        const Spacer(),
                      if (widget.onLikeTap != null)
                        InkWell(
                          onTap: widget.onLikeTap,
                          borderRadius: BorderRadius.circular(14),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(14),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.thumb_up_alt_outlined,
                                    color: Color(0xFFFBBF24), size: 13),
                                const SizedBox(width: 4),
                                Text(
                                  '${b?.likesCount ?? 0}',
                                  style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600),
                                ),
                              ],
                            ),
                          ),
                        ),
                      IconButton(
                        onPressed: () => setState(
                            () => _showStageOverlay = !_showStageOverlay),
                        icon: Icon(
                          _showStageOverlay
                              ? Icons.subtitles_outlined
                              : Icons.subtitles_off_outlined,
                          color: Colors.white,
                          size: 18,
                        ),
                        tooltip: 'Toggle Host Overlay',
                        constraints: const BoxConstraints(),
                        padding: const EdgeInsets.all(5),
                      ),
                      if (widget.onQualitySelected != null)
                        PopupMenuButton<String>(
                          tooltip: 'Change Stream Quality',
                          padding: const EdgeInsets.all(5),
                          icon: const Icon(Icons.settings_outlined,
                              color: Colors.white, size: 18),
                          onSelected: widget.onQualitySelected,
                          itemBuilder: (_) => const [
                            PopupMenuItem(
                                value: '1080p (Full HD)',
                                child: Text('1080p (Full HD)')),
                            PopupMenuItem(
                                value: '720p (HD)', child: Text('720p (HD)')),
                            PopupMenuItem(
                                value: '480p (SD)', child: Text('480p (SD)')),
                            PopupMenuItem(
                                value: '4K (Ultra HD)',
                                child: Text('4K (Ultra HD)')),
                          ],
                        ),
                      if (widget.onFullscreenTap != null)
                        IconButton(
                          onPressed: widget.onFullscreenTap,
                          icon: Icon(
                            widget.isFullscreenView
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            color: Colors.white,
                            size: 20,
                          ),
                          tooltip: widget.isFullscreenView
                              ? 'Exit Full Screen'
                              : 'Full Screen Studio',
                          constraints: const BoxConstraints(),
                          padding: const EdgeInsets.all(5),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildCameraStage(
    BuildContext context,
    ColorScheme cs,
    lk.VideoTrack? camTrack,
    String title,
    LiveBroadcastItem? b,
    bool isOfflineMeeting,
    bool isCompact,
  ) {
    if (camTrack != null) {
      return lk.VideoTrackRenderer(
        camTrack,
        fit: lk.VideoViewFit.cover,
        mirrorMode: lk.VideoViewMirrorMode.mirror,
      );
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            const Color(0xFF0F172A),
            Color.lerp(const Color(0xFF0F172A), cs.primary, 0.28) ??
                const Color(0xFF1E1B4B),
            const Color(0xFF1E293B),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 44, 20, 56),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: cs.primary.withValues(alpha: 0.22),
                  shape: BoxShape.circle,
                  border:
                      Border.all(color: cs.primary.withValues(alpha: 0.55)),
                ),
                child: Icon(
                  isOfflineMeeting
                      ? Icons.meeting_room_rounded
                      : Icons.sensors_rounded,
                  color: Colors.white,
                  size: isCompact ? 26 : 32,
                ),
              ),
              const SizedBox(height: 10),
              Text(
                title,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isCompact ? 15 : 19,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                isOfflineMeeting
                    ? 'Offline / Classroom Stream ready — start Camera, Screen Share, or Whiteboard below'
                    : 'Camera is off — activate a live source to stream to class viewers & relays',
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Color(0xFFCBD5E1),
                  fontSize: 12,
                ),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.center,
                children: [
                  ElevatedButton.icon(
                    onPressed: () async {
                      await widget.provider.toggleCamera(forceOn: true);
                      if (context.mounted) _showMediaErrorIfAny(context);
                    },
                    icon: const Icon(Icons.videocam_rounded, size: 16),
                    label: const Text('Start Camera'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      await widget.provider.setSourceMode('screen');
                      if (context.mounted) _showMediaErrorIfAny(context);
                    },
                    icon: const Icon(Icons.screen_share_rounded, size: 16),
                    label: const Text('Share Screen'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.35)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                    ),
                  ),
                  OutlinedButton.icon(
                    onPressed: () =>
                        widget.provider.setSourceMode('whiteboard'),
                    icon: const Icon(Icons.draw_rounded, size: 16),
                    label: const Text('Open Whiteboard'),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.white,
                      side: BorderSide(
                          color: Colors.white.withValues(alpha: 0.35)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 9),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildScreenShareStage(
    BuildContext context,
    ColorScheme cs,
    lk.VideoTrack? screenTrack,
    bool isCompact,
  ) {
    if (screenTrack != null) {
      return Container(
        color: Colors.black,
        padding: const EdgeInsets.only(bottom: 44),
        child: lk.VideoTrackRenderer(
          screenTrack,
          fit: lk.VideoViewFit.contain,
        ),
      );
    }

    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.fromLTRB(20, 48, 20, 56),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.present_to_all_rounded,
                color: cs.primaryContainer, size: isCompact ? 38 : 48),
            const SizedBox(height: 10),
            const Text(
              'Screen Share Stage',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 16,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Share your presentation slides, browser tab, PDF, or entire display live.',
              textAlign: TextAlign.center,
              style: TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
            ),
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () async {
                await widget.provider.toggleScreenShare(forceOn: true);
                if (context.mounted) _showMediaErrorIfAny(context);
              },
              icon: const Icon(Icons.screen_share_rounded, size: 17),
              label: const Text('Select Screen / Window to Share'),
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildInteractiveWhiteboardStage(ColorScheme cs, bool isCompact) {
    final boardTheme = widget.provider.whiteboardBoardTheme;
    final isLightBoard = boardTheme == 'light' || boardTheme == 'grid';
    final bgColor = boardTheme == 'light'
        ? Colors.white
        : (boardTheme == 'grid'
            ? const Color(0xFFF8FAFC)
            : const Color(0xFF0F172A));

    return Stack(
      children: [
        // Interactive Canvas (offset cleanly above bottom transport bar)
        Positioned.fill(
          top: 44,
          bottom: 48,
          child: Container(
            margin: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isLightBoard
                    ? cs.outlineVariant
                    : Colors.white.withValues(alpha: 0.14),
              ),
            ),
            clipBehavior: Clip.antiAlias,
            child: LayoutBuilder(
              builder: (context, canvasBox) {
                return GestureDetector(
                  onPanStart: (details) {
                    if (canvasBox.maxWidth <= 0 || canvasBox.maxHeight <= 0) {
                      return;
                    }
                    final nx = (details.localPosition.dx / canvasBox.maxWidth)
                        .clamp(0.0, 1.0);
                    final ny = (details.localPosition.dy / canvasBox.maxHeight)
                        .clamp(0.0, 1.0);
                    final effectiveColor = _wbTool == 'eraser'
                        ? bgColor
                        : (_wbTool == 'highlighter'
                            ? _wbColor.withValues(alpha: 0.4)
                            : (_wbColor == Colors.white && isLightBoard
                                ? const Color(0xFF0F172A)
                                : _wbColor));
                    setState(() {
                      _activeStroke = StudioWhiteboardStroke(
                        id: 's_${DateTime.now().microsecondsSinceEpoch}',
                        tool: _wbTool,
                        colorValue: effectiveColor.toARGB32(),
                        strokeWidth: _wbTool == 'highlighter'
                            ? 14.0
                            : (_wbTool == 'eraser' ? 18.0 : _wbWidth),
                        points: [StudioWhiteboardPoint(nx, ny)],
                      );
                    });
                  },
                  onPanUpdate: (details) {
                    if (_activeStroke == null ||
                        canvasBox.maxWidth <= 0 ||
                        canvasBox.maxHeight <= 0) {
                      return;
                    }
                    final nx = (details.localPosition.dx / canvasBox.maxWidth)
                        .clamp(0.0, 1.0);
                    final ny = (details.localPosition.dy / canvasBox.maxHeight)
                        .clamp(0.0, 1.0);
                    setState(() {
                      _activeStroke = _activeStroke!.copyWith(
                        points: [
                          ..._activeStroke!.points,
                          StudioWhiteboardPoint(nx, ny),
                        ],
                      );
                    });
                    widget.provider.previewWhiteboardStroke(_activeStroke);
                  },
                  onPanEnd: (_) {
                    if (_activeStroke != null) {
                      widget.provider.addWhiteboardStroke(_activeStroke!);
                      setState(() => _activeStroke = null);
                    }
                  },
                  child: CustomPaint(
                    painter: _StudioWhiteboardPainter(
                      strokes: widget.provider.whiteboardStrokes,
                      activeStroke: _activeStroke,
                      boardTheme: boardTheme,
                    ),
                    size: Size(canvasBox.maxWidth, canvasBox.maxHeight),
                  ),
                );
              },
            ),
          ),
        ),

        // Floating Compact Whiteboard Toolbar (left edge inside stage)
        Positioned(
          top: 52,
          left: 18,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
            decoration: BoxDecoration(
              color: (isLightBoard ? Colors.white : const Color(0xFF1E293B))
                  .withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isLightBoard
                    ? cs.outlineVariant
                    : Colors.white.withValues(alpha: 0.16),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.14),
                  blurRadius: 8,
                ),
              ],
            ),
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _wbToolBtn(cs, isLightBoard, Icons.edit_rounded, 'pen', 'Pen'),
                  _wbToolBtn(cs, isLightBoard, Icons.brush_rounded,
                      'highlighter', 'Highlighter'),
                  _wbToolBtn(
                      cs, isLightBoard, Icons.horizontal_rule_rounded, 'line', 'Line'),
                  _wbToolBtn(
                      cs, isLightBoard, Icons.crop_square_rounded, 'rect', 'Box'),
                  _wbToolBtn(cs, isLightBoard, Icons.auto_fix_normal_rounded,
                      'eraser', 'Eraser'),
                  const SizedBox(width: 6),
                  ...[
                    isLightBoard ? const Color(0xFF0F172A) : Colors.white,
                    cs.primary,
                    const Color(0xFF2563EB),
                    const Color(0xFFE11D48),
                    const Color(0xFF16A34A),
                    const Color(0xFFF59E0B),
                  ].map((c) {
                    final selected = _wbColor.toARGB32() == c.toARGB32();
                    return GestureDetector(
                      onTap: () => setState(() {
                        _wbColor = c;
                        if (_wbTool == 'eraser') _wbTool = 'pen';
                      }),
                      child: Container(
                        width: 15,
                        height: 15,
                        margin: const EdgeInsets.symmetric(horizontal: 3),
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: selected ? cs.primary : Colors.grey.shade400,
                            width: selected ? 2.2 : 1,
                          ),
                        ),
                      ),
                    );
                  }),
                  const SizedBox(width: 6),
                  // Board surface toggle (Chalkboard / Whiteboard / Grid)
                  InkWell(
                    onTap: () {
                      final next = boardTheme == 'chalkboard'
                          ? 'light'
                          : (boardTheme == 'light' ? 'grid' : 'chalkboard');
                      widget.provider.setWhiteboardTheme(next);
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 3),
                      child: Icon(
                        boardTheme == 'grid'
                            ? Icons.grid_4x4_rounded
                            : (boardTheme == 'light'
                                ? Icons.light_mode_outlined
                                : Icons.dark_mode_outlined),
                        size: 16,
                        color: isLightBoard ? cs.onSurface : Colors.white,
                      ),
                    ),
                  ),
                  InkWell(
                    onTap: widget.provider.undoWhiteboardStroke,
                    borderRadius: BorderRadius.circular(6),
                    child: Padding(
                      padding: const EdgeInsets.all(4),
                      child: Icon(Icons.undo_rounded,
                          size: 16,
                          color: isLightBoard ? cs.onSurface : Colors.white),
                    ),
                  ),
                  InkWell(
                    onTap: widget.provider.clearWhiteboardStrokes,
                    borderRadius: BorderRadius.circular(6),
                    child: const Padding(
                      padding: EdgeInsets.all(4),
                      child: Icon(Icons.delete_outline_rounded,
                          size: 16, color: Color(0xFFEF4444)),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _wbToolBtn(
    ColorScheme cs,
    bool isLightBoard,
    IconData icon,
    String toolKey,
    String tooltip,
  ) {
    final active = _wbTool == toolKey;
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () => setState(() => _wbTool = toolKey),
        borderRadius: BorderRadius.circular(6),
        child: Container(
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: active ? cs.primary : Colors.transparent,
            borderRadius: BorderRadius.circular(6),
          ),
          child: Icon(
            icon,
            size: 15,
            color: active
                ? cs.onPrimary
                : (isLightBoard ? cs.onSurface : Colors.white70),
          ),
        ),
      ),
    );
  }

  Widget _dockIconBtn({
    required IconData icon,
    required String tooltip,
    required bool isActive,
    required Color activeColor,
    VoidCallback? onTap,
  }) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            color: isActive ? activeColor : Colors.white.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: Colors.white, size: 17),
        ),
      ),
    );
  }

  Widget _sourceChip(
      ColorScheme cs, String label, String modeKey, String currentMode) {
    final selected = currentMode == modeKey;
    return Padding(
      padding: const EdgeInsets.only(right: 5),
      child: InkWell(
        onTap: () => widget.provider.setSourceMode(modeKey),
        borderRadius: BorderRadius.circular(14),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
          decoration: BoxDecoration(
            color: selected
                ? cs.primary
                : Colors.white.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: selected
                  ? cs.primary
                  : Colors.white.withValues(alpha: 0.18),
            ),
          ),
          child: Text(
            label,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 10.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}

class _StudioWhiteboardPainter extends CustomPainter {
  final List<StudioWhiteboardStroke> strokes;
  final StudioWhiteboardStroke? activeStroke;
  final String boardTheme;

  _StudioWhiteboardPainter({
    required this.strokes,
    this.activeStroke,
    required this.boardTheme,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (boardTheme == 'grid') {
      final gridPaint = Paint()
        ..color = const Color(0xFFE2E8F0)
        ..strokeWidth = 0.8;
      const step = 28.0;
      for (double x = 0; x < size.width; x += step) {
        canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
      }
      for (double y = 0; y < size.height; y += step) {
        canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      }
    }

    for (final s in strokes) {
      _drawStroke(canvas, size, s);
    }
    if (activeStroke != null) {
      _drawStroke(canvas, size, activeStroke!);
    }
  }

  void _drawStroke(Canvas canvas, Size size, StudioWhiteboardStroke s) {
    if (s.points.isEmpty) return;
    final paint = Paint()
      ..color = Color(s.colorValue)
      ..strokeWidth = s.strokeWidth
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..style = PaintingStyle.stroke;

    if (s.tool == 'line' && s.points.length >= 2) {
      final p0 = Offset(
          s.points.first.x * size.width, s.points.first.y * size.height);
      final p1 = Offset(
          s.points.last.x * size.width, s.points.last.y * size.height);
      canvas.drawLine(p0, p1, paint);
      return;
    }

    if (s.tool == 'rect' && s.points.length >= 2) {
      final p0 = Offset(
          s.points.first.x * size.width, s.points.first.y * size.height);
      final p1 = Offset(
          s.points.last.x * size.width, s.points.last.y * size.height);
      canvas.drawRect(Rect.fromPoints(p0, p1), paint);
      return;
    }

    if (s.points.length == 1) {
      final p = Offset(
          s.points.first.x * size.width, s.points.first.y * size.height);
      canvas.drawCircle(p, s.strokeWidth / 2, paint..style = PaintingStyle.fill);
      return;
    }

    final path = Path()
      ..moveTo(s.points.first.x * size.width, s.points.first.y * size.height);
    for (int i = 1; i < s.points.length; i++) {
      path.lineTo(s.points[i].x * size.width, s.points[i].y * size.height);
    }
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant _StudioWhiteboardPainter oldDelegate) => true;
}
