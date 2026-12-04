import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

/// Broadcasts whether the active shell provides a left navigation drawer/sidebar
/// and whether the current route is a top-level item in that drawer.
class AppShellNavigationScope extends InheritedWidget {
  final bool hasLeftDrawer;
  final bool isTopLevelDrawerRoute;
  final bool showShellTopBar;
  final String? activeScreenLabel;

  const AppShellNavigationScope({
    super.key,
    required this.hasLeftDrawer,
    required this.isTopLevelDrawerRoute,
    this.showShellTopBar = false,
    this.activeScreenLabel,
    required super.child,
  });

  static AppShellNavigationScope? maybeOf(BuildContext context) {
    return context.dependOnInheritedWidgetOfExactType<AppShellNavigationScope>();
  }

  @override
  bool updateShouldNotify(AppShellNavigationScope oldWidget) =>
      hasLeftDrawer != oldWidget.hasLeftDrawer ||
      isTopLevelDrawerRoute != oldWidget.isTopLevelDrawerRoute ||
      showShellTopBar != oldWidget.showShellTopBar ||
      activeScreenLabel != oldWidget.activeScreenLabel;
}

/// Returns true if an accessible left drawer/sidebar wraps this screen.
bool hasAccessibleLeftDrawer(BuildContext context) {
  final scope = AppShellNavigationScope.maybeOf(context);
  if (scope != null) return scope.hasLeftDrawer;
  return Scaffold.maybeOf(context)?.hasDrawer == true;
}

/// Returns true ONLY when a Go Back button is genuinely needed:
/// - The screen is a nested child route not listed on the left drawer, OR
/// - No left navigation drawer/sidebar is accessible from this context.
bool shouldShowScreenBackButton(
  BuildContext context, {
  bool isNestedScreen = false,
}) {
  if (isNestedScreen) return true;
  final scope = AppShellNavigationScope.maybeOf(context);
  if (scope != null) {
    return !scope.hasLeftDrawer || !scope.isTopLevelDrawerRoute;
  }
  return Scaffold.maybeOf(context)?.hasDrawer != true;
}

/// Returns true when the surrounding shell already displays a top navigation bar
/// with the current screen label (e.g., mobile/unpinned top corner nav bar).
bool hasShellTopBar(BuildContext context) {
  return AppShellNavigationScope.maybeOf(context)?.showShellTopBar == true;
}

/// Safely navigates back. If there's history to pop, it pops.
/// Otherwise it navigates to the [fallbackRoute] (typically the dashboard).
void safeGoBack(BuildContext context, String fallbackRoute) {
  try {
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
  } catch (_) {}

  try {
    if (context.canPop()) {
      context.pop();
      return;
    }
  } catch (_) {}

  context.go(fallbackRoute);
}

/// Returns the correct dashboard fallback route based on the current location.
String dashboardFallback(BuildContext context) {
  String location = '';
  try {
    location = GoRouterState.of(context).uri.toString();
  } catch (_) {
    try {
      location = GoRouter.of(context).routeInformationProvider.value.uri.toString();
    } catch (_) {}
  }
  if (location.startsWith('/admin')) {
    return '/admin/dashboard';
  } else if (location.startsWith('/teacher')) {
    return '/teacher/dashboard';
  }
  return '/student/dashboard';
}
