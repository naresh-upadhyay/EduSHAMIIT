import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../theme/app_scroll_behavior.dart';

/// Drop-in replacement for Flutter's [Table] that adds drag-to-resize column
/// dividers with persistence, double-click reset, and a live vertical resize
/// guide line.
///
/// Only activates handles when [children] has at least 2 rows and 2 columns
/// (or when explicitly enabled on a data table). Preserves native [Table]
/// rendering before any column is manually resized.
class ResizableTable extends StatefulWidget {
  final List<TableRow> children;
  final Map<int, TableColumnWidth>? columnWidths;
  final TableColumnWidth defaultColumnWidth;
  final TextDirection? textDirection;
  final TableBorder? border;
  final TableCellVerticalAlignment defaultVerticalAlignment;
  final TextBaseline? textBaseline;

  /// Enables interactive drag-to-resize column handles on the header row.
  final bool enableColumnResize;

  /// Optional stable persistence key for saving user-resized column widths.
  final String? storageKey;

  /// Minimum width a column can be dragged down to.
  final double minColumnWidth;

  /// Maximum width a column can be dragged up to.
  final double maxColumnWidth;

  /// Row index that displays column resize handles (defaults to 0).
  final int headerRowIndex;

  const ResizableTable({
    super.key,
    this.children = const <TableRow>[],
    this.columnWidths,
    this.defaultColumnWidth = const FlexColumnWidth(),
    this.textDirection,
    this.border,
    this.defaultVerticalAlignment = TableCellVerticalAlignment.top,
    this.textBaseline,
    this.enableColumnResize = true,
    this.storageKey,
    this.minColumnWidth = 72.0,
    this.maxColumnWidth = 1200.0,
    this.headerRowIndex = 0,
  });

  @override
  State<ResizableTable> createState() => _ResizableTableState();
}

class _MeasuredTableCol {
  final double left;
  final double top;
  final double width;
  final double height;

  const _MeasuredTableCol({
    required this.left,
    required this.top,
    required this.width,
    required this.height,
  });
}

class _ResizableTableState extends State<ResizableTable> {
  final GlobalKey _stackKey = GlobalKey();
  final GlobalKey _nativeKey = GlobalKey();

  final Map<int, double> _manualWidths = {};
  List<_MeasuredTableCol> _measuredCols = const [];
  double _measuredHeadingTop = 0.0;
  double _measuredHeadingHeight = 36.0;
  bool _measureScheduled = false;
  bool _prefsLoaded = false;

  int? _hoveredResizeIndex;
  int? _resizingColumnIndex;
  double _dragRawWidth = 0.0;
  double? _activeGuideX;

  int get _columnCount =>
      widget.children.isEmpty ? 0 : widget.children.first.children.length;

  bool get _hasManualWidths => _manualWidths.isNotEmpty;

  bool get _canResize =>
      widget.enableColumnResize &&
      widget.children.length >= 2 &&
      _columnCount >= 2;

  double _safeClamp(double value, double lo, double hi) {
    final safeLo = value.isNaN ? 0.0 : (lo <= hi ? lo : hi);
    final safeHi = value.isNaN ? 0.0 : (lo <= hi ? hi : lo);
    final safeVal = value.isFinite ? value : safeLo;
    return safeVal.clamp(safeLo, safeHi).toDouble();
  }

  /// Inspects header labels and sampled cell contents (up to 25 rows) to compute
  /// crisp, content-aware initial column widths so tables look balanced on every
  /// screen size before the user even drags a divider.
  List<double> _computeSmartBaseWidths() {
    final rowCount = widget.children.length;
    final sampleEnd = math.min(rowCount, 26);
    final headerIdx = rowCount <= 1
        ? 0
        : widget.headerRowIndex.clamp(0, rowCount - 1).toInt();
    final headerRowChildren =
        rowCount > 0 ? widget.children[headerIdx].children : const <Widget>[];

    final widths = <double>[];
    for (int i = 0; i < _columnCount; i++) {
      final headerCell = i < headerRowChildren.length
          ? headerRowChildren[i]
          : const SizedBox.shrink();
      final headerText = _extractText(headerCell).trim();
      final hLower = headerText.toLowerCase();

      int maxCellChars = 0;
      for (int r = 0; r < sampleEnd; r++) {
        if (r == headerIdx) continue;
        final row = widget.children[r];
        if (i >= row.children.length) continue;
        final txt = _extractText(row.children[i]).trim();
        final longestLine = txt
            .split('\n')
            .fold<int>(0, (prev, line) => math.max(prev, line.trim().length));
        if (longestLine > maxCellChars) maxCellChars = longestLine;
      }

      // Estimate comfortable visual width from content length (~7.2px/char + padding)
      final headerEst = headerText.length * 7.4 + 44.0;
      final contentEst = maxCellChars * 7.0 + 30.0;
      final rawEst = math.max(headerEst, contentEst);

      double floorW = widget.minColumnWidth;
      double capW = 300.0;
      double baseW = rawEst;

      if (hLower.contains('action')) {
        floorW = math.max(92.0, widget.minColumnWidth);
        capW = 128.0;
        baseW = math.max(96.0, headerEst);
      } else if (hLower == 'type' ||
          hLower == 'status' ||
          hLower == 'mode' ||
          hLower == 'dir' ||
          hLower == 'priority') {
        floorW = math.max(88.0, widget.minColumnWidth);
        capW = 148.0;
      } else if (hLower.contains('date') ||
          hLower.contains('time') ||
          hLower.contains('due')) {
        floorW = math.max(108.0, widget.minColumnWidth);
        capW = 165.0;
      } else if (hLower.contains('amount') ||
          hLower.contains('total') ||
          hLower.contains('balance') ||
          hLower.contains('price') ||
          hLower.contains('salary') ||
          hLower.contains('margin')) {
        floorW = math.max(104.0, widget.minColumnWidth);
        capW = 165.0;
      } else if (hLower.contains('description') ||
          hLower.contains('note') ||
          hLower.contains('subject') ||
          hLower.contains('title') ||
          hLower.contains('module') ||
          hLower.contains('party') ||
          hLower.contains('vendor') ||
          hLower.contains('payee') ||
          hLower.contains('account') ||
          hLower.contains('endpoint') ||
          hLower.contains('message')) {
        floorW = math.max(132.0, widget.minColumnWidth);
        capW = 340.0;
      }

      final cw = widget.columnWidths?[i] ?? widget.defaultColumnWidth;
      if (cw is FixedColumnWidth) {
        // Respect caller's fixed width as a minimum floor while letting long content breathe slightly.
        baseW = math.max(cw.value, math.min(baseW, capW));
      } else if (cw is FlexColumnWidth) {
        final effectiveCap = math.max(capW, floorW);
        final flexFloor = math.min(
          effectiveCap,
          math.max(floorW, math.min(200.0, 110.0 * cw.value)),
        );
        baseW = _safeClamp(baseW, flexFloor, effectiveCap);
      } else {
        final lower = math.max(96.0, floorW);
        final effectiveCap = math.max(capW, lower);
        baseW = _safeClamp(baseW, lower, effectiveCap);
      }

      widths.add(_safeClamp(baseW, widget.minColumnWidth, widget.maxColumnWidth));
    }
    return widths;
  }

  /// Distributes any surplus viewport width proportionally toward content-heavy
  /// columns so compact badge/action columns stay crisp and tables fill edge-to-edge.
  Map<int, TableColumnWidth> _buildSmartColumnWidthMap(
    List<double> baseWidths,
    double targetWidth,
  ) {
    final baseSum = baseWidths.fold<double>(0.0, (s, w) => s + w);
    final result = <int, TableColumnWidth>{};
    if (targetWidth <= baseSum + 0.5 || baseSum <= 0) {
      for (int i = 0; i < baseWidths.length; i++) {
        result[i] = FixedColumnWidth(baseWidths[i]);
      }
      return result;
    }

    final surplus = targetWidth - baseSum;
    final headerIdx = widget.children.isEmpty
        ? 0
        : widget.headerRowIndex.clamp(0, widget.children.length - 1).toInt();
    final headerChildren = widget.children.isNotEmpty
        ? widget.children[headerIdx].children
        : const <Widget>[];
    final weights = <double>[];
    for (int i = 0; i < baseWidths.length; i++) {
      final hCell =
          i < headerChildren.length ? headerChildren[i] : const SizedBox.shrink();
      final hLower = _extractText(hCell).trim().toLowerCase();
      final cw = widget.columnWidths?[i] ?? widget.defaultColumnWidth;
      if (hLower.contains('action')) {
        weights.add(0.15);
      } else if (hLower == 'type' || hLower == 'status') {
        weights.add(0.35);
      } else if (cw is FlexColumnWidth) {
        weights.add(math.max(1.2, cw.value * 1.6));
      } else {
        weights.add(math.max(0.6, baseWidths[i] / 140.0));
      }
    }
    final weightSum = weights.fold<double>(0.0, (s, w) => s + w);
    for (int i = 0; i < baseWidths.length; i++) {
      final extra = weightSum > 0 ? surplus * (weights[i] / weightSum) : 0.0;
      result[i] = FixedColumnWidth(
        _safeClamp(baseWidths[i] + extra, widget.minColumnWidth, widget.maxColumnWidth),
      );
    }
    return result;
  }

  String _extractText(Widget w) {
    if (w is Text) return w.data ?? w.textSpan?.toPlainText() ?? '';
    if (w is RichText) return w.text.toPlainText();
    if (w is Tooltip && w.message != null) return w.message!;
    if (w is Padding && w.child != null) return _extractText(w.child!);
    if (w is Align && w.child != null) return _extractText(w.child!);
    if (w is Center && w.child != null) return _extractText(w.child!);
    if (w is Flexible) return _extractText(w.child);
    if (w is Expanded) return _extractText(w.child);
    if (w is SizedBox && w.child != null) return _extractText(w.child!);
    if (w is Container && w.child != null) return _extractText(w.child!);
    if (w is ConstrainedBox && w.child != null) return _extractText(w.child!);
    if (w is InkWell && w.child != null) return _extractText(w.child!);
    if (w is GestureDetector && w.child != null) return _extractText(w.child!);
    if (w is DefaultTextStyle) return _extractText(w.child);
    if (w is Row) {
      return w.children
          .map(_extractText)
          .where((s) => s.isNotEmpty)
          .join(' ');
    }
    return '';
  }

  String _buildPrefsKey(BuildContext context) {
    final explicit = widget.storageKey?.trim();
    if (explicit != null && explicit.isNotEmpty) {
      final safe = explicit.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_');
      return 'resizable_tbl_widths_v1_$safe';
    }
    final routeName = ModalRoute.of(context)?.settings.name ?? 'root';
    final int rowIdx = widget.headerRowIndex
        .clamp(0, math.max(0, widget.children.length - 1))
        .toInt();
    final sig = widget.children.isEmpty
        ? 'empty'
        : widget.children[rowIdx].children
            .asMap()
            .entries
            .map((e) {
              final t = _extractText(e.value).trim();
              return t.isNotEmpty ? t : 'c${e.key}';
            })
            .join('|');
    final safe =
        '$routeName::$sig'.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_');
    return 'resizable_tbl_widths_v1_$safe';
  }

  Future<void> _loadSavedWidths(String key) async {
    if (!_canResize) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(key);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final restored = <int, double>{};
      decoded.forEach((k, v) {
        final idx = int.tryParse(k.toString());
        if (idx != null &&
            idx >= 0 &&
            idx < _columnCount &&
            v is num &&
            v.isFinite &&
            v > 0) {
          restored[idx] =
              v.toDouble().clamp(widget.minColumnWidth, widget.maxColumnWidth);
        }
      });
      if (restored.length == _columnCount && mounted) {
        setState(() {
          _manualWidths
            ..clear()
            ..addAll(restored);
        });
      }
    } catch (_) {}
  }

  Future<void> _saveWidths() async {
    if (!_canResize) return;
    try {
      final key = _buildPrefsKey(context);
      final prefs = await SharedPreferences.getInstance();
      if (_manualWidths.isEmpty) {
        await prefs.remove(key);
      } else {
        await prefs.setString(
          key,
          jsonEncode({
            for (final e in _manualWidths.entries) '${e.key}': e.value,
          }),
        );
      }
    } catch (_) {}
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_prefsLoaded && _canResize) {
      _prefsLoaded = true;
      _loadSavedWidths(_buildPrefsKey(context));
    }
  }

  @override
  void didUpdateWidget(covariant ResizableTable oldWidget) {
    super.didUpdateWidget(oldWidget);
    final oldCols =
        oldWidget.children.isEmpty ? 0 : oldWidget.children.first.children.length;
    if (oldCols != _columnCount && _hasManualWidths) {
      _manualWidths.clear();
      _resizingColumnIndex = null;
      _activeGuideX = null;
    }
    if (!_hasManualWidths && _canResize) {
      _scheduleMeasure();
    }
  }

  void _scheduleMeasure() {
    if (_measureScheduled || _hasManualWidths || !_canResize) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted || _hasManualWidths || !_canResize) return;
      _measureColumns();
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

  void _measureColumns() {
    final nativeRo = _nativeKey.currentContext?.findRenderObject();
    final stackRo = _stackKey.currentContext?.findRenderObject();
    if (nativeRo == null || stackRo is! RenderBox || !stackRo.hasSize) return;
    final renderTable = _findRenderTable(nativeRo);
    if (renderTable == null || !renderTable.hasSize) return;

    final origin = renderTable.localToGlobal(Offset.zero, ancestor: stackRo);
    final rowsByY = <double, List<_MeasuredTableCol>>{};

    renderTable.visitChildren((child) {
      if (child is! RenderBox || !child.hasSize) return;
      final pd = child.parentData;
      if (pd is! TableCellParentData) return;
      final yKey = (pd.offset.dy * 2).round() / 2.0;
      double? matchedKey;
      for (final existing in rowsByY.keys) {
        if ((existing - yKey).abs() <= 1.0) {
          matchedKey = existing;
          break;
        }
      }
      final list = rowsByY.putIfAbsent(matchedKey ?? yKey, () => []);
      list.add(_MeasuredTableCol(
        left: origin.dx + pd.offset.dx,
        top: origin.dy + pd.offset.dy,
        width: child.size.width,
        height: child.size.height,
      ));
    });

    if (rowsByY.isEmpty) return;
    final sortedYs = rowsByY.keys.toList()..sort();
    final targetIdx = widget.headerRowIndex.clamp(0, sortedYs.length - 1);
    final headerCells = rowsByY[sortedYs[targetIdx]]!;
    headerCells.sort((a, b) => a.left.compareTo(b.left));
    if (headerCells.length != _columnCount) return;

    final headingTop = headerCells.first.top;
    final headingHeight = headerCells.fold<double>(
      0.0,
      (prev, c) => math.max(prev, c.height),
    );

    bool changed = _measuredCols.length != headerCells.length ||
        (_measuredHeadingTop - headingTop).abs() > 0.5 ||
        (_measuredHeadingHeight - headingHeight).abs() > 0.5;
    if (!changed) {
      for (int i = 0; i < headerCells.length; i++) {
        final a = _measuredCols[i];
        final b = headerCells[i];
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
        _measuredCols = headerCells;
        _measuredHeadingTop = headingTop;
        _measuredHeadingHeight = headingHeight;
      });
    }
  }

  double _computeRightEdge(int idx) {
    double x = 0.0;
    for (int i = 0; i <= idx && i < _columnCount; i++) {
      x += (_manualWidths[i] ?? 100.0)
          .clamp(widget.minColumnWidth, widget.maxColumnWidth);
    }
    return x;
  }

  void _startResize(int idx) {
    setState(() {
      if (!_hasManualWidths) {
        if (_measuredCols.length == _columnCount) {
          for (int i = 0; i < _columnCount; i++) {
            _manualWidths[i] = _measuredCols[i]
                .width
                .clamp(widget.minColumnWidth, widget.maxColumnWidth);
          }
        } else {
          for (int i = 0; i < _columnCount; i++) {
            _manualWidths[i] = 120.0;
          }
        }
      }
      _dragRawWidth = (_manualWidths[idx] ?? 120.0)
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

  Widget _buildHandle(
    int idx, {
    required bool isDark,
    required Color primary,
  }) {
    final isHovered = _hoveredResizeIndex == idx;
    final isActive = _resizingColumnIndex == idx;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.14)
        : const Color(0xFFCBD5E1).withValues(alpha: 0.85);

    return Tooltip(
      message: 'Drag to resize • Double-click to reset widths',
      waitDuration: const Duration(milliseconds: 500),
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeColumn,
        onEnter: (_) => setState(() => _hoveredResizeIndex = idx),
        onExit: (_) {
          if (_hoveredResizeIndex == idx) {
            setState(() => _hoveredResizeIndex = null);
          }
        },
        child: GestureDetector(
          key: ValueKey('resizable_tbl_handle_$idx'),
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
            alignment: Alignment.centerRight,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: (isHovered || isActive) ? 2.5 : 1.0,
              margin: const EdgeInsets.symmetric(vertical: 6),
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

    if (!_canResize) {
      return Table(
        children: widget.children,
        columnWidths: widget.columnWidths,
        defaultColumnWidth: widget.defaultColumnWidth,
        textDirection: widget.textDirection,
        border: widget.border,
        defaultVerticalAlignment: widget.defaultVerticalAlignment,
        textBaseline: widget.textBaseline,
      );
    }

    final smartBaseWidths = _computeSmartBaseWidths();
    final minTableWidth = smartBaseWidths.fold<double>(0.0, (s, w) => s + w);

    final clippedRows = widget.children.asMap().entries.map((rowEntry) {
      final row = rowEntry.value;
      return TableRow(
        key: row.key,
        decoration: row.decoration,
        children: row.children
            .map((cell) => ClipRect(child: cell))
            .toList(growable: false),
      );
    }).toList(growable: false);

    if (!_hasManualWidths) {
      _scheduleMeasure();
      return LayoutBuilder(
        builder: (context, constraints) {
          _scheduleMeasure();
          // CRITICAL: Stack passes loose (0..infinity) constraints to its
          // non-positioned Table child, which collapses FlexColumnWidth columns
          // to 0px! Always wrap in a finite SizedBox(width: targetWidth) with
          // smart content-aware FixedColumnWidth values.
          final double targetWidth = constraints.hasBoundedWidth
              ? math.max(constraints.maxWidth, minTableWidth)
              : math.max(
                  constraints.minWidth.isFinite ? constraints.minWidth : 0.0,
                  minTableWidth,
                );
          final smartColMap =
              _buildSmartColumnWidthMap(smartBaseWidths, targetWidth);

          final nativeStack = SizedBox(
            width: targetWidth,
            child: Stack(
              key: _stackKey,
              children: [
                KeyedSubtree(
                  key: _nativeKey,
                  child: Table(
                    children: clippedRows,
                    columnWidths: smartColMap,
                    defaultColumnWidth: widget.defaultColumnWidth,
                    textDirection: widget.textDirection,
                    border: widget.border,
                    defaultVerticalAlignment: widget.defaultVerticalAlignment,
                    textBaseline: widget.textBaseline,
                  ),
                ),
                if (_measuredCols.length == _columnCount)
                  ...List.generate(_columnCount, (idx) {
                    final rect = _measuredCols[idx];
                    final rightEdge = rect.left + rect.width;
                    return Positioned(
                      left: math.max(0.0, rightEdge - 12.0),
                      top: _measuredHeadingTop,
                      height: _measuredHeadingHeight,
                      width: 12.0,
                      child: _buildHandle(
                        idx,
                        isDark: isDark,
                        primary: primary,
                      ),
                    );
                  }),
              ],
            ),
          );

          if (constraints.hasBoundedWidth &&
              minTableWidth > constraints.maxWidth + 0.5) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: nativeStack,
            );
          }
          return nativeStack;
        },
      );
    }

    final colWidths = <int, TableColumnWidth>{};
    double totalWidth = 0.0;
    for (int i = 0; i < _columnCount; i++) {
      final w = (_manualWidths[i] ?? 120.0)
          .clamp(widget.minColumnWidth, widget.maxColumnWidth);
      colWidths[i] = FixedColumnWidth(w);
      totalWidth += w;
    }

    final resetBar = Container(
      padding: const EdgeInsets.only(left: 6, right: 12, top: 2, bottom: 4),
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
            children: clippedRows,
            columnWidths: colWidths,
            defaultColumnWidth: widget.defaultColumnWidth,
            textDirection: widget.textDirection,
            border: widget.border,
            defaultVerticalAlignment: widget.defaultVerticalAlignment,
            textBaseline: widget.textBaseline,
          ),
          ...List.generate(_columnCount, (idx) {
            final rightEdge = _computeRightEdge(idx);
            return Positioned(
              left: math.max(0.0, rightEdge - 12.0),
              top: _measuredHeadingTop,
              height: math.max(28.0, _measuredHeadingHeight),
              width: 12.0,
              child: _buildHandle(
                idx,
                isDark: isDark,
                primary: primary,
              ),
            );
          }),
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

/// Column configuration for [ResizableFlexTable] used by custom Row-based tables.
class ResizableFlexColumn {
  final String key;
  final int flex;
  final double initialWidth;
  final double minWidth;
  final double maxWidth;
  final bool resizable;

  const ResizableFlexColumn({
    required this.key,
    this.flex = 1,
    this.initialWidth = 140.0,
    this.minWidth = 56.0,
    this.maxWidth = 1200.0,
    this.resizable = true,
  });
}

/// Wraps any custom Row-based table header + body with shared drag-to-resize
/// column widths, live guide line, horizontal scroll, double-click reset, and
/// [SharedPreferences] persistence.
class ResizableFlexTable extends StatefulWidget {
  final String storageKey;
  final List<ResizableFlexColumn> columns;
  final List<Widget> Function(BuildContext context, List<double> widths)
      headerCellsBuilder;
  final int rowCount;
  final List<Widget> Function(
      BuildContext context, int rowIndex, List<double> widths) rowCellsBuilder;
  final Widget Function(BuildContext context, int rowIndex, Widget rowWidget)?
      rowWrapper;
  final double headerHeight;
  final double leadingWidth;
  final Widget? leadingHeader;
  final Widget Function(BuildContext context, int rowIndex)? leadingCellBuilder;
  final Color? headerColor;
  final Widget? emptyState;
  final Widget? divider;

  const ResizableFlexTable({
    super.key,
    required this.storageKey,
    required this.columns,
    required this.headerCellsBuilder,
    required this.rowCount,
    required this.rowCellsBuilder,
    this.rowWrapper,
    this.headerHeight = 42.0,
    this.leadingWidth = 0.0,
    this.leadingHeader,
    this.leadingCellBuilder,
    this.headerColor,
    this.emptyState,
    this.divider,
  });

  @override
  State<ResizableFlexTable> createState() => _ResizableFlexTableState();
}

class _ResizableFlexTableState extends State<ResizableFlexTable> {
  final Map<String, double> _manualWidths = {};
  double? _lockedLeadingWidth;
  int? _hoveredIdx;
  int? _resizingIdx;
  double _dragRawWidth = 0.0;
  double? _activeGuideX;
  final ScrollController _horizCtrl = ScrollController();

  bool get _hasManual => _manualWidths.isNotEmpty;
  String get _prefsKey =>
      'resizable_flex_v1_${widget.storageKey.replaceAll(RegExp(r'[^a-zA-Z0-9_.:|-]'), '_')}';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _horizCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw == null || raw.isEmpty || !mounted) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final restored = <String, double>{};
      double? lead;
      decoded.forEach((k, v) {
        if (k == '__lead__' && v is num && v.isFinite && v > 0) {
          lead = v.toDouble();
        } else if (k is String && v is num && v.isFinite && v > 0) {
          restored[k] = v.toDouble();
        }
      });
      if (restored.isNotEmpty && mounted) {
        setState(() {
          _lockedLeadingWidth = lead;
          _manualWidths
            ..clear()
            ..addAll(restored);
        });
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (_manualWidths.isEmpty) {
        await prefs.remove(_prefsKey);
      } else {
        final payload = <String, double>{..._manualWidths};
        if (_lockedLeadingWidth != null && _lockedLeadingWidth! > 0) {
          payload['__lead__'] = _lockedLeadingWidth!;
        }
        await prefs.setString(_prefsKey, jsonEncode(payload));
      }
    } catch (_) {}
  }

  void _startResize(int idx, List<double> current, double leadWidth) {
    setState(() {
      if (!_hasManual) {
        _lockedLeadingWidth = leadWidth;
        for (int i = 0; i < widget.columns.length; i++) {
          _manualWidths[widget.columns[i].key] = current[i];
        }
      }
      final col = widget.columns[idx];
      _dragRawWidth = _manualWidths[col.key] ?? current[idx];
      _resizingIdx = idx;
      _activeGuideX = _rightEdge(idx, _lockedLeadingWidth ?? leadWidth);
    });
  }

  void _updateResize(int idx, DragUpdateDetails d, double leadWidth) {
    final col = widget.columns[idx];
    _dragRawWidth += d.delta.dx;
    setState(() {
      _manualWidths[col.key] = _dragRawWidth.clamp(col.minWidth, col.maxWidth);
      _activeGuideX = _rightEdge(idx, _lockedLeadingWidth ?? leadWidth);
    });
  }

  void _endResize() {
    setState(() {
      _resizingIdx = null;
      _activeGuideX = null;
    });
    _save();
  }

  void _resetAll() {
    setState(() {
      _manualWidths.clear();
      _lockedLeadingWidth = null;
      _resizingIdx = null;
      _hoveredIdx = null;
      _activeGuideX = null;
    });
    _save();
  }

  double _rightEdge(int idx, double leadWidth) {
    double x = leadWidth;
    for (int i = 0; i <= idx && i < widget.columns.length; i++) {
      final col = widget.columns[i];
      x += (_manualWidths[col.key] ?? col.initialWidth)
          .clamp(col.minWidth, col.maxWidth);
    }
    return x;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primary = theme.colorScheme.primary;
    final dividerColor = isDark
        ? Colors.white.withValues(alpha: 0.12)
        : const Color(0xFFCBD5E1).withValues(alpha: 0.85);

    return LayoutBuilder(
      builder: (context, constraints) {
        final viewportW = constraints.maxWidth.isFinite
            ? constraints.maxWidth
            : 1000.0;
        final double leadW = widget.leadingWidth;
        final List<double> widths;
        final double finalLeadW;

        if (!_hasManual) {
          final avail = math.max(0.0, viewportW - leadW);
          final totalFlex =
              widget.columns.fold<int>(0, (s, c) => s + math.max(1, c.flex));
          final minTotal = widget.columns
                  .fold<double>(0.0, (s, c) => s + c.initialWidth) +
              leadW;
          if (avail > 0 && minTotal <= viewportW) {
            finalLeadW = leadW;
            widths = widget.columns
                .map((c) => avail * (math.max(1, c.flex) / totalFlex))
                .toList();
          } else {
            finalLeadW = leadW;
            widths = widget.columns.map((c) => c.initialWidth).toList();
          }
        } else {
          finalLeadW = _lockedLeadingWidth ?? leadW;
          widths = widget.columns
              .map((c) => (_manualWidths[c.key] ?? c.initialWidth)
                  .clamp(c.minWidth, c.maxWidth))
              .toList();
        }

        final contentW =
            finalLeadW + widths.fold<double>(0.0, (s, w) => s + w);
        final headerCells = widget.headerCellsBuilder(context, widths);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (_hasManual)
              Container(
                padding: const EdgeInsets.only(right: 6, top: 2, bottom: 4),
                alignment: Alignment.centerRight,
                child: Tooltip(
                  message: 'Reset column widths',
                  child: InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: _resetAll,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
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
                          Icon(Icons.width_normal_rounded,
                              size: 12, color: primary),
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
              ),
            Scrollbar(
              controller: _horizCtrl,
              thumbVisibility:
                  EduShamiitScrollBehavior.showHorizontalScrollbar(context) &&
                      contentW > viewportW,
              interactive:
                  EduShamiitScrollBehavior.showHorizontalScrollbar(context),
              thickness:
                  EduShamiitScrollBehavior.showHorizontalScrollbar(context)
                      ? null
                      : 0.0,
              child: SingleChildScrollView(
                controller: _horizCtrl,
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: math.max(viewportW, contentW),
                  child: Stack(
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            height: widget.headerHeight,
                            color: widget.headerColor ??
                                (isDark
                                    ? const Color(0xFF1E293B)
                                    : const Color(0xFFF8FAFC)),
                            child: Row(
                              children: [
                                if (finalLeadW > 0)
                                  SizedBox(
                                    width: finalLeadW,
                                    child: widget.leadingHeader ??
                                        const SizedBox.shrink(),
                                  ),
                                ...List.generate(widget.columns.length, (i) {
                                  final col = widget.columns[i];
                                  final hovered = _hoveredIdx == i;
                                  final active = _resizingIdx == i;
                                  return SizedBox(
                                    width: widths[i],
                                    height: double.infinity,
                                    child: ClipRect(
                                      child: Stack(
                                        fit: StackFit.expand,
                                        children: [
                                          Padding(
                                            padding: EdgeInsets.only(
                                              left: 10,
                                              right: col.resizable ? 14 : 10,
                                            ),
                                            child: Align(
                                              alignment: Alignment.centerLeft,
                                              child: headerCells[i],
                                            ),
                                          ),
                                          if (col.resizable)
                                            Positioned(
                                              top: 0,
                                              bottom: 0,
                                              right: 0,
                                              width: 12,
                                              child: Tooltip(
                                                message:
                                                    'Drag to resize • Double-click to reset',
                                                waitDuration: const Duration(
                                                    milliseconds: 500),
                                                child: MouseRegion(
                                                  cursor: SystemMouseCursors
                                                      .resizeColumn,
                                                  onEnter: (_) => setState(
                                                      () => _hoveredIdx = i),
                                                  onExit: (_) {
                                                    if (_hoveredIdx == i) {
                                                      setState(() =>
                                                          _hoveredIdx = null);
                                                    }
                                                  },
                                                  child: GestureDetector(
                                                    key: ValueKey(
                                                        'resizable_flex_handle_${col.key}'),
                                                    behavior:
                                                        HitTestBehavior.opaque,
                                                    dragStartBehavior:
                                                        DragStartBehavior.down,
                                                    onHorizontalDragStart:
                                                        (_) => _startResize(i,
                                                            widths, finalLeadW),
                                                    onHorizontalDragUpdate:
                                                        (d) => _updateResize(i,
                                                            d, finalLeadW),
                                                    onHorizontalDragEnd: (_) =>
                                                        _endResize(),
                                                    onHorizontalDragCancel:
                                                        _endResize,
                                                    onDoubleTap: _resetAll,
                                                    onSecondaryTap: _hasManual
                                                        ? _resetAll
                                                        : null,
                                                    child: Container(
                                                      color: (hovered || active)
                                                          ? primary.withValues(
                                                              alpha: 0.09)
                                                          : Colors.transparent,
                                                      alignment:
                                                          Alignment.centerRight,
                                                      child: AnimatedContainer(
                                                        duration:
                                                            const Duration(
                                                                milliseconds:
                                                                    110),
                                                        width: (hovered ||
                                                                active)
                                                            ? 2.5
                                                            : 1.0,
                                                        margin: const EdgeInsets
                                                            .symmetric(
                                                            vertical: 7),
                                                        decoration:
                                                            BoxDecoration(
                                                          color: (hovered ||
                                                                  active)
                                                              ? primary
                                                              : dividerColor,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(2),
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
                          ),
                          widget.divider ??
                              Divider(
                                height: 1,
                                color: isDark
                                    ? Colors.white10
                                    : const Color(0xFFE2E8F0),
                              ),
                          if (widget.rowCount == 0 && widget.emptyState != null)
                            widget.emptyState!
                          else
                            ...List.generate(widget.rowCount, (rIdx) {
                              final cells =
                                  widget.rowCellsBuilder(context, rIdx, widths);
                              final row = Row(
                                children: [
                                  if (finalLeadW > 0)
                                    SizedBox(
                                      width: finalLeadW,
                                      child: widget.leadingCellBuilder
                                              ?.call(context, rIdx) ??
                                          const SizedBox.shrink(),
                                    ),
                                  ...List.generate(widget.columns.length,
                                      (cIdx) {
                                    return SizedBox(
                                      width: widths[cIdx],
                                      child: ClipRect(
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10),
                                          child: cells[cIdx],
                                        ),
                                      ),
                                    );
                                  }),
                                ],
                              );
                              return widget.rowWrapper != null
                                  ? widget.rowWrapper!(context, rIdx, row)
                                  : row;
                            }),
                        ],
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
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
