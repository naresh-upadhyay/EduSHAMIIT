import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Displays an anchored dropdown overlay bound to [layerLink] and [anchorContext].
/// Automatically tracks anchor movement (e.g., when a parent Dialog/Sheet slides
/// up for the soft keyboard or scrolls) and dynamically flips/clamps its maxHeight
/// above the live IME keyboard (`viewInsets.bottom`).
class AnchoredDropdownController {
  OverlayEntry? _entry;
  LocalHistoryEntry? _historyEntry;
  bool _closingInternally = false;

  bool get isOpen => _entry != null;

  void show({
    required BuildContext anchorContext,
    required LayerLink layerLink,
    required double desiredWidth,
    required double desiredMaxHeight,
    required int itemCount,
    required Widget Function(BuildContext overlayContext, double maxHeight) builder,
    VoidCallback? onDismissed,
  }) {
    dismiss(notify: false);

    final overlay = Overlay.maybeOf(anchorContext, rootOverlay: true);
    if (overlay == null) return;

    final route = ModalRoute.of(anchorContext);
    _closingInternally = false;

    late OverlayEntry entry;
    entry = OverlayEntry(
      builder: (overlayCtx) => _AnchoredDropdownHost(
        anchorContext: anchorContext,
        layerLink: layerLink,
        desiredWidth: desiredWidth,
        desiredMaxHeight: desiredMaxHeight,
        itemCount: itemCount,
        builder: builder,
        onDismiss: () {
          dismiss(notify: true, onDismissed: onDismissed);
        },
      ),
    );

    _entry = entry;
    overlay.insert(entry);

    if (route != null) {
      final hist = LocalHistoryEntry(
        onRemove: () {
          if (_closingInternally) return;
          _entry?.remove();
          _entry = null;
          _historyEntry = null;
          onDismissed?.call();
        },
      );
      _historyEntry = hist;
      route.addLocalHistoryEntry(hist);
    }
  }

  void dismiss({bool notify = false, VoidCallback? onDismissed}) {
    if (_entry != null) {
      _entry!.remove();
      _entry = null;
    }
    if (_historyEntry != null) {
      _closingInternally = true;
      try {
        _historyEntry!.remove();
      } catch (_) {}
      _historyEntry = null;
      _closingInternally = false;
    }
    if (notify) {
      onDismissed?.call();
    }
  }
}

class _AnchoredDropdownHost extends StatefulWidget {
  final BuildContext anchorContext;
  final LayerLink layerLink;
  final double desiredWidth;
  final double desiredMaxHeight;
  final int itemCount;
  final Widget Function(BuildContext overlayContext, double maxHeight) builder;
  final VoidCallback onDismiss;

  const _AnchoredDropdownHost({
    required this.anchorContext,
    required this.layerLink,
    required this.desiredWidth,
    required this.desiredMaxHeight,
    required this.itemCount,
    required this.builder,
    required this.onDismiss,
  });

  @override
  State<_AnchoredDropdownHost> createState() => _AnchoredDropdownHostState();
}

class _AnchoredDropdownHostState extends State<_AnchoredDropdownHost>
    with WidgetsBindingObserver {
  double _lastKeyboardBottom = 0;
  Rect? _lastAnchorRect;
  ScrollPosition? _scrollPosition;
  Timer? _settleTimer;
  int _settleTicksRemaining = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _attachScrollListener();
      _ensureAnchorVisibleAboveKeyboard();
      _startSettleWatch(ticks: 18);
      setState(() {});
    });
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    _scrollPosition?.removeListener(_onAnchorMoved);
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  void _attachScrollListener() {
    if (!widget.anchorContext.mounted) return;
    final pos = Scrollable.maybeOf(widget.anchorContext)?.position;
    if (pos != null && pos != _scrollPosition) {
      _scrollPosition?.removeListener(_onAnchorMoved);
      _scrollPosition = pos;
      _scrollPosition!.addListener(_onAnchorMoved);
    }
  }

  void _onAnchorMoved() {
    if (!mounted) return;
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  void _startSettleWatch({int ticks = 25}) {
    _settleTicksRemaining = math.max(_settleTicksRemaining, ticks);
    if (_settleTimer != null && _settleTimer!.isActive) return;
    _settleTimer = Timer.periodic(const Duration(milliseconds: 24), (timer) {
      if (!mounted || _settleTicksRemaining <= 0) {
        timer.cancel();
        _settleTimer = null;
        return;
      }
      _settleTicksRemaining--;
      final currentRect = _measureAnchorGlobalRect();
      if (currentRect != null && currentRect != _lastAnchorRect) {
        _lastAnchorRect = currentRect;
        if (mounted) setState(() {});
      }
    });
  }

  Rect? _measureAnchorGlobalRect() {
    if (!widget.anchorContext.mounted) return null;
    final box = widget.anchorContext.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    return box.localToGlobal(Offset.zero) & box.size;
  }

  @override
  void didChangeMetrics() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _ensureAnchorVisibleAboveKeyboard();
      // Dialogs animate their viewInsets padding (~100-200ms) and Scrollable.ensureVisible
      // animates for ~180ms after metrics change; track anchor rect until settled.
      _startSettleWatch(ticks: 28);
      setState(() {});
    });
  }

  void _ensureAnchorVisibleAboveKeyboard() {
    if (!widget.anchorContext.mounted) return;
    final scrollable = Scrollable.maybeOf(widget.anchorContext);
    if (scrollable == null) return;
    final view = View.of(context);
    final kbBottom = view.viewInsets.bottom / view.devicePixelRatio;
    final screenH = view.physicalSize.height / view.devicePixelRatio;
    final renderBox = widget.anchorContext.findRenderObject() as RenderBox?;
    if (renderBox == null || !renderBox.hasSize) return;
    final offset = renderBox.localToGlobal(Offset.zero);
    final visibleBottom = screenH - kbBottom;

    // Only auto-scroll parent container if keyboard rose and anchor is near/below visible area
    if (kbBottom > _lastKeyboardBottom && offset.dy + renderBox.size.height > visibleBottom - 120) {
      Scrollable.ensureVisible(
        widget.anchorContext,
        alignment: 0.2,
        duration: const Duration(milliseconds: 180),
        curve: Curves.easeOutCubic,
      );
    }
    _lastKeyboardBottom = kbBottom;
  }

  @override
  Widget build(BuildContext context) {
    final overlayState =
        Overlay.maybeOf(widget.anchorContext, rootOverlay: true);
    final overlayBox =
        overlayState?.context.findRenderObject() as RenderBox?;
    final view = View.of(context);
    final dpr = view.devicePixelRatio;
    final screenSize = (overlayBox != null && overlayBox.hasSize)
        ? overlayBox.size
        : MediaQuery.maybeSizeOf(widget.anchorContext) ??
            Size(view.physicalSize.width / dpr, view.physicalSize.height / dpr);
    final mq = MediaQuery.maybeOf(widget.anchorContext);
    final rootMq = MediaQuery.maybeOf(context);
    final overlayTopGlobal =
        overlayBox != null ? overlayBox.localToGlobal(Offset.zero).dy : 0.0;
    final windowPadTop = view.padding.top / dpr;
    final windowVisibleBottom = (view.physicalSize.height -
            math.max(view.viewInsets.bottom, view.padding.bottom)) /
        dpr;
    final padTop = math.max(
      math.max(mq?.padding.top ?? 0.0, rootMq?.viewPadding.top ?? 0.0),
      windowPadTop,
    );
    final mqInsetBottom =
        math.max(mq?.viewInsets.bottom ?? 0.0, mq?.padding.bottom ?? 0.0);

    Offset anchorOffset = Offset(12, screenSize.height * 0.25);
    Size anchorSize = const Size(200, 40);
    if (widget.anchorContext.mounted) {
      final box = widget.anchorContext.findRenderObject() as RenderBox?;
      if (box != null && box.hasSize) {
        anchorOffset = box.localToGlobal(Offset.zero, ancestor: overlayBox);
        anchorSize = box.size;
        _lastAnchorRect = box.localToGlobal(Offset.zero) & box.size;
      }
    }

    final double maxPossibleW = math.max(180.0, screenSize.width - 24.0);
    final double minPossibleW = math.min(anchorSize.width, maxPossibleW);
    final double menuWidth = widget.desiredWidth
        .clamp(minPossibleW, maxPossibleW)
        .toDouble();
    final double estimatedNeededHeight = (96.0 + widget.itemCount * 38.0)
        .clamp(120.0, math.max(120.0, widget.desiredMaxHeight))
        .toDouble();

    final visibleTop = math.max(0.0, padTop - overlayTopGlobal) + 8.0;
    final visibleBottom = math.min(
          screenSize.height - mqInsetBottom,
          windowVisibleBottom - overlayTopGlobal,
        ) -
        8.0;
    final spaceBelow =
        math.max(0.0, visibleBottom - (anchorOffset.dy + anchorSize.height));
    final spaceAbove = math.max(0.0, anchorOffset.dy - visibleTop);

    final bool openUpwards =
        (spaceBelow < estimatedNeededHeight + 12 && spaceAbove > spaceBelow) ||
            (spaceBelow < 90 && spaceAbove >= 110);

    final double rawMaxH = openUpwards ? (spaceAbove - 6.0) : (spaceBelow - 6.0);
    final double maxDesired = math.max(72.0, widget.desiredMaxHeight);
    final double clampedMaxH = math
        .max(56.0, math.min(rawMaxH, maxDesired))
        .toDouble();

    final double desiredLeft = anchorOffset.dx;
    final double clampedLeft = desiredLeft
        .clamp(
          12.0,
          math.max(12.0, screenSize.width - menuWidth - 12.0),
        )
        .toDouble();
    final double dxShift = clampedLeft - anchorOffset.dx;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): widget.onDismiss,
      },
      child: Stack(
        children: [
          Positioned.fill(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: widget.onDismiss,
            ),
          ),
          CompositedTransformFollower(
            link: widget.layerLink,
            showWhenUnlinked: false,
            targetAnchor:
                openUpwards ? Alignment.topLeft : Alignment.bottomLeft,
            followerAnchor:
                openUpwards ? Alignment.bottomLeft : Alignment.topLeft,
            offset: Offset(dxShift, openUpwards ? -4.0 : 4.0),
            child: Align(
              alignment: Alignment.topLeft,
              widthFactor: 1.0,
              heightFactor: 1.0,
              child: SizedBox(
                width: menuWidth,
                child: widget.builder(context, clampedMaxH),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
