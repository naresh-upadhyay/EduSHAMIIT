import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../widgets/dropdowns/dropdowns.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Shared surface card matching EduSHAMIIT dark & light admin surfaces.
Widget lcSurfaceCard(
  BuildContext context, {
  required Widget child,
  EdgeInsets padding = const EdgeInsets.all(16),
  Color? borderColor,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Container(
    decoration: BoxDecoration(
      color: isDark ? const Color(0xFF15192B) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(
        color:
            borderColor ?? (isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
      ),
      boxShadow: isDark
          ? null
          : [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.03),
                blurRadius: 12,
                offset: const Offset(0, 4),
              ),
            ],
    ),
    child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(padding: padding, child: child),
    ),
  );
}

/// Non-intrinsic modal dialog shell safe for [AppSearchableDropdown] & responsive [Wrap] forms.
Widget lcFormDialog(
  BuildContext context, {
  required String title,
  required Widget content,
  required List<Widget> actions,
  double maxWidth = 600,
}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Dialog(
    backgroundColor: isDark ? const Color(0xFF15192B) : Colors.white,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side:
          BorderSide(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
    ),
    insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
    child: ConstrainedBox(
      constraints: BoxConstraints(
        maxWidth: maxWidth,
        maxHeight: MediaQuery.sizeOf(context).height * 0.88,
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(22, 18, 22, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: GoogleFonts.outfit(
                        fontSize: 18, fontWeight: FontWeight.w700),
                  ),
                ),
                IconButton(
                  tooltip: 'Close',
                  icon: const Icon(Icons.close_rounded, size: 19),
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const Divider(height: 14),
            Flexible(
              fit: FlexFit.loose,
              child: SingleChildScrollView(child: content),
            ),
            if (actions.isNotEmpty) ...[
              const Divider(height: 16),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: actions,
              ),
            ],
          ],
        ),
      ),
    ),
  );
}

/// Compact clickable KPI summary card used across admin Live Chat tabs.
class LcKpiStatCard extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  final Color accent;
  final String? subtitle;
  final bool active;
  final VoidCallback? onTap;

  const LcKpiStatCard({
    super.key,
    required this.label,
    required this.value,
    required this.icon,
    required this.accent,
    this.subtitle,
    this.active = false,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(13),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF131B2E) : Colors.white,
            borderRadius: BorderRadius.circular(13),
            border: Border.all(
              color: active
                  ? accent
                  : (isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0)),
              width: active ? 1.5 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, size: 19, color: accent),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      value,
                      style: GoogleFonts.outfit(
                          fontSize: 19, fontWeight: FontWeight.bold),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    Text(
                      label,
                      style: GoogleFonts.dmSans(
                          fontSize: 11.5, color: Colors.grey),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    if (subtitle != null && subtitle!.isNotEmpty)
                      Text(
                        subtitle!,
                        style:
                            GoogleFonts.dmSans(fontSize: 10.5, color: accent),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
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

/// Crisp status / tag pill badge.
class LcStatusPill extends StatelessWidget {
  final String label;
  final Color color;
  final IconData? icon;
  final bool showDot;

  const LcStatusPill({
    super.key,
    required this.label,
    required this.color,
    this.icon,
    this.showDot = false,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: isDark ? 0.18 : 0.12),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (showDot) ...[
            Container(
                width: 6,
                height: 6,
                decoration:
                    BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 5),
          ] else if (icon != null) ...[
            Icon(icon, size: 12, color: color),
            const SizedBox(width: 4),
          ],
          Text(
            label,
            style: GoogleFonts.dmSans(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: isDark ? Color.lerp(color, Colors.white, 0.25) : color,
            ),
          ),
        ],
      ),
    );
  }
}

/// Responsive KPI strip wrapping gracefully without overflow.
class LcKpiRow extends StatelessWidget {
  final List<LcKpiStatCard> cards;
  const LcKpiRow({super.key, required this.cards});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1080 ? cards.length.clamp(2, 4) : (w >= 640 ? 2 : 1);
        final cardWidth = ((w - ((cols - 1) * 12)) / cols).clamp(180.0, 520.0);
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children:
              cards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
        );
      },
    );
  }
}

/// Reusable enterprise toolbar with title, search bar, filter pills, view toggle, and action buttons.
class LcGridToolbar extends StatelessWidget {
  final String title;
  final String subtitle;
  final TextEditingController searchController;
  final String searchHint;
  final ValueChanged<String> onSearchChanged;
  final List<MapEntry<String, String>>? filterPills;
  final String? selectedFilter;
  final ValueChanged<String>? onFilterSelected;
  final List<Widget> extraFilters;
  final List<Widget> actions;
  final String? viewMode; // 'TABLE' or 'CARDS'
  final ValueChanged<String>? onViewModeChanged;
  final VoidCallback? onRefresh;

  const LcGridToolbar({
    super.key,
    required this.title,
    required this.subtitle,
    required this.searchController,
    this.searchHint = 'Search...',
    required this.onSearchChanged,
    this.filterPills,
    this.selectedFilter,
    this.onFilterSelected,
    this.extraFilters = const [],
    this.actions = const [],
    this.viewMode,
    this.onViewModeChanged,
    this.onRefresh,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 10,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: GoogleFonts.outfit(
                        fontSize: 17.5, fontWeight: FontWeight.bold)),
                const SizedBox(height: 2),
                Text(subtitle,
                    style:
                        GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (viewMode != null && onViewModeChanged != null)
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                          color: isDark
                              ? Colors.white12
                              : const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _modeBtn(context, 'TABLE', Icons.table_rows_rounded,
                            viewMode == 'TABLE', onViewModeChanged!),
                        _modeBtn(context, 'CARDS', Icons.grid_view_rounded,
                            viewMode == 'CARDS', onViewModeChanged!),
                      ],
                    ),
                  ),
                if (onRefresh != null)
                  OutlinedButton.icon(
                    onPressed: onRefresh,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Refresh'),
                  ),
                ...actions,
              ],
            ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(
              width: 280,
              child: TextField(
                controller: searchController,
                onChanged: onSearchChanged,
                decoration: InputDecoration(
                  isDense: true,
                  hintText: searchHint,
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            searchController.clear();
                            onSearchChanged('');
                          },
                        )
                      : null,
                  filled: true,
                  fillColor: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC),
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                ),
              ),
            ),
            if (filterPills != null && onFilterSelected != null)
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: filterPills!.map((entry) {
                  final active = selectedFilter == entry.key;
                  return InkWell(
                    onTap: () => onFilterSelected!(entry.key),
                    borderRadius: BorderRadius.circular(20),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: active
                            ? Theme.of(context).colorScheme.primary
                            : (isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF1F5F9)),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: active
                              ? Theme.of(context).colorScheme.primary
                              : (isDark
                                  ? Colors.white12
                                  : const Color(0xFFE2E8F0)),
                        ),
                      ),
                      child: Text(
                        entry.value,
                        style: GoogleFonts.dmSans(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: active
                              ? Colors.white
                              : (isDark
                                  ? Colors.white70
                                  : const Color(0xFF334155)),
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ...extraFilters,
          ],
        ),
      ],
    );
  }

  Widget _modeBtn(BuildContext context, String mode, IconData icon, bool active,
      ValueChanged<String> onChanged) {
    return InkWell(
      onTap: () => onChanged(mode),
      borderRadius: BorderRadius.circular(7),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: active
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(7),
        ),
        child: Icon(icon, size: 16, color: active ? Colors.white : Colors.grey),
      ),
    );
  }
}

/// Full-width responsive data grid with sorting header style & pagination footer.
class LcEnterpriseTable extends StatelessWidget {
  final List<DataColumn> columns;
  final List<DataRow> rows;
  final int totalCount;
  final int page;
  final int pageSize;
  final ValueChanged<int> onPageChanged;
  final ValueChanged<int> onPageSizeChanged;
  final int? sortColumnIndex;
  final bool sortAscending;
  final String emptyTitle;
  final String emptySubtitle;
  final IconData emptyIcon;
  final Widget? bulkActionBar;

  const LcEnterpriseTable({
    super.key,
    required this.columns,
    required this.rows,
    required this.totalCount,
    required this.page,
    required this.pageSize,
    required this.onPageChanged,
    required this.onPageSizeChanged,
    this.sortColumnIndex,
    this.sortAscending = true,
    this.emptyTitle = 'No matching records found',
    this.emptySubtitle = 'Try adjusting your search query or filters.',
    this.emptyIcon = Icons.inbox_outlined,
    this.bulkActionBar,
  });

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    if (totalCount == 0 || rows.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 42, horizontal: 20),
        decoration: BoxDecoration(
          color: isDark
              ? const Color(0xFF0F172A).withValues(alpha: 0.55)
              : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
        child: Column(
          children: [
            Icon(emptyIcon, size: 38, color: Colors.grey),
            const SizedBox(height: 10),
            Text(emptyTitle,
                style: GoogleFonts.outfit(
                    fontSize: 15, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(emptySubtitle,
                style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                textAlign: TextAlign.center),
          ],
        ),
      );
    }

    final totalPages = (totalCount / pageSize).ceil().clamp(1, 9999);
    final safePage = page.clamp(1, totalPages);
    final startIdx = ((safePage - 1) * pageSize) + 1;
    final endIdx = (safePage * pageSize).clamp(1, totalCount);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (bulkActionBar != null) ...[
          bulkActionBar!,
          const SizedBox(height: 10),
        ],
        Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          ),
          clipBehavior: Clip.antiAlias,
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: constraints.maxWidth),
                child: ResizableDataTable(
                  sortColumnIndex: sortColumnIndex,
                  sortAscending: sortAscending,
                  headingRowHeight: 46,
                  dataRowMinHeight: 54,
                  dataRowMaxHeight: 68,
                  horizontalMargin: 16,
                  columnSpacing: 22,
                  headingRowColor: WidgetStatePropertyAll(
                    isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  ),
                  dividerThickness: 0.7,
                  columns: columns,
                  rows: rows,
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          runSpacing: 8,
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Showing $startIdx–$endIdx of $totalCount records',
                  style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                ),
                const SizedBox(width: 14),
                const Text('Rows:',
                    style: TextStyle(fontSize: 12, color: Colors.grey)),
                const SizedBox(width: 6),
                AppSearchableDropdown<int>.fromMenuItems(
                  value: [10, 25, 50].contains(pageSize) ? pageSize : 10,
                  width: 82,
                  dropdownWidth: 120,
                  compact: true,
                  items: const [
                    DropdownMenuItem(
                        value: 10,
                        child: Text('10', style: TextStyle(fontSize: 12))),
                    DropdownMenuItem(
                        value: 25,
                        child: Text('25', style: TextStyle(fontSize: 12))),
                    DropdownMenuItem(
                        value: 50,
                        child: Text('50', style: TextStyle(fontSize: 12))),
                  ],
                  onChanged: (v) {
                    if (v != null) onPageSizeChanged(v);
                  },
                ),
              ],
            ),
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                IconButton(
                  tooltip: 'Previous page',
                  onPressed:
                      safePage > 1 ? () => onPageChanged(safePage - 1) : null,
                  icon: const Icon(Icons.chevron_left_rounded, size: 20),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    'Page $safePage of $totalPages',
                    style: GoogleFonts.dmSans(
                        fontSize: 11.5, fontWeight: FontWeight.w600),
                  ),
                ),
                IconButton(
                  tooltip: 'Next page',
                  onPressed: safePage < totalPages
                      ? () => onPageChanged(safePage + 1)
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded, size: 20),
                ),
              ],
            ),
          ],
        ),
      ],
    );
  }
}
