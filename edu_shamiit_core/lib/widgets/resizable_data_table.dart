import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Drop-in replacement for Flutter's [DataTable] that adds professional
/// drag-to-resize columns with persistence, double-click reset, and a live
/// vertical resize guide line.
///
/// While no columns have been manually resized, this renders the real native
/// [DataTable] so visual appearance and widget tests using `find.byType(DataTable)`
/// remain 100% preserved. The moment a user drags any column border, exact
/// rendered column widths are snapshotted into a synchronized [Table] so the
/// divider tracks the cursor 1:1 in both directions (growing and shrinking) with
/// zero jumping or text overflow spill.
class ResizableDataTable extends StatefulWidget {
  final List<DataColumn> columns;
  final List<DataRow> rows;
  final int? sortColumnIndex;
  final bool sortAscending;
  final ValueSetter<bool?>? onSelectAll;
  final double? dataRowMinHeight;
  final double? dataRowMaxHeight;
  final TextStyle? dataTextStyle;
  final WidgetStateProperty<Color?>? headingRowColor;
  final double? headingRowHeight;
  final TextStyle? headingTextStyle;
  final double? horizontalMargin;
  final double? columnSpacing;
  final bool showCheckboxColumn;
  final double? dividerThickness;
  final TableBorder? border;
  final WidgetStateProperty<Color?>? dataRowColor;

  /// Whether interactive drag-to-resize handles are enabled.
  final bool enableColumnResize;

  /// Optional stable persistence key for saving user-resized column widths.
  final String? storageKey;

  /// Minimum width a column can be dragged down to.
  final double minColumnWidth;

  /// Maximum width a column can be dragged up to.
  final double maxColumnWidth;

  const ResizableDataTable({
    super.key,
    required this.columns,
    required this.rows,
    this.sortColumnIndex,
    this.sortAscending = true,
    this.onSelectAll,
    this.dataRowMinHeight,
    this.dataRowMaxHeight,
    this.dataTextStyle,
    this.headingRowColor,
    this.headingRowHeight,
    this.headingTextStyle,
    this.horizontalMargin,
    this.columnSpacing,
    this.showCheckboxColumn = true,
    this.dividerThickness,
    this.border,
    this.dataRowColor,
    this.enableColumnResize = true,
    this.storageKey,
    this.minColumnWidth = 72.0,
    this.maxColumnWidth = 1200.0,
  });

  @override
  State<ResizableDataTable> createState() => _ResizableDataTableState();
}

class _MeasuredColumnRect {
  final double left;
  final double width;
  final double height;
  final double top;

  const _MeasuredColumnRect({
    required this.left,
    required this.width,
    required this.height,
    required this.top,
  });
}

class _ResizableDataTableState extends State<ResizableDataTable> {
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _nativeTableKey = GlobalKey();

  final Map<int, double> _manualWidths = {};
  double _checkboxColWidth = 56.0;

  List<_MeasuredColumnRect> _measuredCols = const [];
  double _measuredCheckboxWidth = 56.0;
  double _measuredHeadingTop = 0.0;
  double _measuredHeadingHeight = 48.0;
  bool _measureScheduled = false;
  bool _prefsLoaded = false;

  int? _hoveredResizeIndex;
  int? _resizingColumnIndex;
  double _dragRawWidth = 0.0;
  double? _activeGuideX;

  bool get _hasManualWidths => _manualWidths.isNotEmpty;

  bool get _displayCheckboxColumn =>
      widget.showCheckboxColumn &&
      widget.rows.any((r) => r.onSelectChanged != null);

  String _extractLabelText(Widget w) {
    if (w is Text) {
      return w.data ?? w.textSpan?.toPlainText() ?? '';
    }
    if (w is RichText) return w.text.toPlainText();
    if (w is Tooltip && w.message != null) return w.message!;
    if (w is Padding && w.child != null) return _extractLabelText(w.child!);
    if (w is Align && w.child != null) return _extractLabelText(w.child!);
    if (w is Center && w.child != null) return _extractLabelText(w.child!);
    if (w is Flexible) return _extractLabelText(w.child);
    if (w is Expanded) return _extractLabelText(w.child);
    if (w is SizedBox && w.child != null) return _extractLabelText(w.child!);
    if (w is Container && w.child != null) return _extractLabelText(w.child!);
    if (w is ConstrainedBox && w.child != null) {
      return _extractLabelText(w.child!);
    }
    if (w is DefaultTextStyle) return _extractLabelText(w.child);
    if (w is Row) {
      return w.children
          .map(_extractLabelText)
          .where((s) => s.isNotEmpty)
          .join(' ');
    }
    if (w is Wrap) {
      return w.children
          .map(_extractLabelText)
          .where((s) => s.isNotEmpty)
          .join(' ');
    }
    return '';
  }

  String _buildPrefsKey(BuildContext context) {
    final explicit = widget.storageKey?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      final safe = explicit.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_');
      return 'resizable_dt_widths_v1_$safe';
    }
    final routeName = ModalRoute.of(context)?.settings.name ?? 'root';
    final colsSig = widget.columns
        .asMap()
        .entries
        .map((e) {
          final txt = _extractLabelText(e.value.label).trim();
          return txt.isNotEmpty ? txt : 'c${e.key}';
        })
        .join('|');
    final safe =
        '$routeName::$colsSig'.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_');
    return 'resizable_dt_widths_v1_$safe';
  }

  Future<void> _loadSavedWidths(String prefsKey) async {
    if (!widget.enableColumnResize || widget.columns.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(prefsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final restored = <int, double>{};
      final rawCols = decoded['cols'];
      if (rawCols is Map) {
        rawCols.forEach((k, v) {
          final idx = int.tryParse(k.toString());
          if (idx != null &&
              idx >= 0 &&
              idx < widget.columns.length &&
              v is num &&
              v.isFinite &&
              v > 0) {
            restored[idx] =
                v.toDouble().clamp(widget.minColumnWidth, widget.maxColumnWidth);
          }
        });
      }
      final rawCb = decoded['cb'];
      if (restored.length == widget.columns.length && mounted) {
        setState(() {
          _manualWidths
            ..clear()
            ..addAll(restored);
          if (rawCb is num && rawCb.isFinite && rawCb > 0) {
            _checkboxColWidth = rawCb.toDouble();
          }
        });
      }
    } catch (_) {
      // Ignore storage read errors in tests or restricted environments.
    }
  }

  Future<void> _saveWidths() async {
    if (!widget.enableColumnResize) return;
    try {
      final key = _buildPrefsKey(context);
      final prefs = await SharedPreferences.getInstance();
      if (_manualWidths.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(
          key,
          jsonEncode({
            'cb': _checkboxColWidth,
            'cols': {
              for (final e in _manualWidths.entries) '${e.key}': e.value,
            },
          }),
        );
      }
    } catch (_) {
      // Ignore storage write errors.
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_prefsLoaded) {
      _prefsLoaded = true;
      _loadSavedWidths(_buildPrefsKey(context));
    }
  }

  @override
  void didUpdateWidget(covariant ResizableDataTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.columns.length != widget.columns.length && _hasManualWidths) {
      _manualWidths.clear();
      _resizingColumnIndex = null;
      _activeGuideX = null;
    }
    if (!_hasManualWidths && widget.enableColumnResize) {
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    if (_measureScheduled || _hasManualWidths || !widget.enableColumnResize) {
      return;
    }
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted || _hasManualWidths) return;
      _measureNativeColumns();
    });
  }

  RenderTable? _findRenderTable(RenderObject? root) {
    if (root == null) return null;
    if (root is RenderTable) return root;
    RenderTable? found;
    root.visitChildren((child) {
      found ??= _findRenderTable(child);
    });
    return found;
  }

  void _measureNativeColumns() {
    final nativeRo = _nativeTableKey.currentContext?.findRenderObject();
    final stackRo = _stackKey.currentContext?.findRenderObject();
    if (nativeRo == null || stackRo is! RenderBox || !stackRo.hasSize) return;
    final renderTable = _findRenderTable(nativeRo);
    if (renderTable == null || !renderTable.hasSize) return;

    final tableOrigin = renderTable.localToGlobal(Offset.zero, ancestor: stackRo);
    final row0Cells = <_MeasuredColumnRect>[];
    double? minY;

    renderTable.visitChildren((child) {
      if (child is! RenderBox || !child.hasSize) return;
      final pd = child.parentData;
      if (pd is! TableCellParentData) return;
      final y = pd.offset.dy;
      if (minY == null || y < minY! - 0.5) {
        minY = y;
        row0Cells
          ..clear()
          ..add(_MeasuredColumnRect(
            left: tableOrigin.dx + pd.offset.dx,
            top: tableOrigin.dy + y,
            width: child.size.width,
            height: child.size.height,
          ));
      } else if ((y - minY!).abs() <= 0.5) {
        row0Cells.add(_MeasuredColumnRect(
          left: tableOrigin.dx + pd.offset.dx,
          top: tableOrigin.dy + y,
          width: child.size.width,
          height: child.size.height,
        ));
      }
    });

    if (row0Cells.isEmpty) return;
    row0Cells.sort((a, b) => a.left.compareTo(b.left));

    final hasCb = _displayCheckboxColumn &&
        row0Cells.length == widget.columns.length + 1;
    final cbWidth = hasCb ? row0Cells.first.width : 0.0;
    final dataCols = hasCb ? row0Cells.sublist(1) : row0Cells;
    if (dataCols.length != widget.columns.length) return;

    final headingTop = dataCols.first.top;
    final headingHeight = dataCols.fold<double>(
      0.0,
      (prev, c) => math.max(prev, c.height),
    );

    bool changed = _measuredCols.length != dataCols.length ||
        (_measuredCheckboxWidth - cbWidth).abs() > 0.5 ||
        (_measuredHeadingTop - headingTop).abs() > 0.5 ||
        (_measuredHeadingHeight - headingHeight).abs() > 0.5;
    if (!changed) {
      for (int i = 0; i < dataCols.length; i++) {
        final a = _measuredCols[i];
        final b = dataCols[i];
        if ((a.left - b.left).abs() > 0.5 ||
            (a.width - b.width).abs() > 0.5 ||
            (a.height - b.height).abs() > 0.5) {
          changed = true;
          break;
        }
      }
    }

    if (changed && mounted) {
      setState(() {
        _measuredCols = dataCols;
        _measuredCheckboxWidth = cbWidth;
        _measuredHeadingTop = headingTop;
        _measuredHeadingHeight = headingHeight;
      });
    }
  }

  double _computeRightEdge(int idx) {
    double x = _displayCheckboxColumn ? _checkboxColWidth : 0.0;
    for (int i = 0; i <= idx && i < widget.columns.length; i++) {
      x += (_manualWidths[i] ?? 120.0)
          .clamp(widget.minColumnWidth, widget.maxColumnWidth);
    }
    return x;
  }

  void _startResize(int idx) {
    setState(() {
      if (!_hasManualWidths) {
        if (_measuredCols.length == widget.columns.length) {
          _checkboxColWidth = _measuredCheckboxWidth;
          for (int i = 0; i < widget.columns.length; i++) {
            _manualWidths[i] = _measuredCols[i]
                .width
                .clamp(widget.minColumnWidth, widget.maxColumnWidth);
          }
        } else {
          for (int i = 0; i < widget.columns.length; i++) {
            _manualWidths[i] = 140.0;
          }
        }
      }
      _dragRawWidth = (_manualWidths[idx] ?? 140.0)
          .clamp(widget.minColumnWidth, widget.maxColumnWidth);
      _resizingColumnIndex = idx;
      _activeGuideX = _computeRightEdge(idx);
    });
  }

  void _updateResize(int idx, DragUpdateDetails details) {
    _dragRawWidth += details.delta.dx;
    final clamped =
        _dragRawWidth.clamp(widget.minColumnWidth, widget.maxColumnWidth);
    setState(() {
      _manualWidths[idx] = clamped;
      _activeGuideX = _computeRightEdge(idx);
    });
  }

  void _endResize() {
    setState(() {
      _resizingColumnIndex = null;
      _activeGuideX = null;
    });
    _saveWidths();
  }

  void _resetAllWidths() {
    setState(() {
      _manualWidths.clear();
      _resizingColumnIndex = null;
      _hoveredResizeIndex = null;
      _activeGuideX = null;
      _measuredCols = const [];
    });
    _saveWidths();
    _scheduleMeasure();
  }

  Widget _buildResizeHandle(
    int idx, {
    required bool isDark,
    required Color primary,
    bool inOverlay = false,
  }) {
    final isHovered = _hoveredResizeIndex == idx;
    final isActive = _resizingColumnIndex == idx;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFCBD5E1).withValues(alpha: 0.75);

    return Tooltip(
      message: 'Drag to resize • Double-click to reset widths',
      waitDuration: const Duration(milliseconds: 550),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hoveredResizeIndex = idx),
        onExit: (_) {
          if (_hoveredResizeIndex == idx) {
            setState(() => _hoveredResizeIndex = null);
          }
        },
        child: GestureDetector(
          key: ValueKey('resizable_dt_handle_$idx'),
          behavior: HitTestBehavior.opaque,
          dragStartBehavior: DragStartBehavior.down,
          onHorizontalDragStart: (_) => _startResize(idx),
          onHorizontalDragUpdate: (d) => _updateResize(idx, d),
          onHorizontalDragEnd: (_) => _endResize(),
          onHorizontalDragCancel: _endResize,
          onDoubleTap: _resetAllWidths,
          onSecondaryTap: _hasManualWidths ? _resetAllWidths : null,
          child: Container(
            width: 12,
            color: (isHovered || isActive)
                ? primary.withValues(alpha: 0.10)
                : Colors.transparent,
            alignment: inOverlay ? Alignment.center : Alignment.centerRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: (isHovered || isActive) ? 2.5 : 1.0,
              margin: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(
                color: (isHovered || isActive) ? primary : dividerColor,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;

    if (!widget.enableColumnResize || widget.columns.isEmpty) {
      return _buildNativeDataTable();
    }

    if (!_hasManualWidths) {
      _scheduleMeasure();
      return LayoutBuilder(
        builder: (context, _) {
          _scheduleMeasure();
          return Stack(
            key: _stackKey,
            children: [
              KeyedSubtree(
                key: _nativeTableKey,
                child: _buildNativeDataTable(),
              ),
              if (_measuredCols.length == widget.columns.length)
                ...List.generate(widget.columns.length, (idx) {
                  final rect = _measuredCols[idx];
                  final rightEdge = rect.left + rect.width;
                  return Positioned(
                    left: math.max(0.0, rightEdge - 12.0),
                    top: _measuredHeadingTop,
                    height: _measuredHeadingHeight,
                    width: 12.0,
                    child: _buildResizeHandle(
                      idx,
                      isDark: isDark,
                      primary: primary,
                      inOverlay: false,
                    ),
                  );
                }),
            ],
          );
        },
      );
    }

    return _buildResizedTable(context, isDark, primary);
  }

  Widget _buildNativeDataTable() {
    return DataTable(
      columns: widget.columns,
      rows: widget.rows,
      sortColumnIndex: widget.sortColumnIndex,
      sortAscending: widget.sortAscending,
      onSelectAll: widget.onSelectAll,
      dataRowMinHeight: widget.dataRowMinHeight,
      dataRowMaxHeight: widget.dataRowMaxHeight,
      dataTextStyle: widget.dataTextStyle,
      headingRowColor: widget.headingRowColor,
      headingRowHeight: widget.headingRowHeight,
      headingTextStyle: widget.headingTextStyle,
      horizontalMargin: widget.horizontalMargin,
      columnSpacing: widget.columnSpacing,
      showCheckboxColumn: widget.showCheckboxColumn,
      dividerThickness: widget.dividerThickness,
      border: widget.border,
      dataRowColor: widget.dataRowColor,
    );
  }

  Widget _buildResizedTable(
    BuildContext context,
    bool isDark,
    Color primary,
  ) {
    final theme = Theme.of(context);
    final dtTheme = DataTableTheme.of(context);

    final headingHeight =
        widget.headingRowHeight ?? dtTheme.headingRowHeight ?? 56.0;
    final rowMinHeight =
        widget.dataRowMinHeight ?? dtTheme.dataRowMinHeight ?? 48.0;
    final rowMaxHeight =
        widget.dataRowMaxHeight ?? dtTheme.dataRowMaxHeight ?? double.infinity;
    final horizMargin =
        widget.horizontalMargin ?? dtTheme.horizontalMargin ?? 24.0;
    final colSpacing = widget.columnSpacing ?? dtTheme.columnSpacing ?? 56.0;
    final dividerThickness =
        widget.dividerThickness ?? dtTheme.dividerThickness ?? 1.0;

    final defaultHeadingStyle = widget.headingTextStyle ??
        dtTheme.headingTextStyle ??
        theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600) ??
        TextStyle(
          fontSize: 13,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : Colors.black87,
        );
    final defaultDataStyle = widget.dataTextStyle ??
        dtTheme.dataTextStyle ??
        theme.textTheme.bodyMedium ??
        TextStyle(
          fontSize: 13,
          color: isDark ? Colors.grey.shade200 : Colors.black87,
        );

    final headingBg =
        widget.headingRowColor?.resolve(const <WidgetState>{}) ??
            dtTheme.headingRowColor?.resolve(const <WidgetState>{});

    final displayCb = _displayCheckboxColumn;
    final colWidths = <int, TableColumnWidth>{};
    double totalWidth = 0.0;
    int tableColOffset = 0;

    if (displayCb) {
      colWidths[0] = FixedColumnWidth(_checkboxColWidth);
      totalWidth += _checkboxColWidth;
      tableColOffset = 1;
    }

    for (int i = 0; i < widget.columns.length; i++) {
      final w = (_manualWidths[i] ?? 140.0)
          .clamp(widget.minColumnWidth, widget.maxColumnWidth);
      colWidths[i + tableColOffset] = FixedColumnWidth(w);
      totalWidth += w;
    }

    final selectableRows =
        widget.rows.where((r) => r.onSelectChanged != null).toList();
    final allSelected =
        selectableRows.isNotEmpty && selectableRows.every((r) => r.selected);
    final someSelected =
        selectableRows.any((r) => r.selected) && !allSelected;

    EdgeInsets cellPaddingFor(int idx, int total) {
      final isFirst = !displayCb && idx == 0;
      final isLast = idx == total - 1;
      return EdgeInsets.only(
        left: isFirst ? horizMargin : math.min(12.0, colSpacing / 2),
        right: isLast ? horizMargin : math.min(14.0, colSpacing / 2),
      );
    }

    // Header row
    final headingCells = <Widget>[];
    if (displayCb) {
      headingCells.add(
        SizedBox(
          height: headingHeight,
          child: Center(
            child: Checkbox(
              value: allSelected ? true : (someSelected ? null : false),
              tristate: true,
              onChanged: selectableRows.isEmpty
                  ? null
                  : (v) {
                      final next = v ?? false;
                      if (widget.onSelectAll != null) {
                        widget.onSelectAll!(next);
                      } else {
                        for (final r in selectableRows) {
                          r.onSelectChanged?.call(next);
                        }
                      }
                    },
            ),
          ),
        ),
      );
    }

    for (int i = 0; i < widget.columns.length; i++) {
      final col = widget.columns[i];
      final isSorted = widget.sortColumnIndex == i;
      final isSortable = col.onSort != null;

      Widget labelContent = Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment:
            col.numeric ? MainAxisAlignment.end : MainAxisAlignment.start,
        children: [
          if (col.numeric && isSorted) ...[
            Icon(
              widget.sortAscending ? Icons.arrow_upward : Icons.arrow_downward,
              size: 16,
              color: defaultHeadingStyle.color,
            ),
            const SizedBox(width: 2),
          ],
          Flexible(
            child: DefaultTextStyle(
              style: defaultHeadingStyle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              child: col.label,
            ),
          ),
          if (!col.numeric && isSorted) ...[
            const SizedBox(width: 2),
            Icon(
              widget.sortAscending ? Icons.arrow_upward : Icons.arrow_downward,
              size: 16,
              color: defaultHeadingStyle.color,
            ),
          ],
        ],
      );

      if (col.tooltip != null && col.tooltip!.isNotEmpty) {
        labelContent = Tooltip(message: col.tooltip!, child: labelContent);
      }

      Widget headerInner = Padding(
        padding: cellPaddingFor(i, widget.columns.length),
        child: Align(
          alignment:
              col.numeric ? Alignment.centerRight : Alignment.centerLeft,
          child: labelContent,
        ),
      );

      if (isSortable) {
        headerInner = InkWell(
          onTap: () {
            final nextAsc = isSorted ? !widget.sortAscending : true;
            col.onSort!(i, nextAsc);
          },
          child: headerInner,
        );
      }

      headingCells.add(
        SizedBox(
          height: headingHeight,
          child: ClipRect(
            child: Stack(
              fit: StackFit.expand,
              children: [
                headerInner,
                Positioned(
                  top: 0,
                  bottom: 0,
                  right: 0,
                  width: 12,
                  child: _buildResizeHandle(
                    i,
                    isDark: isDark,
                    primary: primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final tableRows = <TableRow>[
      TableRow(
        decoration: headingBg != null ? BoxDecoration(color: headingBg) : null,
        children: headingCells,
      ),
    ];

    // Data rows
    for (int rIdx = 0; rIdx < widget.rows.length; rIdx++) {
      final row = widget.rows[rIdx];
      final states = <WidgetState>{
        if (row.selected) WidgetState.selected,
      };
      final rowBg = row.color?.resolve(states) ??
          widget.dataRowColor?.resolve(states) ??
          dtTheme.dataRowColor?.resolve(states) ??
          (row.selected
              ? primary.withValues(alpha: isDark ? 0.16 : 0.08)
              : null);

      final cells = <Widget>[];
      if (displayCb) {
        cells.add(
          ConstrainedBox(
            constraints: BoxConstraints(
              minHeight: rowMinHeight,
              maxHeight: rowMaxHeight,
            ),
            child: Center(
              child: row.onSelectChanged != null
                  ? Checkbox(
                      value: row.selected,
                      onChanged: row.onSelectChanged,
                    )
                  : const SizedBox.shrink(),
            ),
          ),
        );
      }

      for (int cIdx = 0; cIdx < widget.columns.length; cIdx++) {
        final col = widget.columns[cIdx];
        final cell =
            cIdx < row.cells.length ? row.cells[cIdx] : DataCell.empty;

        Widget cellChild = DefaultTextStyle(
          style: cell.placeholder
              ? defaultDataStyle.copyWith(fontStyle: FontStyle.italic)
              : defaultDataStyle,
          overflow: TextOverflow.ellipsis,
          child: cell.showEditIcon
              ? Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Flexible(child: cell.child),
                    const SizedBox(width: 6),
                    Icon(
                      Icons.edit,
                      size: 16,
                      color: theme.iconTheme.color?.withValues(alpha: 0.6),
                    ),
                  ],
                )
              : cell.child,
        );

        Widget wrappedCell = ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: rowMinHeight,
            maxHeight: rowMaxHeight,
          ),
          child: Padding(
            padding: cellPaddingFor(cIdx, widget.columns.length),
            child: Align(
              alignment:
                  col.numeric ? Alignment.centerRight : Alignment.centerLeft,
              child: cellChild,
            ),
          ),
        );

        final hasTap = cell.onTap != null ||
            cell.onDoubleTap != null ||
            cell.onLongPress != null ||
            cell.onTapDown != null ||
            cell.onTapCancel != null;
        if (hasTap) {
          wrappedCell = InkWell(
            onTap: cell.onTap,
            onDoubleTap: cell.onDoubleTap,
            onLongPress: cell.onLongPress,
            onTapDown: cell.onTapDown,
            onTapCancel: cell.onTapCancel,
            child: wrappedCell,
          );
        }

        cells.add(ClipRect(child: wrappedCell));
      }

      tableRows.add(
        TableRow(
          decoration: rowBg != null ? BoxDecoration(color: rowBg) : null,
          children: cells,
        ),
      );
    }

    final effectiveBorder = widget.border ??
        TableBorder(
          horizontalInside: BorderSide(
            color: theme.dividerColor,
            width: dividerThickness,
          ),
        );

    final resetBar = Container(
      padding: const EdgeInsets.only(right: 6, top: 2, bottom: 4),
      alignment: Alignment.centerRight,
      child: Tooltip(
        message: 'Reset column widths',
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: _resetAllWidths,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: (isDark ? const Color(0xFF1E293B) : Colors.white)
                  .withValues(alpha: 0.94),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: primary.withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.width_normal_rounded, size: 12, color: primary),
                const SizedBox(width: 4),
                Text(
                  'Reset widths',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: primary,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final resizedCore = SizedBox(
      width: totalWidth,
      child: Stack(
        key: _stackKey,
        children: [
          Table(
            columnWidths: colWidths,
            defaultVerticalAlignment: TableCellVerticalAlignment.middle,
            border: effectiveBorder,
            children: tableRows,
          ),
          if (_activeGuideX != null)
            Positioned(
              left: math.max(0.0, _activeGuideX! - 1.0),
              top: 0,
              bottom: 0,
              child: IgnorePointer(
                child: Container(
                  width: 2.0,
                  color: primary.withValues(alpha: 0.85),
                ),
              ),
            ),
        ],
      ),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final content = constraints.hasBoundedWidth
            ? SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: resizedCore,
              )
            : resizedCore;
        final barWidth = constraints.hasBoundedWidth
            ? null
            : (constraints.minWidth.isFinite && constraints.minWidth > 0
                ? constraints.minWidth
                : totalWidth);
        final effectiveResetBar = Container(
          padding: const EdgeInsets.only(left: 6, right: 12, top: 2, bottom: 4),
          alignment: constraints.hasBoundedWidth
              ? Alignment.centerRight
              : Alignment.centerLeft,
          child: resetBar.child,
        );
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: constraints.hasBoundedWidth
              ? CrossAxisAlignment.stretch
              : CrossAxisAlignment.start,
          children: [
            barWidth != null
                ? SizedBox(width: barWidth, child: effectiveResetBar)
                : effectiveResetBar,
            Align(
              alignment: Alignment.topLeft,
              widthFactor: constraints.hasBoundedWidth ? null : 1.0,
              child: content,
            ),
          ],
        );
      },
    );
  }
}
