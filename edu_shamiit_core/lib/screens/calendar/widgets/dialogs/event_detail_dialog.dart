import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import '../../models/calendar_models.dart';
import '../../providers/calendar_provider.dart';
import '../../../live_classes/utils/meeting_link_helper.dart';
import '../../../../utils/date_formatter.dart';

class EventDetailDialog extends ConsumerStatefulWidget {
  final ScheduleModel schedule;
  final VoidCallback onEdit;
  final VoidCallback onDuplicate;
  final VoidCallback onDelete;
  final Function(String reason, String recurrenceScope, String? targetInstanceDate)? onCancel;
  final Function(String status, String? reason) onRSVP;
  final Function(String commentText) onAddComment;

  const EventDetailDialog({
    super.key,
    required this.schedule,
    required this.onEdit,
    required this.onDuplicate,
    required this.onDelete,
    this.onCancel,
    required this.onRSVP,
    required this.onAddComment,
  });

  @override
  ConsumerState<EventDetailDialog> createState() => _EventDetailDialogState();
}

class _EventDetailDialogState extends ConsumerState<EventDetailDialog> {
  final _commentController = TextEditingController();
  late List<ScheduleCommentModel> _comments;
  late List<ScheduleParticipantModel> _participants;
  String? _myRSVPStatus;
  String? _freshTripStatus;
  String? _freshTripId;

  @override
  void initState() {
    super.initState();
    _comments = List.from(widget.schedule.comments);
    _participants = List.from(widget.schedule.participants);
    
    _resolveMyRSVP();
    _fetchFreshScheduleDetails();
    _fetchFreshTripStatus();
  }

  void _resolveMyRSVP() {
    final user = ref.read(authProvider).userData;
    final currentUserId = user?['id']?.toString().trim().toLowerCase();
    if (currentUserId != null && currentUserId.isNotEmpty) {
      for (final p in _participants) {
        if (p.userId?.toString().trim().toLowerCase() == currentUserId) {
          _myRSVPStatus = (p.rsvpStatus.isNotEmpty) ? p.rsvpStatus.toLowerCase() : 'pending';
          break;
        }
      }
    }
  }

  Future<void> _fetchFreshScheduleDetails() async {
    try {
      final res = await ApiService().get('/schedules/${widget.schedule.id}', useCache: false);
      if (res['success'] == true && res['data'] != null) {
        final data = res['data'];
        final rawParts = data['participants'] as List<dynamic>? ?? [];
        final freshParts = rawParts.map((p) => ScheduleParticipantModel.fromJson(Map<String, dynamic>.from(p))).toList();
        
        final rawComms = data['comments'] as List<dynamic>? ?? [];
        final freshComms = rawComms.map((c) => ScheduleCommentModel.fromJson(Map<String, dynamic>.from(c))).toList();

        final uniqueParts = <ScheduleParticipantModel>[];
        final seenUserIds = <String>{};
        for (final p in freshParts) {
          final uid = p.userId;
          if (uid != null && uid.isNotEmpty) {
            if (!seenUserIds.contains(uid)) {
              seenUserIds.add(uid);
              uniqueParts.add(p);
            }
          } else {
            uniqueParts.add(p);
          }
        }

        final tripStatus = (data['trip_status'] ?? data['live_trip_status'])?.toString();
        final tripId = data['trip_id']?.toString();

        if (mounted) {
          setState(() {
            _participants = uniqueParts;
            if (freshComms.isNotEmpty || _comments.isEmpty) {
              _comments = freshComms;
            }
            if (tripStatus != null && tripStatus.isNotEmpty) {
              _freshTripStatus = tripStatus;
            }
            if (tripId != null && tripId.isNotEmpty) {
              _freshTripId = tripId;
            }
            _resolveMyRSVP();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _fetchFreshTripStatus() async {
    final String? lookupId = (widget.schedule.tripId != null && widget.schedule.tripId!.isNotEmpty)
        ? widget.schedule.tripId
        : (widget.schedule.routeId != null && widget.schedule.routeId!.isNotEmpty ? widget.schedule.id : null);
    if (lookupId == null || lookupId.isEmpty) return;
    try {
      final res = await ApiService().get('/transport/driver/trips/$lookupId/state', useCache: false);
      if (res['data'] != null) {
        final freshData = res['data'];
        final status = (freshData['status'] ?? freshData['trip']?['status'])?.toString();
        final tripId = freshData['trip_id']?.toString() ?? freshData['trip']?['id']?.toString();
        if (mounted) {
          setState(() {
            if (status != null && status.isNotEmpty) _freshTripStatus = status;
            if (tripId != null && tripId.isNotEmpty) _freshTripId = tripId;
          });
        }
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _commentController.dispose();
    super.dispose();
  }

  void _submitComment() {
    final text = _commentController.text.trim();
    if (text.isNotEmpty) {
      _commentController.clear();
      final user = ref.read(authProvider).userData;
      final userName = user?['full_name']?.toString() ?? 'You';

      setState(() {
        _comments.add(
          ScheduleCommentModel(
            id: 'local_${DateTime.now().millisecondsSinceEpoch}',
            userId: user?['id']?.toString() ?? 'current_user',
            fullName: userName,
            commentText: text,
            createdAt: DateTime.now(),
          ),
        );
      });

      widget.onAddComment(text);
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) {
          _fetchFreshScheduleDetails();
        }
      });
    }
  }

  void _showCancelReasonDialog(BuildContext context, ScheduleModel s) {
    final reasonController = TextEditingController();
    final bool isRecurringOrInst = s.isRecurring || s.id.contains('_inst_') || s.recurringParentId != null;
    String selectedScope = 'this_event';
    String? instanceDate;

    if (s.id.contains('_inst_')) {
      final parts = s.id.split('_inst_');
      if (parts.length > 1) {
        instanceDate = parts[1];
      }
    } else {
      instanceDate = DateFormat('yyyy-MM-dd').format(s.startTime.toLocal());
    }

    showDialog(
      context: context,
      builder: (dlgCtx) {
        final isDark = Theme.of(dlgCtx).brightness == Brightness.dark;
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  const Icon(Icons.cancel_outlined, color: Color(0xFFEF4444), size: 24),
                  const SizedBox(width: 10),
                  Flexible(
                    child: Text(
                      'Cancel Schedule',
                      style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: math.min(
                    440.0, MediaQuery.sizeOf(context).width - 80),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Please provide a reason for cancelling this schedule so all participants are informed.',
                      style: TextStyle(fontSize: 13, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
                    ),
                    if (isRecurringOrInst) ...[
                      const SizedBox(height: 14),
                      Text(
                        'Cancellation Scope:',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: isDark ? Colors.white : const Color(0xFF1E293B)),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 8,
                        children: [
                          ChoiceChip(
                            label: const Text('This event only', style: TextStyle(fontSize: 11)),
                            selected: selectedScope == 'this_event',
                            onSelected: (val) {
                              if (val) setDlgState(() => selectedScope = 'this_event');
                            },
                          ),
                          ChoiceChip(
                            label: const Text('All events in series', style: TextStyle(fontSize: 11)),
                            selected: selectedScope == 'entire_series',
                            onSelected: (val) {
                              if (val) setDlgState(() => selectedScope = 'entire_series');
                            },
                          ),
                        ],
                      ),
                    ],
                    const SizedBox(height: 14),
                    TextField(
                      controller: reasonController,
                      maxLines: 3,
                      style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 13),
                      decoration: InputDecoration(
                        hintText: 'Enter cancellation reason...',
                        hintStyle: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dlgCtx),
                  child: Text('Keep Schedule', style: TextStyle(color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B))),
                ),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444),
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  icon: const Icon(Icons.block_rounded, size: 16),
                  label: const Text('Confirm'),
                  onPressed: () {
                    final reason = reasonController.text.trim();
                    if (reason.isEmpty) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('Please enter a cancellation reason.')),
                      );
                      return;
                    }
                    Navigator.pop(dlgCtx);
                    Navigator.pop(context);
                    if (widget.onCancel != null) {
                      widget.onCancel!(reason, selectedScope, instanceDate);
                    }
                  },
                ),
              ],
            );
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    // Watch live schedule in state if available
    final calState = ref.watch(calendarProvider);
    final liveSchedule = calState.schedules.firstWhere(
      (s) => s.id == widget.schedule.id || s.id == widget.schedule.id.split('_inst_')[0],
      orElse: () => widget.schedule,
    );

    final s = liveSchedule;
    final user = ref.watch(authProvider).userData ?? ApiService.platformUser;
    final currentUserId = user?['id']?.toString();
    final normUserId = currentUserId?.trim().toLowerCase();
    final userRole = user?['role']?.toString().toLowerCase() ?? '';

    // Participant permission check
    ScheduleParticipantModel? myParticipant;
    if (normUserId != null && normUserId.isNotEmpty) {
      try {
        myParticipant = _participants.firstWhere(
          (p) => p.userId?.toString().trim().toLowerCase() == normUserId,
          orElse: () => s.participants.firstWhere(
            (p) => p.userId?.toString().trim().toLowerCase() == normUserId,
          ),
        );
      } catch (_) {}
    }

    final pPerm = myParticipant?.permission.toLowerCase() ?? 'can_view';
    final hasWritePerm = pPerm == 'read_write' || pPerm == 'can_edit' || pPerm == 'can_manage';

    final isActualCreator = (s.organizerId != null && s.organizerId!.trim().toLowerCase() == normUserId) ||
        (s.createdBy != null && s.createdBy!.trim().toLowerCase() == normUserId);

    final isAdminOrOwner = userRole == 'super_admin' ||
        userRole == 'admin' ||
        userRole == 'owner' ||
        userRole == 'platform_owner' ||
        userRole == 'platform_super_admin' ||
        userRole == 'company_owner' ||
        user?['is_platform_owner'] == true ||
        user?['is_company_owner'] == true ||
        user?['is_super_owner'] == true;

    final isOwner = isActualCreator || isAdminOrOwner || (s.organizerId == null && s.createdBy == null);
    final canManage = isOwner || hasWritePerm;
    final isOrganizer = isActualCreator || (s.organizerId == null && s.createdBy == null && isAdminOrOwner);

    // Is current user an attendee / participant of this schedule?
    final isAttendee = myParticipant != null ||
        _participants.any((p) => p.userId?.toString().trim().toLowerCase() == normUserId) ||
        s.participants.any((p) => p.userId?.toString().trim().toLowerCase() == normUserId);

    // Show RSVP if user is an attendee, OR if user is not the actual creator (and event is not a pure holiday)
    final showRSVP = isAttendee || (!isActualCreator && s.scheduleType.toLowerCase() != 'holiday');

    // Immediate sync for RSVP status if not yet set
    if (_myRSVPStatus == null && myParticipant != null) {
      _myRSVPStatus = (myParticipant.rsvpStatus.isNotEmpty) ? myParticipant.rsvpStatus.toLowerCase() : 'pending';
    }

    // Sync comments if live list has more comments
    if (s.comments.length > _comments.length) {
      _comments = List.from(s.comments);
    }

    // Tally RSVP metrics for Organizer
    final acceptedCount = _participants.where((p) => p.rsvpStatus == 'accepted').length;
    final declinedCount = _participants.where((p) => p.rsvpStatus == 'declined').length;
    final tentativeCount = _participants.where((p) => p.rsvpStatus == 'tentative').length;
    final pendingCount = _participants.where((p) => p.rsvpStatus == 'pending' || p.rsvpStatus.isEmpty).length;

    // Responsive measurements
    final screenWidth = MediaQuery.sizeOf(context).width;
    final screenHeight = MediaQuery.sizeOf(context).height;
    final isMobile = screenWidth < 600;
    final isTablet = screenWidth >= 600 && screenWidth < 1100;

    // Fluid text scale: 0.72 at 270px → 1.0 at 550px+
    final double ts = (screenWidth / 550).clamp(0.72, 1.0);

    final timeSpan = isMobile
        ? '${DateFormatter.formatDateWithWeekday(s.startTime, preserveMidnightDate: false)}\n${DateFormatter.formatTime(s.startTime)} \u2013 ${DateFormatter.formatTime(s.endTime)}'
        : '${DateFormatter.formatDateWithWeekday(s.startTime, shortWeekday: false, preserveMidnightDate: false)}\n${DateFormatter.formatTime(s.startTime)} \u2013 ${DateFormatter.formatTime(s.endTime)}';

    final dialogWidth = isMobile
        ? screenWidth - 16
        : (isTablet ? (screenWidth * 0.75).clamp(400.0, 620.0) : 620.0);
    final dialogMaxHeight = isMobile
        ? screenHeight * 0.94
        : (screenHeight * 0.85).clamp(400.0, 720.0);
    final dialogPadding = EdgeInsets.symmetric(
      horizontal: isMobile ? 8 : 24,
      vertical: isMobile ? 8 : 24,
    );
    final contentPadding = EdgeInsets.symmetric(
      horizontal: isMobile ? 10 : 24,
      vertical: isMobile ? 10 : 24,
    );

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.primaryColor;

    return Dialog(
      backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      insetPadding: dialogPadding,
      child: Container(
        width: dialogWidth,
        constraints: BoxConstraints(maxHeight: dialogMaxHeight),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(16),
        ),
        child: Column(
          children: [
            // Modal Top Header
            _buildHeader(context, s, canManage, isOwner, isMobile),

            // Main Content Area
            Expanded(
              child: ListView(
                padding: contentPadding,
                children: [
                  // Cancelled Banner
                  if (s.status == 'cancelled') ...[
                    Container(
                      margin: const EdgeInsets.only(bottom: 16),
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF450A0A) : const Color(0xFFFEF2F2),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: isDark ? const Color(0xFF991B1B) : const Color(0xFFFCA5A5), width: 1.5),
                      ),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Icon(Icons.cancel_rounded, color: Color(0xFFEF4444), size: 22),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'THIS SCHEDULE HAS BEEN CANCELLED',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B)),
                                ),
                                if (s.cancellationReason != null && s.cancellationReason!.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    'Reason: ${s.cancellationReason}',
                                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: isDark ? const Color(0xFFFCA5A5) : const Color(0xFFB91C1C)),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  // Title
                  Text(
                    s.title,
                    style: TextStyle(
                      fontSize: (20 * ts).roundToDouble(),
                      fontWeight: FontWeight.w800,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      letterSpacing: -0.4,
                    ),
                  ),
                  SizedBox(height: isMobile ? 10 : 14),

                  // Attendance Requirement Banner
                  _buildAttendanceRoleBanner(context, s),

                  // Transport Route & Driver Trip Execution Banner
                  if ((s.routeId != null && s.routeId!.isNotEmpty) || (s.routeName != null && s.routeName!.isNotEmpty)) ...[
                    _buildTransportRouteCard(context, s, isMobile, ts),
                    SizedBox(height: isMobile ? 10 : 14),
                  ],

                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(Icons.access_time_rounded, size: (18 * ts).roundToDouble(), color: primaryColor),
                      SizedBox(width: isMobile ? 8 : 12),
                      Expanded(
                        child: Text(
                          timeSpan,
                          style: TextStyle(
                            fontSize: (13 * ts).roundToDouble(),
                            fontWeight: FontWeight.w600,
                            color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                    ],
                  ),
                  SizedBox(height: isMobile ? 10 : 14),

                  // Location
                  if (s.locationName != null || s.room != null) ...[
                    Row(
                      children: [
                        Icon(Icons.location_on_outlined, size: (18 * ts).roundToDouble(), color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                        SizedBox(width: isMobile ? 8 : 12),
                        Expanded(
                          child: Text(
                            '${s.locationName ?? ""} ${s.room != null ? "\u2022 Room ${s.room!}" : ""}',
                            style: TextStyle(fontSize: (13 * ts).roundToDouble(), fontWeight: FontWeight.w600, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155)),
                            overflow: TextOverflow.ellipsis,
                            maxLines: 2,
                          ),
                        ),
                      ],
                    ),
                    SizedBox(height: isMobile ? 10 : 14),
                  ],

                  // Virtual Video Meeting
                  if (s.virtualMeetingUrl != null || s.scheduleType.toLowerCase() == 'class') ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: primaryColor.withValues(alpha: isDark ? 0.2 : 0.08),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: primaryColor.withValues(alpha: isDark ? 0.5 : 0.2)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.videocam_rounded, color: primaryColor, size: (20 * ts).roundToDouble()),
                          SizedBox(width: isMobile ? 6 : 10),
                          Expanded(
                            child: Text(
                              isMobile ? 'Video Conference' : 'Join Video Conference',
                              style: TextStyle(fontSize: (13 * ts).roundToDouble(), fontWeight: FontWeight.w800, color: isDark ? Color.lerp(primaryColor, Colors.white, 0.4)! : primaryColor),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          ElevatedButton(
                            onPressed: () async {
                              final rawUrl = s.virtualMeetingUrl;
                              if (rawUrl == null ||
                                  rawUrl.trim().isEmpty ||
                                  MeetingLinkHelper.isInternalMeetingUrl(rawUrl)) {
                                final meetingRef =
                                    MeetingLinkHelper.extractMeetingRef(rawUrl) ?? s.id;
                                final router = GoRouter.of(context);
                                Navigator.of(context).pop();
                                router.push(MeetingLinkHelper.buildMeetingRoutePath(meetingRef));
                                return;
                              }
                              final uri = Uri.parse(rawUrl);
                              if (await canLaunchUrl(uri)) {
                                await launchUrl(uri, mode: LaunchMode.externalApplication);
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: primaryColor,
                              foregroundColor: Colors.white,
                              padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 14, vertical: 8),
                              minimumSize: Size.zero,
                              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                            ),
                            child: Text(isMobile ? 'Join' : 'Join Now', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                  ],

                  // Description
                  if (s.description != null && s.description!.isNotEmpty) ...[
                    Text('Description', style: TextStyle(fontSize: (12 * ts).roundToDouble(), fontWeight: FontWeight.w800, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B))),
                    const SizedBox(height: 4),
                    Text(
                      s.description!,
                      style: TextStyle(fontSize: (13 * ts).roundToDouble(), color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155), height: 1.4),
                    ),
                    SizedBox(height: isMobile ? 12 : 18),
                  ],

                  // Participants & Response Breakdown
                  if (canManage || _participants.isNotEmpty) ...[
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          (isOrganizer || isAdminOrOwner) ? 'Attendee Responses (${_participants.length})' : 'Participants & Assignments',
                          style: TextStyle(fontSize: (13 * ts).roundToDouble(), fontWeight: FontWeight.w800, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                        ),
                        if (_participants.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              _buildRSVPCountChip('Accepted', acceptedCount, const Color(0xFF10B981)),
                              _buildRSVPCountChip('Declined', declinedCount, const Color(0xFFEF4444)),
                              _buildRSVPCountChip('Tentative', tentativeCount, const Color(0xFFF59E0B)),
                              _buildRSVPCountChip('Pending', pendingCount, const Color(0xFF94A3B8)),
                            ],
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 8),
                    if (_participants.isEmpty)
                      const Text('No external participants assigned.', style: TextStyle(fontSize: 12, color: Color(0xFF94A3B8)))
                    else
                      Column(
                        children: _participants.map((p) {
                          return _buildParticipantRow(p, isMobile);
                        }).toList(),
                      ),

                    const SizedBox(height: 20),
                    const Divider(height: 1, color: Color(0xFFE2E8F0)),
                    const SizedBox(height: 16),
                  ],

                  // RSVP Response Section for Attendees / Invited Users
                  if (showRSVP) ...[
                    Row(
                      children: [
                        const Expanded(
                          child: Text('Your Response', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF64748B))),
                        ),
                        if (_myRSVPStatus != null && _myRSVPStatus!.isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                            decoration: BoxDecoration(
                              color: _myRSVPStatus == 'accepted'
                                  ? const Color(0xFF10B981)
                                  : _myRSVPStatus == 'declined'
                                      ? const Color(0xFFEF4444)
                                      : _myRSVPStatus == 'tentative'
                                          ? const Color(0xFFF59E0B)
                                          : const Color(0xFF64748B),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              _myRSVPStatus == 'pending' ? 'AWAITING' : _myRSVPStatus!.toUpperCase(),
                              style: const TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: Colors.white),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _buildRSVPButton(
                          label: 'Accept',
                          icon: Icons.check_circle_outline_rounded,
                          status: 'accepted',
                          activeColor: const Color(0xFF10B981),
                          isMobile: isMobile,
                          onPressed: () {
                            final currentUserId = ref.read(authProvider).userData?['id']?.toString().trim().toLowerCase();
                            setState(() {
                              _myRSVPStatus = 'accepted';
                              if (currentUserId != null && currentUserId.isNotEmpty) {
                                final idx = _participants.indexWhere((p) => p.userId?.toString().trim().toLowerCase() == currentUserId);
                                if (idx != -1) {
                                  _participants[idx] = ScheduleParticipantModel(
                                    id: _participants[idx].id,
                                    userId: _participants[idx].userId,
                                    fullName: _participants[idx].fullName,
                                    role: _participants[idx].role,
                                    targetRole: _participants[idx].targetRole,
                                    targetClass: _participants[idx].targetClass,
                                    email: _participants[idx].email,
                                    avatarUrl: _participants[idx].avatarUrl,
                                    participantType: _participants[idx].participantType,
                                    participationRole: _participants[idx].participationRole,
                                    permission: _participants[idx].permission,
                                    rsvpStatus: 'accepted',
                                    declineReason: null,
                                  );
                                } else {
                                  final u = ref.read(authProvider).userData;
                                  _participants.add(ScheduleParticipantModel(
                                    id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
                                    userId: currentUserId,
                                    fullName: u?['full_name']?.toString() ?? 'You',
                                    role: u?['role']?.toString() ?? 'Staff',
                                    rsvpStatus: 'accepted',
                                  ));
                                }
                              }
                            });
                            widget.onRSVP('accepted', null);
                          },
                        ),
                        _buildRSVPButton(
                          label: 'Decline',
                          icon: Icons.cancel_outlined,
                          status: 'declined',
                          activeColor: const Color(0xFFEF4444),
                          isMobile: isMobile,
                          onPressed: () {
                            final currentUserId = ref.read(authProvider).userData?['id']?.toString().trim().toLowerCase();
                            setState(() {
                              _myRSVPStatus = 'declined';
                              if (currentUserId != null && currentUserId.isNotEmpty) {
                                final idx = _participants.indexWhere((p) => p.userId?.toString().trim().toLowerCase() == currentUserId);
                                if (idx != -1) {
                                  _participants[idx] = ScheduleParticipantModel(
                                    id: _participants[idx].id,
                                    userId: _participants[idx].userId,
                                    fullName: _participants[idx].fullName,
                                    role: _participants[idx].role,
                                    targetRole: _participants[idx].targetRole,
                                    targetClass: _participants[idx].targetClass,
                                    email: _participants[idx].email,
                                    avatarUrl: _participants[idx].avatarUrl,
                                    participantType: _participants[idx].participantType,
                                    participationRole: _participants[idx].participationRole,
                                    permission: _participants[idx].permission,
                                    rsvpStatus: 'declined',
                                    declineReason: 'Unavailable at this time',
                                  );
                                } else {
                                  final u = ref.read(authProvider).userData;
                                  _participants.add(ScheduleParticipantModel(
                                    id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
                                    userId: currentUserId,
                                    fullName: u?['full_name']?.toString() ?? 'You',
                                    role: u?['role']?.toString() ?? 'Staff',
                                    rsvpStatus: 'declined',
                                    declineReason: 'Unavailable at this time',
                                  ));
                                }
                              }
                            });
                            widget.onRSVP('declined', 'Unavailable at this time');
                          },
                        ),
                        _buildRSVPButton(
                          label: 'Tentative',
                          icon: Icons.help_outline_rounded,
                          status: 'tentative',
                          activeColor: const Color(0xFFF59E0B),
                          isMobile: isMobile,
                          onPressed: () {
                            final currentUserId = ref.read(authProvider).userData?['id']?.toString().trim().toLowerCase();
                            setState(() {
                              _myRSVPStatus = 'tentative';
                              if (currentUserId != null && currentUserId.isNotEmpty) {
                                final idx = _participants.indexWhere((p) => p.userId?.toString().trim().toLowerCase() == currentUserId);
                                if (idx != -1) {
                                  _participants[idx] = ScheduleParticipantModel(
                                    id: _participants[idx].id,
                                    userId: _participants[idx].userId,
                                    fullName: _participants[idx].fullName,
                                    role: _participants[idx].role,
                                    targetRole: _participants[idx].targetRole,
                                    targetClass: _participants[idx].targetClass,
                                    email: _participants[idx].email,
                                    avatarUrl: _participants[idx].avatarUrl,
                                    participantType: _participants[idx].participantType,
                                    participationRole: _participants[idx].participationRole,
                                    permission: _participants[idx].permission,
                                    rsvpStatus: 'tentative',
                                    declineReason: null,
                                  );
                                } else {
                                  final u = ref.read(authProvider).userData;
                                  _participants.add(ScheduleParticipantModel(
                                    id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
                                    userId: currentUserId,
                                    fullName: u?['full_name']?.toString() ?? 'You',
                                    role: u?['role']?.toString() ?? 'Staff',
                                    rsvpStatus: 'tentative',
                                  ));
                                }
                              }
                            });
                            widget.onRSVP('tentative', null);
                          },
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),
                    Divider(height: 1, color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                    const SizedBox(height: 16),
                  ],

                  // Activity & Discussion
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Activity & Discussion',
                          style: TextStyle(
                            fontSize: (13 * ts).roundToDouble(),
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      Text(
                        '${_comments.length} Comments',
                        style: TextStyle(
                          fontSize: (11 * ts).roundToDouble(),
                          fontWeight: FontWeight.w600,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (_comments.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                      ),
                      child: Center(
                        child: Text(
                          'No messages yet. Post the first update or agenda note below.',
                          style: TextStyle(fontSize: 12, color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                          textAlign: TextAlign.center,
                        ),
                      ),
                    )
                  else
                    ..._comments.map((c) {
                      return Container(
                        margin: const EdgeInsets.only(bottom: 8),
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                CircleAvatar(
                                  radius: 10,
                                  backgroundColor: primaryColor,
                                  child: Text(
                                    c.fullName.isNotEmpty ? c.fullName[0].toUpperCase() : 'U',
                                    style: const TextStyle(fontSize: 9, color: Colors.white, fontWeight: FontWeight.bold),
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Flexible(
                                  child: Text(
                                    c.fullName,
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  '\u2022 ${DateFormatter.formatShortDateTime(c.createdAt)}',
                                  style: TextStyle(fontSize: 10, color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              c.commentText,
                              style: TextStyle(
                                fontSize: 12,
                                color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
                              ),
                            ),
                          ],
                        ),
                      );
                    }),

                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _commentController,
                          onSubmitted: (_) => _submitComment(),
                          style: TextStyle(color: isDark ? Colors.white : const Color(0xFF0F172A), fontSize: 13),
                          cursorColor: primaryColor,
                          decoration: InputDecoration(
                            hintText: isMobile ? 'Write a comment...' : 'Write a comment or note (Press Enter)...',
                            hintStyle: TextStyle(color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8), fontSize: 13),
                            filled: true,
                            fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                            border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            ),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: primaryColor, width: 1.5),
                            ),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      IconButton(
                        onPressed: _submitComment,
                        icon: Icon(Icons.send_rounded, color: primaryColor),
                        tooltip: 'Send comment',
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  // Responsive Header
  Widget _buildHeader(BuildContext context, ScheduleModel s, bool canManage, bool isOwner, bool isMobile) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 12 : 24, vertical: isMobile ? 10 : 16),
      decoration: BoxDecoration(
        color: s.color.withValues(alpha: isDark ? 0.2 : 0.1),
        border: Border(bottom: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0))),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Left side: Color dot, Type badge, Owner badge
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Color dot
              Container(
                width: 12,
                height: 12,
                decoration: BoxDecoration(color: s.color, shape: BoxShape.circle),
              ),
              const SizedBox(width: 8),
              // Schedule type badge
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: s.color,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  s.scheduleType,
                  style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: Colors.white),
                ),
              ),
              // Owner badge - only on non-mobile
              if (isOwner && !isMobile) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E293B),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.star_rounded, size: 12, color: Color(0xFFFBBF24)),
                      SizedBox(width: 4),
                      Text(
                        'Owner / Organizer',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),

          // Right side: Action icons / Read-Only badge + Close Button
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (canManage) ...[
                if (isMobile)
                  PopupMenuButton<String>(
                    icon: Icon(Icons.more_vert_rounded, size: 20, color: isDark ? const Color(0xFFCBD5E1) : Colors.grey.shade700),
                    tooltip: 'Actions',
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
                    ),
                    onSelected: (action) {
                      switch (action) {
                        case 'edit':
                          Navigator.pop(context);
                          widget.onEdit();
                          break;
                        case 'duplicate':
                          Navigator.pop(context);
                          widget.onDuplicate();
                          break;
                        case 'cancel':
                          _showCancelReasonDialog(context, s);
                          break;
                        case 'delete':
                          Navigator.pop(context);
                          widget.onDelete();
                          break;
                      }
                    },
                    itemBuilder: (ctx) => [
                      PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit_outlined, size: 16, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
                            const SizedBox(width: 10),
                            Text('Edit', style: TextStyle(fontWeight: FontWeight.w600, color: isDark ? Colors.white : const Color(0xFF0F172A))),
                          ],
                        ),
                      ),
                      PopupMenuItem(
                        value: 'duplicate',
                        child: Row(
                          children: [
                            Icon(Icons.copy_rounded, size: 16, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
                            const SizedBox(width: 10),
                            Text('Duplicate', style: TextStyle(fontWeight: FontWeight.w600, color: isDark ? Colors.white : const Color(0xFF0F172A))),
                          ],
                        ),
                      ),
                      if (s.status != 'cancelled')
                        const PopupMenuItem(
                          value: 'cancel',
                          child: Row(
                            children: [
                              Icon(Icons.block_rounded, size: 16, color: Color(0xFFD97706)),
                              SizedBox(width: 10),
                              Text('Cancel Schedule', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFD97706))),
                            ],
                          ),
                        ),
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline_rounded, size: 16, color: Color(0xFFEF4444)),
                            SizedBox(width: 10),
                            Text('Delete', style: TextStyle(fontWeight: FontWeight.w600, color: Color(0xFFEF4444))),
                          ],
                        ),
                      ),
                    ],
                  )
                else ...[
                  IconButton(
                    icon: Icon(Icons.edit_outlined, size: 18, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
                    tooltip: 'Edit schedule',
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onEdit();
                    },
                  ),
                  IconButton(
                    icon: Icon(Icons.copy_rounded, size: 18, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
                    tooltip: 'Duplicate',
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onDuplicate();
                    },
                  ),
                  if (s.status != 'cancelled')
                    IconButton(
                      icon: const Icon(Icons.block_rounded, size: 18, color: Color(0xFFD97706)),
                      tooltip: 'Cancel Schedule with Reason',
                      onPressed: () => _showCancelReasonDialog(context, s),
                    ),
                  IconButton(
                    icon: const Icon(Icons.delete_outline_rounded, size: 18, color: Color(0xFFEF4444)),
                    tooltip: 'Hard Delete',
                    onPressed: () {
                      Navigator.pop(context);
                      widget.onDelete();
                    },
                  ),
                ],
              ] else ...[
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: isDark ? const Color(0xFF475569) : const Color(0xFFCBD5E1)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.lock_outline_rounded, size: 12, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                      const SizedBox(width: 4),
                      Text(
                        'Read Only',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 6),
              ],
              IconButton(
                icon: Icon(Icons.close_rounded, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B), size: 20),
                onPressed: () => Navigator.pop(context),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // Participant Row (Responsive)
  Widget _buildParticipantRow(ScheduleParticipantModel p, bool isMobile) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).primaryColor;
    final pRole = p.participationRole.toLowerCase();
    final isReq = pRole == 'required' || pRole == 'mandatory';
    final isOpt = pRole == 'optional';
    final screenW = MediaQuery.sizeOf(context).width;
    final double ts = (screenW / 700).clamp(0.78, 1.0);

    // Build display name
    String displayName;
    final isGroupType = p.userId == null || p.userId!.isEmpty;
    if (isGroupType) {
      final targetRoleStr = (p.targetRole ?? p.role ?? '').trim();
      final targetClassStr = (p.targetClass ?? '').trim();
      String groupName = '';

      if (p.fullName != null && p.fullName!.isNotEmpty && p.fullName != 'User' && p.fullName != 'Participant') {
        groupName = p.fullName!;
      } else if (targetRoleStr.isNotEmpty) {
        final cap = '${targetRoleStr[0].toUpperCase()}${targetRoleStr.substring(1)}';
        groupName = 'All ${cap.endsWith('s') ? cap : '${cap}s'}';
      } else if (targetClassStr.isNotEmpty) {
        groupName = (p.targetSection != null && p.targetSection!.isNotEmpty) ? '$targetClassStr - ${p.targetSection}' : targetClassStr;
      } else {
        groupName = 'Audience Group';
      }

      displayName = (groupName.contains('(') || groupName.contains('•') || groupName.contains(' - ')) ? groupName : '$groupName (Group)';
    } else {
      displayName = (p.fullName != null && p.fullName!.isNotEmpty && p.fullName != 'User') ? p.fullName! : 'Participant';
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 6),
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 6 : 10, vertical: isMobile ? 4 : 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          CircleAvatar(
            radius: isMobile ? 10 : 12,
            backgroundColor: primaryColor,
            child: Text(
              (displayName.trim().isNotEmpty) ? displayName.trim()[0].toUpperCase() : 'U',
              style: TextStyle(fontSize: (10 * ts).roundToDouble(), color: Colors.white, fontWeight: FontWeight.bold),
            ),
          ),
          SizedBox(width: isMobile ? 6 : 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: TextStyle(fontSize: (12 * ts).roundToDouble(), fontWeight: FontWeight.w700, color: isDark ? Colors.white : const Color(0xFF0F172A)),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
                if (p.declineReason != null && p.declineReason!.isNotEmpty)
                  Text(
                    'Note: ${p.declineReason}',
                    style: TextStyle(fontSize: (9 * ts).roundToDouble(), color: const Color(0xFFEF4444), fontStyle: FontStyle.italic),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
              ],
            ),
          ),
          const SizedBox(width: 4),
          Container(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 4 : 6, vertical: 2),
            decoration: BoxDecoration(
              color: isReq
                  ? const Color(0xFFEF4444).withValues(alpha: 0.12)
                  : (isOpt ? const Color(0xFF3B82F6).withValues(alpha: 0.12) : const Color(0xFF8B5CF6).withValues(alpha: 0.12)),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              isReq ? 'REQ' : (isOpt ? 'OPT' : 'FYI'),
              style: TextStyle(
                fontSize: (8 * ts).roundToDouble(),
                fontWeight: FontWeight.w800,
                color: isReq
                    ? const Color(0xFFEF4444)
                    : (isOpt ? const Color(0xFF3B82F6) : const Color(0xFF8B5CF6)),
              ),
            ),
          ),
          const SizedBox(width: 4),
          _buildRSVPStatusBadge(p.rsvpStatus),
        ],
      ),
    );
  }

  // RSVP Response Button
  Widget _buildRSVPButton({
    required String label,
    required IconData icon,
    required String status,
    required Color activeColor,
    required bool isMobile,
    required VoidCallback onPressed,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isActive = _myRSVPStatus == status;
    return ElevatedButton.icon(
      onPressed: onPressed,
      icon: Icon(icon, size: 16),
      label: Text(label, style: const TextStyle(fontWeight: FontWeight.w700)),
      style: ElevatedButton.styleFrom(
        backgroundColor: isActive ? activeColor : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
        foregroundColor: isActive ? Colors.white : activeColor,
        elevation: 0,
        side: BorderSide(color: activeColor),
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 12, vertical: 8),
        minimumSize: Size.zero,
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }

  Widget _buildRSVPCountChip(String label, int count, Color color) {
    final screenW = MediaQuery.sizeOf(context).width;
    final double ts = (screenW / 700).clamp(0.78, 1.0);
    final isMobile = screenW < 600;
    return Container(
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 4 : 6, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Text(
        isMobile ? '$count' : '$label: $count',
        style: TextStyle(fontSize: (10 * ts).roundToDouble(), fontWeight: FontWeight.w700, color: color),
      ),
    );
  }

  Widget _buildRSVPStatusBadge(String status) {
    Color bg;
    Color fg;
    String text;
    final screenW = MediaQuery.sizeOf(context).width;
    final double ts = (screenW / 700).clamp(0.78, 1.0);

    switch (status.toLowerCase()) {
      case 'accepted':
        bg = const Color(0xFF10B981).withValues(alpha: 0.12);
        fg = const Color(0xFF10B981);
        text = 'Accepted';
        break;
      case 'declined':
        bg = const Color(0xFFEF4444).withValues(alpha: 0.12);
        fg = const Color(0xFFEF4444);
        text = 'Declined';
        break;
      case 'tentative':
        bg = const Color(0xFFF59E0B).withValues(alpha: 0.12);
        fg = const Color(0xFFF59E0B);
        text = 'Tentative';
        break;
      default:
        bg = const Color(0xFF94A3B8).withValues(alpha: 0.12);
        fg = const Color(0xFF64748B);
        text = 'Awaiting';
        break;
    }

    return Container(
      padding: EdgeInsets.symmetric(horizontal: screenW < 600 ? 5 : 8, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: fg.withValues(alpha: 0.3)),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: (9 * ts).roundToDouble(), fontWeight: FontWeight.w800, color: fg),
      ),
    );
  }

  Widget _buildAttendanceRoleBanner(BuildContext context, ScheduleModel s) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final currentUser = ref.watch(authProvider).userData;
    final currentUserId = currentUser?['id']?.toString().trim().toLowerCase();
    final isMobile = MediaQuery.sizeOf(context).width < 600;
    final double ts = (MediaQuery.sizeOf(context).width / 700).clamp(0.78, 1.0);

    ScheduleParticipantModel? myParticipant;
    if (currentUserId != null && currentUserId.isNotEmpty) {
      try {
        myParticipant = _participants.firstWhere(
          (p) => p.userId?.toString().trim().toLowerCase() == currentUserId,
          orElse: () => s.participants.firstWhere(
            (p) => p.userId?.toString().trim().toLowerCase() == currentUserId,
          ),
        );
      } catch (_) {}
    }

    if (myParticipant == null) {
      return const SizedBox.shrink();
    }

    final role = myParticipant.participationRole.toLowerCase();
    final isRequired = role == 'required' || role == 'mandatory';
    final isOptional = role == 'optional';

    final Color bg = isRequired
        ? (isDark ? const Color(0xFF450A0A) : const Color(0xFFFEF2F2))
        : (isOptional
            ? (isDark ? const Color(0xFF172554) : const Color(0xFFEFF6FF))
            : (isDark ? const Color(0xFF3B0764) : const Color(0xFFF3E8FF)));
    final Color border = isRequired
        ? const Color(0xFFEF4444)
        : (isOptional ? const Color(0xFF3B82F6) : const Color(0xFF8B5CF6));
    final Color textColor = isRequired
        ? (isDark ? const Color(0xFFFCA5A5) : const Color(0xFF991B1B))
        : (isOptional
            ? (isDark ? const Color(0xFF93C5FD) : const Color(0xFF1E40AF))
            : (isDark ? const Color(0xFFD8B4FE) : const Color(0xFF6B21A8)));
    final IconData icon = isRequired
        ? Icons.error_outline_rounded
        : (isOptional ? Icons.info_outline_rounded : Icons.bookmark_outline_rounded);
    final String label = isRequired
        ? (isMobile ? 'Required Attendance' : 'Mandatory / Required Attendance')
        : (isOptional ? 'Optional Attendance' : 'FYI / Informational Only');

    return Container(
      margin: EdgeInsets.only(bottom: isMobile ? 10 : 16),
      padding: EdgeInsets.symmetric(horizontal: isMobile ? 8 : 14, vertical: isMobile ? 6 : 10),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: border.withValues(alpha: 0.5)),
      ),
      child: Row(
        children: [
          Icon(icon, size: (18 * ts).roundToDouble(), color: border),
          SizedBox(width: isMobile ? 6 : 10),
          Expanded(
            child: Text(
              label,
              style: TextStyle(fontSize: (12 * ts).roundToDouble(), fontWeight: FontWeight.w800, color: textColor),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
          const SizedBox(width: 4),
          Container(
            padding: EdgeInsets.symmetric(horizontal: isMobile ? 5 : 8, vertical: 2),
            decoration: BoxDecoration(
              color: border,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              isRequired ? (isMobile ? 'REQ' : 'MANDATORY') : (isOptional ? 'OPT' : 'FYI'),
              style: TextStyle(fontSize: (9 * ts).roundToDouble(), fontWeight: FontWeight.w900, color: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTransportRouteCard(BuildContext context, ScheduleModel s, bool isMobile, double ts) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primaryColor = Theme.of(context).primaryColor;
    final routeName = s.routeName ?? (s.routeCode != null ? 'Route ${s.routeCode}' : 'Assigned Transport Route');
    final busInfo = s.busNumber != null ? 'Bus: ${s.busNumber}' : '';
    final driverInfo = s.driverName != null ? 'Driver: ${s.driverName}' : '';
    final detailsList = [busInfo, driverInfo].where((str) => str.isNotEmpty).join(' • ');

    final String tripStatus = (_freshTripStatus ?? s.tripStatus ?? s.status).toLowerCase();
    String btnLabel = 'Start Route Run in Driver Dashboard';
    IconData btnIcon = Icons.play_arrow_rounded;
    Color btnBg = primaryColor;
    String statusBadgeText = 'Ready to Start';
    Color statusBadgeColor = primaryColor;

    if (tripStatus == 'completed') {
      btnLabel = 'View Completed Trip in Driver Dashboard';
      btnIcon = Icons.check_circle_outline_rounded;
      btnBg = const Color(0xFF059669);
      statusBadgeText = 'Completed';
      statusBadgeColor = const Color(0xFF059669);
    } else if (tripStatus == 'in_progress') {
      btnLabel = 'Open Live Route in Driver Dashboard';
      btnIcon = Icons.play_circle_fill_rounded;
      btnBg = const Color(0xFF10B981);
      statusBadgeText = 'In Progress';
      statusBadgeColor = const Color(0xFF10B981);
    } else if (tripStatus == 'paused') {
      btnLabel = 'Open Paused Route in Driver Dashboard';
      btnIcon = Icons.pause_circle_filled_rounded;
      btnBg = const Color(0xFFF59E0B);
      statusBadgeText = 'Paused';
      statusBadgeColor = const Color(0xFFF59E0B);
    }

    return Container(
      padding: EdgeInsets.all(isMobile ? 10 : 14),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            primaryColor.withValues(alpha: isDark ? 0.16 : 0.08),
            const Color(0xFF06B6D4).withValues(alpha: isDark ? 0.12 : 0.06),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: primaryColor.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: primaryColor,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.directions_bus_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      routeName,
                      style: TextStyle(
                        fontSize: (13.5 * ts).roundToDouble(),
                        fontWeight: FontWeight.w800,
                        color: isDark ? Colors.white : const Color(0xFF1E1B4B),
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (detailsList.isNotEmpty)
                      Text(
                        detailsList,
                        style: TextStyle(
                          fontSize: (11 * ts).roundToDouble(),
                          fontWeight: FontWeight.w600,
                          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: statusBadgeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: statusBadgeColor.withValues(alpha: 0.3)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 6,
                      height: 6,
                      decoration: BoxDecoration(color: statusBadgeColor, shape: BoxShape.circle),
                    ),
                    const SizedBox(width: 4),
                    Text(
                      statusBadgeText,
                      style: TextStyle(
                        fontSize: (10 * ts).roundToDouble(),
                        fontWeight: FontWeight.w800,
                        color: statusBadgeColor,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                Navigator.of(context).pop();
                final queryMap = <String, String>{};
                final String effectiveTripId = (s.tripId != null && s.tripId!.isNotEmpty)
                    ? s.tripId!
                    : (_freshTripId ?? s.id);
                queryMap['trip_id'] = effectiveTripId;
                if (s.routeId != null && s.routeId!.isNotEmpty) {
                  queryMap['route_id'] = s.routeId!;
                }
                final uri = Uri(
                  path: '/driver/dashboard',
                  queryParameters: queryMap,
                );
                context.go(uri.toString());
              },
              icon: Icon(btnIcon, size: 18),
              label: Text(
                btnLabel,
                style: TextStyle(fontSize: (12 * ts).roundToDouble(), fontWeight: FontWeight.w800),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: btnBg,
                foregroundColor: Colors.white,
                elevation: 2,
                padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
