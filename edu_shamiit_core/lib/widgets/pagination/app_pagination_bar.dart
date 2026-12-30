import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../dropdowns/dropdowns.dart';

/// Centralized, responsive enterprise pagination bar used across all data grids,
/// card lists, and tables in EduSHAMIIT (desktop, tablet, web, and mobile).
///
/// Uses 1-based [currentPage] (1..totalPages).
class AppPaginationBar extends StatelessWidget {
  final int currentPage;
  final int totalItems;
  final int pageSize;
  final int? currentItemCount;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int>? onPageSizeChanged;
  final List<int> pageSizes;
  final String itemLabel;
  final bool isLoading;
  final bool showContainer;
  final EdgeInsetsGeometry? padding;
  final Color? surfaceColor;
  final Color? borderColor;
  final Color? accentColor;

  const AppPaginationBar({
    super.key,
    required this.currentPage,
    required this.totalItems,
    required this.pageSize,
    required this.onPageChanged,
    this.currentItemCount,
    this.onPageSizeChanged,
    this.pageSizes = const [10, 25, 50, 100],
    this.itemLabel = 'records',
    this.isLoading = false,
    this.showContainer = true,
    this.padding,
    this.surfaceColor,
    this.borderColor,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final accent = accentColor ?? theme.colorScheme.primary;
    final bg = surfaceColor ??
        (isDark ? const Color(0xFF131B2E) : Colors.white);
    final border = borderColor ??
        (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0));
    final textPrimary = isDark ? const Color(0xFFF1F5F9) : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    final pillBg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);

    final effectivePageSize = pageSize <= 0 ? 10 : pageSize;
    final totalPages =
        totalItems <= 0 ? 1 : ((totalItems + effectivePageSize - 1) ~/ effectivePageSize);
    final safePage = currentPage.clamp(1, totalPages);

    final startItem = totalItems == 0 ? 0 : ((safePage - 1) * effectivePageSize) + 1;
    final computedEnd = currentItemCount != null && currentItemCount! > 0
        ? (startItem + currentItemCount! - 1).clamp(startItem, math.max(startItem, totalItems))
        : (safePage * effectivePageSize).clamp(0, totalItems);
    final endItem = totalItems == 0 ? 0 : computedEnd;

    final availableSizes = pageSizes.contains(effectivePageSize)
        ? pageSizes
        : (<int>{...pageSizes, effectivePageSize}.toList()..sort());

    final rangeText = totalItems == 0
        ? 'Showing 0 $itemLabel'
        : 'Showing $startItem–$endItem of $totalItems $itemLabel';

    Widget buildPageSizeControl({bool compact = false}) {
      if (onPageSizeChanged == null) return const SizedBox.shrink();
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            compact ? 'Rows:' : 'Per page:',
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w500,
              color: textSecondary,
            ),
          ),
          const SizedBox(width: 6),
          Container(
            height: 32,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            decoration: BoxDecoration(
              color: pillBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: border),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<int>.fromMenuItems(
                value: effectivePageSize,
                isDense: true,
                compact: true,
                dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
                icon: Icon(
                  Icons.keyboard_arrow_down_rounded,
                  size: 16,
                  color: textSecondary,
                ),
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: textPrimary,
                ),
                items: availableSizes
                    .map(
                      (s) => DropdownMenuItem<int>(
                        value: s,
                        child: Text('$s'),
                      ),
                    )
                    .toList(),
                onChanged: isLoading
                    ? null
                    : (val) {
                        if (val != null && val != effectivePageSize) {
                          onPageSizeChanged!(val);
                        }
                      },
              ),
            ),
          ),
        ],
      );
    }

    Widget buildIconNavBtn({
      required IconData icon,
      required String tooltip,
      required VoidCallback? onTap,
    }) {
      final enabled = onTap != null && !isLoading;
      return Tooltip(
        message: tooltip,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: enabled
                  ? pillBg
                  : (isDark
                      ? const Color(0xFF0F172A).withValues(alpha: 0.4)
                      : const Color(0xFFF1F5F9).withValues(alpha: 0.6)),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: enabled ? border : border.withValues(alpha: 0.5),
              ),
            ),
            child: Icon(
              icon,
              size: 17,
              color: enabled
                  ? textPrimary
                  : textSecondary.withValues(alpha: 0.4),
            ),
          ),
        ),
      );
    }

    List<Widget> buildPageNumbers({required bool compactMode}) {
      if (totalPages <= 1) {
        return [
          _PagePillButton(
            label: '1',
            isSelected: true,
            accent: accent,
            pillBg: pillBg,
            border: border,
            textPrimary: textPrimary,
            onTap: null,
          ),
        ];
      }

      final maxVisible = compactMode ? 3 : 5;
      final pages = <int>[];

      if (totalPages <= maxVisible + 2) {
        for (int i = 1; i <= totalPages; i++) {
          pages.add(i);
        }
      } else {
        pages.add(1);
        final windowRadius = compactMode ? 0 : 1;
        final upperPageBound = math.max(2, totalPages - 1);
        final start = (safePage - windowRadius).clamp(2, upperPageBound);
        final end = (safePage + windowRadius).clamp(2, upperPageBound);

        if (start > 2) pages.add(-1);
        for (int i = start; i <= end; i++) {
          if (!pages.contains(i)) pages.add(i);
        }
        if (end < totalPages - 1) pages.add(-2);
        if (!pages.contains(totalPages)) pages.add(totalPages);
      }

      return pages.map((p) {
        if (p < 0) {
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: Text(
              '…',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: textSecondary,
              ),
            ),
          );
        }
        return _PagePillButton(
          label: '$p',
          isSelected: p == safePage,
          accent: accent,
          pillBg: pillBg,
          border: border,
          textPrimary: textPrimary,
          onTap: (p == safePage || isLoading) ? null : () => onPageChanged(p),
        );
      }).toList();
    }

    Widget buildControlsRow({required bool compactMode}) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!compactMode) ...[
            buildIconNavBtn(
              icon: Icons.first_page_rounded,
              tooltip: 'First page',
              onTap: safePage > 1 ? () => onPageChanged(1) : null,
            ),
            const SizedBox(width: 4),
          ],
          buildIconNavBtn(
            icon: Icons.chevron_left_rounded,
            tooltip: 'Previous page',
            onTap: safePage > 1 ? () => onPageChanged(safePage - 1) : null,
          ),
          const SizedBox(width: 6),
          ...buildPageNumbers(compactMode: compactMode),
          const SizedBox(width: 6),
          buildIconNavBtn(
            icon: Icons.chevron_right_rounded,
            tooltip: 'Next page',
            onTap: safePage < totalPages
                ? () => onPageChanged(safePage + 1)
                : null,
          ),
          if (!compactMode) ...[
            const SizedBox(width: 4),
            buildIconNavBtn(
              icon: Icons.last_page_rounded,
              tooltip: 'Last page',
              onTap:
                  safePage < totalPages ? () => onPageChanged(totalPages) : null,
            ),
          ],
        ],
      );
    }

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : MediaQuery.sizeOf(context).width;
        final isMobile = w < 640;

        if (isMobile) {
          final isVeryNarrow = w < 350;
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: pillBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: border),
                      ),
                      child: Text(
                        rangeText,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: textSecondary,
                        ),
                      ),
                    ),
                  ),
                  if (onPageSizeChanged != null) ...[
                    const SizedBox(width: 10),
                    buildPageSizeControl(compact: true),
                  ],
                ],
              ),
              const SizedBox(height: 10),
              Center(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: buildControlsRow(compactMode: isVeryNarrow),
                ),
              ),
            ],
          );
        }

        // Desktop / Tablet single bar with graceful wrapping
        return Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 14,
          runSpacing: 10,
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: pillBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: border),
              ),
              child: Text(
                rangeText,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: textSecondary,
                ),
              ),
            ),
            buildControlsRow(compactMode: false),
            if (onPageSizeChanged != null) buildPageSizeControl(compact: false),
          ],
        );
      },
    );

    if (!showContainer) {
      return Padding(
        padding:
            padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        child: content,
      );
    }

    return Container(
      width: double.infinity,
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.18 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: content,
    );
  }
}

class _PagePillButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final Color accent;
  final Color pillBg;
  final Color border;
  final Color textPrimary;
  final VoidCallback? onTap;

  const _PagePillButton({
    required this.label,
    required this.isSelected,
    required this.accent,
    required this.pillBg,
    required this.border,
    required this.textPrimary,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final minWidth = math.max(32.0, label.length * 8.0 + 16.0);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2.5),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          constraints: BoxConstraints(minWidth: minWidth, minHeight: 32),
          padding: const EdgeInsets.symmetric(horizontal: 8),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? accent : pillBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected ? accent : border,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.28),
                      blurRadius: 6,
                      offset: const Offset(0, 2),
                    ),
                  ]
                : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              fontSize: 12,
              fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
              color: isSelected ? Colors.white : textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}
