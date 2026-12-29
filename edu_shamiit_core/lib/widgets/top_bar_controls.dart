import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';

import '../providers/user_appearance_provider.dart';
import '../utils/notification_nav_helper.dart';
import 'shamiit_route_link.dart';

typedef SaveDisplayPreferencesCallback = Future<void> Function({
  String? themeMode,
  double? zoomScale,
  bool? hideHorizontalScrollbar,
});

/// Represents an alert item inside [TopBarNotificationPopoverButton].
class TopBarAlertItem {
  final String id;
  final String title;
  final String subtitle;
  final String severity; // info | warning | critical | success
  final String timeLabel;
  final bool isRead;
  final String? route;
  final String? actionUrl;
  final String? referenceType;
  final String? referenceId;
  final String? category;
  final Map<String, dynamic>? metadata;

  const TopBarAlertItem({
    required this.id,
    required this.title,
    required this.subtitle,
    this.severity = 'info',
    this.timeLabel = '',
    this.isRead = false,
    this.route,
    this.actionUrl,
    this.referenceType,
    this.referenceId,
    this.category,
    this.metadata,
  });

  String resolvedRoute(String portalPrefix) {
    final cand = (actionUrl ?? '').trim().isNotEmpty ? actionUrl : route;
    return NotificationDeepLinkResolver.resolve(
      actionUrl: cand,
      referenceType: referenceType,
      referenceId: referenceId,
      type: severity,
      category: category,
      metadata: metadata,
      portalPrefix: portalPrefix,
    );
  }
}

/// Top bar quick Display Controls pill button (`Zoom %`, Theme, and
/// Global Hide Horizontal Scrollbar toggle) with instant DB sync.
class TopBarDisplayMenuButton extends ConsumerWidget {
  final SaveDisplayPreferencesCallback onSavePreferences;
  final VoidCallback? onOpenProfilePreferences;
  final bool compact;

  const TopBarDisplayMenuButton({
    super.key,
    required this.onSavePreferences,
    this.onOpenProfilePreferences,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(userAppearanceProvider);
    final zoomPct = (normalizeZoomScale(appearance.desktopZoomScale) * 100).round();
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    return Tooltip(
      message: 'Display & Zoom Preferences ($zoomPct%)',
      child: InkWell(
        onTap: () => _showDisplayPopover(context),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          height: 34,
          padding: EdgeInsets.symmetric(horizontal: compact ? 8 : 10),
          decoration: BoxDecoration(
            color: zoomPct != 100 || !appearance.hideHorizontalScrollbar
                ? primary.withValues(alpha: isDark ? 0.22 : 0.11)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.05)
                    : const Color(0xFFF1F5F9)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: zoomPct != 100 || !appearance.hideHorizontalScrollbar
                  ? primary.withValues(alpha: 0.45)
                  : (isDark
                      ? const Color(0xFF334155)
                      : const Color(0xFFE2E8F0)),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.tune_rounded, size: 15, color: primary),
              if (!compact) ...[
                const SizedBox(width: 5),
                Text(
                  '$zoomPct%',
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  void _showDisplayPopover(BuildContext context) {
    showDialog(
      context: context,
      barrierColor: Colors.black26,
      builder: (ctx) => _DisplayPopoverDialog(
        onSavePreferences: onSavePreferences,
        onOpenProfilePreferences: onOpenProfilePreferences,
      ),
    );
  }
}

class _DisplayPopoverDialog extends ConsumerWidget {
  final SaveDisplayPreferencesCallback onSavePreferences;
  final VoidCallback? onOpenProfilePreferences;

  const _DisplayPopoverDialog({
    required this.onSavePreferences,
    this.onOpenProfilePreferences,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final appearance = ref.watch(userAppearanceProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final activeZoom = normalizeZoomScale(appearance.desktopZoomScale);
    final zoomPct = (activeZoom * 100).round();
    final activeTheme = normalizeVisualMode(appearance.themeMode);
    final presets = <double>[0.70, 0.75, 0.80, 0.85, 0.90, 1.00, 1.10, 1.25];

    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 66, right: 20, left: 16),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 360,
            constraints: const BoxConstraints(maxHeight: 540),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFE2E8F0),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.14),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                Row(
                  children: [
                    Icon(Icons.display_settings_rounded,
                        size: 18, color: primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Display & Density Controls',
                        style: GoogleFonts.outfit(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close_rounded, size: 17),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Theme Mode',
                  style: GoogleFonts.dmSans(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                ),
                const SizedBox(height: 6),
                Row(
                  children: ['Light', 'Dark', 'System Mode'].map((mode) {
                    final sel = activeTheme == mode;
                    return Expanded(
                      child: Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: InkWell(
                          onTap: () {
                            ref
                                .read(userAppearanceProvider.notifier)
                                .setThemeMode(mode);
                            onSavePreferences(themeMode: mode);
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 7),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: sel
                                  ? primary
                                  : (isDark
                                      ? const Color(0xFF1E293B)
                                      : const Color(0xFFF1F5F9)),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              mode == 'System Mode' ? 'System' : mode,
                              style: GoogleFonts.dmSans(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w700,
                                color: sel
                                    ? Colors.white
                                    : (isDark
                                        ? const Color(0xFFCBD5E1)
                                        : const Color(0xFF334155)),
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Desktop Viewport Zoom',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.dmSans(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: primary.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '$zoomPct%',
                        style: GoogleFonts.dmSans(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: primary,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: presets.map((preset) {
                    final pct = (preset * 100).round();
                    final sel = (activeZoom - preset).abs() < 0.015;
                    return InkWell(
                      onTap: () {
                        ref
                            .read(userAppearanceProvider.notifier)
                            .setDesktopZoomScale(preset);
                        onSavePreferences(zoomScale: preset);
                      },
                      borderRadius: BorderRadius.circular(8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: sel
                              ? primary
                              : (isDark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFF8FAFC)),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: sel
                                ? primary
                                : (isDark
                                    ? const Color(0xFF334155)
                                    : const Color(0xFFE2E8F0)),
                          ),
                        ),
                        child: Text(
                          '$pct%',
                          style: GoogleFonts.dmSans(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: sel
                                ? Colors.white
                                : (isDark
                                    ? const Color(0xFFCBD5E1)
                                    : const Color(0xFF334155)),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    IconButton(
                      tooltip: 'Zoom out 5%',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.remove_circle_outline_rounded,
                          size: 18),
                      onPressed: () {
                        final next = normalizeZoomScale(activeZoom - 0.05);
                        ref
                            .read(userAppearanceProvider.notifier)
                            .setDesktopZoomScale(next);
                        onSavePreferences(zoomScale: next);
                      },
                    ),
                    Expanded(
                      child: Slider(
                        value: activeZoom.clamp(0.50, 1.50).toDouble(),
                        min: 0.50,
                        max: 1.50,
                        divisions: 20,
                        label: '$zoomPct%',
                        activeColor: primary,
                        onChanged: (v) {
                          ref
                              .read(userAppearanceProvider.notifier)
                              .setDesktopZoomScale(normalizeZoomScale(v));
                        },
                        onChangeEnd: (v) {
                          onSavePreferences(zoomScale: normalizeZoomScale(v));
                        },
                      ),
                    ),
                    IconButton(
                      tooltip: 'Zoom in 5%',
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.add_circle_outline_rounded,
                          size: 18),
                      onPressed: () {
                        final next = normalizeZoomScale(activeZoom + 0.05);
                        ref
                            .read(userAppearanceProvider.notifier)
                            .setDesktopZoomScale(next);
                        onSavePreferences(zoomScale: next);
                      },
                    ),
                  ],
                ),
                const Divider(height: 18),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Show Horizontal Scrollbars',
                            style: GoogleFonts.dmSans(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Hidden by default. Drag & Shift+Wheel scrolling always work.',
                            style: GoogleFonts.dmSans(
                              fontSize: 11,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Switch.adaptive(
                      value: !appearance.hideHorizontalScrollbar,
                      activeThumbColor: Colors.white,
                      activeTrackColor: primary,
                      inactiveThumbColor: isDark
                          ? const Color(0xFFF8FAFC)
                          : Colors.white,
                      inactiveTrackColor: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFCBD5E1),
                      trackOutlineColor:
                          WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.selected)) {
                          return primary.withValues(alpha: 0.25);
                        }
                        return isDark
                            ? const Color(0xFF475569)
                            : const Color(0xFF94A3B8);
                      }),
                      thumbIcon: WidgetStateProperty.resolveWith((states) {
                        if (states.contains(WidgetState.selected)) {
                          return Icon(Icons.check_rounded,
                              size: 14, color: primary);
                        }
                        return Icon(
                          Icons.close_rounded,
                          size: 11,
                          color: isDark
                              ? const Color(0xFF475569)
                              : const Color(0xFF94A3B8),
                        );
                      }),
                      onChanged: (show) {
                        final hide = !show;
                        ref
                            .read(userAppearanceProvider.notifier)
                            .setHideHorizontalScrollbar(hide);
                        onSavePreferences(hideHorizontalScrollbar: hide);
                      },
                    ),
                  ],
                ),
                if (onOpenProfilePreferences != null) ...[
                  const SizedBox(height: 8),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onOpenProfilePreferences?.call();
                      },
                      icon: const Icon(Icons.palette_outlined, size: 15),
                      label: const Text('All Profile & Theme Settings'),
                    ),
                  ),
                ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Live Notification Bell with unread badge and anchored alert preview popover.
class TopBarNotificationPopoverButton extends StatelessWidget {
  final int unreadCount;
  final List<TopBarAlertItem> alerts;
  final Future<void> Function()? onRefresh;
  final Future<void> Function()? onMarkAllRead;
  final void Function(String? route) onOpenAll;
  final FutureOr<void> Function(TopBarAlertItem alert)? onAlertTap;
  final String portalPrefix;
  final Color? iconColor;
  final bool compact;

  const TopBarNotificationPopoverButton({
    super.key,
    required this.unreadCount,
    required this.alerts,
    required this.onOpenAll,
    this.onAlertTap,
    this.portalPrefix = '/admin',
    this.onRefresh,
    this.onMarkAllRead,
    this.iconColor,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;

    return Tooltip(
      message: unreadCount > 0
          ? '$unreadCount unread alerts & notifications'
          : 'Alerts & Notifications',
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          IconButton(
            visualDensity: compact ? VisualDensity.compact : VisualDensity.standard,
            padding: compact ? const EdgeInsets.all(5) : const EdgeInsets.all(8),
            constraints: compact
                ? const BoxConstraints(minWidth: 32, minHeight: 32)
                : null,
            onPressed: () {
              onRefresh?.call();
              showDialog(
                context: context,
                barrierColor: Colors.black26,
                builder: (_) => _AlertsPopoverDialog(
                  unreadCount: unreadCount,
                  alerts: alerts,
                  onMarkAllRead: onMarkAllRead,
                  onOpenAll: onOpenAll,
                  onAlertTap: onAlertTap,
                  portalPrefix: portalPrefix,
                  primary: primary,
                  isDark: isDark,
                ),
              );
            },
            icon: Icon(
              unreadCount > 0
                  ? Icons.notifications_active_rounded
                  : Icons.notifications_none_rounded,
              size: 20,
              color: iconColor ??
                  (unreadCount > 0
                      ? primary
                      : (isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF475569))),
            ),
          ),
          if (unreadCount > 0)
            Positioned(
              right: 6,
              top: 6,
              child: IgnorePointer(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: const Color(0xFFEF4444),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(
                      color: isDark ? const Color(0xFF0B1120) : Colors.white,
                      width: 1.5,
                    ),
                  ),
                  child: Text(
                    unreadCount > 99 ? '99+' : '$unreadCount',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _AlertsPopoverDialog extends StatelessWidget {
  final int unreadCount;
  final List<TopBarAlertItem> alerts;
  final Future<void> Function()? onMarkAllRead;
  final void Function(String? route) onOpenAll;
  final FutureOr<void> Function(TopBarAlertItem alert)? onAlertTap;
  final String portalPrefix;
  final Color primary;
  final bool isDark;

  const _AlertsPopoverDialog({
    required this.unreadCount,
    required this.alerts,
    required this.onMarkAllRead,
    required this.onOpenAll,
    required this.primary,
    required this.isDark,
    this.onAlertTap,
    this.portalPrefix = '/admin',
  });

  Color _sevColor(String sev) {
    switch (sev.toLowerCase()) {
      case 'critical':
      case 'error':
      case 'urgent':
        return const Color(0xFFEF4444);
      case 'warning':
      case 'high':
        return const Color(0xFFF59E0B);
      case 'success':
        return const Color(0xFF10B981);
      default:
        return primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Align(
      alignment: Alignment.topRight,
      child: Padding(
        padding: const EdgeInsets.only(top: 66, right: 20, left: 16),
        child: Material(
          color: Colors.transparent,
          child: Container(
            width: 380,
            constraints: const BoxConstraints(maxHeight: 440),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFE2E8F0),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: isDark ? 0.5 : 0.14),
                  blurRadius: 28,
                  offset: const Offset(0, 10),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 10, 10),
                  child: Row(
                    children: [
                      Icon(Icons.notifications_rounded,
                          size: 18, color: primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Alerts & Updates',
                          style: GoogleFonts.outfit(
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      if (onMarkAllRead != null && unreadCount > 0)
                        TextButton(
                          onPressed: () async {
                            await onMarkAllRead!.call();
                            if (context.mounted) Navigator.of(context).pop();
                          },
                          child: Text(
                            'Mark all read',
                            style: GoogleFonts.dmSans(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.close_rounded, size: 17),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                if (alerts.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 28),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.notifications_off_outlined,
                          size: 32,
                          color: isDark
                              ? const Color(0xFF475569)
                              : const Color(0xFF94A3B8),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'All caught up — no pending alerts',
                          style: GoogleFonts.dmSans(
                            fontSize: 12.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B),
                          ),
                        ),
                      ],
                    ),
                  )
                else
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 8),
                      itemCount: alerts.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 4),
                      itemBuilder: (_, idx) {
                        final a = alerts[idx];
                        final sc = _sevColor(a.severity);
                        final targetRoute = a.resolvedRoute(portalPrefix);
                        return ShamiitRouteLink(
                          route: targetRoute,
                          onTapOverride: () {
                            Navigator.of(context).pop();
                            if (onAlertTap != null) {
                              onAlertTap!(a);
                            } else {
                              onOpenAll(targetRoute);
                            }
                          },
                          child: InkWell(
                            onTap: () {
                              if (!shamiitShouldHandleNormalTap()) return;
                              Navigator.of(context).pop();
                              if (onAlertTap != null) {
                                onAlertTap!(a);
                              } else {
                                onOpenAll(targetRoute);
                              }
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: a.isRead
                                    ? Colors.transparent
                                    : sc.withValues(alpha: isDark ? 0.12 : 0.06),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    margin: const EdgeInsets.only(top: 5),
                                    decoration: BoxDecoration(
                                      color: a.isRead
                                          ? Colors.grey.withValues(alpha: 0.4)
                                          : sc,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          a.title,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.dmSans(
                                            fontSize: 12.5,
                                            fontWeight: a.isRead
                                                ? FontWeight.w500
                                                : FontWeight.w700,
                                            color: isDark
                                                ? Colors.white
                                                : const Color(0xFF0F172A),
                                          ),
                                        ),
                                        if (a.subtitle.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            a.subtitle,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.dmSans(
                                              fontSize: 11.5,
                                              color: isDark
                                                  ? const Color(0xFF94A3B8)
                                                  : const Color(0xFF64748B),
                                            ),
                                          ),
                                        ],
                                        const SizedBox(height: 4),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(
                                            color: primary.withValues(
                                                alpha: isDark ? 0.16 : 0.08),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                          ),
                                          child: Text(
                                            targetRoute,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.jetBrainsMono(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w600,
                                              color: primary,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      if (a.timeLabel.isNotEmpty)
                                        Text(
                                          a.timeLabel,
                                          style: GoogleFonts.dmSans(
                                            fontSize: 10,
                                            color: isDark
                                                ? const Color(0xFF64748B)
                                                : const Color(0xFF94A3B8),
                                          ),
                                        ),
                                      const SizedBox(height: 4),
                                      Icon(
                                        Icons.arrow_forward_ios_rounded,
                                        size: 11,
                                        color: primary.withValues(alpha: 0.7),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.all(10),
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: () {
                        Navigator.of(context).pop();
                        onOpenAll(null);
                      },
                      icon: const Icon(Icons.open_in_new_rounded, size: 15),
                      label: const Text('Open Full Alerts Center'),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Modal dialog listing global portal keyboard shortcuts.
class TopBarShortcutsDialog extends StatelessWidget {
  const TopBarShortcutsDialog({super.key});

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    const rows = <(String, String)>[
      ('Ctrl + K / ⌘K', 'Open Global Search & Command Palette'),
      ('Ctrl + B / ⌘B', 'Collapse or expand navigation sidebar'),
      ('Ctrl + + / - / 0', 'Adjust or reset desktop viewport zoom (100%)'),
      ('Ctrl + Click', 'Open any sidebar module or search result in a new tab'),
      ('Shift + / (?)', 'Show keyboard shortcuts reference'),
    ];
    return Dialog(
      backgroundColor: isDark ? const Color(0xFF0F172A) : Colors.white,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 460),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Icon(Icons.keyboard_rounded, color: primary, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Keyboard Shortcuts',
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
                  IconButton(
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.close_rounded, size: 18),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              for (final r in rows)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: primary.withValues(alpha: 0.35)),
                        ),
                        child: Text(
                          r.$1,
                          style: GoogleFonts.dmMono(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          r.$2,
                          style: GoogleFonts.dmSans(fontSize: 13),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
