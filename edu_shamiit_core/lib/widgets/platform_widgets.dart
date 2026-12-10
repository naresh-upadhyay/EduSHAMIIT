import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class PlatformPageHeader extends StatelessWidget {
  final String eyebrow;
  final String title;
  final String subtitle;
  final IconData icon;
  final List<Widget> actions;
  final VoidCallback? onRefresh;
  final bool isLoading;

  const PlatformPageHeader({
    super.key,
    required this.eyebrow,
    required this.title,
    required this.subtitle,
    required this.icon,
    this.actions = const [],
    this.onRefresh,
    this.isLoading = false,
  });

  static Widget primaryButton({
    required VoidCallback? onPressed,
    required IconData icon,
    required String label,
    Color? color,
  }) {
    return Builder(
      builder: (context) {
        final effectiveColor = color ?? Theme.of(context).colorScheme.primary;
        return SizedBox(
          height: 38,
          child: ElevatedButton.icon(
            onPressed: onPressed,
            icon: Icon(icon, size: 16, color: Colors.white),
            label: Text(
              label,
              style: GoogleFonts.dmSans(
                color: Colors.white,
                fontWeight: FontWeight.w600,
                fontSize: 13,
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: effectiveColor,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
            ),
          ),
        );
      },
    );
  }

  static Widget secondaryButton({
    required BuildContext context,
    required VoidCallback? onPressed,
    required IconData icon,
    required String label,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    return SizedBox(
      height: 38,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16, color: primary),
        label: Text(
          label,
          style: GoogleFonts.dmSans(
            color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF334155),
            fontWeight: FontWeight.w600,
            fontSize: 13,
          ),
        ),
        style: OutlinedButton.styleFrom(
          backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          side: BorderSide(color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1)),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final accentEnd = Color.lerp(primary, const Color(0xFF06B6D4), 0.35) ?? primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 720 || (actions.length >= 3 && constraints.maxWidth < 1320);
          final titleBlock = Row(
            mainAxisSize: isNarrow ? MainAxisSize.max : MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(11),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [primary, accentEnd],
                  ),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(icon, color: Colors.white, size: 22),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      eyebrow.toUpperCase(),
                      style: GoogleFonts.dmSans(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.1,
                        color: primary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      style: GoogleFonts.outfit(
                        fontSize: 21,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );
          final actionsBlock = Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.end,
            children: [
              ...actions,
              if (onRefresh != null)
                SizedBox(
                  height: 38,
                  width: 38,
                  child: IconButton(
                    tooltip: 'Refresh',
                    onPressed: isLoading ? null : onRefresh,
                    style: IconButton.styleFrom(
                      backgroundColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                    icon: isLoading
                        ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.refresh_rounded, size: 18),
                  ),
                ),
            ],
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                titleBlock,
                if (actions.isNotEmpty || onRefresh != null) ...[
                  const SizedBox(height: 12),
                  actionsBlock,
                ],
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 16),
              actionsBlock,
            ],
          );
        },
      ),
    );
  }
}

class PlatformKpiCard extends StatelessWidget {
  final String label;
  final String value;
  final String? sublabel;
  final IconData icon;
  final Color color;

  const PlatformKpiCard({
    super.key,
    required this.label,
    required this.value,
    this.sublabel,
    required this.icon,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF111827) : Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isDark ? const Color(0xFF1F2937) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.dmSans(
                    fontSize: 12,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.outfit(
                    fontSize: 20,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
                if (sublabel != null && sublabel!.isNotEmpty)
                  Text(
                    sublabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.dmSans(
                      fontSize: 11,
                      color: isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class PlatformStatusBadge extends StatelessWidget {
  final String status;
  const PlatformStatusBadge(this.status, {super.key});

  @override
  Widget build(BuildContext context) {
    final s = status.toLowerCase();
    Color c = const Color(0xFF64748B);
    if (['active', 'paid', 'captured', 'completed', 'verified', 'approved', 'healthy', 'resolved', 'success'].contains(s)) {
      c = const Color(0xFF10B981);
    } else if (['trial', 'pending', 'pending_approval', 'issued', 'in_progress', 'verifying', 'submitted'].contains(s)) {
      c = const Color(0xFF3B82F6);
    } else if (['grace_period', 'warning', 'degraded', 'overdue', 'legal_hold', 'escalated', 'investigating', 'medium', 'high'].contains(s)) {
      c = const Color(0xFFF59E0B);
    } else if (['suspended', 'expired', 'failed', 'revoked', 'rejected', 'critical', 'cancelled', 'denied', 'down'].contains(s)) {
      c = const Color(0xFFEF4444);
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Text(
        status.replaceAll('_', ' ').toUpperCase(),
        style: GoogleFonts.dmSans(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: c,
        ),
      ),
    );
  }
}

class PlatformSectionCard extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget child;
  final List<Widget>? trailing;

  const PlatformSectionCard({
    super.key,
    this.title,
    this.subtitle,
    required this.child,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return SizedBox(
      width: double.infinity,
      child: Material(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (title != null) ...[
                LayoutBuilder(
                  builder: (ctx, c) {
                    final headerText = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title!,
                          style: GoogleFonts.outfit(
                            fontSize: 16,
                            fontWeight: FontWeight.w700,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle!,
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ),
                      ],
                    );
                    if (trailing == null || trailing!.isEmpty) return headerText;
                    final trailingWrap = Wrap(spacing: 8, runSpacing: 8, children: trailing!);
                    if (c.maxWidth < 540) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [headerText, const SizedBox(height: 10), trailingWrap],
                      );
                    }
                    return Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: headerText),
                        const SizedBox(width: 12),
                        Flexible(child: Align(alignment: Alignment.topRight, child: trailingWrap)),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 14),
              ],
              child,
            ],
          ),
        ),
      ),
    );
  }
}

class PlatformErrorState extends StatelessWidget {
  final String message;
  final VoidCallback? onRetry;
  const PlatformErrorState({super.key, required this.message, this.onRetry});

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.error_outline_rounded, size: 44, color: Color(0xFFEF4444)),
            const SizedBox(height: 12),
            Text(message, textAlign: TextAlign.center, style: GoogleFonts.dmSans(fontSize: 14)),
            if (onRetry != null) ...[
              const SizedBox(height: 14),
              PlatformPageHeader.primaryButton(onPressed: onRetry, icon: Icons.refresh, label: 'Retry'),
            ],
          ],
        ),
      ),
    );
  }
}

void showPlatformToast(BuildContext context, String msg, {bool isError = false}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(msg, style: GoogleFonts.dmSans(color: Colors.white, fontWeight: FontWeight.w600)),
      backgroundColor: isError ? const Color(0xFFDC2626) : const Color(0xFF059669),
      behavior: SnackBarBehavior.floating,
    ),
  );
}

Future<bool> showPlatformConfirmDialog(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  Color confirmColor = const Color(0xFFEF4444),
}) async {
  final res = await showDialog<bool>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const ResponsiveInsetPadding(),
      title: Text(title, style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
      content: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 440),
        child: SingleChildScrollView(
          child: Text(message, style: GoogleFonts.dmSans(fontSize: 13.5)),
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx, true),
          style: ElevatedButton.styleFrom(backgroundColor: confirmColor, foregroundColor: Colors.white),
          child: Text(confirmLabel),
        ),
      ],
    ),
  );
  return res == true;
}

String _formatIndianGrouping(String integerDigits) {
  if (integerDigits.length <= 3) return integerDigits;
  final last3 = integerDigits.substring(integerDigits.length - 3);
  final rest = integerDigits.substring(0, integerDigits.length - 3);
  final buf = StringBuffer();
  for (int i = 0; i < rest.length; i++) {
    final fromEnd = rest.length - i;
    buf.write(rest[i]);
    if (fromEnd > 1 && fromEnd.isOdd) buf.write(',');
  }
  return '${buf.toString()},$last3';
}

String formatInr(num? val) {
  final n = (val ?? 0).toDouble();
  final neg = n < 0;
  final absVal = n.abs();
  final fixed = absVal.toStringAsFixed(absVal == absVal.roundToDouble() ? 0 : 2);
  final parts = fixed.split('.');
  final grouped = _formatIndianGrouping(parts[0]);
  final dec = parts.length > 1 ? '.${parts[1]}' : '';
  return '${neg ? '-' : ''}₹$grouped$dec';
}

String formatInrCompact(num? val) {
  final n = (val ?? 0).toDouble();
  final neg = n < 0;
  final absVal = n.abs();
  final prefix = '${neg ? '-' : ''}₹';
  if (absVal >= 10000000) {
    final v = absVal / 10000000;
    return '$prefix${v.toStringAsFixed(v >= 10 ? 1 : 2)}Cr';
  }
  if (absVal >= 100000) {
    final v = absVal / 100000;
    return '$prefix${v.toStringAsFixed(v >= 10 ? 1 : 2)}L';
  }
  if (absVal >= 1000) {
    final v = absVal / 1000;
    return '$prefix${v == v.roundToDouble() ? v.toStringAsFixed(0) : v.toStringAsFixed(1)}k';
  }
  return '$prefix${absVal.toStringAsFixed(0)}';
}

/// Reusable, theme-aware pagination footer for every Platform grid/table,
/// backed by the centralized [AppPaginationBar].
class PlatformPaginationBar extends StatelessWidget {
  final int total;
  final int page;
  final int pageSize;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int>? onPageSizeChanged;

  const PlatformPaginationBar({
    super.key,
    required this.total,
    required this.page,
    required this.pageSize,
    required this.onPageChanged,
    this.onPageSizeChanged,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return AppPaginationBar(
      currentPage: page,
      totalItems: total,
      pageSize: pageSize,
      pageSizes: const [10, 20, 25, 50, 100],
      itemLabel: 'records',
      onPageChanged: onPageChanged,
      onPageSizeChanged: onPageSizeChanged,
      surfaceColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      borderColor: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
    );
  }
}

/// Reusable empty state card for Platform grids and detail views.
class PlatformEmptyState extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Widget? action;

  const PlatformEmptyState({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.inbox_outlined,
    this.action,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: cs.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: cs.primary),
            ),
            const SizedBox(height: 12),
            Text(title, style: GoogleFonts.plusJakartaSans(fontSize: 15, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 12.5,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              ),
            ),
            if (action != null) ...[
              const SizedBox(height: 14),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

/// Safe scrollable tabbed page shell without NestedScrollView layout-callback
/// TabBar disposal hazards across desktop, laptop, and mobile viewports.
class PlatformTabbedScaffold extends StatelessWidget {
  final EdgeInsetsGeometry padding;
  final List<Widget> headerWidgets;
  final Widget tabBar;
  final Widget body;
  final bool loading;
  final String? error;
  final VoidCallback? onRetry;
  final double minBodyHeight;

  const PlatformTabbedScaffold({
    super.key,
    this.padding = const EdgeInsets.all(20),
    required this.headerWidgets,
    required this.tabBar,
    required this.body,
    this.loading = false,
    this.error,
    this.onRetry,
    this.minBodyHeight = 460,
  });

  @override
  Widget build(BuildContext context) {
    final pad = padding.resolve(Directionality.of(context));
    final innerH = math.max(minBodyHeight, MediaQuery.sizeOf(context).height - pad.vertical - 210);
    final Widget content;
    if (loading) {
      content = const Center(child: CircularProgressIndicator());
    } else if (error != null) {
      content = PlatformErrorState(message: error!, onRetry: onRetry);
    } else {
      content = body;
    }
    return SingleChildScrollView(
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          ...headerWidgets,
          tabBar,
          const SizedBox(height: 12),
          SizedBox(
            height: innerH,
            child: content,
          ),
        ],
      ),
    );
  }
}

class PlatformTabItem {
  final String label;
  final IconData? icon;
  const PlatformTabItem(this.label, {this.icon});
}

/// Safe horizontal scrollable tab bar without Material TabBar's
/// _IndicatorPainterNotifier / GlobalKey disposal hazards on resize/navigation.
class PlatformTabBar extends StatelessWidget {
  final TabController controller;
  final List<PlatformTabItem> tabs;
  final ValueChanged<int>? onTap;

  const PlatformTabBar({
    super.key,
    required this.controller,
    required this.tabs,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final dividerColor =
        isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0);
    final inactiveColor =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) {
        final active = controller.index.clamp(0, tabs.length - 1);
        return Container(
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (int i = 0; i < tabs.length; i++)
                  InkWell(
                    onTap: () {
                      controller.animateTo(i);
                      onTap?.call(i);
                    },
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(8)),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 11),
                      decoration: BoxDecoration(
                        border: Border(
                          bottom: BorderSide(
                            color: i == active ? primary : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (tabs[i].icon != null) ...[
                            Icon(
                              tabs[i].icon,
                              size: 17,
                              color: i == active ? primary : inactiveColor,
                            ),
                            const SizedBox(width: 7),
                          ],
                          Text(
                            tabs[i].label,
                            maxLines: 1,
                            softWrap: false,
                            style: GoogleFonts.dmSans(
                              fontSize: 13.5,
                              fontWeight: i == active
                                  ? FontWeight.w700
                                  : FontWeight.w600,
                              color: i == active ? primary : inactiveColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
