import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../constants/app_fonts.dart';
import '../services/api_service.dart';
import '../services/notification_service.dart';
import '../utils/alert_sound_helper.dart';
import '../utils/js_helper.dart';
import '../utils/notification_nav_helper.dart';

/// WhatsApp-style sliding notification banner shown at the top of the screen.
/// Triggered whenever a new unread targeted or matching broadcast notification
/// arrives via Supabase realtime.
class InAppNotificationOverlay extends StatefulWidget {
  final String userId;
  final String userRole; // 'student', 'teacher', 'admin', 'platform'
  final String? instituteId;
  final String? partnerId;
  final bool playSound;
  final Widget child;
  final void Function(String route)? onNavigate;
  final void Function(Map<String, dynamic> record)? onNotificationReceived;

  const InAppNotificationOverlay({
    super.key,
    required this.userId,
    required this.userRole,
    required this.child,
    this.instituteId,
    this.partnerId,
    this.playSound = true,
    this.onNavigate,
    this.onNotificationReceived,
  });

  @override
  State<InAppNotificationOverlay> createState() =>
      _InAppNotificationOverlayState();
}

class _InAppNotificationOverlayState extends State<InAppNotificationOverlay>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;
  late Animation<Offset> _slideAnim;
  late Animation<double> _fadeAnim;

  RealtimeChannel? _channel;
  Timer? _dismissTimer;
  final Set<String> _seenRecordIds = <String>{};

  _NotifData? _currentNotif;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    );
    _slideAnim = Tween<Offset>(
      begin: const Offset(0, -1.5),
      end: Offset.zero,
    ).animate(CurvedAnimation(parent: _controller, curve: Curves.easeOutCubic));
    _fadeAnim = Tween<double>(begin: 0, end: 1)
        .animate(CurvedAnimation(parent: _controller, curve: Curves.easeIn));
    _subscribe();
  }

  void _handleIncomingRecord(Map<String, dynamic> record, {required bool isBroadcast}) {
    final isRead = record['is_read'] as bool? ?? false;
    if (isRead) return;
    if (isBroadcast) {
      if (record['user_id'] != null && record['user_id'].toString().trim().isNotEmpty) {
        return;
      }
      final recScope = (record['portal_scope'] ?? 'all').toString().trim().toLowerCase();
      final normRole = NotificationDeepLinkResolver.normalizePortal(widget.userRole).replaceFirst('/', '');
      if (recScope != 'all' && recScope != normRole) return;
      final wInst = (widget.instituteId ?? '').trim();
      final rInst = (record['institute_id'] ?? '').toString().trim();
      if (wInst.isNotEmpty && rInst.isNotEmpty && rInst != wInst) return;
      final wPartner = (widget.partnerId ?? '').trim();
      final rPartner = (record['partner_id'] ?? '').toString().trim();
      if (wPartner.isNotEmpty && rPartner.isNotEmpty && rPartner != wPartner) return;
    }

    final idStr = record['id']?.toString() ?? '';
    if (idStr.isNotEmpty) {
      if (_seenRecordIds.contains(idStr)) return;
      if (_seenRecordIds.length >= 60) _seenRecordIds.clear();
      _seenRecordIds.add(idStr);
    }

    widget.onNotificationReceived?.call(record);
    _showBanner(
      id: idStr.isNotEmpty ? idStr : null,
      title: (record['title'] ?? 'Notification').toString(),
      body: (record['body'] ?? record['message'] ?? '').toString(),
      type: (record['type'] ?? 'general').toString(),
      category: record['category']?.toString(),
      referenceId: record['reference_id']?.toString(),
      referenceType: record['reference_type']?.toString(),
      actionUrl: record['action_url']?.toString(),
      metadata: record['metadata'],
    );
  }

  void _subscribe() {
    if (widget.userId.trim().isEmpty) return;
    try {
      _channel = Supabase.instance.client
          .channel('inapp_notif_${widget.userId}')
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'notifications',
            filter: PostgresChangeFilter(
              type: PostgresChangeFilterType.eq,
              column: 'user_id',
              value: widget.userId,
            ),
            callback: (payload) =>
                _handleIncomingRecord(payload.newRecord, isBroadcast: false),
          )
          .onPostgresChanges(
            event: PostgresChangeEvent.insert,
            schema: 'public',
            table: 'notifications',
            callback: (payload) =>
                _handleIncomingRecord(payload.newRecord, isBroadcast: true),
          )
          .subscribe();
    } catch (_) {
      // Supabase may be uninitialized in isolated widget tests.
    }
  }

  void _showBanner({
    String? id,
    required String title,
    required String body,
    required String type,
    String? category,
    String? referenceId,
    String? referenceType,
    String? actionUrl,
    dynamic metadata,
  }) {
    if (!mounted) return;
    _dismissTimer?.cancel();
    setState(() {
      _currentNotif = _NotifData(
        id: id,
        title: title,
        body: body,
        type: type,
        category: category,
        referenceId: referenceId,
        referenceType: referenceType,
        actionUrl: actionUrl,
        metadata: metadata,
      );
    });
    _controller.forward(from: 0);
    HapticFeedback.mediumImpact();
    if (widget.playSound) {
      playAlertChime();
    }
    if (kIsWeb) {
      showWebBrowserNotification(title, body, tag: id ?? type);
    } else {
      NotificationService().showNotification(
        id: (id ?? '${title}_$type').hashCode & 0x7fffffff,
        title: title,
        body: body,
        payload: actionUrl,
        playSound: widget.playSound,
      );
    }
    _dismissTimer = Timer(const Duration(seconds: 4), _dismiss);
  }

  void _dismiss() {
    if (!mounted) return;
    _controller.reverse().then((_) {
      if (mounted) setState(() => _currentNotif = null);
    });
  }

  void _handleTap() {
    final notif = _currentNotif;
    _dismiss();
    if (notif == null) return;
    final prefix = NotificationDeepLinkResolver.normalizePortal(widget.userRole);
    final targetRoute = NotificationDeepLinkResolver.resolve(
      actionUrl: notif.actionUrl,
      referenceType: notif.referenceType,
      referenceId: notif.referenceId,
      type: notif.type,
      category: notif.category,
      metadata: notif.metadata,
      portalPrefix: prefix,
    );
    if (notif.id != null && notif.id!.isNotEmpty) {
      final apiPath = prefix == '/platform'
          ? '/platform/notifications/inbox/${notif.id}'
          : '/admin/system-alerts/${notif.id}';
      ApiService().put(apiPath, {'is_read': true}).catchError((_) => <String, dynamic>{});
    }
    if (widget.onNavigate != null) {
      widget.onNavigate!(targetRoute);
    } else {
      context.go(targetRoute);
    }
  }

  Color _colorForType(String type) {
    switch (type.toLowerCase()) {
      case 'message':     return const Color(0xFF6366F1);
      case 'homework':    return const Color(0xFFF97316);
      case 'fee':         return const Color(0xFF10B981);
      case 'notice':      return const Color(0xFF8B5CF6);
      case 'attendance':  return const Color(0xFFEF4444);
      case 'exam':        return const Color(0xFF3B82F6);
      case 'salary':      return const Color(0xFF14B8A6);
      default:            return const Color(0xFFEC4899);
    }
  }

  String _iconForType(String type) {
    switch (type.toLowerCase()) {
      case 'message':    return '💬';
      case 'homework':   return '📚';
      case 'fee':        return '💰';
      case 'notice':     return '📢';
      case 'attendance': return '✅';
      case 'exam':       return '📝';
      case 'salary':     return '💵';
      default:           return '🔔';
    }
  }

  @override
  void dispose() {
    _dismissTimer?.cancel();
    _controller.dispose();
    if (_channel != null) {
      try {
        Supabase.instance.client.removeChannel(_channel!);
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_currentNotif != null)
          Positioned(
            top: MediaQuery.of(context).padding.top + 8,
            left: 12,
            right: 12,
            child: SlideTransition(
              position: _slideAnim,
              child: FadeTransition(
                opacity: _fadeAnim,
                child: _buildBanner(_currentNotif!),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildBanner(_NotifData notif) {
    final color = _colorForType(notif.type);
    final icon = _iconForType(notif.type);

    return GestureDetector(
      onTap: _handleTap,
      onVerticalDragUpdate: (details) {
        if (details.delta.dy < -4) _dismiss();
      },
      child: Material(
        elevation: 16,
        borderRadius: BorderRadius.circular(18),
        shadowColor: color.withValues(alpha: 0.35),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Colors.white,
                color.withValues(alpha: 0.06),
              ],
            ),
            border: Border.all(
              color: color.withValues(alpha: 0.18),
              width: 1,
            ),
          ),
          child: Row(
            children: [
              // ── App icon chip ───────────────────────────────────
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [color.withValues(alpha: 0.9), color],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: [
                    BoxShadow(
                      color: color.withValues(alpha: 0.4),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    )
                  ],
                ),
                child: Center(
                  child: Text(icon, style: const TextStyle(fontSize: 20)),
                ),
              ),
              const SizedBox(width: 12),
              // ── Text content ────────────────────────────────────
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            notif.title,
                            style: const TextStyle(
                              fontFamily: AppFonts.heading,
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF0F172A),
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        Text(
                          'now',
                          style: TextStyle(fontSize: 9, color: Colors.grey[500]),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      notif.body,
                      style: TextStyle(fontSize: 11, color: Colors.grey[600]),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              // ── Dismiss button ──────────────────────────────────
              GestureDetector(
                onTap: _dismiss,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                    color: Colors.grey[200],
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 13, color: Colors.grey),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NotifData {
  final String? id;
  final String title;
  final String body;
  final String type;
  final String? category;
  final String? referenceId;
  final String? referenceType;
  final String? actionUrl;
  final dynamic metadata;
  _NotifData({
    this.id,
    required this.title,
    required this.body,
    required this.type,
    this.category,
    this.referenceId,
    this.referenceType,
    this.actionUrl,
    this.metadata,
  });
}
