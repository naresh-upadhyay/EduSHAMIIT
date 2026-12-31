import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import '../../providers/auth_provider.dart';
import '../../providers/role_provider.dart';
import '../../services/api_service.dart';
import 'models/live_class_models.dart';
import 'providers/live_class_management_provider.dart';
import 'services/in_app_live_room_service.dart';
import 'utils/meeting_link_helper.dart';
import 'widgets/live_class_chat_panel.dart';
import 'widgets/live_classroom_stage.dart';
import 'widgets/share_meeting_dialog.dart';

/// Standalone, organization-protected Live Meeting Room page mounted at `/meet/:meetingRef`.
/// Accessible from Calendar, Live Class Management, Teacher/Student portals, or direct URL.
class MeetingRoomScreen extends ConsumerStatefulWidget {
  final String meetingRef;
  final String? launchToken;
  final bool startIfHost;

  const MeetingRoomScreen({
    super.key,
    required this.meetingRef,
    this.launchToken,
    this.startIfHost = false,
  });

  @override
  ConsumerState<MeetingRoomScreen> createState() => _MeetingRoomScreenState();
}

class _MeetingRoomScreenState extends ConsumerState<MeetingRoomScreen> {
  bool _isLoading = true;
  String? _errorMessage;
  int? _errorStatusCode;
  ActiveLiveSession? _session;
  bool _isHost = false;
  bool _isFullscreen = false;
  bool _showSidePanel = false;
  int _sidePanelTab = 0; // 0: Chat, 1: Participants, 2: Q&A
  bool _hasHandledSessionEnd = false;
  StreamSubscription<Map<String, dynamic>>? _roomEventSub;
  Timer? _waitingRetryTimer;
  final GlobalKey<LiveClassChatPanelState> _chatPanelKey =
      GlobalKey<LiveClassChatPanelState>();

  @override
  void initState() {
    super.initState();
    _roomEventSub = ref.read(liveRoomServiceProvider).pollStream.listen((event) {
      final type = event['type']?.toString();
      if (type == 'session_ended' ||
          type == 'class_ended' ||
          type == 'meeting.ended') {
        _handleHostEndedMeeting();
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _authorizeAndConnect();
    });
  }

  @override
  void dispose() {
    _waitingRetryTimer?.cancel();
    _roomEventSub?.cancel();
    super.dispose();
  }

  Future<void> _handleHostEndedMeeting() async {
    if (_hasHandledSessionEnd || !mounted) return;
    _hasHandledSessionEnd = true;
    try {
      await ref.read(liveRoomServiceProvider).leaveRoom();
    } catch (_) {}
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('The host has ended this meeting for all participants.'),
        backgroundColor: Color(0xFFEF4444),
        duration: Duration(seconds: 3),
      ),
    );
    _navigateBack();
  }

  Map<String, String> _resolveAuthUser() {
    final authState = ref.read(authProvider);
    final user = authState.userData;
    final id = (user?['id']?.toString().trim().isNotEmpty == true)
        ? user!['id'].toString().trim()
        : '';
    final name = (user?['full_name']?.toString().trim().isNotEmpty == true)
        ? user!['full_name'].toString().trim()
        : ((user?['name']?.toString().trim().isNotEmpty == true)
            ? user!['name'].toString().trim()
            : 'User');
    final role = (user?['role']?.toString().trim().isNotEmpty == true)
        ? user!['role'].toString().trim()
        : authState.role.value;
    return {'id': id, 'name': name, 'role': role};
  }

  Future<void> _authorizeAndConnect() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
      _errorStatusCode = null;
    });

    try {
      _waitingRetryTimer?.cancel();
      final encodedRef = Uri.encodeComponent(widget.meetingRef.trim());
      final res = await ApiService().post(
        '/live-classes/meetings/$encodedRef/authorize-join',
        {
          if (widget.launchToken != null && widget.launchToken!.trim().isNotEmpty)
            'token': widget.launchToken!.trim(),
          'start_if_host': widget.startIfHost,
        },
      );

      final data = res['data'] as Map<String, dynamic>?;
      if (data == null || data['authorized'] != true) {
        throw ApiException('You are not authorized to join this meeting.');
      }

      final sessionMap =
          Map<String, dynamic>.from(data['session'] as Map? ?? {});
      final session = ActiveLiveSession.fromJson(sessionMap);
      final isHost = data['is_host'] == true;
      final isCoHost = data['is_co_host'] == true;
      final canRecord = data['can_record'] == true || isHost || isCoHost;
      final prefetchedToken = data['livekit_token']?.toString();
      final prefetchedSfuUrl = data['livekit_url']?.toString();
      final iceServers = data['ice_servers'] is List ? List<dynamic>.from(data['ice_servers'] as List) : null;
      final sessionIsRecording = session.recordingStatus.toUpperCase() == 'RECORDING' || session.recordingStatus.toUpperCase() == 'ACTIVE';

      final auth = _resolveAuthUser();
      final roomService = ref.read(liveRoomServiceProvider);
      roomService.initRoomConfig(
        liveClassId: session.id,
        currentUserId: auth['id']!,
        currentUserName: auth['name']!,
        currentUserRole: isHost
            ? 'host'
            : (isCoHost ? 'co_host' : auth['role']!),
        prefetchedToken: prefetchedToken,
        prefetchedSfuUrl: prefetchedSfuUrl,
        iceServers: iceServers,
        isHost: isHost,
        isCoHost: isCoHost,
        canRecord: canRecord,
        isRecording: sessionIsRecording,
        recordingStartedBy: session.teacherName,
      );
      roomService.updatePermissions(
        allowStudentMic: session.allowStudentMic,
        allowStudentCam: session.allowStudentCam,
        allowStudentShare: session.allowStudentShare,
        allowChat: session.allowChat,
        allowReactions: session.allowReactions,
      );

      roomService
          .initializeRoom()
          .timeout(const Duration(seconds: 20))
          .catchError((e) {
        debugPrint('[MeetingRoomScreen] LiveKit SFU async connect notice: $e');
      });

      // Lock active conduct session synchronously before mounting chat/Q&A/poll panels
      final liveNotifier = ref.read(liveClassManagementProvider.notifier);
      liveNotifier.setActiveConductSessionId(session.id);
      liveNotifier.loadConductSession(session.id).catchError((_) {});

      if (!mounted) return;
      setState(() {
        _session = session;
        _isHost = isHost;
        _isLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      final msg = e.message;
      int? code;
      if (msg.toLowerCase().contains('waiting room') ||
          msg.toLowerCase().contains('admit') ||
          msg.toLowerCase().contains('locked')) {
        code = 423;
        _waitingRetryTimer?.cancel();
        _waitingRetryTimer = Timer.periodic(const Duration(seconds: 5), (_) {
          if (mounted) _authorizeAndConnect();
        });
      } else if (msg.toLowerCase().contains('outside organization') ||
          msg.toLowerCase().contains('different organization') ||
          msg.toLowerCase().contains('access denied') ||
          msg.toLowerCase().contains('not assigned') ||
          msg.toLowerCase().contains('cancelled') ||
          msg.toLowerCase().contains('token credentials')) {
        code = 403;
      } else if (msg.toLowerCase().contains('not found')) {
        code = 404;
      }
      setState(() {
        _errorMessage = msg;
        _errorStatusCode = code;
        _isLoading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _isLoading = false;
      });
    }
  }

  void _navigateBack() {
    if (context.canPop()) {
      context.pop();
      return;
    }
    final role = ref.read(authProvider).role;
    if (role == UserRole.teacher) {
      context.go('/teacher/live-classes');
    } else if (role == UserRole.student || role == UserRole.parent) {
      context.go('/student/live-classes');
    } else {
      context.go('/admin/live-classes?tab=0');
    }
  }

  Future<void> _handleLeaveOrEnd({required bool endClass}) async {
    final session = _session;
    if (session != null) {
      if (endClass && _isHost) {
        await ref.read(liveClassManagementProvider.notifier).endClass(session.id);
      } else {
        try {
          await ref.read(liveRoomServiceProvider).leaveRoom();
        } catch (_) {}
      }
    }
    if (mounted) {
      _navigateBack();
    }
  }

  @override
  Widget build(BuildContext context) {
    final conductSess = ref.watch(liveClassManagementProvider).conductSessionData?.activeSession;
    if (!_hasHandledSessionEnd &&
        _session != null &&
        conductSess != null &&
        conductSess.id == _session!.id &&
        _session!.isLive &&
        !(widget.startIfHost && _isHost)) {
      final st = conductSess.status.toLowerCase();
      if (!conductSess.isLive && (st == 'completed' || st == 'recorded' || st == 'cancelled')) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _handleHostEndedMeeting();
        });
      }
    }
    if (_isLoading) {
      return Scaffold(
        backgroundColor: const Color(0xFF0B0E17),
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const CircularProgressIndicator(color: Color(0xFF3B82F6)),
              const SizedBox(height: 18),
              const Text(
                'Verifying organization credentials & securing meeting room...',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 15,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Room: ${widget.meetingRef}',
                style: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
              ),
            ],
          ),
        ),
      );
    }

    if (_errorMessage != null || _session == null) {
      final isForbidden = _errorStatusCode == 403;
      final isWaitingOrLocked = _errorStatusCode == 423;
      return Scaffold(
        backgroundColor: const Color(0xFF0B0E17),
        body: Center(
          child: Container(
            constraints: const BoxConstraints(maxWidth: 460),
            margin: const EdgeInsets.all(24),
            padding: const EdgeInsets.all(28),
            decoration: BoxDecoration(
              color: const Color(0xFF13182C),
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: isForbidden
                    ? const Color(0xFFEF4444).withValues(alpha: 0.45)
                    : (isWaitingOrLocked
                        ? const Color(0xFF3B82F6).withValues(alpha: 0.5)
                        : const Color(0xFF334155)),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.4),
                  blurRadius: 24,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: (isForbidden
                            ? const Color(0xFFEF4444)
                            : (isWaitingOrLocked
                                ? const Color(0xFF3B82F6)
                                : const Color(0xFFF59E0B)))
                        .withValues(alpha: 0.14),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(
                    isForbidden
                        ? Icons.gpp_bad_rounded
                        : (isWaitingOrLocked
                            ? Icons.hourglass_top_rounded
                            : Icons.videocam_off_rounded),
                    color: isForbidden
                        ? const Color(0xFFF87171)
                        : (isWaitingOrLocked
                            ? const Color(0xFF60A5FA)
                            : const Color(0xFFFBBF24)),
                    size: 30,
                  ),
                ),
                const SizedBox(height: 16),
                Text(
                  isForbidden
                      ? 'Organization Access Restricted'
                      : (isWaitingOrLocked
                          ? 'Waiting for Host / Room Locked'
                          : 'Unable to Join Meeting'),
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.bold,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 10),
                Text(
                  _errorMessage ?? 'Meeting could not be loaded.',
                  style: const TextStyle(
                    color: Color(0xFF94A3B8),
                    fontSize: 13,
                    height: 1.45,
                  ),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 22),
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    OutlinedButton.icon(
                      onPressed: _authorizeAndConnect,
                      icon: const Icon(Icons.refresh_rounded, size: 16),
                      label: const Text('Retry'),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: const BorderSide(color: Color(0xFF334155)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 11),
                      ),
                    ),
                    const SizedBox(width: 12),
                    ElevatedButton.icon(
                      onPressed: _navigateBack,
                      icon: const Icon(Icons.arrow_back_rounded, size: 16),
                      label: const Text('Go Back'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 11),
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

    final session = _session!;
    final conductState = ref.watch(liveClassManagementProvider);
    final uniqueUrl =
        MeetingLinkHelper.buildUniqueMeetingUrl(code: session.roomCode);

    return Scaffold(
      backgroundColor: const Color(0xFF090B15),
      body: SafeArea(
        child: Column(
          children: [
            // Standalone Top Security & Meeting Bar (Responsive across Mobile/Tablet/Desktop)
            LayoutBuilder(
              builder: (context, headerConstraints) {
                final isCompactHeader = headerConstraints.maxWidth < 760;
                return Container(
                  padding: EdgeInsets.symmetric(
                      horizontal: isCompactHeader ? 8 : 16, vertical: 10),
                  decoration: const BoxDecoration(
                    color: Color(0xFF13182C),
                    border: Border(
                      bottom: BorderSide(color: Color(0xFF1F293D)),
                    ),
                  ),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_rounded,
                            color: Colors.white, size: 20),
                        tooltip: 'Exit meeting view',
                        onPressed: () => _handleLeaveOrEnd(endClass: false),
                      ),
                      const SizedBox(width: 4),
                      Container(
                        padding: const EdgeInsets.all(7),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: const Icon(Icons.videocam_rounded,
                            color: Color(0xFF60A5FA), size: 18),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Row(
                              children: [
                                Flexible(
                                  child: Text(
                                    session.title,
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: isCompactHeader ? 13.5 : 15,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Container(
                                  padding: EdgeInsets.symmetric(
                                      horizontal: isCompactHeader ? 5 : 7,
                                      vertical: 2),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF10B981)
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(12),
                                    border: Border.all(
                                        color: const Color(0xFF10B981)
                                            .withValues(alpha: 0.4)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const Icon(Icons.verified_user_rounded,
                                          size: 11, color: Color(0xFF34D399)),
                                      if (!isCompactHeader) ...[
                                        const SizedBox(width: 4),
                                        const Text(
                                          'ORG VERIFIED',
                                          style: TextStyle(
                                            color: Color(0xFF34D399),
                                            fontSize: 10,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 2),
                            Text(
                              '${session.classSection} • ${session.subject} • ${session.teacherName}',
                              style: const TextStyle(
                                color: Color(0xFF94A3B8),
                                fontSize: 11,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      if (!isCompactHeader)
                        InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: uniqueUrl));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                backgroundColor: Color(0xFF10B981),
                                content: Text(
                                    'Unique meeting URL copied to clipboard!'),
                              ),
                            );
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0F172A),
                              borderRadius: BorderRadius.circular(8),
                              border:
                                  Border.all(color: const Color(0xFF334155)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.link_rounded,
                                    size: 14, color: Color(0xFF60A5FA)),
                                const SizedBox(width: 6),
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 210),
                                  child: Text(
                                    uniqueUrl,
                                    style: const TextStyle(
                                      color: Color(0xFFE2E8F0),
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                const Icon(Icons.copy_rounded,
                                    size: 13, color: Color(0xFF94A3B8)),
                              ],
                            ),
                          ),
                        )
                      else
                        IconButton(
                          icon: const Icon(Icons.link_rounded,
                              color: Color(0xFF60A5FA), size: 19),
                          tooltip: 'Copy meeting URL',
                          onPressed: () {
                            Clipboard.setData(ClipboardData(text: uniqueUrl));
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                backgroundColor: Color(0xFF10B981),
                                content: Text(
                                    'Unique meeting URL copied to clipboard!'),
                              ),
                            );
                          },
                        ),
                      IconButton(
                        icon: const Icon(Icons.share_rounded,
                            color: Color(0xFF94A3B8), size: 19),
                        tooltip: 'Share meeting invite',
                        onPressed: () =>
                            ShareMeetingDialog.show(context, session),
                      ),
                      IconButton(
                        icon: Icon(
                          Icons.chat_bubble_outline_rounded,
                          color: _showSidePanel
                              ? const Color(0xFF60A5FA)
                              : const Color(0xFF94A3B8),
                          size: 19,
                        ),
                        tooltip: 'Toggle Chat / Participants / Q&A',
                        onPressed: () {
                          setState(() => _showSidePanel = !_showSidePanel);
                        },
                      ),
                    ],
                  ),
                );
              },
            ),

            // Main Stage + Responsive Chat/Participants Drawer (Overlay on Mobile/Tablet, Docked on Desktop)
            Expanded(
              child: LayoutBuilder(
                builder: (context, bodyConstraints) {
                  final useOverlayDrawer = bodyConstraints.maxWidth < 900;
                  final stageWidget = Padding(
                    padding: EdgeInsets.all(useOverlayDrawer ? 6 : 12),
                    child: LiveClassroomStage(
                      session: session,
                      participants:
                          conductState.conductSessionData?.participants ??
                              const [],
                      isFullscreen: _isFullscreen,
                      onToggleFullscreen: () {
                        setState(() => _isFullscreen = !_isFullscreen);
                      },
                      onOpenChat: () {
                        setState(() {
                          _sidePanelTab = 0;
                          _showSidePanel = true;
                        });
                      },
                      onOpenParticipants: () {
                        setState(() {
                          _sidePanelTab = 1;
                          _showSidePanel = true;
                        });
                      },
                      onOpenQA: () {
                        setState(() {
                          _sidePanelTab = 2;
                          _showSidePanel = true;
                        });
                      },
                      onLeaveClass: () => _handleLeaveOrEnd(endClass: false),
                      onEndClass: _isHost
                          ? () => _handleLeaveOrEnd(endClass: true)
                          : () => _handleLeaveOrEnd(endClass: false),
                    ),
                  );

                  final panelWidget = LiveClassChatPanel(
                    key: _chatPanelKey,
                    participants: conductState.conductSessionData?.participants,
                    initialTabIndex: _sidePanelTab,
                    onClose: () => setState(() => _showSidePanel = false),
                  );

                  if (!useOverlayDrawer) {
                    return Row(
                      children: [
                        Expanded(child: stageWidget),
                        if (_showSidePanel)
                          SizedBox(
                            width: 340,
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                              child: panelWidget,
                            ),
                          ),
                      ],
                    );
                  }

                  return Stack(
                    children: [
                      Positioned.fill(child: stageWidget),
                      if (_showSidePanel) ...[
                        Positioned.fill(
                          child: GestureDetector(
                            onTap: () => setState(() => _showSidePanel = false),
                            child: Container(color: Colors.black54),
                          ),
                        ),
                        Positioned(
                          top: 8,
                          bottom: 8,
                          right: 8,
                          width: (bodyConstraints.maxWidth * 0.90)
                              .clamp(260.0, 360.0),
                          child: Material(
                            color: Colors.transparent,
                            elevation: 16,
                            child: panelWidget,
                          ),
                        ),
                      ],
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
}
