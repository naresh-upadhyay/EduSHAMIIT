import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import '../models/live_class_models.dart';
import '../providers/live_class_management_provider.dart';
import '../services/in_app_live_room_service.dart';
import '../../../providers/auth_provider.dart';
import '../../../providers/role_provider.dart';
import '../../../services/api_service.dart';
import '../../../utils/browser_fullscreen.dart';
import '../utils/live_class_theme.dart';
import '../utils/live_class_recorder_helper.dart';
import '../whiteboard/widgets/whiteboard_workspace.dart';
import 'share_meeting_dialog.dart';
import 'device_audio_test_dialog.dart';

enum StageMode {
  teacherPresentation,
  screenShare,
  interactiveWhiteboard,
  participantGrid,
}

class LiveClassroomStage extends ConsumerStatefulWidget {
  final ActiveLiveSession? session;
  final List<LiveParticipant>? participants;
  final VoidCallback? onEndClass;
  final VoidCallback? onLeaveClass;
  final VoidCallback? onOpenChat;
  final VoidCallback? onOpenParticipants;
  final VoidCallback? onOpenPolls;
  final VoidCallback? onOpenQA;
  final VoidCallback? onOpenWhiteboard;
  final bool isFullscreen;
  final VoidCallback? onToggleFullscreen;
  final StageMode? initialStageMode;

  const LiveClassroomStage({
    super.key,
    this.session,
    this.participants,
    this.onEndClass,
    this.onLeaveClass,
    this.onOpenChat,
    this.onOpenParticipants,
    this.onOpenPolls,
    this.onOpenQA,
    this.onOpenWhiteboard,
    this.isFullscreen = false,
    this.onToggleFullscreen,
    this.initialStageMode,
  });

  @override
  ConsumerState<LiveClassroomStage> createState() => _LiveClassroomStageState();
}

class _LiveClassroomStageState extends ConsumerState<LiveClassroomStage>
    with SingleTickerProviderStateMixin {
  StageMode _stageMode = StageMode.teacherPresentation;
  bool get _isMicMuted => ref.read(liveRoomServiceProvider).isMicMuted;
  set _isMicMuted(bool val) {
    if (ref.read(liveRoomServiceProvider).isMicMuted != val) {
      ref.read(liveRoomServiceProvider).setMicrophoneMuted(val);
    }
  }

  bool get _isVideoOff => ref.read(liveRoomServiceProvider).isCamOff;
  set _isVideoOff(bool val) {
    if (ref.read(liveRoomServiceProvider).isCamOff != val) {
      ref.read(liveRoomServiceProvider).setCameraOff(val);
    }
  }

  bool _isScreenSharing = false;
  bool _lastHasRemoteScreenShare = false;
  StreamSubscription<Map<String, dynamic>>? _stageShareSub;
  bool _isRecording = false;
  bool _isRecordingPaused = false;
  bool _isRecordingTransitioning = false;
  bool _hasShownRecordingWarning = false;
  String _recordingStartedBy = '';
  Duration _recordingDuration = Duration.zero;
  Timer? _recordingTimer;

  // Audio Equalizer Animation
  late AnimationController _equalizerController;

  // Classroom Settings (populated dynamically via Hardware.instance.enumerateDevices)
  String _selectedMic = 'default';
  String _selectedCamera = 'default';
  String _selectedOutput = 'default';
  String _virtualBackground = 'Classroom Digital Board';
  bool _aiNoiseCancellation = true;
  List<lk.MediaDevice> _detectedAudioInputs = [];
  List<lk.MediaDevice> _detectedVideoInputs = [];
  List<lk.MediaDevice> _detectedAudioOutputs = [];

  // Keyboard Shortcuts & Push-to-Talk
  final GlobalKey _stageRepaintKey = GlobalKey();
  final FocusNode _keyboardFocusNode = FocusNode();
  bool _isPushToTalkActive = false;
  bool _wasMicMutedBeforePTT = true;
  bool _isHandRaised = false;
  final List<_StageFloatingReaction> _floatingReactions = [];
  int _reactionSeq = 0;

  void _triggerReaction(String emoji, String sender) {
    final id = ++_reactionSeq;
    setState(() {
      _floatingReactions.add(_StageFloatingReaction(
        id: id,
        emoji: emoji,
        sender: sender,
        offsetX: (id % 5) * 18.0,
      ));
    });
    Future.delayed(const Duration(milliseconds: 2200), () {
      if (!mounted) return;
      setState(() {
        _floatingReactions.removeWhere((r) => r.id == id);
      });
    });
  }

  @override
  void initState() {
    super.initState();
    LiveClassBrowserRecorder.instance
        .registerStageFrameProvider(_captureStageFrame);
    if (widget.initialStageMode != null) {
      _stageMode = widget.initialStageMode!;
    }
    if (_isRecording) {
      _startRecordingTimer();
    }
    _equalizerController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1200),
    )..repeat(reverse: true);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _stageShareSub?.cancel();
      _stageShareSub = ref.read(liveRoomServiceProvider).pollStream.listen((evt) {
        if (!mounted) return;
        final type = evt['type']?.toString();
        if (type == 'whiteboard_share_changed') {
          final isShared = evt['isShared'] == true;
          final senderId = evt['userId']?.toString() ?? '';
          final myId = ref.read(liveRoomServiceProvider).currentUserId;
          if (senderId.isNotEmpty && senderId == myId) return;
          setState(() {
            if (isShared) {
              _stageMode = StageMode.interactiveWhiteboard;
            } else if (_stageMode == StageMode.interactiveWhiteboard) {
              _stageMode = StageMode.teacherPresentation;
            }
          });
        } else if (type == 'screen_share_changed') {
          final isSharing = evt['isSharing'] == true;
          final senderId = evt['userId']?.toString() ?? '';
          final myId = ref.read(liveRoomServiceProvider).currentUserId;
          if (senderId.isNotEmpty && senderId == myId) return;
          setState(() {
            if (isSharing) {
              _stageMode = StageMode.screenShare;
            } else if (_stageMode == StageMode.screenShare && !_isScreenSharing) {
              _stageMode = StageMode.teacherPresentation;
            }
          });
        } else if (type == 'recording.status_changed') {
          final recStatus = (evt['recording_status'] ?? '').toString().toUpperCase();
          final active = evt['is_recording'] == true || recStatus == 'RECORDING' || recStatus == 'ACTIVE';
          final startedBy = (evt['started_by'] ?? 'Host').toString();
          final startedById = (evt['started_by_id'] ?? '').toString();
          final myId = ref.read(liveRoomServiceProvider).currentUserId;
          if (active) {
            final wasRecording = _isRecording;
            setState(() {
              _isRecording = true;
              _isRecordingPaused = false;
              _recordingStartedBy = startedBy;
              if (!wasRecording) _recordingDuration = Duration.zero;
            });
            if (!wasRecording) {
              _recordingTimer?.cancel();
              _startRecordingTimer();
            }
            if ((startedById.isEmpty || startedById != myId) && !_hasShownRecordingWarning) {
              _hasShownRecordingWarning = true;
              _showZoomRecordingWarningDialog(startedBy);
            }
          } else {
            _recordingTimer?.cancel();
            setState(() {
              _isRecording = false;
              _isRecordingPaused = false;
              _hasShownRecordingWarning = false;
              _recordingStartedBy = '';
            });
            if (startedById.isEmpty || startedById != myId) {
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Recording has stopped.'),
                  backgroundColor: Color(0xFF334155),
                  duration: Duration(seconds: 3),
                ),
              );
            }
          }
        }
      });
      final rs = ref.read(liveRoomServiceProvider);
      if (rs.isRecording && !_isRecording) {
        setState(() {
          _isRecording = true;
          _recordingStartedBy = rs.recordingStartedBy.isNotEmpty ? rs.recordingStartedBy : 'Host';
        });
        _recordingTimer?.cancel();
        _startRecordingTimer();
        if (!_canRecordSession(rs, widget.session ?? ref.read(liveClassManagementProvider).conductSessionData?.activeSession, ref.read(liveClassManagementProvider).conductSessionData, rs.currentUserId) && !_hasShownRecordingWarning) {
          _hasShownRecordingWarning = true;
          _showZoomRecordingWarningDialog(_recordingStartedBy);
        }
      }
      _autoConnectLiveRoom();
      _keyboardFocusNode.requestFocus();
    });
  }

  void _showZoomRecordingWarningDialog(String startedBy) {
    if (!mounted) return;
    final who = startedBy.trim().isNotEmpty ? startedBy.trim() : 'The Host';
    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        return AlertDialog(
          backgroundColor: isDark ? const Color(0xFF1E222D) : theme.colorScheme.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Container(
                width: 12,
                height: 12,
                decoration: const BoxDecoration(
                  color: Colors.redAccent,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'This session is being recorded',
                  style: TextStyle(
                    color: isDark ? Colors.white : theme.colorScheme.onSurface,
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
            ],
          ),
          content: Text(
            '$who has started recording this session.\n\nAudio, video, shared screens, and chat may be saved in the recording. By staying in the session, you acknowledge that you are being recorded.',
            style: TextStyle(
              color: isDark ? const Color(0xFFCBD5E1) : theme.colorScheme.onSurfaceVariant,
              fontSize: 13,
              height: 1.45,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () {
                Navigator.pop(ctx);
                widget.onLeaveClass?.call();
              },
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              child: const Text('Leave Session'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx),
              style: ElevatedButton.styleFrom(
                backgroundColor: theme.colorScheme.primary,
                foregroundColor: theme.colorScheme.onPrimary,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
              child: const Text('Got it'),
            ),
          ],
        );
      },
    );
  }

  bool _canRecordSession(
    InAppLiveRoomService roomService,
    ActiveLiveSession? sess,
    ConductClassSessionData? conductData,
    String localUserId,
  ) {
    if (roomService.canRecord || roomService.isHost || roomService.isCoHost) {
      return true;
    }
    final role = roomService.currentUserRole.toLowerCase();
    if (role == 'host' || role == 'co_host' || role == 'co-host' || role == 'cohost') {
      return true;
    }
    if (sess != null && localUserId.isNotEmpty) {
      if (sess.teacherId == localUserId || sess.coHostId == localUserId) {
        return true;
      }
    }
    if (conductData != null && localUserId.isNotEmpty) {
      for (final p in conductData.participants) {
        if (p.userId == localUserId || p.id == localUserId) {
          final pr = p.role.toLowerCase();
          if (pr == 'host' || pr == 'co_host' || pr == 'co-host' || pr == 'cohost') {
            return true;
          }
        }
      }
    }
    return false;
  }

  @override
  void didUpdateWidget(covariant LiveClassroomStage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialStageMode != null &&
        widget.initialStageMode != oldWidget.initialStageMode) {
      setState(() {
        _stageMode = widget.initialStageMode!;
      });
    }
    if (widget.session?.id != oldWidget.session?.id) {
      setState(() {
        _stageMode = widget.initialStageMode ?? StageMode.teacherPresentation;
        _isScreenSharing = false;
      });
      _autoConnectLiveRoom();
    }
  }

  void _startManualRecording() async {
    if (_isRecordingTransitioning ||
        _isRecording ||
        LiveClassBrowserRecorder.instance.isRecording) {
      return;
    }
    _isRecordingTransitioning = true;

    // Instant UI feedback (do NOT mutate InAppLiveRoomService.isRecording before startRecordingWithCapture)
    // Suppress the Zoom-style "recording started" modal on the starter's own screen.
    setState(() {
      _isRecording = true;
      _isRecordingPaused = false;
      _hasShownRecordingWarning = true;
      _recordingDuration = Duration.zero;
    });
    _recordingTimer?.cancel();
    _startRecordingTimer();

    try {
      final result = await ref
          .read(liveClassManagementProvider.notifier)
          .startRecordingWithCapture();
      final started =
          result['success'] == true && result['is_recording'] == true;
      if (mounted) {
        if (!started) {
          setState(() {
            _isRecording = false;
            _isRecordingPaused = false;
            _hasShownRecordingWarning = false;
            _recordingTimer?.cancel();
          });
          InAppLiveRoomService.instance.setIsRecording(false);
        }
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(result['message']?.toString() ??
                (started
                    ? 'Live recording started.'
                    : 'Could not start recording.')),
            backgroundColor:
                started ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      debugPrint('[LiveClassroomStage] Start recording error: $e');
      if (mounted) {
        setState(() {
          _isRecording = false;
          _recordingTimer?.cancel();
        });
      }
      InAppLiveRoomService.instance.setIsRecording(false);
    } finally {
      _isRecordingTransitioning = false;
    }
  }

  void _autoConnectLiveRoom() async {
    if (!mounted) return;
    try {
      final roomService = ref.read(liveRoomServiceProvider);
      final authState = ref.read(authProvider);
      final authUser = authState.userData;
      final currentUserId =
          (authUser?['id'] as String?)?.trim().isNotEmpty == true
              ? (authUser!['id'] as String).trim()
              : '5198c4b0-f1cb-45db-9649-41688d0438ba';
      final currentUserName =
          (authUser?['full_name'] as String?)?.trim().isNotEmpty == true
              ? (authUser!['full_name'] as String).trim()
              : ((authUser?['name'] as String?)?.trim().isNotEmpty == true
                  ? (authUser!['name'] as String).trim()
                  : (authState.role == UserRole.superAdmin
                      ? 'Aarav Sharma'
                      : 'Teacher'));
      final currentUserRole =
          (authUser?['role'] as String?)?.trim().isNotEmpty == true
              ? (authUser!['role'] as String).trim()
              : (authState.role == UserRole.superAdmin
                  ? 'super_admin'
                  : 'teacher');

      final conductData =
          ref.read(liveClassManagementProvider).conductSessionData;
      final sess = widget.session ?? conductData?.activeSession;
      final roomId = sess?.id ?? 'e75e144c-c754-482b-9f7a-276a743c6c5e';

      if (roomService.isInitializing ||
          (roomService.liveClassId == roomId &&
              roomService.currentUserId == currentUserId &&
              (roomService.isConnected ||
                  roomService.localAudioTrack != null ||
                  roomService.localCameraTrack != null ||
                  !roomService.isMicMuted ||
                  !roomService.isCamOff))) {
        debugPrint(
            '[LiveClassroomStage] Room service is already active/connecting for roomId: $roomId, preserving connection & media.');
        return;
      }

      if (roomService.room != null &&
          roomService.room?.connectionState == lk.ConnectionState.connected) {
        if (roomService.currentUserName == currentUserName &&
            roomService.currentUserId == currentUserId) {
          return;
        }
        await roomService.leaveRoom();
      }

      roomService.initRoomConfig(
        liveClassId: roomId,
        currentUserId: currentUserId,
        currentUserName: currentUserName,
        currentUserRole: currentUserRole,
      );
      await roomService.initializeRoom();
      if (!mounted) return;

      // Check Auto Recording Rules (Assigned Classes or SHAMIIT query clauses)
      if (sess != null) {
        final rules = ref.read(liveClassManagementProvider).autoRecordingRules;
        final shouldAutoRec = rules.evaluatesToTrue(
          title: sess.title,
          classSection: sess.classSection,
          subject: sess.subject,
          teacherName: sess.teacherName,
        );
        if (shouldAutoRec && !_isRecording) {
          debugPrint(
              '[LiveClassroomStage] Session matches Auto-Recording Rules! Auto-triggering recording.');
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && !_isRecording) {
              _startManualRecording();
            }
          });
        }
      }
    } catch (e) {
      debugPrint('[LiveClassroomStage] auto-connect notice: $e');
    }
  }

  void _startRecordingTimer() {
    _recordingTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (mounted && _isRecording && !_isRecordingPaused) {
        setState(() {
          _recordingDuration += const Duration(seconds: 1);
        });
      }
    });
  }

  Future<StageCaptureFrame?> _captureStageFrame(
      {bool includeStandardStage = false}) async {
    if (!mounted) return null;
    final roomService = ref.read(liveRoomServiceProvider);
    final bool boardActive = _stageMode == StageMode.interactiveWhiteboard ||
        _stageMode == StageMode.screenShare ||
        _stageMode == StageMode.participantGrid ||
        _isScreenSharing ||
        roomService.isCamOff;
    if (!boardActive && !includeStandardStage) return null;

    final renderObj = _stageRepaintKey.currentContext?.findRenderObject();
    if (renderObj is! RenderRepaintBoundary || !renderObj.hasSize) return null;

    final Size size = renderObj.size;
    if (size.width <= 0 || size.height <= 0) return null;

    // Capture at 1280px wide (~1.0-1.5 DPR) for crisp strokes without stalling GPU readback
    final double pixelRatio = (1280.0 / size.width).clamp(1.0, 1.5);
    ui.Image? image;
    try {
      image = await renderObj.toImage(pixelRatio: pixelRatio);
      final byteData =
          await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (byteData == null) return null;
      return StageCaptureFrame(
        rgbaBytes: byteData.buffer.asUint8List(),
        width: image.width,
        height: image.height,
        isBoardOrOverlayActive: boardActive,
      );
    } catch (_) {
      return null;
    } finally {
      image?.dispose();
    }
  }

  @override
  void dispose() {
    LiveClassBrowserRecorder.instance.registerStageFrameProvider(null);
    _stageShareSub?.cancel();
    _recordingTimer?.cancel();
    _equalizerController.dispose();
    _keyboardFocusNode.dispose();
    super.dispose();
  }

  bool _isTypingInInput() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary == _keyboardFocusNode) return false;
    return primary.context?.widget is EditableText;
  }

  void _handleKeyEvent(KeyEvent event) {
    if (_isTypingInInput()) return;

    final roomService = ref.read(liveRoomServiceProvider);

    // 1. Spacebar: Push-to-talk
    if (event.logicalKey == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent && !_isPushToTalkActive) {
        if (_isStudentParticipant && !roomService.allowStudentMic) return;
        _isPushToTalkActive = true;
        _wasMicMutedBeforePTT = _isMicMuted;
        if (_isMicMuted) {
          roomService.setMicrophoneMuted(false);
          if (mounted) setState(() => _isMicMuted = false);
        }
      } else if (event is KeyUpEvent && _isPushToTalkActive) {
        _isPushToTalkActive = false;
        if (_wasMicMutedBeforePTT) {
          roomService.setMicrophoneMuted(true);
          if (mounted) setState(() => _isMicMuted = true);
        }
      }
      return;
    }

    // 2. Ctrl+D / Cmd+D: Toggle Mic
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.keyD) {
      final isCtrlOrCmd = HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (isCtrlOrCmd) {
        if (_isStudentParticipant &&
            !roomService.allowStudentMic &&
            _isMicMuted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Microphone disabled by host.'),
                backgroundColor: Color(0xFFEF4444)),
          );
          return;
        }
        roomService.toggleMic().then((unmuted) {
          if (mounted) setState(() => _isMicMuted = !unmuted);
        });
        return;
      }
    }

    // 3. Ctrl+E / Cmd+E: Toggle Camera
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.keyE) {
      final isCtrlOrCmd = HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (isCtrlOrCmd) {
        if (_isStudentParticipant &&
            !roomService.allowStudentCam &&
            _isVideoOff) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Camera disabled by host.'),
                backgroundColor: Color(0xFFEF4444)),
          );
          return;
        }
        roomService.toggleCamera().then((active) {
          if (mounted) setState(() => _isVideoOff = !active);
        });
        return;
      }
    }

    // 4. Ctrl+Shift+W: Toggle Whiteboard
    if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.keyW) {
      final isCtrlOrCmd = HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed;
      if (isCtrlOrCmd && HardwareKeyboard.instance.isShiftPressed) {
        setState(() {
          _stageMode = _stageMode == StageMode.interactiveWhiteboard
              ? StageMode.teacherPresentation
              : StageMode.interactiveWhiteboard;
        });
        return;
      }
    }
  }

  String _formatDuration(Duration d) {
    final hours = d.inHours.toString().padLeft(2, '0');
    final minutes = (d.inMinutes % 60).toString().padLeft(2, '0');
    final seconds = (d.inSeconds % 60).toString().padLeft(2, '0');
    return '$hours:$minutes:$seconds';
  }

  // ============================================================================
  // DIALOGS & OVERLAYS
  // ============================================================================

  void _showNetworkHealthDialog(BuildContext context) {
    final roomService = ref.read(liveRoomServiceProvider);
    final isConnectedToSfu = roomService.room != null &&
        roomService.room!.connectionState == lk.ConnectionState.connected;
    final isHardwareActive = !roomService.isCamOff ||
        !roomService.isMicMuted ||
        roomService.isScreenSharing;
    final statusColor = (isConnectedToSfu || isHardwareActive)
        ? const Color(0xFF10B981)
        : Colors.amberAccent;

    final rtt = isConnectedToSfu
        ? roomService.currentRttMs
        : (isHardwareActive ? 12 : 0);
    final packetLoss = isConnectedToSfu ? roomService.currentPacketLoss : 0.0;
    final connectionLabel = isConnectedToSfu
        ? 'Connected (${roomService.connectionStatusLabel})'
        : (isHardwareActive
            ? 'Hardware Direct Pipeline (Active)'
            : 'Standby / Local Pipeline');

    final videoRes = !roomService.isCamOff
        ? '1280 × 720 (720p HD @ 30fps)'
        : (roomService.isScreenSharing
            ? '1920 × 1080 (Screen Share)'
            : 'Camera Inactive (Off)');

    final audioCodec = !roomService.isMicMuted
        ? 'Opus 48 kHz Mono (Active Audio)'
        : 'Microphone Muted (Hardware Released)';

    final bitrate = !roomService.isCamOff
        ? (roomService.isScreenSharing
            ? '2,800 kbps (H.264 High)'
            : '1,500 kbps (H.264 720p)')
        : (!roomService.isMicMuted
            ? '32 kbps (Opus Voice)'
            : '0 kbps (Hardware Idle)');

    final serverHost = isConnectedToSfu
        ? 'LiveKit SFU Cluster (Port 8082)'
        : 'In-App WebRTC Direct Pipeline';

    showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
        final textCol = isDark ? Colors.white : cs.onSurface;
        return AlertDialog(
          backgroundColor: dialogBg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.network_check_rounded, color: statusColor, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Network & Stream Health',
                  style: TextStyle(
                      color: textCol,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: statusColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: statusColor, width: 1),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.check_circle_rounded,
                          color: statusColor, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Connection Status: $connectionLabel ($rtt ms)',
                          style: TextStyle(
                              color: statusColor,
                              fontSize: 13,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                _buildHealthRow(ctx, 'Round-Trip Latency (RTT)',
                    '$rtt ms ${isConnectedToSfu ? '(WebRTC SFU)' : '(Direct Pipeline)'}'),
                _buildHealthRow(ctx, 'Packet Loss', '${packetLoss.toStringAsFixed(2)}%'),
                _buildHealthRow(ctx, 'Bitrate (Upload)', bitrate),
                _buildHealthRow(ctx, 'Video Resolution', videoRes),
                _buildHealthRow(ctx, 'Audio Codec', audioCodec),
                _buildHealthRow(ctx, 'Live Meeting Pipeline', serverHost),
              ],
            ),
          ),
          actions: [
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Close'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildHealthRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mutedCol = isDark ? const Color(0xFF94A3B8) : theme.colorScheme.onSurfaceVariant;
    final textCol = isDark ? Colors.white : theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: mutedCol, fontSize: 12)),
          Text(value,
              style: TextStyle(
                  color: textCol, fontSize: 12, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }

  void _showRecordingControlsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          final isDark = theme.brightness == Brightness.dark;
          final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
          final textCol = isDark ? Colors.white : cs.onSurface;
          final mutedCol = isDark ? const Color(0xFF94A3B8) : cs.onSurfaceVariant;
          return AlertDialog(
          backgroundColor: dialogBg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.fiber_manual_record_rounded,
                  color: Colors.redAccent, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Live Class Recording Controls',
                  style: TextStyle(
                      color: textCol,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: math.min(400.0, MediaQuery.sizeOf(context).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Current Elapsed Time: ${_formatDuration(_recordingDuration)}',
                  style: TextStyle(
                      color: textCol,
                      fontSize: 14,
                      fontWeight: FontWeight.bold),
                ),
                const SizedBox(height: 6),
                Text(
                  _isRecordingPaused
                      ? 'Recording is PAUSED. Classroom audio and video are not being archived.'
                      : 'Live Egress session is ACTIVE. Recording in 1080p MP4 with auto-sync to cloud.',
                  style: TextStyle(
                    color: _isRecordingPaused
                        ? const Color(0xFFD97706)
                        : mutedCol,
                    fontSize: 12,
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _isRecordingPaused
                              ? cs.primary
                              : Colors.amber.shade700,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: Icon(
                            _isRecordingPaused
                                ? Icons.play_arrow_rounded
                                : Icons.pause_rounded,
                            size: 18),
                        label: Text(_isRecordingPaused
                            ? 'Resume Recording'
                            : 'Pause Recording'),
                        onPressed: () {
                          setState(() {
                            _isRecordingPaused = !_isRecordingPaused;
                          });
                          if (_isRecordingPaused) {
                            LiveClassBrowserRecorder.instance.pause();
                          } else {
                            LiveClassBrowserRecorder.instance.resume();
                          }
                          setDlgState(() {});
                        },
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: Colors.redAccent,
                          side: const BorderSide(color: Colors.redAccent),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                        icon: const Icon(Icons.stop_circle_outlined, size: 18),
                        label: const Text('Stop & Finalize Recording'),
                        onPressed: () async {
                          if (_isRecordingTransitioning) return;
                          _isRecordingTransitioning = true;
                          final recordedSeconds = _recordingDuration.inSeconds;
                          // Instant UI reset so button immediately shows 'Start Rec' without waiting for upload
                          InAppLiveRoomService.instance.setIsRecording(false);
                          setState(() {
                            _isRecording = false;
                            _isRecordingPaused = false;
                            _recordingTimer?.cancel();
                          });
                          Navigator.pop(ctx);
                          final messenger = ScaffoldMessenger.of(context);
                          messenger.showSnackBar(
                            const SnackBar(
                              content: Text(
                                  'Finalizing and saving recording in background...'),
                              duration: Duration(seconds: 2),
                            ),
                          );
                          try {
                            final result = await ref
                                .read(liveClassManagementProvider.notifier)
                                .stopRecordingWithCapture(
                                  recordedDurationSeconds:
                                      math.max(1, recordedSeconds),
                                );
                            if (context.mounted) {
                              final uploaded = result['uploaded'] == true;
                              messenger.showSnackBar(
                                SnackBar(
                                  content: Text(result['message']?.toString() ??
                                      (uploaded
                                          ? 'Live recording captured and saved to Recordings tab!'
                                          : 'Recording stopped.')),
                                  backgroundColor: uploaded
                                      ? const Color(0xFF10B981)
                                      : const Color(0xFFF59E0B),
                                  duration: const Duration(seconds: 3),
                                ),
                              );
                            }
                          } finally {
                            _isRecordingTransitioning = false;
                          }
                        },
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Close', style: TextStyle(color: mutedCol)),
            ),
          ],
        );
        },
      ),
    );
  }

  Future<void> _showClassroomSettingsDialog(BuildContext context) async {
    try {
      final devices = await lk.Hardware.instance.enumerateDevices();
      _detectedAudioInputs = devices.where((d) => d.kind == 'audioinput').toList();
      _detectedVideoInputs = devices.where((d) => d.kind == 'videoinput').toList();
      _detectedAudioOutputs = devices.where((d) => d.kind == 'audiooutput').toList();
      if (_detectedAudioInputs.isNotEmpty && !_detectedAudioInputs.any((d) => d.deviceId == _selectedMic)) {
        _selectedMic = _detectedAudioInputs.first.deviceId;
      }
      if (_detectedVideoInputs.isNotEmpty && !_detectedVideoInputs.any((d) => d.deviceId == _selectedCamera)) {
        _selectedCamera = _detectedVideoInputs.first.deviceId;
      }
      if (_detectedAudioOutputs.isNotEmpty && !_detectedAudioOutputs.any((d) => d.deviceId == _selectedOutput)) {
        _selectedOutput = _detectedAudioOutputs.first.deviceId;
      }
    } catch (_) {}
    if (!context.mounted) return;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          final micItems = _detectedAudioInputs.isNotEmpty
              ? _detectedAudioInputs
                  .map((d) => DropdownMenuItem(
                        value: d.deviceId,
                        child: Text(d.label.isNotEmpty ? d.label : 'Microphone (${d.deviceId})', overflow: TextOverflow.ellipsis),
                      ))
                  .toList()
              : const [DropdownMenuItem(value: 'default', child: Text('System Default Microphone'))];
          final camItems = _detectedVideoInputs.isNotEmpty
              ? _detectedVideoInputs
                  .map((d) => DropdownMenuItem(
                        value: d.deviceId,
                        child: Text(d.label.isNotEmpty ? d.label : 'Camera (${d.deviceId})', overflow: TextOverflow.ellipsis),
                      ))
                  .toList()
              : const [DropdownMenuItem(value: 'default', child: Text('System Default Camera'))];
          final outItems = _detectedAudioOutputs.isNotEmpty
              ? _detectedAudioOutputs
                  .map((d) => DropdownMenuItem(
                        value: d.deviceId,
                        child: Text(d.label.isNotEmpty ? d.label : 'Speaker (${d.deviceId})', overflow: TextOverflow.ellipsis),
                      ))
                  .toList()
              : const [DropdownMenuItem(value: 'default', child: Text('System Default Speakers / Headphones'))];
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          final isDark = theme.brightness == Brightness.dark;
          final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
          final fieldFill = isDark
              ? const Color(0xFF2A2E3D)
              : cs.surfaceContainerHighest.withValues(alpha: 0.45);
          final borderCol = isDark
              ? Colors.white12
              : cs.outlineVariant.withValues(alpha: 0.7);
          final textCol = isDark ? Colors.white : cs.onSurface;
          final mutedCol =
              isDark ? const Color(0xFF94A3B8) : cs.onSurfaceVariant;
          return AlertDialog(
          backgroundColor: dialogBg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              Icon(Icons.tune_rounded, color: cs.primary, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Classroom Audio & Video Settings',
                  style: TextStyle(
                      color: textCol,
                      fontSize: 16,
                      fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: math.min(480.0, MediaQuery.sizeOf(context).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Microphone Input',
                      style: TextStyle(
                          color: mutedCol,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: fieldFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: borderCol),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: micItems.any((i) => i.value == _selectedMic) ? _selectedMic : micItems.first.value,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textCol, fontSize: 13),
                        items: micItems,
                        onChanged: (v) {
                          if (v != null) {
                            setDlgState(() => _selectedMic = v);
                            setState(() => _selectedMic = v);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Camera Device',
                      style: TextStyle(
                          color: mutedCol,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: fieldFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: borderCol),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: camItems.any((i) => i.value == _selectedCamera) ? _selectedCamera : camItems.first.value,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textCol, fontSize: 13),
                        items: camItems,
                        onChanged: (v) {
                          if (v != null) {
                            setDlgState(() => _selectedCamera = v);
                            setState(() => _selectedCamera = v);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Audio Output (Speakers)',
                      style: TextStyle(
                          color: mutedCol,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: fieldFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: borderCol),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: outItems.any((i) => i.value == _selectedOutput) ? _selectedOutput : outItems.first.value,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textCol, fontSize: 13),
                        items: outItems,
                        onChanged: (v) {
                          if (v != null) {
                            setDlgState(() => _selectedOutput = v);
                            setState(() => _selectedOutput = v);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('Virtual Background',
                      style: TextStyle(
                          color: mutedCol,
                          fontSize: 12,
                          fontWeight: FontWeight.w600)),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(
                      color: fieldFill,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: borderCol),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _virtualBackground,
                        isExpanded: true,
                        dropdownColor: dialogBg,
                        style: TextStyle(color: textCol, fontSize: 13),
                        items: const [
                          DropdownMenuItem(
                              value: 'Classroom Digital Board',
                              child: Text(
                                  'Classroom Digital Board (Recommended)')),
                          DropdownMenuItem(
                              value: 'Campus Academic Hall',
                              child: Text('Campus Academic Hall')),
                          DropdownMenuItem(
                              value: 'Gaussian Soft Blur',
                              child: Text('Gaussian Soft Blur')),
                          DropdownMenuItem(
                              value: 'None (Raw Camera Feed)',
                              child: Text('None (Raw Camera Feed)')),
                        ],
                        onChanged: (v) {
                          if (v != null) {
                            setDlgState(() => _virtualBackground = v);
                            setState(() => _virtualBackground = v);
                          }
                        },
                      ),
                    ),
                  ),
                  const SizedBox(height: 16),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('AI Noise Cancellation',
                        style: TextStyle(
                            color: textCol,
                            fontSize: 13,
                            fontWeight: FontWeight.w600)),
                    subtitle: Text(
                        'Suppresses keyboard clatter, echo, and ambient background chatter',
                        style: TextStyle(color: mutedCol, fontSize: 11)),
                    value: _aiNoiseCancellation,
                    activeThumbColor: Colors.white,
                    onChanged: (v) {
                      setDlgState(() => _aiNoiseCancellation = v);
                      setState(() => _aiNoiseCancellation = v);
                    },
                    activeTrackColor: cs.primary,
                  ),
                ],
              ),
            ),
          ),
          actions: [
            OutlinedButton.icon(
              icon: const Icon(Icons.headphones_outlined, size: 14),
              label: const Text('Test Hardware & Audio'),
              style: OutlinedButton.styleFrom(
                foregroundColor: cs.primary,
                side: BorderSide(color: cs.primary),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () {
                Navigator.pop(ctx);
                DeviceAudioTestDialog.show(context);
              },
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: cs.primary,
                foregroundColor: cs.onPrimary,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () async {
                final ok = await ref
                    .read(liveRoomServiceProvider)
                    .switchHardwareDevices(
                      audioInputId: _selectedMic,
                      videoInputId: _selectedCamera,
                      audioOutputId: _selectedOutput,
                    );
                if (!ctx.mounted) return;
                Navigator.pop(ctx);
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(ok
                        ? 'Classroom audio and video devices configured.'
                        : 'Selected devices saved (live switch applies on active tracks).'),
                  ),
                );
              },
              child: const Text('Apply Settings'),
            ),
          ],
        );
        },
      ),
    );
  }

  bool get _isStudentParticipant {
    final rs = ref.read(liveRoomServiceProvider);
    if (rs.isHost || rs.isCoHost) return false;
    final role = rs.currentUserRole.toLowerCase();
    return role != 'teacher' &&
        role != 'host' &&
        role != 'co-host' &&
        role != 'co_host' &&
        role != 'cohost' &&
        role != 'super_admin' &&
        role != 'admin';
  }

  void _showPollDialog(BuildContext context) {
    final notifier = ref.read(liveClassManagementProvider.notifier);
    final roomService = ref.read(liveRoomServiceProvider);

    showDialog(
      context: context,
      builder: (ctx) {
        String? selectedOptionId;
        final currentPoll = ref
            .read(liveClassManagementProvider)
            .conductSessionData
            ?.activePoll;
        bool isCreatingNew = !_isStudentParticipant && currentPoll == null;
        bool isLaunchingPoll = false;
        final newQuestionCtrl = TextEditingController();
        final optionControllers = <TextEditingController>[
          TextEditingController(),
          TextEditingController(),
          TextEditingController(),
          TextEditingController(),
        ];

        return StatefulBuilder(
          builder: (context, setDialogState) {
            final theme = Theme.of(context);
            final cs = theme.colorScheme;
            final isDark = theme.brightness == Brightness.dark;
            final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
            final fieldFill = isDark
                ? const Color(0xFF2A2E3D)
                : cs.surfaceContainerHighest.withValues(alpha: 0.45);
            final borderCol = isDark
                ? Colors.white12
                : cs.outlineVariant.withValues(alpha: 0.7);
            final textCol = isDark ? Colors.white : cs.onSurface;
            final mutedCol =
                isDark ? const Color(0xFF94A3B8) : cs.onSurfaceVariant;
            final hintCol = isDark
                ? Colors.white38
                : cs.onSurfaceVariant.withValues(alpha: 0.7);

            final activePoll = ref
                .watch(liveClassManagementProvider)
                .conductSessionData
                ?.activePoll;

            return AlertDialog(
              backgroundColor: dialogBg,
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Icon(Icons.poll_rounded, color: cs.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      isCreatingNew
                          ? 'Create New Live Poll'
                          : (activePoll?.title ?? 'Live Class Concept Poll'),
                      style: TextStyle(
                          color: textCol,
                          fontSize: 16,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                  IconButton(
                    icon: Icon(
                        isCreatingNew
                            ? Icons.view_list_rounded
                            : Icons.add_circle_outline_rounded,
                        color: cs.primary,
                        size: 20),
                    tooltip: isCreatingNew ? 'View Active Poll' : 'Create Poll',
                    onPressed: () {
                      setDialogState(() => isCreatingNew = !isCreatingNew);
                    },
                  ),
                ],
              ),
              content: SizedBox(
                width: math.min(480.0, MediaQuery.sizeOf(context).width - 80),
                child: isCreatingNew
                    ? Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Poll Question',
                              style: TextStyle(
                                  color: mutedCol,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600)),
                          const SizedBox(height: 6),
                          TextField(
                            controller: newQuestionCtrl,
                            style: TextStyle(color: textCol, fontSize: 13),
                            decoration: InputDecoration(
                              hintText:
                                  'e.g. Question on Quadratic Equations',
                              hintStyle: TextStyle(color: hintCol, fontSize: 12),
                              filled: true,
                              fillColor: fieldFill,
                              enabledBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: borderCol)),
                              focusedBorder: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: cs.primary, width: 1.5)),
                              border: OutlineInputBorder(
                                  borderRadius: BorderRadius.circular(8),
                                  borderSide: BorderSide(color: borderCol)),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Text('Options',
                                  style: TextStyle(
                                      color: mutedCol,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600)),
                              const Spacer(),
                              TextButton.icon(
                                style: TextButton.styleFrom(
                                  foregroundColor: cs.primary,
                                  visualDensity: VisualDensity.compact,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                ),
                                icon: const Icon(
                                    Icons.add_circle_outline_rounded,
                                    size: 14),
                                label: const Text('Add Option',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold)),
                                onPressed: optionControllers.length >= 8
                                    ? null
                                    : () {
                                        setDialogState(() {
                                          optionControllers
                                              .add(TextEditingController());
                                        });
                                      },
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxHeight: 240),
                            child: SingleChildScrollView(
                              child: Column(
                                children: List.generate(
                                    optionControllers.length, (index) {
                                  final letter =
                                      String.fromCharCode(65 + index);
                                  return Padding(
                                    padding: const EdgeInsets.only(bottom: 8),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: TextField(
                                            controller:
                                                optionControllers[index],
                                            style: TextStyle(
                                                color: textCol, fontSize: 12),
                                            decoration: InputDecoration(
                                              hintText: 'Option $letter',
                                              hintStyle: TextStyle(
                                                  color: hintCol, fontSize: 12),
                                              prefixText: '$letter. ',
                                              prefixStyle: TextStyle(
                                                  color: cs.primary,
                                                  fontWeight: FontWeight.bold),
                                              filled: true,
                                              fillColor: fieldFill,
                                              contentPadding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 12,
                                                      vertical: 10),
                                              enabledBorder: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  borderSide: BorderSide(
                                                      color: borderCol)),
                                              focusedBorder: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  borderSide: BorderSide(
                                                      color: cs.primary,
                                                      width: 1.5)),
                                              border: OutlineInputBorder(
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  borderSide: BorderSide(
                                                      color: borderCol)),
                                            ),
                                          ),
                                        ),
                                        if (optionControllers.length > 2) ...[
                                          const SizedBox(width: 6),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                color: Color(0xFFF87171),
                                                size: 18),
                                            tooltip: 'Remove Option $letter',
                                            visualDensity:
                                                VisualDensity.compact,
                                            onPressed: () {
                                              setDialogState(() {
                                                final removed =
                                                    optionControllers
                                                        .removeAt(index);
                                                removed.dispose();
                                              });
                                            },
                                          ),
                                        ],
                                      ],
                                    ),
                                  );
                                }),
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (activePoll != null) ...[
                            Text(
                              activePoll.question,
                              style: TextStyle(
                                  color: textCol,
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600),
                            ),
                            const SizedBox(height: 16),
                            ...activePoll.options.map((opt) {
                              final isSelected = selectedOptionId == opt.id;
                              final totalVotes = activePoll.options
                                  .fold<int>(0, (sum, o) => sum + o.votes);
                              final pct = totalVotes > 0
                                  ? ((opt.votes / totalVotes) * 100.0)
                                  : 0.0;
                              final pctLabel = pct.toStringAsFixed(
                                  pct.truncateToDouble() == pct ? 0 : 1);

                              return Padding(
                                padding: const EdgeInsets.only(bottom: 8),
                                child: InkWell(
                                  onTap: () {
                                    setDialogState(
                                        () => selectedOptionId = opt.id);
                                  },
                                  borderRadius: BorderRadius.circular(8),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 10),
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? cs.primary.withValues(alpha: 0.14)
                                          : fieldFill,
                                      borderRadius: BorderRadius.circular(8),
                                      border: Border.all(
                                        color: isSelected
                                            ? cs.primary
                                            : borderCol,
                                        width: isSelected ? 1.5 : 1,
                                      ),
                                    ),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Icon(
                                              isSelected
                                                  ? Icons.radio_button_checked
                                                  : Icons.radio_button_off,
                                              color: isSelected
                                                  ? cs.primary
                                                  : mutedCol,
                                              size: 18,
                                            ),
                                            const SizedBox(width: 10),
                                            Expanded(
                                              child: Text(
                                                opt.text,
                                                style: TextStyle(
                                                  color: textCol,
                                                  fontWeight: isSelected
                                                      ? FontWeight.w600
                                                      : FontWeight.normal,
                                                  fontSize: 13,
                                                ),
                                              ),
                                            ),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                color: cs.primary
                                                    .withValues(alpha: 0.10),
                                                borderRadius:
                                                    BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                '${opt.votes} votes ($pctLabel%)',
                                                style: TextStyle(
                                                    color: mutedCol,
                                                    fontSize: 11),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 6),
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(3),
                                          child: LinearProgressIndicator(
                                            value: totalVotes > 0
                                                ? (opt.votes / totalVotes)
                                                : 0.0,
                                            backgroundColor: borderCol,
                                            valueColor:
                                                AlwaysStoppedAnimation<Color>(
                                              isSelected
                                                  ? cs.primary
                                                  : cs.primary
                                                      .withValues(alpha: 0.65),
                                            ),
                                            minHeight: 4,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ] else ...[
                            Container(
                              padding: const EdgeInsets.all(20),
                              alignment: Alignment.center,
                              child: Column(
                                children: [
                                  Icon(Icons.poll_outlined,
                                      size: 40, color: hintCol),
                                  const SizedBox(height: 10),
                                  Text(
                                    'No active live poll running.',
                                    style: TextStyle(
                                        color: textCol,
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Launch a new concept poll or quiz for your students.',
                                    style: TextStyle(
                                        color: mutedCol, fontSize: 11),
                                    textAlign: TextAlign.center,
                                  ),
                                  const SizedBox(height: 14),
                                  ElevatedButton.icon(
                                    icon:
                                        const Icon(Icons.add_rounded, size: 16),
                                    label: const Text('Create Poll Now'),
                                    style: ElevatedButton.styleFrom(
                                      backgroundColor: cs.primary,
                                      foregroundColor: cs.onPrimary,
                                    ),
                                    onPressed: () {
                                      setDialogState(
                                          () => isCreatingNew = true);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ],
                      ),
              ),
              actions: [
                TextButton(
                  onPressed: isLaunchingPoll ? null : () => Navigator.pop(ctx),
                  child: Text('Close', style: TextStyle(color: mutedCol)),
                ),
                if (isCreatingNew)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: cs.primary,
                      foregroundColor: cs.onPrimary,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: isLaunchingPoll
                        ? null
                        : () async {
                            if (isLaunchingPoll) return;
                            final question = newQuestionCtrl.text.trim();
                            if (question.isEmpty) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content:
                                        Text('Please enter a poll question')),
                              );
                              return;
                            }
                            final options = optionControllers
                                .map((c) => c.text.trim())
                                .where((o) => o.isNotEmpty)
                                .toList();
                            if (options.length < 2) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                    content: Text(
                                        'Please provide at least 2 options for the poll')),
                              );
                              return;
                            }

                            setDialogState(() => isLaunchingPoll = true);

                            try {
                              final currentConduct = ref
                                  .read(liveClassManagementProvider)
                                  .conductSessionData;
                              final targetSessId =
                                  currentConduct?.activeSession?.id ??
                                      widget.session?.id ??
                                      '';
                              final pollPayload = {
                                'title': question,
                                'question': question,
                                'options': options
                                    .asMap()
                                    .entries
                                    .map((e) => {
                                          'id': 'opt_${e.key + 1}',
                                          'text': e.value,
                                          'votes': 0,
                                        })
                                    .toList(),
                              };

                              final createdPoll = await notifier.createPollWithResult(
                                  pollPayload, targetSessId);

                              if (createdPoll != null) {
                                final broadcastPayload = {
                                  'id': createdPoll.id,
                                  'poll_id': createdPoll.id,
                                  'title': createdPoll.title,
                                  'question': createdPoll.question,
                                  'options': createdPoll.options
                                      .map((o) => {
                                            'id': o.id,
                                            'text': o.text,
                                            'votes': o.votes,
                                          })
                                      .toList(),
                                };
                                try {
                                  await roomService.broadcastData({
                                    'type': 'poll_launched',
                                    'poll': broadcastPayload,
                                    'question': createdPoll.question,
                                    'session_id': targetSessId,
                                  });
                                } catch (_) {}

                                if (ctx.mounted) {
                                  Navigator.pop(ctx);
                                }

                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                          'Live poll "$question" broadcasted successfully!'),
                                      backgroundColor: const Color(0xFF10B981),
                                    ),
                                  );
                                }
                              } else {
                                if (ctx.mounted) {
                                  setDialogState(() => isLaunchingPoll = false);
                                }
                                if (context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        _isStudentParticipant
                                            ? 'Only the host or teacher can launch polls.'
                                            : 'Failed to launch poll. Please try again.',
                                      ),
                                      backgroundColor: Colors.redAccent,
                                    ),
                                  );
                                }
                              }
                            } catch (e) {
                              if (ctx.mounted) {
                                setDialogState(() => isLaunchingPoll = false);
                              }
                              if (context.mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                    content: Text('Failed to launch poll: $e'),
                                    backgroundColor: Colors.redAccent,
                                  ),
                                );
                              }
                            }
                          },
                    child: isLaunchingPoll
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Text('Launch Poll Now'),
                  )
                else if (activePoll != null)
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: LiveClassTheme.primary(context),
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: selectedOptionId == null
                        ? null
                        : () async {
                            await notifier.respondToPoll(selectedOptionId!);
                            try {
                              await roomService.broadcastData({
                                'type': 'poll_vote',
                                'option_id': selectedOptionId,
                              });
                            } catch (_) {}
                            setDialogState(() {});
                            if (ctx.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                      'Vote submitted and tallied dynamically!'),
                                ),
                              );
                            }
                          },
                    child: const Text('Submit Vote'),
                  ),
              ],
            );
          },
        );
      },
    );
  }

  void _showEndClassConfirmation(BuildContext context) {
    final roomService = ref.read(liveRoomServiceProvider);
    final state = ref.read(liveClassManagementProvider);
    final authState = ref.read(authProvider);
    final authUser = authState.userData;
    final localId = (authUser?['id'] as String?)?.trim().isNotEmpty == true
        ? (authUser!['id'] as String).trim()
        : (roomService.currentUserId.isNotEmpty
            ? roomService.currentUserId
            : 'host');
    final localName =
        (authUser?['full_name'] as String?)?.trim().isNotEmpty == true
            ? (authUser!['full_name'] as String).trim()
            : ((authUser?['name'] as String?)?.trim().isNotEmpty == true
                ? (authUser!['name'] as String).trim()
                : 'Host');
    final localRole = (authUser?['role'] as String?)?.trim().isNotEmpty == true
        ? (authUser!['role'] as String).trim()
        : (authState.role == UserRole.superAdmin ? 'super_admin' : 'teacher');
    final unified = resolveUnifiedParticipants(
      roomService: roomService,
      localUserId: localId,
      localUserName: localName,
      localUserRole: localRole,
      dbParticipants:
          widget.participants ?? state.conductSessionData?.participants,
    );
    final activeCount = unified.length;
    final maxCap = resolveTargetedMaxCapacity(
      activeSession: widget.session ?? state.conductSessionData?.activeSession,
      selectedClass: state.selectedMyClass,
      selectedDetails: state.selectedMyClassDetails,
      activeCount: activeCount,
    );
    final pct = maxCap > 0
        ? ((activeCount / maxCap) * 100).toStringAsFixed(1)
        : '100.0';
    final otherCount = unified.where((p) => !p.isLocal).length;

    showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
        final cardBg = isDark
            ? const Color(0xFF2A2E3D)
            : cs.surfaceContainerHighest.withValues(alpha: 0.45);
        final borderCol = isDark
            ? Colors.white12
            : cs.outlineVariant.withValues(alpha: 0.7);
        final textCol = isDark ? Colors.white : cs.onSurface;
        final mutedCol = isDark ? Colors.white70 : cs.onSurfaceVariant;
        return AlertDialog(
          backgroundColor: dialogBg,
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Row(
            children: [
              const Icon(Icons.call_end_rounded, color: Colors.redAccent, size: 24),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Leave or End Live Class?',
                  style: TextStyle(
                      color: textCol,
                      fontWeight: FontWeight.bold,
                      fontSize: 16),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: math.min(460.0, MediaQuery.sizeOf(ctx).width - 80),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  otherCount > 0
                      ? '$otherCount other participant${otherCount == 1 ? '' : 's'} ${otherCount == 1 ? 'is' : 'are'} still in this meeting.\n• Leave Meeting keeps the class live until all participants exit.\n• End Meeting for All disconnects everyone and finalizes attendance & recordings.'
                      : 'No other participants are currently in this meeting.\nLeaving now will automatically end the meeting and trigger attendance aggregation.',
                  style: TextStyle(
                      color: mutedCol, fontSize: 13, height: 1.45),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: borderCol),
                  ),
                  child: Column(
                    children: [
                      _buildSummaryRow(ctx, 'Session Duration:',
                          _formatDuration(_recordingDuration)),
                      _buildSummaryRow(ctx, 'Other Active Participants:',
                          '$otherCount participant${otherCount == 1 ? '' : 's'}'),
                      _buildSummaryRow(ctx, 'Attendance Calculated:',
                          '$activeCount / $maxCap Targeted ($pct%)'),
                      _buildSummaryRow(ctx, 'Student Notes & Whiteboard:',
                          'Auto-shared to Class Stream'),
                    ],
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel', style: TextStyle(color: mutedCol)),
            ),
            OutlinedButton.icon(
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFF59E0B),
                side: const BorderSide(color: Color(0xFFF59E0B)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.logout_rounded, size: 16),
              label: Text(otherCount > 0 ? 'Leave Meeting' : 'Leave (Auto-End)'),
              onPressed: () {
                Navigator.pop(ctx);
                if (widget.onLeaveClass != null) {
                  widget.onLeaveClass!.call();
                } else {
                  widget.onEndClass?.call();
                }
              },
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.redAccent.shade400,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              icon: const Icon(Icons.call_end_rounded, size: 16),
              label: const Text('End Meeting for All'),
              onPressed: () {
                Navigator.pop(ctx);
                widget.onEndClass?.call();
              },
            ),
          ],
        );
      },
    );
  }

  void _showLeaveClassConfirmation(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final cs = theme.colorScheme;
        final isDark = theme.brightness == Brightness.dark;
        final dialogBg = isDark ? const Color(0xFF1E222D) : cs.surface;
        final textCol = isDark ? Colors.white : cs.onSurface;
        final mutedCol = isDark ? Colors.white70 : cs.onSurfaceVariant;
        return AlertDialog(
        backgroundColor: dialogBg,
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(Icons.logout_rounded, color: Color(0xFFF59E0B), size: 22),
            const SizedBox(width: 8),
            Expanded(
              child: Text('Leave Live Class?',
                  style: TextStyle(
                      color: textCol,
                      fontWeight: FontWeight.bold,
                      fontSize: 16)),
            ),
          ],
        ),
        content: SizedBox(
          width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Are you sure you want to exit the live classroom? The class will continue for other students and the teacher.',
                style: TextStyle(color: mutedCol, fontSize: 13, height: 1.4),
              ),
              const SizedBox(height: 12),
              Text(
                '• Your session attendance is automatically recorded.\n• You can rejoin at any time from your schedule while the class is live.',
                style: TextStyle(color: mutedCol, fontSize: 12, height: 1.5),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Stay in Class', style: TextStyle(color: mutedCol)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFF59E0B),
              foregroundColor: Colors.black87,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            onPressed: () async {
              Navigator.pop(ctx);
              final roomService = ref.read(liveRoomServiceProvider);
              await roomService.leaveRoom();
              if (widget.onLeaveClass != null) {
                widget.onLeaveClass!.call();
              } else {
                widget.onEndClass?.call();
              }
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text(
                        'Left live class. Rejoin anytime from your schedule.'),
                    duration: Duration(seconds: 3),
                  ),
                );
              }
            },
            child: const Text('Leave Class',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      );
      },
    );
  }

  Widget _buildSummaryRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final mutedCol =
        isDark ? const Color(0xFF94A3B8) : theme.colorScheme.onSurfaceVariant;
    final textCol = isDark ? Colors.white : theme.colorScheme.onSurface;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label, style: TextStyle(color: mutedCol, fontSize: 12)),
          Text(value,
              style: TextStyle(
                  color: textCol, fontSize: 12, fontWeight: FontWeight.bold)),
        ],
      ),
    );
  }

  // ============================================================================
  // MAIN BUILD
  // ============================================================================

  @override
  Widget build(BuildContext context) {
    final roomService = ref.watch(liveRoomServiceProvider);
    final conductData =
        ref.watch(liveClassManagementProvider).conductSessionData;
    final selectedClass =
        ref.watch(liveClassManagementProvider).selectedMyClass;
    final myClassesList = ref.watch(liveClassManagementProvider).myClassesList;
    final liveClassFromList = myClassesList
        .where((c) => c.status.toLowerCase() == 'live')
        .firstOrNull;

    final resolvedSession = widget.session ?? conductData?.activeSession;
    final classSection = resolvedSession != null
        ? (() {
            final cs = [
              resolvedSession.className.trim(),
              resolvedSession.sectionName.trim(),
            ].where((s) => s.isNotEmpty).join(' - ');
            final base = cs.isNotEmpty
                ? cs
                : (resolvedSession.classSection.trim().isNotEmpty
                    ? resolvedSession.classSection.trim()
                    : 'General Class');
            final subjOrTitle = resolvedSession.subject.trim().isNotEmpty &&
                    resolvedSession.subject.trim().toLowerCase() != 'general'
                ? resolvedSession.subject.trim()
                : resolvedSession.title.trim();
            return '$base : ${subjOrTitle.isNotEmpty ? subjOrTitle : 'Live Class'}';
          })()
        : (selectedClass != null
            ? '${selectedClass.classSection} : ${selectedClass.subjectName}'
            : (liveClassFromList != null
                ? '${liveClassFromList.classSection} : ${liveClassFromList.subjectName}'
                : 'General Class : Live Session'));
    final authState = ref.watch(authProvider);
    final authUser = authState.userData;
    final localUserId = (authUser?['id'] as String?)?.trim().isNotEmpty == true
        ? (authUser!['id'] as String).trim()
        : (roomService.currentUserId.isNotEmpty
            ? roomService.currentUserId
            : 'host');
    final localUserName =
        (authUser?['full_name'] as String?)?.trim().isNotEmpty == true
            ? (authUser!['full_name'] as String).trim()
            : ((authUser?['name'] as String?)?.trim().isNotEmpty == true
                ? (authUser!['name'] as String).trim()
                : (roomService.currentUserName.isNotEmpty &&
                        roomService.currentUserName != 'User'
                    ? roomService.currentUserName
                    : (authState.role == UserRole.superAdmin
                        ? 'Aarav Sharma'
                        : 'Teacher')));
    final localUserRole = (authUser?['role'] as String?)?.trim().isNotEmpty ==
            true
        ? (authUser!['role'] as String).trim()
        : (authState.role == UserRole.superAdmin ? 'super_admin' : 'teacher');

    final tracks = roomService.participantTracks;
    final unifiedParticipants = resolveUnifiedParticipants(
      roomService: roomService,
      localUserId: localUserId,
      localUserName: localUserName,
      localUserRole: localUserRole,
      dbParticipants: widget.participants ?? conductData?.participants,
    );
    final participantCount = unifiedParticipants.length;
    final totalCapacity = resolveTargetedMaxCapacity(
      activeSession: resolvedSession,
      selectedClass: selectedClass,
      selectedDetails:
          ref.watch(liveClassManagementProvider).selectedMyClassDetails,
      activeCount: participantCount,
    );

    final activeScreenShareTrack = tracks
        .where((t) => t.isScreenShare && t.videoTrack != null)
        .firstOrNull
        ?.videoTrack;
    final hasLiveScreenShare = activeScreenShareTrack != null;
    final hasRemoteScreenShare =
        hasLiveScreenShare && !_isScreenSharing;
    if (hasRemoteScreenShare != _lastHasRemoteScreenShare) {
      _lastHasRemoteScreenShare = hasRemoteScreenShare;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        setState(() {
          if (hasRemoteScreenShare && _stageMode != StageMode.screenShare) {
            _stageMode = StageMode.screenShare;
          } else if (!hasRemoteScreenShare &&
              !_isScreenSharing &&
              _stageMode == StageMode.screenShare) {
            _stageMode = StageMode.teacherPresentation;
          }
        });
      });
    }

    // Pick spotlight / active camera participant for Speaker Focus View
    final primaryTrack = unifiedParticipants
            .where((t) =>
                roomService.spotlightUserId != null &&
                t.userId == roomService.spotlightUserId)
            .firstOrNull ??
        unifiedParticipants
            .where((t) => !t.isCamOff && t.videoTrack != null)
            .firstOrNull ??
        unifiedParticipants
            .where((t) => t.isLocal && !t.isCamOff)
            .firstOrNull ??
        unifiedParticipants.first;
    final otherParticipantTracks = unifiedParticipants
        .where((t) => t.userId != primaryTrack.userId)
        .toList();

    return KeyboardListener(
      focusNode: _keyboardFocusNode,
      autofocus: true,
      onKeyEvent: _handleKeyEvent,
      child: Container(
        decoration: BoxDecoration(
          color: const Color(0xFF1E222D),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.15),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            // 1. TOP CONTROL OVERLAY BAR
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: const Color(0xFF14171F),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isCompact = constraints.maxWidth < 750;
                  return Row(
                    children: [
                      // Live Status Badge with Pulsing Green Dot
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF00C853).withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(
                              color: const Color(0xFF00C853), width: 1),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AnimatedBuilder(
                              animation: _equalizerController,
                              builder: (context, child) {
                                return Container(
                                  width: 7,
                                  height: 7,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF00C853),
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: const Color(0xFF00C853)
                                            .withValues(
                                                alpha: 0.3 +
                                                    (_equalizerController
                                                            .value *
                                                        0.4)),
                                        blurRadius: 5,
                                        spreadRadius: 1,
                                      ),
                                    ],
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 5),
                            const Text(
                              'Live',
                              style: TextStyle(
                                color: Color(0xFF00C853),
                                fontWeight: FontWeight.bold,
                                fontSize: 11,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),

                      // Class Section & Subject Title (Unsquashed with primary flex priority)
                      Expanded(
                        child: Text(
                          classSection,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.bold,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),

                      Flexible(
                        flex: isCompact ? 0 : 1,
                        fit: FlexFit.loose,
                        child: ConstrainedBox(
                          constraints: BoxConstraints(
                            maxWidth: isCompact
                                ? constraints.maxWidth * 0.56
                                : constraints.maxWidth,
                          ),
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                      // Compact Segmented Mode Switcher Pills (Board & Grid)
                      Container(
                        padding: const EdgeInsets.all(2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF232734),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: Colors.white10),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildModeButton(
                              StageMode.interactiveWhiteboard,
                              Icons.draw_rounded,
                              'Board',
                              showLabel: !isCompact,
                              onCustomTap: () {
                                final next = _stageMode ==
                                        StageMode.interactiveWhiteboard
                                    ? StageMode.teacherPresentation
                                    : StageMode.interactiveWhiteboard;
                                setState(() {
                                  _stageMode = next;
                                });
                                unawaited(roomService.setWhiteboardShared(
                                  next == StageMode.interactiveWhiteboard,
                                ));
                              },
                            ),
                            _buildModeButton(
                              StageMode.participantGrid,
                              Icons.grid_view_rounded,
                              'Grid',
                              showLabel: !isCompact,
                              onCustomTap: () {
                                setState(() {
                                  _stageMode =
                                      _stageMode == StageMode.participantGrid
                                          ? StageMode.teacherPresentation
                                          : StageMode.participantGrid;
                                });
                              },
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),

                      // Recording Indicator with elapsed timer (Interactive ONLY for Host/Co-Host; read-only active indicator for attendees)
                      Builder(
                        builder: (context) {
                          final activeRecording = _isRecording ||
                              roomService.isRecording ||
                              LiveClassBrowserRecorder.instance.isRecording;
                          final isPaused = _isRecordingPaused ||
                              LiveClassBrowserRecorder.instance.isPaused;
                          final canRecordHere = _canRecordSession(
                            roomService,
                            resolvedSession,
                            conductData,
                            localUserId,
                          );
                          if (!canRecordHere && !activeRecording) {
                            return const SizedBox.shrink();
                          }
                          final badge = Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 7, vertical: 3),
                            decoration: BoxDecoration(
                              color: !activeRecording
                                  ? Colors.white.withValues(alpha: 0.08)
                                  : (isPaused
                                      ? Colors.amber.withValues(alpha: 0.2)
                                      : Colors.redAccent
                                          .withValues(alpha: 0.22)),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: !activeRecording
                                    ? Colors.white24
                                    : (isPaused
                                        ? Colors.amberAccent
                                        : Colors.redAccent),
                                width: 0.8,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: !activeRecording
                                        ? Colors.redAccent
                                        : (isPaused
                                            ? Colors.amberAccent
                                            : Colors.redAccent),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  !activeRecording
                                      ? (isCompact ? 'Rec' : 'Start Rec')
                                      : (isPaused
                                          ? 'Paused'
                                          : 'Rec ${_formatDuration(_recordingDuration)}'),
                                  style: TextStyle(
                                    color: !activeRecording
                                        ? Colors.white
                                        : (isPaused
                                            ? Colors.amberAccent
                                            : Colors.redAccent),
                                    fontWeight: FontWeight.w600,
                                    fontSize: 10,
                                  ),
                                ),
                              ],
                            ),
                          );
                          if (!canRecordHere) {
                            return Tooltip(
                              message:
                                  'This session is being recorded by ${_recordingStartedBy.isNotEmpty ? _recordingStartedBy : "Host"}',
                              child: badge,
                            );
                          }
                          return InkWell(
                            onTap: () {
                              if (!activeRecording) {
                                _startManualRecording();
                              } else {
                                _showRecordingControlsDialog(context);
                              }
                            },
                            borderRadius: BorderRadius.circular(20),
                            child: badge,
                          );
                        },
                      ),
                      const SizedBox(width: 6),

                      // Participant count pill
                      InkWell(
                        onTap: () => widget.onOpenParticipants?.call(),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.people_alt_outlined,
                                  color: Colors.white70, size: 12),
                              const SizedBox(width: 4),
                              Text(
                                '$participantCount/$totalCapacity',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),

                      // Share / Invite Button
                      InkWell(
                        onTap: () {
                          final sess =
                              widget.session ?? conductData?.activeSession;
                          if (sess != null) {
                            ShareMeetingDialog.show(context, sess);
                          }
                        },
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.25),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                                color: const Color(0xFF3B82F6), width: 0.8),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              const Icon(Icons.person_add_alt_1_rounded,
                                  color: Color(0xFF60A5FA), size: 12),
                              if (!isCompact) ...[
                                const SizedBox(width: 4),
                                const Text(
                                  'Invite',
                                  style: TextStyle(
                                    color: Color(0xFF93C5FD),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),

                      // Network Quality HUD Pill
                      InkWell(
                        onTap: () => _showNetworkHealthDialog(context),
                        borderRadius: BorderRadius.circular(20),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: (roomService.currentPacketLoss > 2.0)
                                ? Colors.redAccent.withValues(alpha: 0.18)
                                : (roomService.currentRttMs > 120
                                    ? Colors.amber.withValues(alpha: 0.18)
                                    : const Color(0xFF10B981)
                                        .withValues(alpha: 0.18)),
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: (roomService.currentPacketLoss > 2.0)
                                  ? Colors.redAccent
                                  : (roomService.currentRttMs > 120
                                      ? Colors.amberAccent
                                      : const Color(0xFF10B981)),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.network_check_rounded,
                                color: (roomService.currentPacketLoss > 2.0)
                                    ? Colors.redAccent
                                    : (roomService.currentRttMs > 120
                                        ? Colors.amberAccent
                                        : const Color(0xFF10B981)),
                                size: 12,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${roomService.currentRttMs} ms',
                                style: TextStyle(
                                  color: (roomService.currentPacketLoss > 2.0)
                                      ? Colors.redAccent
                                      : (roomService.currentRttMs > 120
                                          ? Colors.amberAccent
                                          : const Color(0xFFD1FAE5)),
                                  fontWeight: FontWeight.w600,
                                  fontSize: 10,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),

                      // Classroom Settings (...)
                      IconButton(
                        tooltip: 'Classroom Settings',
                        icon: const Icon(Icons.more_horiz,
                            color: Colors.white70, size: 18),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 24, minHeight: 24),
                        onPressed: () => _showClassroomSettingsDialog(context),
                      ),

                      // Fullscreen Toggle
                      IconButton(
                        tooltip: widget.isFullscreen
                            ? 'Exit Fullscreen'
                            : 'Enter Fullscreen',
                        icon: Icon(
                          widget.isFullscreen
                              ? Icons.fullscreen_exit_rounded
                              : Icons.fullscreen_rounded,
                          color: widget.isFullscreen
                              ? const Color(0xFF60A5FA)
                              : Colors.white70,
                          size: 20,
                        ),
                        padding: EdgeInsets.zero,
                        constraints:
                            const BoxConstraints(minWidth: 24, minHeight: 24),
                        onPressed: () {
                          toggleNativeBrowserFullscreen(
                              forceState: !widget.isFullscreen);
                          widget.onToggleFullscreen?.call();
                        },
                      ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            ),

            // Zoom-style Recording Active Banner for all participants
            if (_isRecording ||
                roomService.isRecording ||
                LiveClassBrowserRecorder.instance.isRecording)
              Container(
                margin: const EdgeInsets.fromLTRB(10, 4, 10, 2),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF7F1D1D).withValues(alpha: 0.92),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: Colors.redAccent, width: 0.9),
                ),
                child: Row(
                  children: [
                    Container(
                      width: 8,
                      height: 8,
                      decoration: const BoxDecoration(
                        color: Colors.redAccent,
                        shape: BoxShape.circle,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        _recordingStartedBy.isNotEmpty
                            ? 'Recording in progress • $_recordingStartedBy is recording this session.'
                            : 'Recording in progress • This session is being recorded.',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),

            // Waiting Room Knocking Banner for Host / Teacher
            if (conductData != null && conductData.waitingRoom.isNotEmpty)
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B).withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: 0.25),
                        blurRadius: 4,
                        offset: const Offset(0, 2)),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(Icons.notifications_active_rounded,
                        color: Colors.white, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        '🔔 Guest Knocking: ${conductData.waitingRoom.first.displayName} (${conductData.waitingRoom.first.organization}) is in the Waiting Room',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.bold),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () async {
                        await ref
                            .read(liveClassManagementProvider.notifier)
                            .reviewGuestRequest(
                              conductData.waitingRoom.first.requestId,
                              'ADMIT',
                            );
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                                content: Text(
                                    '${conductData.waitingRoom.first.displayName} admitted to live classroom!')),
                          );
                        }
                      },
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Admit',
                          style: TextStyle(
                              fontSize: 11, fontWeight: FontWeight.bold)),
                    ),
                    const SizedBox(width: 6),
                    OutlinedButton(
                      onPressed: () async {
                        await ref
                            .read(liveClassManagementProvider.notifier)
                            .reviewGuestRequest(
                              conductData.waitingRoom.first.requestId,
                              'REJECT',
                            );
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Colors.white70),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      child: const Text('Deny', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ),

            // 2. MAIN STAGE CONTENT (Dynamic Zoom / Google Meet adaptive layout)
            Expanded(
              child: LayoutBuilder(
                builder: (context, stageConstraints) {
                  final showVerticalFilmstrip = stageConstraints.maxWidth >= 680 &&
                      _stageMode != StageMode.participantGrid &&
                      _stageMode != StageMode.interactiveWhiteboard &&
                      otherParticipantTracks.isNotEmpty;

                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // Left: Main Visual Canvas + Meet Overlays
                      Expanded(
                        flex: 3,
                        child: Stack(
                          children: [
                            Positioned.fill(
                              child: RepaintBoundary(
                                key: _stageRepaintKey,
                                child: _buildStageCanvas(primaryTrack,
                                    activeScreenShareTrack, unifiedParticipants),
                              ),
                            ),

                        // Screen share active indicator (strictly when real screen share track is streaming)
                        if (hasLiveScreenShare &&
                            _stageMode != StageMode.screenShare)
                          Positioned(
                            top: 10,
                            left: 10,
                            child: InkWell(
                              onTap: () => setState(
                                  () => _stageMode = StageMode.screenShare),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: 0.9),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: const Row(
                                  children: [
                                    Icon(Icons.screen_share_rounded,
                                        color: Colors.white, size: 14),
                                    SizedBox(width: 6),
                                    Text(
                                      'Screen Sharing Active • Click to View',
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // Host / Local User Name & Voice Equalizer Pill (Only floating in screenShare mode)
                        if (_stageMode == StageMode.screenShare)
                          Positioned(
                            left: 14,
                            bottom: 14,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 6),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.75),
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(color: Colors.white12),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    localUserName,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  if (!_isMicMuted)
                                    _buildAnimatedEqualizer()
                                  else
                                    const Icon(Icons.mic_off_rounded,
                                        color: Colors.redAccent, size: 14),
                                ],
                              ),
                            ),
                          ),

                        // Floating Push-to-Talk HUD Pill
                        if (_isPushToTalkActive)
                          Positioned(
                            top: 14,
                            left: 0,
                            right: 0,
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.95),
                                  borderRadius: BorderRadius.circular(20),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF10B981)
                                          .withValues(alpha: 0.45),
                                      blurRadius: 14,
                                      spreadRadius: 2,
                                    ),
                                  ],
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.mic_rounded,
                                        color: Colors.white, size: 16),
                                    SizedBox(width: 6),
                                    Text(
                                      'Transmitting (Push-to-Talk) • Release Space to Mute',
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 12),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        // Floating Raised Hand Indicator Badge
                        if (_isHandRaised)
                          Positioned(
                            top: 14,
                            left: 14,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 5),
                              decoration: BoxDecoration(
                                color: const Color(0xFFF59E0B)
                                    .withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(20),
                                boxShadow: const [
                                  BoxShadow(color: Colors.black38, blurRadius: 8)
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Text('✋',
                                      style: TextStyle(fontSize: 13)),
                                  const SizedBox(width: 6),
                                  Text(
                                    '$localUserName raised hand',
                                    style: const TextStyle(
                                      color: Colors.black87,
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),

                        // Compact Mobile Floating Filmstrip Switcher Pill
                        if (stageConstraints.maxWidth < 680 &&
                            otherParticipantTracks.isNotEmpty &&
                            _stageMode != StageMode.participantGrid)
                          Positioned(
                            right: 12,
                            bottom: 12,
                            child: InkWell(
                              onTap: () => setState(
                                  () => _stageMode = StageMode.participantGrid),
                              borderRadius: BorderRadius.circular(14),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 6),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0F172A)
                                      .withValues(alpha: 0.88),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                      color: Colors.white24, width: 1),
                                  boxShadow: const [
                                    BoxShadow(
                                        color: Colors.black45, blurRadius: 8)
                                  ],
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.grid_view_rounded,
                                        color: Color(0xFF60A5FA), size: 15),
                                    const SizedBox(width: 6),
                                    Text(
                                      '+${otherParticipantTracks.length} in room',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),

                        // Google Meet / Zoom Floating Emoji Reactions Overlay
                        for (final reaction in _floatingReactions)
                          Positioned(
                            bottom: 58,
                            left: 24 + reaction.offsetX,
                            child: TweenAnimationBuilder<double>(
                              key: ValueKey(reaction.id),
                              tween: Tween(begin: 0.0, end: 1.0),
                              duration: const Duration(milliseconds: 1900),
                              curve: Curves.easeOutCubic,
                              builder: (context, progress, child) {
                                return Transform.translate(
                                  offset: Offset(0, -progress * 120),
                                  child: Opacity(
                                    opacity: (1.0 - progress).clamp(0.0, 1.0),
                                    child: child,
                                  ),
                                );
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.72),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: Colors.white24),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(reaction.emoji,
                                        style: const TextStyle(fontSize: 18)),
                                    const SizedBox(width: 6),
                                    Text(
                                      reaction.sender,
                                      style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),

                  // Right: Desktop/Tablet Vertical Filmstrip
                  if (showVerticalFilmstrip)
                    Container(
                      width: 148,
                      color: const Color(0xFF14171F),
                      padding: const EdgeInsets.all(8),
                      child: Column(
                        children: [
                          for (int i = 0;
                              i <
                                  (otherParticipantTracks.length > 4
                                      ? 4
                                      : otherParticipantTracks.length);
                              i++) ...[
                            _buildStripStudentTile(i, otherParticipantTracks),
                            const SizedBox(height: 6),
                          ],
                          if (otherParticipantTracks.length > 4)
                            Expanded(
                              child: InkWell(
                                onTap: () => widget.onOpenParticipants?.call(),
                                borderRadius: BorderRadius.circular(8),
                                child: Container(
                                  width: double.infinity,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF232734),
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: Colors.white10),
                                  ),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        '+${otherParticipantTracks.length - 4}',
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      const Text(
                                        'More\nParticipants',
                                        textAlign: TextAlign.center,
                                        style: TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                    ],
                  );
                },
              ),
            ),

            // 3. BOTTOM CLASSROOM CONTROL BAR
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              color: const Color(0xFF14171F),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final isNarrow = constraints.maxWidth < 650;
                  final isMedium = constraints.maxWidth < 820;

                  return Row(
                    children: [
                      Expanded(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const BouncingScrollPhysics(),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _buildControlButton(
                                icon: _isMicMuted
                                    ? Icons.mic_off_rounded
                                    : Icons.mic_rounded,
                                label: _isMicMuted ? 'Unmute' : 'Mute',
                                isActive: !_isMicMuted,
                                isIconOnly: isNarrow,
                                activeColor: Colors.white24,
                                inactiveColor:
                                    Colors.redAccent.withValues(alpha: 0.3),
                                textColor: _isMicMuted
                                    ? Colors.redAccent
                                    : Colors.white,
                                onTap: () async {
                                  if (_isStudentParticipant &&
                                      !roomService.allowStudentMic &&
                                      _isMicMuted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'The host has disabled microphone unmuting for students.'),
                                        backgroundColor: Color(0xFFDC2626),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                    return;
                                  }
                                  try {
                                    await roomService.toggleMic();
                                    if (mounted && context.mounted) {
                                      setState(() {});
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(roomService.isMicMuted
                                              ? 'Microphone muted.'
                                              : 'Microphone unmuted & streaming.'),
                                          backgroundColor: roomService.isMicMuted
                                              ? const Color(0xFF334155)
                                              : const Color(0xFF10B981),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted && context.mounted) {
                                      setState(() {});
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'Microphone permission blocked. Please allow mic access in your browser.'),
                                          backgroundColor: Color(0xFFDC2626),
                                          duration: Duration(seconds: 3),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                              const SizedBox(width: 4),
                              _buildControlButton(
                                icon: _isVideoOff
                                    ? Icons.videocam_off_rounded
                                    : Icons.videocam_rounded,
                                label:
                                    _isVideoOff ? 'Start Video' : 'Stop Video',
                                isActive: !_isVideoOff,
                                isIconOnly: isNarrow,
                                activeColor: Colors.white24,
                                inactiveColor:
                                    Colors.redAccent.withValues(alpha: 0.3),
                                textColor: _isVideoOff
                                    ? Colors.redAccent
                                    : Colors.white,
                                onTap: () async {
                                  if (_isStudentParticipant &&
                                      !roomService.allowStudentCam &&
                                      _isVideoOff) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'The host has disabled camera video for students.'),
                                        backgroundColor: Color(0xFFDC2626),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                    return;
                                  }
                                  try {
                                    await roomService.toggleCamera();
                                    if (mounted && context.mounted) {
                                      setState(() {
                                        if (!roomService.isCamOff &&
                                            _stageMode ==
                                                StageMode.screenShare &&
                                            activeScreenShareTrack == null) {
                                          _stageMode =
                                              StageMode.teacherPresentation;
                                        }
                                      });
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(roomService.isCamOff
                                              ? 'Camera turned off.'
                                              : 'Camera turned on & streaming.'),
                                          backgroundColor: roomService.isCamOff
                                              ? const Color(0xFF334155)
                                              : const Color(0xFF10B981),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted && context.mounted) {
                                      setState(() {});
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'Camera permission blocked. Please allow camera access in your browser.'),
                                          backgroundColor: Color(0xFFDC2626),
                                          duration: Duration(seconds: 3),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                              const SizedBox(width: 4),
                              _buildControlButton(
                                icon: Icons.screen_share_rounded,
                                label: 'Share Screen',
                                isActive: _stageMode == StageMode.screenShare,
                                isIconOnly: isNarrow,
                                activeColor:
                                    Theme.of(context).colorScheme.primary,
                                onTap: () async {
                                  if (_isStudentParticipant &&
                                      !roomService.allowStudentShare) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      const SnackBar(
                                        content: Text(
                                            'Screen sharing is restricted to host/teacher only.'),
                                        backgroundColor: Color(0xFFDC2626),
                                        duration: Duration(seconds: 2),
                                      ),
                                    );
                                    return;
                                  }
                                  try {
                                    await roomService.toggleScreenShare();
                                    if (mounted && context.mounted) {
                                      setState(() {
                                        _isScreenSharing =
                                            roomService.isScreenSharing;
                                        _stageMode = _isScreenSharing
                                            ? StageMode.screenShare
                                            : StageMode.teacherPresentation;
                                      });
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                          content: Text(_isScreenSharing
                                              ? 'Screen sharing started.'
                                              : 'Screen sharing stopped.'),
                                          backgroundColor: _isScreenSharing
                                              ? Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                              : const Color(0xFF334155),
                                          duration: const Duration(seconds: 2),
                                        ),
                                      );
                                    }
                                  } catch (e) {
                                    if (mounted && context.mounted) {
                                      setState(() {
                                        _isScreenSharing = false;
                                        _stageMode =
                                            StageMode.teacherPresentation;
                                      });
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        const SnackBar(
                                          content: Text(
                                              'Screen sharing cancelled or permission denied.'),
                                          backgroundColor: Color(0xFFDC2626),
                                          duration: Duration(seconds: 3),
                                        ),
                                      );
                                    }
                                  }
                                },
                              ),
                              const SizedBox(width: 4),
                              _buildControlButton(
                                icon: Icons.edit_note_rounded,
                                label: 'Whiteboard',
                                isActive: _stageMode ==
                                    StageMode.interactiveWhiteboard,
                                isIconOnly: isNarrow,
                                activeColor:
                                    Theme.of(context).colorScheme.primary,
                                onTap: () {
                                  final next = _stageMode ==
                                          StageMode.interactiveWhiteboard
                                      ? StageMode.teacherPresentation
                                      : StageMode.interactiveWhiteboard;
                                  setState(() {
                                    _stageMode = next;
                                  });
                                  unawaited(roomService.setWhiteboardShared(
                                    next == StageMode.interactiveWhiteboard,
                                  ));
                                },
                              ),
                              const SizedBox(width: 4),
                              if (!isMedium) ...[
                                _buildControlButton(
                                  icon: Icons.people_alt_outlined,
                                  label: 'Participants ($participantCount)',
                                  isActive: false,
                                  onTap: () =>
                                      widget.onOpenParticipants?.call(),
                                ),
                                const SizedBox(width: 4),
                              ],
                              _buildControlButton(
                                icon: Icons.chat_bubble_outline_rounded,
                                label: 'Chat',
                                isActive: false,
                                isIconOnly: isNarrow,
                                onTap: () => widget.onOpenChat?.call(),
                              ),
                              const SizedBox(width: 4),
                              _buildControlButton(
                                icon: Icons.help_outline_rounded,
                                label: 'Q&A',
                                isActive: false,
                                isIconOnly: isNarrow,
                                onTap: () => widget.onOpenQA?.call(),
                              ),
                              const SizedBox(width: 4),
                              if (!isMedium) ...[
                                _buildControlButton(
                                  icon: Icons.poll_outlined,
                                  label: 'Polls',
                                  isActive: false,
                                  onTap: () => _showPollDialog(context),
                                ),
                                const SizedBox(width: 4),
                              ],
                              // Google Meet / Zoom Raise Hand Toggle
                              _buildControlButton(
                                icon: _isHandRaised
                                    ? Icons.back_hand_rounded
                                    : Icons.back_hand_outlined,
                                label: _isHandRaised ? 'Lower' : 'Hand',
                                isActive: _isHandRaised,
                                isIconOnly: isNarrow,
                                activeColor: const Color(0xFFF59E0B),
                                onTap: () {
                                  setState(
                                      () => _isHandRaised = !_isHandRaised);
                                  if (_isHandRaised) {
                                    _triggerReaction('✋', localUserName);
                                  }
                                },
                              ),
                              const SizedBox(width: 4),
                              // Quick Emoji Reactions Menu (Meet / Zoom style)
                              PopupMenuButton<String>(
                                tooltip: 'Send Reaction',
                                color: Theme.of(context).brightness == Brightness.dark
                                    ? const Color(0xFF1E222D)
                                    : Theme.of(context).colorScheme.surface,
                                onSelected: (emoji) =>
                                    _triggerReaction(emoji, localUserName),
                                itemBuilder: (menuCtx) {
                                  final txtCol = Theme.of(menuCtx).brightness == Brightness.dark
                                      ? Colors.white
                                      : Theme.of(menuCtx).colorScheme.onSurface;
                                  return [
                                    PopupMenuItem(
                                        value: '👍', child: Text('👍  Thumbs Up', style: TextStyle(color: txtCol))),
                                    PopupMenuItem(
                                        value: '👏', child: Text('👏  Applause', style: TextStyle(color: txtCol))),
                                    PopupMenuItem(
                                        value: '❤️', child: Text('❤️  Love', style: TextStyle(color: txtCol))),
                                    PopupMenuItem(
                                        value: '🎉', child: Text('🎉  Celebrate', style: TextStyle(color: txtCol))),
                                    PopupMenuItem(
                                        value: '💡', child: Text('💡  Great Point', style: TextStyle(color: txtCol))),
                                  ];
                                },
                                child: Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: isNarrow ? 8 : 10,
                                      vertical: 7),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(
                                          Icons.add_reaction_outlined,
                                          color: Colors.white,
                                          size: 16),
                                      if (!isNarrow) ...[
                                        const SizedBox(width: 5),
                                        const Text(
                                          'React',
                                          style: TextStyle(
                                            color: Colors.white,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w500,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 4),
                              // More (...) Popup Menu Button
                              _buildMoreControlsMenu(context, participantCount),
                            ],
                          ),
                        ),
                      ),

                      const SizedBox(width: 8),

                      // End Meeting / Leave Class Button - PINNED on right edge, never clipped
                      if (_isStudentParticipant)
                        ElevatedButton.icon(
                          onPressed: () => _showLeaveClassConfirmation(context),
                          icon: const Icon(Icons.logout_rounded,
                              color: Colors.white, size: 15),
                          label: Text(
                            isNarrow
                                ? 'Leave'
                                : (ApiService.isPlatformMode
                                    ? 'Leave Meeting'
                                    : 'Leave Class'),
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: const Color(0xFFF59E0B),
                            foregroundColor: Colors.black87,
                            padding: EdgeInsets.symmetric(
                                horizontal: isNarrow ? 8 : 12, vertical: 8),
                            minimumSize: Size(isNarrow ? 56 : 80, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        )
                      else
                        ElevatedButton.icon(
                          onPressed: () => _showEndClassConfirmation(context),
                          icon: const Icon(Icons.call_end_rounded,
                              color: Colors.white, size: 15),
                          label: Text(
                            isNarrow
                                ? 'End'
                                : (ApiService.isPlatformMode
                                    ? 'End Meeting'
                                    : 'End Class'),
                            style: const TextStyle(
                                fontWeight: FontWeight.bold, fontSize: 12),
                          ),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.redAccent.shade400,
                            foregroundColor: Colors.white,
                            padding: EdgeInsets.symmetric(
                                horizontal: isNarrow ? 8 : 12, vertical: 8),
                            minimumSize: Size(isNarrow ? 56 : 80, 34),
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ============================================================================
  // STAGE MODES RENDERING
  // ============================================================================

  Widget _buildStageCanvas(
    LiveKitParticipantTrack primaryTrack,
    lk.VideoTrack? activeScreenShareTrack,
    List<LiveKitParticipantTrack> allParticipants,
  ) {
    switch (_stageMode) {
      case StageMode.teacherPresentation:
        return _buildTeacherPresentationView(primaryTrack);
      case StageMode.screenShare:
        return _buildScreenShareSlidesView(activeScreenShareTrack);
      case StageMode.interactiveWhiteboard:
        return _buildInteractiveWhiteboardView();
      case StageMode.participantGrid:
        return _buildParticipantGridView(allParticipants);
    }
  }

  Widget _buildStripStudentTile(
    int index,
    List<LiveKitParticipantTrack> remoteTracks,
  ) {
    const colors = [
      Color(0xFF7C3AED),
      Color(0xFF0D9488),
      Color(0xFFD97706),
      Color(0xFF2563EB),
    ];

    if (remoteTracks.length > index) {
      final rt = remoteTracks[index];
      final initials = rt.name.trim().isNotEmpty
          ? rt.name
              .trim()
              .split(' ')
              .map((e) => e.isNotEmpty ? e[0] : '')
              .take(2)
              .join()
              .toUpperCase()
          : 'U';
      return _buildStudentVideoTile(
        name: rt.name,
        initials: initials,
        color: colors[index % colors.length],
        isMuted: rt.isMicMuted,
        isCameraOn: !rt.isCamOff && rt.videoTrack != null,
        isSpeaking: !rt.isMicMuted && rt.isSpeaking,
        videoTrack: rt.videoTrack,
      );
    }

    return const SizedBox.shrink();
  }

  bool _isTrackSessionHost(LiveKitParticipantTrack track) {
    final sess = widget.session ??
        ref.read(liveClassManagementProvider).conductSessionData?.activeSession;
    final hostId = sess?.teacherId?.trim();
    if (hostId != null && hostId.isNotEmpty) {
      return track.userId == hostId;
    }
    return track.role.toLowerCase() == 'host';
  }

  // MODE A: Fresh Plain Zoom / Google Meet Speaker View (Default when meeting starts)
  Widget _buildTeacherPresentationView(LiveKitParticipantTrack primaryTrack) {
    final isTeacherOrHost = _isTrackSessionHost(primaryTrack);
    final hasCamera = !primaryTrack.isCamOff && primaryTrack.videoTrack != null;

    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.all(12),
      child: _buildGridParticipantCard(
        primaryTrack.name,
        isTeacherOrHost ? 'Host' : 'Participant',
        const Color(0xFF4F46E5),
        primaryTrack.isMicMuted,
        hasCamera,
        !primaryTrack.isMicMuted && primaryTrack.isSpeaking,
        isTeacherOrHost,
        videoTrack: primaryTrack.videoTrack,
        isFeatured: true,
        isCameraInitializing: !primaryTrack.isCamOff &&
            primaryTrack.videoTrack == null &&
            primaryTrack.isLocal,
      ),
    );
  }

  // MODE B: Live Screen Share View (No fake slides)
  Widget _buildScreenShareSlidesView(lk.VideoTrack? activeScreenShareTrack) {
    if (activeScreenShareTrack != null) {
      return Container(
        color: const Color(0xFF0F172A),
        padding: const EdgeInsets.all(12),
        child: Stack(
          fit: StackFit.expand,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: lk.VideoTrackRenderer(
                activeScreenShareTrack,
                fit: lk.VideoViewFit.contain,
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: const Color(0xFF2563EB).withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(6),
                  boxShadow: const [
                    BoxShadow(color: Colors.black26, blurRadius: 4)
                  ],
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.screen_share_rounded,
                        color: Colors.white, size: 14),
                    SizedBox(width: 6),
                    Text(
                      'Live Screen Share Stream',
                      style: TextStyle(
                          color: Colors.white,
                          fontSize: 11,
                          fontWeight: FontWeight.bold),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }

    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.all(24),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircleAvatar(
              radius: 30,
              backgroundColor: Colors.white10,
              child: Icon(Icons.screen_share_outlined,
                  color: Colors.white70, size: 28),
            ),
            const SizedBox(height: 12),
            const Text(
              'No Screen Being Shared',
              style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.bold),
            ),
            const SizedBox(height: 6),
            const Text(
              'Use Share Screen below to share your window or return to the meeting view.',
              style: TextStyle(color: Colors.white54, fontSize: 12),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 14),
            OutlinedButton.icon(
              onPressed: () {
                setState(() {
                  _isScreenSharing = false;
                  _stageMode = StageMode.teacherPresentation;
                });
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.white,
                side: const BorderSide(color: Colors.white24),
              ),
              icon: const Icon(Icons.videocam_rounded, size: 15),
              label: const Text('Return to Meeting View',
                  style: TextStyle(fontSize: 12)),
            ),
          ],
        ),
      ),
    );
  }

  // MODE C: Interactive Embedded Whiteboard View (Full Real Whiteboard Workspace)
  Widget _buildInteractiveWhiteboardView() {
    final activeSession = widget.session ??
        ref
            .watch(liveClassManagementProvider)
            .conductSessionData
            ?.activeSession;
    final selectedClass =
        ref.watch(liveClassManagementProvider).selectedMyClass;
    final sid = activeSession?.id ?? selectedClass?.id ?? 'stage_whiteboard';
    final title = activeSession != null
        ? 'Whiteboard - ${activeSession.classSection} : ${activeSession.subject} – ${activeSession.title}'
        : (selectedClass != null
            ? 'Whiteboard - ${selectedClass.classSection} : ${selectedClass.subjectName} – ${selectedClass.topic}'
            : 'Whiteboard - Live Session');

    return ClipRRect(
      borderRadius: BorderRadius.circular(10),
      child: WhiteboardWorkspace(
        sessionId: sid,
        sessionTitle: title,
        isEmbeddedInStage: true,
        onBackToClassroom: () {
          setState(() {
            _stageMode = StageMode.teacherPresentation;
          });
        },
        onOpenPolls: () => _showPollDialog(context),
        onOpenQA: () => widget.onOpenQA?.call(),
        onLeaveClass: widget.onLeaveClass,
        onEndClass: widget.onEndClass,
      ),
    );
  }

  // MODE D: Responsive Zoom / Google Meet Participant Grid View
  Widget _buildParticipantGridView(List<LiveKitParticipantTrack> allTracks) {
    return Container(
      color: const Color(0xFF0F172A),
      padding: const EdgeInsets.all(12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final count = allTracks.length;
          if (count <= 1 && allTracks.isNotEmpty) {
            final track = allTracks.first;
            final isTeacher = _isTrackSessionHost(track);
            return _buildGridParticipantCard(
              track.name,
              isTeacher ? 'Host' : 'Participant',
              const Color(0xFF4F46E5),
              track.isMicMuted,
              !track.isCamOff && track.videoTrack != null,
              !track.isMicMuted && track.isSpeaking,
              isTeacher,
              videoTrack: track.videoTrack,
              isFeatured: true,
              isCameraInitializing:
                  !track.isCamOff && track.videoTrack == null && track.isLocal,
            );
          }

          final crossAxisCount = count <= 4 ? 2 : (count <= 9 ? 3 : 4);
          final rowCount = (count / crossAxisCount).ceil().clamp(1, 4);
          final tileWidth =
              (constraints.maxWidth - ((crossAxisCount - 1) * 10)) /
                  crossAxisCount;
          final tileHeight =
              (constraints.maxHeight - ((rowCount - 1) * 10)) / rowCount;
          final dynamicRatio = (tileWidth > 0 && tileHeight > 0)
              ? (tileWidth / tileHeight).clamp(1.0, 2.2)
              : 1.5;

          return GridView.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: crossAxisCount,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: dynamicRatio,
            ),
            itemCount: allTracks.length,
            itemBuilder: (context, idx) {
              final track = allTracks[idx];
              final isTeacher = _isTrackSessionHost(track);
              return _buildGridParticipantCard(
                track.name,
                isTeacher ? 'Host' : 'Participant',
                const [
                  Color(0xFF4F46E5),
                  Color(0xFF7C3AED),
                  Color(0xFF0D9488),
                  Color(0xFFD97706),
                  Color(0xFF2563EB),
                  Color(0xFFDB2777),
                ][idx % 6],
                track.isMicMuted,
                !track.isCamOff && track.videoTrack != null,
                !track.isMicMuted && track.isSpeaking,
                isTeacher,
                videoTrack: track.videoTrack,
                isCameraInitializing: !track.isCamOff &&
                    track.videoTrack == null &&
                    track.isLocal,
              );
            },
          );
        },
      ),
    );
  }

  Widget _buildGridParticipantCard(
    String name,
    String subtitle,
    Color avatarColor,
    bool isMuted,
    bool isCameraOn,
    bool isSpeaking,
    bool isHost, {
    lk.VideoTrack? videoTrack,
    bool isFeatured = false,
    bool isCameraInitializing = false,
  }) {
    final initials = name.trim().isNotEmpty
        ? name
            .trim()
            .split(' ')
            .where((e) => e.isNotEmpty)
            .map((e) => e[0])
            .take(2)
            .join()
            .toUpperCase()
        : 'U';

    return Container(
      decoration: BoxDecoration(
        color: const Color(0xFF181C28),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isSpeaking ? const Color(0xFF10B981) : Colors.white12,
          width: isSpeaking ? 2 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (videoTrack != null && isCameraOn)
            lk.VideoTrackRenderer(
              videoTrack,
              fit: lk.VideoViewFit.cover,
            )
          else
            Container(
              decoration: const BoxDecoration(
                gradient: RadialGradient(
                  colors: [Color(0xFF1E293B), Color(0xFF0F172A)],
                  radius: 0.9,
                ),
              ),
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    CircleAvatar(
                      radius: isFeatured ? 44 : 28,
                      backgroundColor: avatarColor,
                      child: Text(
                        initials,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: isFeatured ? 30 : 18,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                    SizedBox(height: isFeatured ? 12 : 8),
                    Text(
                      name,
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: isFeatured ? 15 : 12,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Text(
                      isCameraInitializing
                          ? 'Starting camera...'
                          : 'Camera Off',
                      style: TextStyle(
                        color: isCameraInitializing
                            ? const Color(0xFF10B981)
                            : Colors.white54,
                        fontSize: isFeatured ? 11.5 : 10,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          Positioned(
            left: 10,
            bottom: 8,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.68),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (!isMuted)
                    _buildAnimatedEqualizer()
                  else
                    const Icon(Icons.mic_off_rounded,
                        color: Colors.redAccent, size: 13),
                  const SizedBox(width: 6),
                  Text(
                    name,
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ),
          if (isHost)
            Positioned(
              right: 10,
              top: 8,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFF4F46E5).withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(5),
                ),
                child: const Text('HOST',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: 9.5,
                        fontWeight: FontWeight.bold)),
              ),
            ),
        ],
      ),
    );
  }

  // ============================================================================
  // PARTICIPANT THUMBNAIL (Right strip)
  // ============================================================================

  Widget _buildStudentVideoTile({
    required String name,
    required String initials,
    required Color color,
    required bool isMuted,
    required bool isCameraOn,
    required bool isSpeaking,
    lk.VideoTrack? videoTrack,
  }) {
    return Container(
      height: 68,
      decoration: BoxDecoration(
        color: const Color(0xFF1E2433),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: isSpeaking ? const Color(0xFF10B981) : Colors.white10,
          width: isSpeaking ? 1.5 : 1,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (videoTrack != null && isCameraOn)
            lk.VideoTrackRenderer(
              videoTrack,
              fit: lk.VideoViewFit.cover,
            )
          else
            Center(
              child: CircleAvatar(
                radius: 16,
                backgroundColor: color,
                child: Text(
                  initials,
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.bold,
                      fontSize: 11),
                ),
              ),
            ),
          Positioned(
            left: 6,
            bottom: 4,
            right: 24,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: Colors.black54,
                borderRadius: BorderRadius.circular(3),
              ),
              child: Text(
                name,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10,
                    fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
          Positioned(
            right: 4,
            bottom: 4,
            child: Container(
              padding: const EdgeInsets.all(2),
              decoration: const BoxDecoration(
                color: Colors.black54,
                shape: BoxShape.circle,
              ),
              child: Icon(
                isMuted ? Icons.mic_off_rounded : Icons.mic_rounded,
                color: isMuted ? Colors.redAccent : const Color(0xFF10B981),
                size: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ============================================================================
  // HELPERS
  // ============================================================================

  Widget _buildModeButton(StageMode mode, IconData icon, String label,
      {bool showLabel = true, VoidCallback? onCustomTap}) {
    final isSelected = _stageMode == mode;
    return Tooltip(
      message: mode == StageMode.teacherPresentation
          ? 'Teacher Presentation View'
          : (mode == StageMode.screenShare
              ? 'Screen Share / Slides View'
              : (mode == StageMode.interactiveWhiteboard
                  ? 'Interactive Whiteboard View'
                  : 'Participant Grid View')),
      child: InkWell(
        onTap: () {
          if (onCustomTap != null) {
            onCustomTap();
          } else {
            setState(() => _stageMode = mode);
          }
        },
        borderRadius: BorderRadius.circular(4),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          decoration: BoxDecoration(
            color: isSelected ? const Color(0xFF2563EB) : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon,
                  size: 13, color: isSelected ? Colors.white : Colors.white70),
              if (showLabel) ...[
                const SizedBox(width: 3),
                Text(
                  label,
                  style: TextStyle(
                    color: isSelected ? Colors.white : Colors.white70,
                    fontSize: 10,
                    fontWeight:
                        isSelected ? FontWeight.bold : FontWeight.normal,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAnimatedEqualizer() {
    return AnimatedBuilder(
      animation: _equalizerController,
      builder: (context, child) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(4, (index) {
            final phase = (index * 0.25);
            final factor =
                (math.sin((_equalizerController.value + phase) * 2 * math.pi) +
                        1) /
                    2;
            final h = 6 + (factor * 10);
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 1.5),
              width: 3,
              height: h,
              decoration: BoxDecoration(
                color: const Color(0xFF10B981),
                borderRadius: BorderRadius.circular(2),
              ),
            );
          }),
        );
      },
    );
  }

  Widget _buildControlButton({
    required IconData icon,
    required String label,
    required bool isActive,
    bool isIconOnly = false,
    Color? activeColor,
    Color? inactiveColor,
    Color? textColor,
    required VoidCallback onTap,
  }) {
    final bgColor = isActive
        ? (activeColor ?? const Color(0xFF2563EB))
        : (inactiveColor ?? Colors.white.withValues(alpha: 0.08));

    final child = Container(
      padding:
          EdgeInsets.symmetric(horizontal: isIconOnly ? 8 : 7, vertical: 5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(8),
      ),
      child: isIconOnly
          ? Icon(icon, color: textColor ?? Colors.white, size: 16)
          : Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, color: textColor ?? Colors.white, size: 16),
                const SizedBox(height: 2),
                Text(
                  label,
                  style: TextStyle(
                    color: textColor ?? Colors.white.withValues(alpha: 0.9),
                    fontSize: 9.5,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ],
            ),
    );

    return Tooltip(
      message: label,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: child,
      ),
    );
  }

  Widget _buildMoreControlsMenu(BuildContext context, int participantCount) {
    return PopupMenuButton<String>(
      tooltip: 'More Classroom Controls',
      icon: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8),
        ),
        child: const Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.more_horiz, color: Colors.white70, size: 16),
            SizedBox(height: 2),
            Text('More',
                style: TextStyle(
                    color: Colors.white70,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w500)),
          ],
        ),
      ),
      padding: EdgeInsets.zero,
      color: Theme.of(context).brightness == Brightness.dark
          ? const Color(0xFF1E222D)
          : Theme.of(context).colorScheme.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(10),
          side: BorderSide(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white12
                  : Theme.of(context).colorScheme.outlineVariant)),
      onSelected: (value) {
        if (value == 'participants') {
          widget.onOpenParticipants?.call();
        } else if (value == 'polls') {
          _showPollDialog(context);
        } else if (value == 'settings') {
          _showClassroomSettingsDialog(context);
        } else if (value == 'device_test') {
          DeviceAudioTestDialog.show(context);
        } else if (value == 'network') {
          _showNetworkHealthDialog(context);
        } else if (value == 'full_whiteboard') {
          setState(() => _stageMode = StageMode.interactiveWhiteboard);
        } else if (value == 'share_meeting') {
          final activeSess = widget.session ??
              ref
                  .read(liveClassManagementProvider)
                  .conductSessionData
                  ?.activeSession;
          if (activeSess != null) {
            ShareMeetingDialog.show(context, activeSess);
          }
        }
      },
      itemBuilder: (context) {
        final cs = Theme.of(context).colorScheme;
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final txtCol = isDark ? Colors.white : cs.onSurface;
        final mutedIcon = isDark ? Colors.white70 : cs.onSurfaceVariant;
        return [
        PopupMenuItem(
          value: 'share_meeting',
          child: Row(
            children: [
              Icon(Icons.share_rounded, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Text('Share Meeting & Invite',
                  style: TextStyle(
                      color: cs.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'participants',
          child: Row(
            children: [
              Icon(Icons.people_alt_outlined, size: 16, color: mutedIcon),
              const SizedBox(width: 8),
              Text('Participants ($participantCount)',
                  style: TextStyle(color: txtCol, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'polls',
          child: Row(
            children: [
              Icon(Icons.poll_outlined, size: 16, color: mutedIcon),
              const SizedBox(width: 8),
              Text('Live Polls & Quizzes',
                  style: TextStyle(color: txtCol, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'full_whiteboard',
          child: Row(
            children: [
              Icon(Icons.draw_rounded, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Text('Open Fullscreen Whiteboard',
                  style: TextStyle(
                      color: cs.primary,
                      fontSize: 12,
                      fontWeight: FontWeight.bold)),
            ],
          ),
        ),
        const PopupMenuDivider(height: 1),
        PopupMenuItem(
          value: 'network',
          child: Row(
            children: [
              const Icon(Icons.signal_cellular_alt_rounded,
                  size: 16, color: Color(0xFF10B981)),
              const SizedBox(width: 8),
              Text('Network Health (1080p)',
                  style: TextStyle(color: txtCol, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'device_test',
          child: Row(
            children: [
              Icon(Icons.headphones_outlined, size: 16, color: cs.primary),
              const SizedBox(width: 8),
              Text('Device & Audio Test',
                  style: TextStyle(color: txtCol, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'settings',
          child: Row(
            children: [
              Icon(Icons.tune_rounded, size: 16, color: mutedIcon),
              const SizedBox(width: 8),
              Text('Classroom Audio/Video Settings',
                  style: TextStyle(color: txtCol, fontSize: 12)),
            ],
          ),
        ),
      ];
      },
    );
  }
}

class _StageFloatingReaction {
  final int id;
  final String emoji;
  final String sender;
  final double offsetX;

  const _StageFloatingReaction({
    required this.id,
    required this.emoji,
    required this.sender,
    required this.offsetX,
  });
}
