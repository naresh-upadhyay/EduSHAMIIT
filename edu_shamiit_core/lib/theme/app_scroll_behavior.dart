import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// Inherited preference scope for toggling horizontal scrollbar visibility
/// globally without replacing [MaterialApp.scrollBehavior] (which would trigger
/// [ScrollConfiguration] dependency rebuilds on scrollable [TabBar]s).
class HorizontalScrollbarPreferenceScope extends InheritedWidget {
  final bool hideHorizontalScrollbar;

  const HorizontalScrollbarPreferenceScope({
    super.key,
    required this.hideHorizontalScrollbar,
    required super.child,
  });

  static bool isHidden(BuildContext context) {
    final scope = context
        .dependOnInheritedWidgetOfExactType<HorizontalScrollbarPreferenceScope>();
    return scope?.hideHorizontalScrollbar ?? true;
  }

  @override
  bool updateShouldNotify(HorizontalScrollbarPreferenceScope oldWidget) =>
      hideHorizontalScrollbar != oldWidget.hideHorizontalScrollbar;
}

/// A custom [ScrollBehavior] for EduSHAMIIT that ensures:
/// 1. Interactive, visible horizontal (and vertical) scrollbars ONLY on desktop screens
///    (never on phone or tablet touch screens, where horizontal scrollbars reduce UX).
/// 2. Users can hide horizontal scrollbars globally via [HorizontalScrollbarPreferenceScope]
///    while keeping horizontal drag, wheel, and trackpad scrolling functional.
class EduShamiitScrollBehavior extends MaterialScrollBehavior {
  /// Optional explicit override. When `null` (default), visibility follows
  /// [HorizontalScrollbarPreferenceScope], which defaults to hidden (`true`).
  final bool? hideHorizontalScrollbar;

  const EduShamiitScrollBehavior({
    this.hideHorizontalScrollbar,
  });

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
  /// Always returns false when the logged-in user has globally hidden horizontal scrollbars
  /// while keeping horizontal drag, wheel, and trackpad scrolling enabled.
  static bool showHorizontalScrollbar(BuildContext context) {
    if (!isDesktopScreen(context)) return false;
    final behavior = ScrollConfiguration.of(context);
    if (behavior is EduShamiitScrollBehavior &&
        behavior.hideHorizontalScrollbar != null) {
      return !behavior.hideHorizontalScrollbar!;
    }
    return !HorizontalScrollbarPreferenceScope.isHidden(context);
  }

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
        // Keep the Scrollbar wrapper stable in the Element tree on desktop so
        // toggling visibility updates thickness/visibility in-place instead of
        // reparenting scrollable TabBar children.
        final hidden = hideHorizontalScrollbar ??
            HorizontalScrollbarPreferenceScope.isHidden(context);
        return Scrollbar(
          controller: details.controller,
          thumbVisibility: !hidden,
          trackVisibility: !hidden,
          interactive: !hidden,
          thickness: hidden ? 0.0 : 8.0,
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

/// Wraps [child] in a visible horizontal [Scrollbar] ONLY on desktop screens
/// when the user has not disabled horizontal scrollbars globally.
/// Keeps horizontal scrolling active even when visually hidden.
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
    final show = EduShamiitScrollBehavior.showHorizontalScrollbar(context);
    return Scrollbar(
      controller: controller,
      thumbVisibility: show,
      trackVisibility: show && trackVisibility,
      interactive: show,
      thickness: show ? null : 0.0,
      child: child,
    );
  }
}
