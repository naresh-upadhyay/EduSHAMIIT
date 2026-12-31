import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/theme/app_scroll_behavior.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';

/// Column definition for the [CommonGrid] table view.
class CommonGridColumn<T> {
  final String label;
  final Widget Function(T item) cellBuilder;
  final double width;
  final double? minWidth;
  final double? maxWidth;
  final bool resizable;
  final String? columnKey;
  final int Function(T a, T b)? compare;
  final String? sortKey;

  CommonGridColumn({
    required this.label,
    required this.cellBuilder,
    this.width = 150.0,
    this.minWidth,
    this.maxWidth,
    this.resizable = true,
    this.columnKey,
    this.compare,
    this.sortKey,
  });

  String get effectiveKey =>
      (columnKey != null && columnKey!.isNotEmpty) ? columnKey! : label;

  double get effectiveMinWidth => minWidth ?? min(72.0, width);

  double get effectiveMaxWidth =>
      max(effectiveMinWidth, maxWidth ?? max(1200.0, width));
}

/// Filter definition for the [CommonGrid] command bar.
class CommonGridFilter<T> {
  final String label;
  final List<String> options;
  final bool Function(T item, String selectedOption) filterFn;

  CommonGridFilter({
    required this.label,
    required this.options,
    required this.filterFn,
  });
}

/// A highly dense, premium responsive data grid modeled after the enterprise cloud UI.
///
/// Features:
/// - Dense tabular layout for desktop and tablet screens.
/// - Adaptive card-based layout for mobile screens.
/// - Command bar with search, multi-filters, bulk actions, and count tags.
/// - Multiselect checkboxes.
/// - Dynamic interactive column sorting.
/// - Enterprise-style pagination controls with configurable page sizes.
/// - Proportional column stretching when columns fit within the viewport.
/// - Custom horizontal and vertical scrollbars for smooth desktop/web navigation.
class CommonGrid<T> extends StatefulWidget {
  final String title;
  final List<T> items;
  final List<CommonGridColumn<T>> columns;
  final Widget Function(BuildContext context, T item) mobileCardBuilder;
  final List<Widget> Function(BuildContext context, List<T> selectedItems)?
      bulkActions;
  final List<CommonGridFilter<T>>? filters;
  final String Function(T item)? searchMatcher;
  final int defaultPageSize;
  final bool enableSelection;
  final List<Widget>? extraCommandActions;
  final List<Widget>? extraCommandFilters;
  final Widget? subHeader;
  final VoidCallback? onRefresh;
  final bool disableVerticalScroll;
  final bool loading;
  final void Function(String label, String value)? onFilterChanged;
  final int? totalItemsOverride;
  final int? currentPageOverride;
  final int? pageSizeOverride;
  final void Function(String query)? onSearchChanged;
  final String searchHint;
  final int? initialSortColumnIndex;
  final bool initialSortAscending;
  final VoidCallback? onResetFilters;
  final bool hasActiveFilters;
  final void Function(int colIndex, String? sortKey, bool ascending)?
      onSortChanged;
  final void Function(int page)? onPageChanged;
  final void Function(int pageSize)? onPageSizeChanged;
  final void Function(T item)? onRowTap;
  final String Function(T item)? itemKey;
  final ValueChanged<List<T>>? onSelectionChanged;
  final int selectionResetVersion;
  final bool enableColumnResize;
  final String? storageKey;
  final double minRowHeight;
  final double? rowHeight;

  const CommonGrid({
    super.key,
    required this.title,
    required this.items,
    required this.columns,
    required this.mobileCardBuilder,
    this.bulkActions,
    this.filters,
    this.searchMatcher,
    this.defaultPageSize = 10,
    this.enableSelection = false,
    this.extraCommandActions,
    this.extraCommandFilters,
    this.subHeader,
    this.onRefresh,
    this.disableVerticalScroll = false,
    this.loading = false,
    this.onFilterChanged,
    this.onSearchChanged,
    this.searchHint = 'Search...',
    this.initialSortColumnIndex,
    this.initialSortAscending = true,
    this.onResetFilters,
    this.hasActiveFilters = false,
    this.totalItemsOverride,
    this.currentPageOverride,
    this.pageSizeOverride,
    this.onSortChanged,
    this.onPageChanged,
    this.onPageSizeChanged,
    this.onRowTap,
    this.itemKey,
    this.onSelectionChanged,
    this.selectionResetVersion = 0,
    this.enableColumnResize = true,
    this.storageKey,
    this.minRowHeight = 38.0,
    this.rowHeight,
  });

  @override
  State<CommonGrid<T>> createState() => _CommonGridState<T>();
}

class _CommonGridState<T> extends State<CommonGrid<T>> {
  final TextEditingController _searchController = TextEditingController();
  final ScrollController _horizontalController = ScrollController();
  final ScrollController _verticalController = ScrollController();

  String _searchQuery = '';
  Timer? _searchDebounce;
  final Map<String, String> _activeFilters = {};
  int? _sortColumnIndex;
  bool _sortAscending = true;
  int _currentPage = 0;
  late int _pageSize;
  final Set<String> _selectedKeys = {};
  final Map<String, T> _selectedByKey = {};
  T? _hoveredItem;

  // Column resize state
  final Map<String, double> _manualColumnWidths = {};
  double? _lockedSelectionWidth;
  int? _hoveredResizeIndex;
  int? _resizingColumnIndex;
  double _dragRawWidth = 0.0;
  double? _activeGuideX;

  bool get _hasManualWidths => _manualColumnWidths.isNotEmpty;

  List<String> get _resolvedColumnKeys {
    final counts = <String, int>{};
    return widget.columns.map((col) {
      final base = col.effectiveKey;
      final n = counts[base] ?? 0;
      counts[base] = n + 1;
      return n == 0 ? base : '$base#$n';
    }).toList();
  }

  String _columnKeyAt(int index) {
    final keys = _resolvedColumnKeys;
    if (index >= 0 && index < keys.length) return keys[index];
    return '$index';
  }

  String get _columnWidthsPrefsKey {
    final base = (widget.storageKey != null && widget.storageKey!.trim().isNotEmpty)
        ? widget.storageKey!.trim()
        : widget.title.trim();
    final safe = base.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_');
    return 'common_grid_col_widths_v1_$safe';
  }

  Future<void> _loadSavedColumnWidths() async {
    if (!widget.enableColumnResize) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_columnWidthsPrefsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final restored = <String, double>{};
      double? restoredSel;
      decoded.forEach((k, v) {
        if (k == '__sel__' && v is num && v.isFinite && v > 0) {
          restoredSel = v.toDouble();
        } else if (k is String && v is num && v.isFinite && v > 0) {
          restored[k] = v.toDouble();
        }
      });
      if (restored.isNotEmpty && mounted) {
        setState(() {
          _lockedSelectionWidth = restoredSel;
          _manualColumnWidths
            ..clear()
            ..addAll(restored);
        });
      }
    } catch (_) {
      // Ignore storage read errors in tests or restricted environments.
    }
  }

  Future<void> _saveColumnWidths() async {
    if (!widget.enableColumnResize) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_manualColumnWidths.isEmpty) {
        await prefs.remove(_columnWidthsPrefsKey);
      } else {
        final payload = <String, double>{..._manualColumnWidths};
        if (_lockedSelectionWidth != null && _lockedSelectionWidth! > 0) {
          payload['__sel__'] = _lockedSelectionWidth!;
        }
        await prefs.setString(
          _columnWidthsPrefsKey,
          jsonEncode(payload),
        );
      }
    } catch (_) {
      // Ignore storage write errors.
    }
  }

  void _startColumnResize(
    int idx,
    List<double> currentRenderedWidths,
    double selectionWidth,
  ) {
    final col = widget.columns[idx];
    final key = _columnKeyAt(idx);
    setState(() {
      if (!_hasManualWidths) {
        _lockedSelectionWidth = selectionWidth;
        for (int i = 0; i < widget.columns.length; i++) {
          final c = widget.columns[i];
          _manualColumnWidths[_columnKeyAt(i)] = currentRenderedWidths[i]
              .clamp(c.effectiveMinWidth, c.effectiveMaxWidth);
        }
      }
      _dragRawWidth = (_manualColumnWidths[key] ?? currentRenderedWidths[idx])
          .clamp(col.effectiveMinWidth, col.effectiveMaxWidth);
      _resizingColumnIndex = idx;
      _activeGuideX = _computeColumnRightEdge(idx, _lockedSelectionWidth ?? selectionWidth);
    });
  }

  void _updateColumnResize(
    int idx,
    DragUpdateDetails details,
    double selectionWidth,
  ) {
    final col = widget.columns[idx];
    final key = _columnKeyAt(idx);
    _dragRawWidth += details.delta.dx;
    final clamped =
        _dragRawWidth.clamp(col.effectiveMinWidth, col.effectiveMaxWidth);
    setState(() {
      _manualColumnWidths[key] = clamped;
      _activeGuideX = _computeColumnRightEdge(idx, _lockedSelectionWidth ?? selectionWidth);
    });
  }

  void _endColumnResize() {
    setState(() {
      _resizingColumnIndex = null;
      _activeGuideX = null;
    });
    _saveColumnWidths();
  }

  double _computeColumnRightEdge(int idx, double selectionWidth) {
    double x = selectionWidth;
    for (int i = 0; i <= idx && i < widget.columns.length; i++) {
      final c = widget.columns[i];
      final k = _columnKeyAt(i);
      x += (_manualColumnWidths[k] ?? c.width)
          .clamp(c.effectiveMinWidth, c.effectiveMaxWidth);
    }
    return x;
  }

  void _resetSingleColumnWidth(int idx) {
    if (idx < 0 || idx >= widget.columns.length) return;
    final col = widget.columns[idx];
    final key = _columnKeyAt(idx);
    setState(() {
      _manualColumnWidths[key] = col.width;
      final allDefault = List.generate(widget.columns.length, (i) {
        final c = widget.columns[i];
        final k = _columnKeyAt(i);
        final w = _manualColumnWidths[k];
        return w == null || (w - c.width).abs() < 0.5;
      }).every((v) => v);
      if (allDefault) {
        _manualColumnWidths.clear();
        _lockedSelectionWidth = null;
      }
      _resizingColumnIndex = null;
      _activeGuideX = null;
    });
    _saveColumnWidths();
  }

  void _resetAllColumnWidths() {
    setState(() {
      _manualColumnWidths.clear();
      _lockedSelectionWidth = null;
      _resizingColumnIndex = null;
      _hoveredResizeIndex = null;
      _activeGuideX = null;
    });
    _saveColumnWidths();
  }

  String _keyOf(T item) {
    if (widget.itemKey != null) return widget.itemKey!(item);
    if (item is Map) {
      final k = item['id'] ??
          item['code'] ??
          item['key'] ??
          item['path_prefix'] ??
          item['domain'] ??
          item['institute_id'];
      if (k != null && k.toString().isNotEmpty) return k.toString();
    }
    return '${identityHashCode(item)}';
  }

  List<T> get _selectedItems => _selectedKeys
      .map((k) => _selectedByKey[k])
      .whereType<T>()
      .toList();

  bool _isItemSelected(T item) => _selectedKeys.contains(_keyOf(item));

  void _toggleItemSelection(T item, bool select) {
    final k = _keyOf(item);
    if (select) {
      _selectedKeys.add(k);
      _selectedByKey[k] = item;
    } else {
      _selectedKeys.remove(k);
      _selectedByKey.remove(k);
    }
    widget.onSelectionChanged?.call(_selectedItems);
  }

  void _clearSelection() {
    _selectedKeys.clear();
    _selectedByKey.clear();
    widget.onSelectionChanged?.call(const []);
  }

  @override
  void initState() {
    super.initState();
    _pageSize = widget.defaultPageSize;
    _sortColumnIndex = widget.initialSortColumnIndex;
    _sortAscending = widget.initialSortAscending;
    _loadSavedColumnWidths();
  }

  @override
  void didUpdateWidget(covariant CommonGrid<T> oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.selectionResetVersion != oldWidget.selectionResetVersion) {
      final hadSelection = _selectedKeys.isNotEmpty || _selectedByKey.isNotEmpty;
      _selectedKeys.clear();
      _selectedByKey.clear();
      if (hadSelection) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onSelectionChanged?.call(const []);
        });
      }
      return;
    }
    if (!identical(widget.items, oldWidget.items) ||
        widget.totalItemsOverride != oldWidget.totalItemsOverride) {
      final currentMap = <String, T>{
        for (final item in widget.items) _keyOf(item): item,
      };
      final oldKeys = <String>{
        for (final item in oldWidget.items) _keyOf(item),
      };
      final isServerPaged =
          widget.totalItemsOverride != null || widget.onPageChanged != null;
      final oldPage = oldWidget.currentPageOverride ?? _currentPage;
      final newPage = widget.currentPageOverride ?? _currentPage;
      final beforeCount = _selectedKeys.length;
      if (!isServerPaged || widget.totalItemsOverride == 0) {
        _selectedKeys.removeWhere((k) => !currentMap.containsKey(k));
        _selectedByKey.removeWhere((k, _) => !currentMap.containsKey(k));
      } else if (oldPage == newPage) {
        _selectedKeys.removeWhere(
          (k) => oldKeys.contains(k) && !currentMap.containsKey(k),
        );
        _selectedByKey.removeWhere(
          (k, _) => oldKeys.contains(k) && !currentMap.containsKey(k),
        );
      }
      for (final k in _selectedKeys) {
        if (currentMap.containsKey(k)) {
          _selectedByKey[k] = currentMap[k] as T;
        }
      }
      if (_selectedKeys.length != beforeCount) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) widget.onSelectionChanged?.call(_selectedItems);
        });
      }
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    _horizontalController.dispose();
    _verticalController.dispose();
    super.dispose();
  }

  void _handleSearchInput(String val) {
    setState(() {
      _searchQuery = val;
      _currentPage = 0;
    });
    if (widget.onSearchChanged != null) {
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 300), () {
        if (mounted) widget.onSearchChanged!(val.trim());
      });
    }
  }

  void _clearSearchInput() {
    _searchDebounce?.cancel();
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _currentPage = 0;
    });
    widget.onSearchChanged?.call('');
  }

  bool get _hasSortOverride =>
      _sortColumnIndex != widget.initialSortColumnIndex ||
      (_sortColumnIndex != null && _sortAscending != widget.initialSortAscending);

  bool get _hasAnyResettableState =>
      widget.hasActiveFilters ||
      _searchQuery.isNotEmpty ||
      _activeFilters.values.any((v) => v != 'All') ||
      _hasSortOverride;

  bool get _showResetFiltersControl =>
      widget.onResetFilters != null ||
      widget.filters != null ||
      widget.extraCommandFilters != null ||
      widget.searchMatcher != null ||
      widget.onSearchChanged != null;

  int get _activeResetCount {
    int count = _activeFilters.values.where((v) => v != 'All').length;
    if (_searchQuery.isNotEmpty) count++;
    if (_hasSortOverride) count++;
    return count;
  }

  void _resetAllFilters() {
    _searchDebounce?.cancel();
    final hadSearch = _searchQuery.isNotEmpty;
    final prevFilters = Map<String, String>.from(_activeFilters);
    final hadSortOverride = _hasSortOverride;
    final hadPageOverride = _currentPage != 0;
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _activeFilters.clear();
      _sortColumnIndex = widget.initialSortColumnIndex;
      _sortAscending = widget.initialSortAscending;
      _currentPage = 0;
    });
    if (widget.onResetFilters != null) {
      widget.onResetFilters!();
      return;
    }
    if (hadSearch) {
      widget.onSearchChanged?.call('');
    }
    if (widget.onFilterChanged != null && widget.filters != null) {
      for (final f in widget.filters!) {
        if ((prevFilters[f.label] ?? 'All') != 'All') {
          widget.onFilterChanged!(f.label, 'All');
        }
      }
    }
    if (hadSortOverride && widget.onSortChanged != null) {
      final idx = widget.initialSortColumnIndex;
      final key = (idx != null && idx >= 0 && idx < widget.columns.length)
          ? (widget.columns[idx].sortKey ?? '')
          : '';
      widget.onSortChanged!(idx ?? -1, key, widget.initialSortAscending);
    }
    if (hadPageOverride && widget.onPageChanged != null) {
      widget.onPageChanged!(0);
    }
  }

  Widget _buildResetFiltersButton(BuildContext context, bool isDark) {
    final theme = Theme.of(context);
    final active = _hasAnyResettableState;
    final count = _activeResetCount;
    final fgColor = active
        ? theme.colorScheme.primary
        : (isDark ? Colors.grey.shade300 : const Color(0xFF475569));
    final borderColor = active
        ? theme.colorScheme.primary.withValues(alpha: 0.55)
        : (isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300);
    final bgColor = active
        ? theme.colorScheme.primary.withValues(alpha: isDark ? 0.14 : 0.08)
        : (isDark ? const Color(0xFF262633) : Colors.white);

    return Tooltip(
      message: 'Reset all search, filters, and column sort to default',
      child: OutlinedButton.icon(
        onPressed: _resetAllFilters,
        icon: Icon(Icons.filter_alt_off_rounded, size: 14, color: fgColor),
        label: Text(
          count > 0 ? 'Reset Filters ($count)' : 'Reset Filters',
          style: GoogleFonts.dmSans(
            fontSize: 11.5,
            fontWeight: FontWeight.w600,
            color: fgColor,
          ),
        ),
        style: OutlinedButton.styleFrom(
          backgroundColor: bgColor,
          foregroundColor: fgColor,
          side: BorderSide(color: borderColor),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 0),
          minimumSize: const Size(0, 32),
          maximumSize: const Size(double.infinity, 32),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
      ),
    );
  }

  // Helper: Retrieve filtered and sorted items list
  List<T> get _processedItems {
    List<T> results = List.from(widget.items);
    final bool isServerDriven =
        widget.totalItemsOverride != null || widget.onPageChanged != null;

    // 1. Apply Search (skip local filtering when server handles search)
    if (!isServerDriven || widget.onSearchChanged == null) {
      if (_searchQuery.isNotEmpty && widget.searchMatcher != null) {
        final query = _searchQuery.toLowerCase();
        results = results.where((item) {
          return widget.searchMatcher!(item).toLowerCase().contains(query);
        }).toList();
      }
    }

    // 2. Apply Custom Filters (skip local filtering when server handles filter callback)
    if ((!isServerDriven || widget.onFilterChanged == null) &&
        widget.filters != null) {
      for (final filter in widget.filters!) {
        final selectedVal = _activeFilters[filter.label];
        if (selectedVal != null && selectedVal != 'All') {
          results = results
              .where((item) => filter.filterFn(item, selectedVal))
              .toList();
        }
      }
    }

    // 3. Apply Sorting (skip local sort when server-side sorting is active)
    if (widget.onSortChanged == null &&
        _sortColumnIndex != null &&
        _sortColumnIndex! < widget.columns.length) {
      final col = widget.columns[_sortColumnIndex!];
      if (col.compare != null) {
        results.sort((a, b) {
          final cmp = col.compare!(a, b);
          return _sortAscending ? cmp : -cmp;
        });
      }
    }

    return results;
  }

  void _goToPage(int targetPage) {
    setState(() => _currentPage = targetPage);
    widget.onPageChanged?.call(targetPage);
  }

  @override
  Widget build(BuildContext context) {
    final processed = _processedItems;
    final isMobile = Responsive.isMobile(context);

    // Compute paginated subset (supports both local and server-driven pagination)
    final activePageSize = widget.pageSizeOverride ?? _pageSize;
    final isServerPaged =
        widget.totalItemsOverride != null || widget.onPageChanged != null;
    final totalItems = widget.totalItemsOverride ?? processed.length;
    final totalPages = (totalItems / activePageSize).ceil();

    int activePage;
    int startIndex;
    int endIndex;
    List<T> pagedItems;
    if (isServerPaged) {
      final maxPageIdx = max(0, totalPages - 1);
      activePage = (widget.currentPageOverride ?? _currentPage).clamp(0, maxPageIdx);
      startIndex = totalItems == 0 ? 0 : activePage * activePageSize;
      endIndex = min(startIndex + processed.length, totalItems);
      pagedItems = processed;
    } else {
      if (_currentPage >= totalPages && totalPages > 0) {
        _currentPage = totalPages - 1;
      } else if (totalPages == 0) {
        _currentPage = 0;
      }
      activePage = _currentPage;
      startIndex = activePage * activePageSize;
      endIndex = min(startIndex + activePageSize, totalItems);
      pagedItems =
          totalItems > 0 ? processed.sublist(startIndex, endIndex) : <T>[];
    }

    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    return Card(
      elevation: 0,
      color: isDark ? const Color(0xFF1E1E24) : Colors.white,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
          color: isDark ? const Color(0xFF2E2E38) : Colors.grey.shade200,
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isCompactHeight = !widget.disableVerticalScroll &&
              constraints.hasBoundedHeight &&
              constraints.maxHeight < 260;
          final gridContent = totalItems == 0
              ? _buildEmptyState(isDark)
              : isMobile
                  ? _buildMobileListView(pagedItems)
                  : _buildDesktopGrid(pagedItems, context, isDark);

          if (isCompactHeight) {
            return SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  _buildCommandBar(context, isMobile),
                  if (widget.loading)
                    const LinearProgressIndicator(
                        minHeight: 2, backgroundColor: Colors.transparent),
                  const Divider(height: 1, thickness: 1),
                  if (widget.subHeader != null) ...[
                    widget.subHeader!,
                    const Divider(height: 1, thickness: 1),
                  ],
                  totalItems == 0
                      ? gridContent
                      : SizedBox(height: 240, child: gridContent),
                  const Divider(height: 1, thickness: 1),
                  _buildPaginationFooter(totalItems, startIndex, endIndex,
                      totalPages, isDark, activePage, activePageSize),
                ],
              ),
            );
          }

          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 1. Command Bar (Header + Search + Filters + Actions)
              _buildCommandBar(context, isMobile),

              if (widget.loading)
                const LinearProgressIndicator(
                    minHeight: 2, backgroundColor: Colors.transparent),

              const Divider(height: 1, thickness: 1),

              // Sub-header (e.g. stats row)
              if (widget.subHeader != null) ...[
                widget.subHeader!,
                const Divider(height: 1, thickness: 1),
              ],

              // 2. Content (Table or Mobile Cards list)
              widget.disableVerticalScroll
                  ? gridContent
                  : Expanded(child: gridContent),

              const Divider(height: 1, thickness: 1),

              // 3. Pagination Controls (Footer)
              _buildPaginationFooter(totalItems, startIndex, endIndex,
                  totalPages, isDark, activePage, activePageSize),
            ],
          );
        },
      ),
    );
  }

  // ─── COMMAND BAR BUILDER ──────────────────────────────────────────
  Widget _buildCommandBar(BuildContext context, bool isMobile) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final commandBg =
        isDark ? const Color(0xFF18181F) : const Color(0xFFF8F9FA);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      decoration: BoxDecoration(
        color: commandBg,
        borderRadius: const BorderRadius.only(
          topLeft: Radius.circular(8),
          topRight: Radius.circular(8),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          // Row 1: Title & Extra Actions
          LayoutBuilder(
            builder: (ctx, c) {
              final titleWidget = Row(
                children: [
                  Flexible(
                    child: Text(
                      widget.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF1E293B),
                      ),
                    ),
                  ),
                  if (_selectedKeys.isNotEmpty) ...[
                    const SizedBox(width: 10),
                    InkWell(
                      onTap: () => setState(_clearSelection),
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                              color: theme.colorScheme.primary
                                  .withValues(alpha: 0.35)),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '${_selectedKeys.length} selected • Clear',
                              style: GoogleFonts.dmSans(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: theme.colorScheme.primary,
                              ),
                            ),
                            const SizedBox(width: 4),
                            Icon(
                              Icons.close_rounded,
                              size: 13,
                              color: theme.colorScheme.primary,
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ],
              );

              final actionsWidget = Wrap(
                spacing: 6,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                alignment: WrapAlignment.end,
                children: [
                  if (widget.enableColumnResize && _hasManualWidths)
                    IconButton(
                      icon: const Icon(Icons.width_normal_rounded, size: 18),
                      tooltip: 'Reset column widths',
                      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                      padding: EdgeInsets.zero,
                      onPressed: _resetAllColumnWidths,
                    ),
                  if (widget.onRefresh != null)
                    IconButton(
                      icon: const Icon(Icons.refresh, size: 18),
                      tooltip: 'Refresh',
                      constraints: const BoxConstraints.tightFor(width: 34, height: 34),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        setState(() {
                          _clearSelection();
                        });
                        widget.onRefresh!();
                      },
                    ),
                  if (widget.extraCommandActions != null)
                    ...widget.extraCommandActions!,
                ],
              );

              if (c.maxWidth < 460 && (widget.extraCommandActions?.isNotEmpty ?? false)) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    titleWidget,
                    const SizedBox(height: 8),
                    Align(alignment: Alignment.centerRight, child: actionsWidget),
                  ],
                );
              }
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: titleWidget),
                  const SizedBox(width: 8),
                  Flexible(child: Align(alignment: Alignment.centerRight, child: actionsWidget)),
                ],
              );
            },
          ),

          const SizedBox(height: 8),

          // Row 2: Search, Filters & Bulk Actions
          if (isMobile) ...[
            if (widget.searchMatcher != null || widget.onSearchChanged != null) ...[
              SizedBox(
                width: double.infinity,
                height: 34,
                child: TextField(
                  controller: _searchController,
                  onChanged: _handleSearchInput,
                  onSubmitted: (v) {
                    _searchDebounce?.cancel();
                    widget.onSearchChanged?.call(v.trim());
                  },
                  style: GoogleFonts.dmSans(fontSize: 12),
                  decoration: InputDecoration(
                    hintText: widget.searchHint,
                    hintStyle: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                    prefixIcon: const Icon(Icons.search, size: 16, color: Colors.grey),
                    suffixIcon: _searchQuery.isNotEmpty
                        ? IconButton(
                            icon: const Icon(Icons.close, size: 14, color: Colors.grey),
                            padding: EdgeInsets.zero,
                            onPressed: _clearSearchInput,
                          )
                        : null,
                    contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 8),
                    filled: true,
                    fillColor: isDark ? const Color(0xFF262633) : Colors.white,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(4),
                      borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),
            ],
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.extraCommandFilters != null) ...[
                  ...widget.extraCommandFilters!.map((f) => Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: f,
                      )),
                ],
                if (widget.filters != null) ...[
                  ...widget.filters!.map((filter) {
                    final currentVal = _activeFilters[filter.label] ?? 'All';
                    return Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF262633) : Colors.white,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: currentVal != 'All'
                              ? theme.colorScheme.primary
                              : (isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: AppSearchableDropdown<String>.fromMenuItems(
                          value: currentVal,
                          dropdownWidth: 230,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            color: currentVal != 'All'
                                ? theme.colorScheme.primary
                                : (isDark ? Colors.white : Colors.black87),
                            fontWeight: currentVal != 'All' ? FontWeight.bold : FontWeight.normal,
                          ),
                          dropdownColor: isDark ? const Color(0xFF262633) : Colors.white,
                          items: ['All', ...filter.options].map((opt) {
                            return DropdownMenuItem<String>(
                              value: opt,
                              child: Text(opt == 'All' ? '${filter.label}: All' : opt),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _activeFilters[filter.label] = val;
                                _currentPage = 0;
                              });
                              if (widget.onFilterChanged != null) {
                                widget.onFilterChanged!(filter.label, val);
                              }
                            }
                          },
                        ),
                      ),
                    );
                  }),
                ],
                if (_showResetFiltersControl)
                  _buildResetFiltersButton(context, isDark),
                if (_selectedKeys.isNotEmpty && widget.bulkActions != null) ...[
                  ...widget.bulkActions!(context, _selectedItems).map((action) => SizedBox(
                        height: 32,
                        child: action,
                      )),
                ],
              ],
            ),
          ] else ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              alignment: WrapAlignment.start,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (widget.extraCommandFilters != null) ...widget.extraCommandFilters!,
                if (widget.searchMatcher != null || widget.onSearchChanged != null)
                  SizedBox(
                    width: 240,
                    height: 32,
                    child: TextField(
                      controller: _searchController,
                      onChanged: _handleSearchInput,
                      onSubmitted: (v) {
                        _searchDebounce?.cancel();
                        widget.onSearchChanged?.call(v.trim());
                      },
                      style: GoogleFonts.dmSans(fontSize: 12),
                      decoration: InputDecoration(
                        hintText: widget.searchHint,
                        hintStyle: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                        prefixIcon: const Icon(Icons.search, size: 16, color: Colors.grey),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.close, size: 14, color: Colors.grey),
                                padding: EdgeInsets.zero,
                                onPressed: _clearSearchInput,
                              )
                            : null,
                        contentPadding: const EdgeInsets.symmetric(vertical: 0, horizontal: 8),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF262633) : Colors.white,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(4),
                          borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
                        ),
                      ),
                    ),
                  ),
                if (widget.filters != null)
                  ...widget.filters!.map((filter) {
                    final currentVal = _activeFilters[filter.label] ?? 'All';
                    return Container(
                      height: 32,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF262633) : Colors.white,
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: currentVal != 'All'
                              ? theme.colorScheme.primary
                              : (isDark ? const Color(0xFF3A3A4A) : Colors.grey.shade300),
                        ),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: AppSearchableDropdown<String>.fromMenuItems(
                          value: currentVal,
                          dropdownWidth: 230,
                          style: GoogleFonts.dmSans(
                            fontSize: 12,
                            color: currentVal != 'All'
                                ? theme.colorScheme.primary
                                : (isDark ? Colors.white : Colors.black87),
                            fontWeight: currentVal != 'All' ? FontWeight.bold : FontWeight.normal,
                          ),
                          dropdownColor: isDark ? const Color(0xFF262633) : Colors.white,
                          items: ['All', ...filter.options].map((opt) {
                            return DropdownMenuItem<String>(
                              value: opt,
                              child: Text(opt == 'All' ? '${filter.label}: All' : opt),
                            );
                          }).toList(),
                          onChanged: (val) {
                            if (val != null) {
                              setState(() {
                                _activeFilters[filter.label] = val;
                                _currentPage = 0;
                              });
                              if (widget.onFilterChanged != null) {
                                widget.onFilterChanged!(filter.label, val);
                              }
                            }
                          },
                        ),
                      ),
                    );
                  }),
                if (_showResetFiltersControl)
                  _buildResetFiltersButton(context, isDark),
                if (_selectedKeys.isNotEmpty && widget.bulkActions != null)
                  ...widget.bulkActions!(context, _selectedItems).map((action) {
                    return SizedBox(
                      height: 32,
                      child: action,
                    );
                  }),
              ],
            ),
          ],
        ],
      ),
    );
  }

  // ─── DESKTOP DATA TABLE BUILDER ───────────────────────────────────
  Widget _buildDesktopGrid(
      List<T> pagedItems, BuildContext context, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportWidth = constraints.maxWidth;

        // Calculate effective column widths.
        // Before any manual resize, columns scale proportionally to fill the viewport.
        // Once a user drags any border, exact pixel widths apply so both growing and
        // shrinking track the cursor 1:1 with zero jumping.
        final double selectionWidth = widget.enableSelection ? 50.0 : 0.0;
        final List<double> effectiveWidths;
        final double finalSelectionWidth;
        if (!_hasManualWidths) {
          final specifiedColumnsWidth =
              widget.columns.fold(0.0, (sum, col) => sum + col.width);
          final totalMinWidth = specifiedColumnsWidth + selectionWidth;
          final double scale = totalMinWidth < viewportWidth
              ? (viewportWidth / totalMinWidth)
              : 1.0;
          finalSelectionWidth = selectionWidth * scale;
          effectiveWidths =
              widget.columns.map((c) => c.width * scale).toList();
        } else {
          finalSelectionWidth = _lockedSelectionWidth ?? selectionWidth;
          effectiveWidths = List.generate(widget.columns.length, (i) {
            final col = widget.columns[i];
            final override = _manualColumnWidths[_columnKeyAt(i)];
            return (override ?? col.width)
                .clamp(col.effectiveMinWidth, col.effectiveMaxWidth);
          });
        }

        final double contentWidth = finalSelectionWidth +
            effectiveWidths.fold(0.0, (sum, w) => sum + w);

        final isDesktop = EduShamiitScrollBehavior.isDesktopScreen(context);
        final showHorizontalBar =
            EduShamiitScrollBehavior.showHorizontalScrollbar(context);
        final tightHeight = !widget.disableVerticalScroll &&
            constraints.hasBoundedHeight &&
            constraints.maxHeight < 92;
        final tableColumnContent = Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Table Header
            _buildTableHeader(
              pagedItems,
              finalSelectionWidth,
              effectiveWidths,
              isDark,
            ),

            const Divider(height: 1, thickness: 1),

            // Table Body
            (widget.disableVerticalScroll || tightHeight)
                ? Column(
                    mainAxisSize: MainAxisSize.min,
                    children: List.generate(pagedItems.length, (index) {
                      final item = pagedItems[index];
                      return _buildTableRow(
                        item: item,
                        index: index,
                        selectionWidth: finalSelectionWidth,
                        effectiveWidths: effectiveWidths,
                        isDark: isDark,
                      );
                    }),
                  )
                : Expanded(
                    child: Scrollbar(
                      controller: _verticalController,
                      thumbVisibility: isDesktop ? true : null,
                      child: ListView.builder(
                        controller: _verticalController,
                        itemCount: pagedItems.length,
                        itemBuilder: (context, index) {
                          final item = pagedItems[index];
                          return _buildTableRow(
                            item: item,
                            index: index,
                            selectionWidth: finalSelectionWidth,
                            effectiveWidths: effectiveWidths,
                            isDark: isDark,
                          );
                        },
                      ),
                    ),
                  ),
          ],
        );

        final tableContent = SizedBox(
          width: max(viewportWidth, contentWidth),
          child: Stack(
            children: [
              tableColumnContent,
              if (_activeGuideX != null)
                Positioned(
                  left: max(0.0, _activeGuideX! - 1.0),
                  top: 0,
                  bottom: 0,
                  child: IgnorePointer(
                    child: Container(
                      width: 2.0,
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.85),
                    ),
                  ),
                ),
            ],
          ),
        );

        return DesktopHorizontalScrollbar(
          controller: _horizontalController,
          trackVisibility: true,
          child: SingleChildScrollView(
            controller: _horizontalController,
            scrollDirection: Axis.horizontal,
            child: Padding(
              padding: EdgeInsets.only(
                  bottom: (showHorizontalBar && !tightHeight) ? 14 : 0),
              child: tightHeight
                  ? SingleChildScrollView(child: tableContent)
                  : tableContent,
            ),
          ),
        );
      },
    );
  }

  Widget _buildTableHeader(
    List<T> pagedItems,
    double selectionWidth,
    List<double> effectiveWidths,
    bool isDark,
  ) {
    final theme = Theme.of(context);
    final headerBg = isDark ? const Color(0xFF22222E) : Colors.grey.shade50;
    final headerTextTheme = GoogleFonts.dmSans(
      fontSize: 12,
      fontWeight: FontWeight.w700,
      color: isDark ? Colors.grey.shade300 : Colors.grey.shade700,
    );
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.10)
        : const Color(0xFFE2E8F0);

    final isAllSelected = pagedItems.isNotEmpty &&
        pagedItems.every((item) => _isItemSelected(item));
    final hasSomeSelected = pagedItems.isNotEmpty &&
        pagedItems.any((item) => _isItemSelected(item)) &&
        !isAllSelected;

    return Container(
      color: headerBg,
      height: 40,
      child: Row(
        children: [
          // Select All Checkbox
          if (widget.enableSelection)
            SizedBox(
              width: selectionWidth,
              child: Checkbox(
                value: isAllSelected ? true : (hasSomeSelected ? null : false),
                tristate: true,
                onChanged: (_) {
                  setState(() {
                    if (isAllSelected) {
                      for (final item in pagedItems) {
                        _toggleItemSelection(item, false);
                      }
                    } else {
                      for (final item in pagedItems) {
                        _toggleItemSelection(item, true);
                      }
                    }
                  });
                },
              ),
            ),

          // Header Cells
          ...widget.columns.asMap().entries.map((entry) {
            final idx = entry.key;
            final col = entry.value;
            final colWidth = effectiveWidths[idx];

            final isSorted = _sortColumnIndex == idx;
            final isSortable = col.compare != null || col.sortKey != null;
            final canResize = widget.enableColumnResize && col.resizable;
            final isHandleHovered = _hoveredResizeIndex == idx;
            final isHandleActive = _resizingColumnIndex == idx;

            Widget headerCell = Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(
                  child: Text(
                    col.label,
                    style: headerTextTheme,
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
                if (isSortable) ...[
                  const SizedBox(width: 4),
                  Icon(
                    isSorted
                        ? (_sortAscending
                            ? Icons.arrow_upward
                            : Icons.arrow_downward)
                        : Icons.swap_vert,
                    size: 14,
                    color: isSorted
                        ? theme.colorScheme.primary
                        : (isDark
                            ? Colors.grey.shade600
                            : Colors.grey.shade400),
                  ),
                ],
              ],
            );

            final cellPadding = EdgeInsets.only(
              left: 12.0,
              right: canResize ? 14.0 : 12.0,
            );

            Widget headerBody;
            if (isSortable) {
              headerBody = InkWell(
                onTap: () {
                  if (widget.onSortChanged != null) {
                    final bool nextAsc =
                        (_sortColumnIndex == idx) ? !_sortAscending : true;
                    setState(() {
                      _sortColumnIndex = idx;
                      _sortAscending = nextAsc;
                      _currentPage = 0;
                    });
                    widget.onSortChanged!(idx, col.sortKey, nextAsc);
                  } else {
                    setState(() {
                      if (_sortColumnIndex == idx) {
                        if (_sortAscending) {
                          _sortAscending = false;
                        } else {
                          _sortColumnIndex = null; // reset sort
                        }
                      } else {
                        _sortColumnIndex = idx;
                        _sortAscending = true;
                      }
                    });
                  }
                },
                child: SizedBox(
                  height: double.infinity,
                  child: Padding(
                    padding: cellPadding,
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: headerCell,
                    ),
                  ),
                ),
              );
            } else {
              headerBody = SizedBox(
                height: double.infinity,
                child: Padding(
                  padding: cellPadding,
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: headerCell,
                  ),
                ),
              );
            }

            return SizedBox(
              width: colWidth,
              height: double.infinity,
              child: ClipRect(
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    headerBody,
                    if (canResize)
                      Positioned(
                        top: 0,
                        bottom: 0,
                        right: 0,
                        width: 12,
                        child: Tooltip(
                          message: 'Drag to resize • Double-click to reset',
                          waitDuration: const Duration(milliseconds: 500),
                          child: MouseRegion(
                            cursor: SystemMouseCursors.resizeColumn,
                            onEnter: (_) =>
                                setState(() => _hoveredResizeIndex = idx),
                            onExit: (_) {
                              if (_hoveredResizeIndex == idx) {
                                setState(() => _hoveredResizeIndex = null);
                              }
                            },
                            child: GestureDetector(
                              key: ValueKey('common_grid_resize_${_columnKeyAt(idx)}'),
                              behavior: HitTestBehavior.opaque,
                              dragStartBehavior: DragStartBehavior.down,
                              onHorizontalDragStart: (_) => _startColumnResize(
                                idx,
                                effectiveWidths,
                                selectionWidth,
                              ),
                              onHorizontalDragUpdate: (details) =>
                                  _updateColumnResize(
                                idx,
                                details,
                                selectionWidth,
                              ),
                              onHorizontalDragEnd: (_) => _endColumnResize(),
                              onHorizontalDragCancel: _endColumnResize,
                              onDoubleTap: () => _resetSingleColumnWidth(idx),
                              onSecondaryTap: _hasManualWidths
                                  ? _resetAllColumnWidths
                                  : null,
                              child: Container(
                                color: (isHandleHovered || isHandleActive)
                                    ? theme.colorScheme.primary
                                        .withValues(alpha: 0.08)
                                    : Colors.transparent,
                                alignment: Alignment.centerRight,
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 120),
                                  width: (isHandleHovered || isHandleActive)
                                      ? 2.5
                                      : 1.0,
                                  margin: const EdgeInsets.symmetric(vertical: 6),
                                  decoration: BoxDecoration(
                                    color: (isHandleHovered || isHandleActive)
                                        ? theme.colorScheme.primary
                                        : dividerColor,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildTableRow({
    required T item,
    required int index,
    required double selectionWidth,
    required List<double> effectiveWidths,
    required bool isDark,
  }) {
    final isSelected = _isItemSelected(item);
    final isHovered = _hoveredItem == item;

    Color rowColor = Colors.transparent;
    if (isSelected) {
      rowColor = isDark
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.15)
          : Theme.of(context).colorScheme.primary.withValues(alpha: 0.06);
    } else if (isHovered) {
      rowColor = isDark ? const Color(0xFF252530) : Colors.grey.shade100;
    } else if (index % 2 != 0) {
      rowColor = isDark ? const Color(0xFF1B1B22) : const Color(0xFFFAFAFC);
    }

    return Semantics(
      container: true,
      button: widget.onRowTap != null || widget.enableSelection,
      selected: isSelected,
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        onEnter: (_) => setState(() => _hoveredItem = item),
        onExit: (_) => setState(() => _hoveredItem = null),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            if (widget.onRowTap != null) {
              widget.onRowTap!(item);
              return;
            }
            if (widget.enableSelection) {
              setState(() {
                _toggleItemSelection(item, !isSelected);
              });
            }
          },
          child: Container(
            color: rowColor,
            height: widget.rowHeight,
            constraints: widget.rowHeight == null
                ? BoxConstraints(minHeight: widget.minRowHeight)
                : null,
            padding: widget.rowHeight == null
                ? const EdgeInsets.symmetric(vertical: 6.0)
                : EdgeInsets.zero,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                // Row Checkbox
                if (widget.enableSelection)
                  SizedBox(
                    width: selectionWidth,
                    child: Checkbox(
                      value: isSelected,
                      onChanged: (val) {
                        setState(() {
                          _toggleItemSelection(item, val == true);
                        });
                      },
                    ),
                  ),

                // Data Cells
                ...widget.columns.asMap().entries.map((entry) {
                  final idx = entry.key;
                  final col = entry.value;
                  final colWidth = effectiveWidths[idx];
                  return SizedBox(
                    width: colWidth,
                    child: ClipRect(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12.0),
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: DefaultTextStyle(
                            style: GoogleFonts.dmSans(
                              fontSize: 12,
                              color:
                                  isDark ? Colors.grey.shade200 : Colors.black87,
                              fontWeight: isSelected
                                  ? FontWeight.w600
                                  : FontWeight.normal,
                            ),
                            overflow: TextOverflow.ellipsis,
                            child: col.cellBuilder(item),
                          ),
                        ),
                      ),
                    ),
                  );
                }),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // ─── MOBILE VIEW BUILDER ──────────────────────────────────────────
  Widget _buildMobileListView(List<T> pagedItems) {
    if (widget.disableVerticalScroll) {
      return Padding(
        padding:
            const EdgeInsets.only(left: 12, right: 12, top: 12, bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(pagedItems.length, (idx) {
            final item = pagedItems[idx];
            final isSelected = _isItemSelected(item);

            Widget mobileCard = widget.mobileCardBuilder(context, item);

            if (widget.enableSelection) {
              mobileCard = Row(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  SizedBox(
                    width: 34,
                    child: Checkbox(
                      value: isSelected,
                      visualDensity: VisualDensity.compact,
                      onChanged: (val) {
                        setState(() {
                          _toggleItemSelection(item, val == true);
                        });
                      },
                    ),
                  ),
                  const SizedBox(width: 4),
                  Expanded(child: mobileCard),
                ],
              );
            }

            return Padding(
              padding:
                  EdgeInsets.only(bottom: idx == pagedItems.length - 1 ? 0 : 8),
              child: GestureDetector(
                onLongPress: () {
                  if (widget.enableSelection) {
                    setState(() {
                      _toggleItemSelection(item, !isSelected);
                    });
                  }
                },
                child: mobileCard,
              ),
            );
          }),
        ),
      );
    }

    return ListView.separated(
      padding: const EdgeInsets.only(left: 12, right: 12, top: 12, bottom: 12),
      itemCount: pagedItems.length,
      separatorBuilder: (_, __) => const SizedBox(height: 8),
      itemBuilder: (context, idx) {
        final item = pagedItems[idx];
        final isSelected = _isItemSelected(item);

        Widget mobileCard = widget.mobileCardBuilder(context, item);

        if (widget.enableSelection) {
          mobileCard = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              SizedBox(
                width: 34,
                child: Checkbox(
                  value: isSelected,
                  visualDensity: VisualDensity.compact,
                  onChanged: (val) {
                    setState(() {
                      _toggleItemSelection(item, val == true);
                    });
                  },
                ),
              ),
              const SizedBox(width: 4),
              Expanded(child: mobileCard),
            ],
          );
        }

        return GestureDetector(
          onLongPress: () {
            if (widget.enableSelection) {
              setState(() {
                _toggleItemSelection(item, !isSelected);
              });
            }
          },
          child: mobileCard,
        );
      },
    );
  }

  // ─── FOOTER & PAGINATION BUILDER ──────────────────────────────────
  Widget _buildPaginationFooter(int totalItems, int startIndex, int endIndex,
      int totalPages, bool isDark, int activePage, int activePageSize) {
    final footerBg = isDark ? const Color(0xFF18181F) : const Color(0xFFF8F9FA);
    final pageSizes = [5, 10, 25, 50, 100];
    final currentCount = totalItems == 0 ? 0 : max(0, endIndex - startIndex);

    return Container(
      color: footerBg,
      child: AppPaginationBar(
        currentPage: activePage + 1,
        totalItems: totalItems,
        pageSize: activePageSize,
        currentItemCount: currentCount,
        pageSizes: pageSizes,
        itemLabel: 'items',
        isLoading: widget.loading,
        showContainer: false,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        onPageChanged: (page1Based) => _goToPage(page1Based - 1),
        onPageSizeChanged: (val) {
          setState(() {
            _pageSize = val;
            _currentPage = 0; // reset
          });
          widget.onPageSizeChanged?.call(val);
        },
      ),
    );
  }

  Widget _buildEmptyState(bool isDark) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.grid_off_outlined,
              size: 36,
              color: isDark ? Colors.grey.shade700 : Colors.grey.shade300,
            ),
            const SizedBox(height: 10),
            Text(
              'No matching records found',
              style: GoogleFonts.dmSans(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.grey.shade500 : Colors.grey.shade500,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
