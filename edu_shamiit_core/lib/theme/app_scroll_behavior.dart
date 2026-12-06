import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// A custom [ScrollBehavior] for EduSHAMIIT that ensures:
/// 1. Interactive, visible horizontal (and vertical) scrollbars ONLY on desktop screens
///    (never on phone or tablet touch screens, where horizontal scrollbars reduce UX).
/// 2. Mouse drag scrolling enabled across desktop, web, and touch devices.
class EduShamiitScrollBehavior extends MaterialScrollBehavior {
  const EduShamiitScrollBehavior();

  /// Returns true only on non-touch desktop platforms (Windows/macOS/Linux native
  /// or desktop web browsers) with a desktop-sized viewport (`>= 900dp`).
  /// Always returns false on Android, iOS, and Fuchsia phones/tablets.
  static bool isDesktopScreen(BuildContext context) {
    final isTouchPlatform =
        defaultTargetPlatform == TargetPlatform.android ||
        defaultTargetPlatform == TargetPlatform.iOS ||
        defaultTargetPlatform == TargetPlatform.fuchsia;
    if (isTouchPlatform) return false;
    return (MediaQuery.maybeSizeOf(context)?.width ?? 0) >= 900;
  }

  /// Convenience alias for widgets deciding whether to show a horizontal scrollbar.
  static bool showHorizontalScrollbar(BuildContext context) =>
      isDesktopScreen(context);

  @override
  Set<PointerDeviceKind> get dragDevices => {
        PointerDeviceKind.touch,
        PointerDeviceKind.mouse,
        PointerDeviceKind.trackpad,
        PointerDeviceKind.stylus,
        PointerDeviceKind.invertedStylus,
      };

  @override
  Widget buildScrollbar(
      BuildContext context, Widget child, ScrollableDetails details) {
    final isDesktop = isDesktopScreen(context);
    switch (axisDirectionToAxis(details.direction)) {
      case Axis.horizontal:
        // Never render horizontal scrollbars on phone or tablet touch screens.
        if (!isDesktop) return child;
        return Scrollbar(
          controller: details.controller,
          thumbVisibility: true,
          trackVisibility: true,
          interactive: true,
          thickness: 8.0,
          radius: const Radius.circular(4),
          child: child,
        );
      case Axis.vertical:
        if (!isDesktop) {
          return super.buildScrollbar(context, child, details);
        }
        return Scrollbar(
          controller: details.controller,
          thumbVisibility: true,
          trackVisibility: false,
          interactive: true,
          thickness: 8.0,
          radius: const Radius.circular(4),
          child: child,
        );
    }
  }
}

/// Wraps [child] in a visible horizontal [Scrollbar] ONLY on desktop screens.
/// On phones and tablets (touch devices), returns [child] directly with no scrollbar.
class DesktopHorizontalScrollbar extends StatelessWidget {
  final ScrollController? controller;
  final Widget child;
  final bool trackVisibility;

  const DesktopHorizontalScrollbar({
    super.key,
    this.controller,
    required this.child,
    this.trackVisibility = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!EduShamiitScrollBehavior.isDesktopScreen(context)) {
      return child;
    }
    return Scrollbar(
      controller: controller,
      thumbVisibility: true,
      trackVisibility: trackVisibility,
      interactive: true,
      child: child,
    );
  }
}
