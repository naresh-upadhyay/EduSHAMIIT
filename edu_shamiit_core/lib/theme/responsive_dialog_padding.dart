import 'dart:ui' as ui;
import 'package:flutter/material.dart';

/// A premium responsive inset padding that enforces a maximum dialog width of 480dp
/// on desktop/web/large screens, while using compact insets on mobile and shrinking
/// vertical padding cleanly when the soft keyboard is visible so dialogs don't clip
/// or leave blank bands.
class ResponsiveInsetPadding extends EdgeInsets {
  final double maxWidth;

  const ResponsiveInsetPadding({this.maxWidth = 480.0})
      : super.fromLTRB(24, 24, 24, 24);

  /// Preferred zoom-aware helper that reads scaled [MediaQuery] dimensions
  /// instead of raw unscaled [PlatformDispatcher.implicitView] physical pixels.
  static EdgeInsets of(BuildContext context, {double maxWidth = 480.0}) {
    final mq = MediaQuery.of(context);
    final screenWidth = mq.size.width;
    final screenHeight = mq.size.height;
    final kbBottom = mq.viewInsets.bottom;
    final isCompact = screenWidth < 600;
    final horizontalPadding = screenWidth > (maxWidth + 48)
        ? (screenWidth - maxWidth) / 2
        : (isCompact ? 12.0 : 24.0);
    final verticalPadding =
        kbBottom > 0 ? 8.0 : (isCompact || screenHeight < 760 ? 12.0 : 24.0);
    return EdgeInsets.fromLTRB(
      horizontalPadding,
      verticalPadding,
      horizontalPadding,
      verticalPadding,
    );
  }

  @override
  EdgeInsets resolve(TextDirection? direction) {
    try {
      final ui.FlutterView view =
          ui.PlatformDispatcher.instance.implicitView ??
              ui.PlatformDispatcher.instance.views.first;
      final double dpr = view.devicePixelRatio;
      final double screenWidth = view.physicalSize.width / dpr;
      final double screenHeight = view.physicalSize.height / dpr;
      final double kbBottom = view.viewInsets.bottom / dpr;

      final double maxDialogWidth = maxWidth;
      final bool isCompact = screenWidth < 600;
      final double horizontalPadding = screenWidth > (maxDialogWidth + 48)
          ? (screenWidth - maxDialogWidth) / 2
          : (isCompact ? 12.0 : 24.0);
      final double verticalPadding =
          kbBottom > 0 ? 8.0 : (isCompact || screenHeight < 760 ? 12.0 : 24.0);

      return EdgeInsets.fromLTRB(
        horizontalPadding,
        verticalPadding,
        horizontalPadding,
        verticalPadding,
      );
    } catch (_) {
      return const EdgeInsets.symmetric(horizontal: 16, vertical: 16);
    }
  }
}

/// Reusable responsive bottom-sheet wrapper that moves content smoothly above
/// the soft keyboard (`viewInsets.bottom`) without leaving dead blank space below
/// and constrains max height safely on small phones and large desktops alike.
class AppModalSheetWrapper extends StatelessWidget {
  final Widget child;
  final double maxWidth;
  final double maxHeightFactor;
  final Color? backgroundColor;
  final BorderRadiusGeometry borderRadius;

  const AppModalSheetWrapper({
    super.key,
    required this.child,
    this.maxWidth = 640,
    this.maxHeightFactor = 0.9,
    this.backgroundColor,
    this.borderRadius = const BorderRadius.vertical(top: Radius.circular(22)),
  });

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final bottomInset = mq.viewInsets.bottom;
    final bottomSafe = bottomInset > 0 ? 0.0 : mq.padding.bottom;
    final availableHeight = (mq.size.height - bottomInset - mq.padding.top - 12)
        .clamp(220.0, mq.size.height * maxHeightFactor);

    return AnimatedPadding(
      duration: const Duration(milliseconds: 160),
      curve: Curves.easeOutCubic,
      padding: EdgeInsets.only(bottom: bottomInset),
      child: SafeArea(
        top: false,
        bottom: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: maxWidth,
              maxHeight: availableHeight,
            ),
            child: Material(
              color: backgroundColor ?? Theme.of(context).colorScheme.surface,
              borderRadius: borderRadius,
              clipBehavior: Clip.antiAlias,
              child: Padding(
                padding: EdgeInsets.only(bottom: bottomSafe),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
