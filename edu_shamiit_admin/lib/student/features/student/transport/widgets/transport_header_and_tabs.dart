import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:go_router/go_router.dart';

class TransportTheme {
  static const Color bg = Color(0xFFF4F6FB);
  static const Color cardBg = Colors.white;
  static const Color primary = Color(0xFF4F46E5);
  static const Color primarySoft = Color(0xFFEEF2FF);
  static const Color primaryMid = Color(0xFFE0E7FF);
  static const Color green = Color(0xFF16A34A);
  static const Color greenSoft = Color(0xFFDCFCE7);
  static const Color amber = Color(0xFFD97706);
  static const Color amberSoft = Color(0xFFFEF3C7);
  static const Color red = Color(0xFFDC2626);
  static const Color redSoft = Color(0xFFFEE2E2);
  static const Color border = Color(0xFFE2E8F0);
  static const Color textPrimary = Color(0xFF0F172A);
  static const Color textSecondary = Color(0xFF64748B);
}

class TransportTabItem {
  final int index;
  final String label;
  final IconData icon;

  const TransportTabItem(this.index, this.label, this.icon);
}

const List<TransportTabItem> kStudentTransportTabs = [
  TransportTabItem(0, 'Live Tracking', Icons.location_on_outlined),
  TransportTabItem(1, 'Routes', Icons.alt_route_rounded),
  TransportTabItem(2, 'Schedule', Icons.calendar_today_outlined),
  TransportTabItem(3, 'My Bus', Icons.directions_bus_outlined),
  TransportTabItem(4, 'Alerts', Icons.notifications_none_rounded),
];

class TransportHeaderBar extends StatelessWidget {
  final int unreadAlertsCount;
  final VoidCallback onBellTap;
  final List<WardSummary> wards;
  final String? selectedStudentId;
  final ValueChanged<String>? onSelectWard;
  final String? requesterRole;
  final bool isRefreshing;
  final VoidCallback? onRefresh;

  const TransportHeaderBar({
    super.key,
    required this.unreadAlertsCount,
    required this.onBellTap,
    this.wards = const [],
    this.selectedStudentId,
    this.onSelectWard,
    this.requesterRole,
    this.isRefreshing = false,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final activeWard = wards.isEmpty
        ? null
        : wards.firstWhere(
            (w) => w.id == selectedStudentId,
            orElse: () => wards.first,
          );

    final showBack = shouldShowScreenBackButton(context);
    final isDesktop = Responsive.isDesktop(context);

    return Container(
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(
        isDesktop ? 20 : 12,
        isDesktop ? 12 : 10,
        isDesktop ? 20 : 12,
        isDesktop ? 12 : 10,
      ),
      child: Row(
        children: [
          if (showBack)
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back_rounded,
                  color: TransportTheme.textPrimary, size: 22),
              onPressed: () {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                } else {
                  try {
                    context.go('/student/dashboard');
                  } catch (_) {}
                }
              },
            ),
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: TransportTheme.primarySoft,
              shape: BoxShape.circle,
              border: Border.all(color: TransportTheme.primaryMid),
            ),
            child: const Icon(
              Icons.directions_bus_rounded,
              color: TransportTheme.primary,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Institute Bus',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 17,
                    fontWeight: FontWeight.w800,
                    color: TransportTheme.textPrimary,
                  ),
                ),
                Text(
                  'Live Tracking & Transport',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w500,
                    color: TransportTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          if (wards.length > 1 || (requesterRole == 'parent' && activeWard != null))
            Padding(
              padding: const EdgeInsets.only(right: 4),
              child: PopupMenuButton<String>(
                tooltip: 'Switch Ward',
                onSelected: (val) => onSelectWard?.call(val),
                itemBuilder: (ctx) => wards
                    .map(
                      (w) => PopupMenuItem<String>(
                        value: w.id,
                        child: Row(
                          children: [
                            Icon(
                              w.id == activeWard?.id
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_off,
                              size: 16,
                              color: TransportTheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                '${w.fullName}${w.className.isNotEmpty ? ' (${w.className})' : ''}',
                                style: GoogleFonts.inter(fontSize: 12),
                              ),
                            ),
                          ],
                        ),
                      ),
                    )
                    .toList(),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: TransportTheme.primarySoft,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: TransportTheme.primaryMid),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.person_outline_rounded,
                          size: 14, color: TransportTheme.primary),
                      const SizedBox(width: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 85),
                        child: Text(
                          activeWard?.fullName ?? 'Ward',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: TransportTheme.primary,
                          ),
                        ),
                      ),
                      if (wards.length > 1)
                        const Icon(Icons.arrow_drop_down_rounded,
                            size: 16, color: TransportTheme.primary),
                    ],
                  ),
                ),
              ),
            ),
          if (onRefresh != null)
            IconButton(
              tooltip: 'Refresh',
              onPressed: isRefreshing ? null : onRefresh,
              icon: isRefreshing
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: TransportTheme.primary,
                      ),
                    )
                  : const Icon(Icons.refresh_rounded,
                      color: TransportTheme.textSecondary, size: 22),
            ),
          InkWell(
            onTap: onBellTap,
            borderRadius: BorderRadius.circular(20),
            child: Padding(
              padding: const EdgeInsets.all(8.0),
              child: Stack(
                clipBehavior: Clip.none,
                children: [
                  const Icon(
                    Icons.notifications_none_rounded,
                    color: TransportTheme.textPrimary,
                    size: 25,
                  ),
                  if (unreadAlertsCount > 0)
                    Positioned(
                      right: -1,
                      top: -1,
                      child: Container(
                        width: 10,
                        height: 10,
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444),
                          shape: BoxShape.circle,
                          border: Border.all(color: Colors.white, width: 1.5),
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class TransportFiveTabBar extends StatelessWidget {
  final int activeIndex;
  final ValueChanged<int> onTabSelected;
  final int unreadAlertsCount;

  const TransportFiveTabBar({
    super.key,
    required this.activeIndex,
    required this.onTabSelected,
    this.unreadAlertsCount = 0,
  });

  @override
  Widget build(BuildContext context) {
    final isWide = !Responsive.isMobile(context);

    return Container(
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(
          top: BorderSide(color: Color(0xFFF1F5F9)),
          bottom: BorderSide(color: TransportTheme.border),
        ),
        boxShadow: [
          BoxShadow(
            color: Color(0x0A0F172A),
            blurRadius: 6,
            offset: Offset(0, 2),
          ),
        ],
      ),
      padding: EdgeInsets.symmetric(
        horizontal: isWide ? 16 : 6,
        vertical: isWide ? 8 : 6,
      ),
      child: Row(
        children: kStudentTransportTabs.map((tab) {
          final isSelected = activeIndex == tab.index;
          return Expanded(
            child: InkWell(
              onTap: () => onTabSelected(tab.index),
              borderRadius: BorderRadius.circular(12),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: EdgeInsets.symmetric(
                  horizontal: isWide ? 10 : 2,
                  vertical: isWide ? 10 : 8,
                ),
                decoration: BoxDecoration(
                  color: isSelected ? TransportTheme.primary : Colors.transparent,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: isWide
                    ? Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                tab.icon,
                                size: 18,
                                color: isSelected
                                    ? Colors.white
                                    : TransportTheme.textSecondary,
                              ),
                              if (tab.index == 4 &&
                                  unreadAlertsCount > 0 &&
                                  !isSelected)
                                Positioned(
                                  right: -4,
                                  top: -2,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFEF4444),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(width: 7),
                          Flexible(
                            child: Text(
                              tab.label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 12.5,
                                fontWeight:
                                    isSelected ? FontWeight.w700 : FontWeight.w600,
                                color: isSelected
                                    ? Colors.white
                                    : TransportTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      )
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Stack(
                            clipBehavior: Clip.none,
                            children: [
                              Icon(
                                tab.icon,
                                size: 19,
                                color: isSelected
                                    ? Colors.white
                                    : TransportTheme.textSecondary,
                              ),
                              if (tab.index == 4 &&
                                  unreadAlertsCount > 0 &&
                                  !isSelected)
                                Positioned(
                                  right: -4,
                                  top: -2,
                                  child: Container(
                                    width: 7,
                                    height: 7,
                                    decoration: const BoxDecoration(
                                      color: Color(0xFFEF4444),
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(
                              tab.label,
                              maxLines: 1,
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight:
                                    isSelected ? FontWeight.w700 : FontWeight.w600,
                                color: isSelected
                                    ? Colors.white
                                    : TransportTheme.textSecondary,
                              ),
                            ),
                          ),
                        ],
                      ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}

class UnassignedTransportView extends StatelessWidget {
  final String message;
  final List<AvailableRouteOption> availableRoutes;
  final Future<void> Function({
    required String requestedRouteId,
    required String requestedStopId,
    required String effectiveFrom,
    required String reason,
    String? notes,
  })? onSubmitChangeRequest;
  final VoidCallback onRetry;

  const UnassignedTransportView({
    super.key,
    required this.message,
    this.availableRoutes = const [],
    this.onSubmitChangeRequest,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(24),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 440),
          padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: TransportTheme.border),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(16),
                decoration: const BoxDecoration(
                  color: TransportTheme.primarySoft,
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.directions_bus_outlined,
                  size: 40,
                  color: TransportTheme.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'No Bus Route Assigned Yet',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TransportTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                message,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13,
                  color: TransportTheme.textSecondary,
                  height: 1.45,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: onRetry,
                    icon: const Icon(Icons.refresh_rounded, size: 17),
                    label: const Text('Refresh'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
