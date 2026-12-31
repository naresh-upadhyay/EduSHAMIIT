import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import '../services/api_service.dart';

/// Broadcasts whether the active shell provides a left navigation drawer/sidebar
/// and whether the current route is a top-level item in that drawer.
class AppShellNavigationScope extends InheritedWidget {
  final bool hasLeftDrawer;
  final bool isTopLevelDrawerRoute;
  final bool showShellTopBar;
  final String? activeScreenLabel;
  final String? defaultDashboardRoute;

  const AppShellNavigationScope({
    super.key,
    required this.hasLeftDrawer,
    required this.isTopLevelDrawerRoute,
    this.showShellTopBar = false,
    this.activeScreenLabel,
    this.defaultDashboardRoute,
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
      activeScreenLabel != oldWidget.activeScreenLabel ||
      defaultDashboardRoute != oldWidget.defaultDashboardRoute;
}

/// Returns true if an accessible left drawer/sidebar wraps this screen.
bool hasAccessibleLeftDrawer(BuildContext context) {
  final scope = AppShellNavigationScope.maybeOf(context);
  if (scope != null) return scope.hasLeftDrawer;
  return Scaffold.maybeOf(context)?.hasDrawer == true;
}

/// Returns true if either Navigator or GoRouter has a previous route to pop to.
bool canPopRoute(BuildContext context) {
  try {
    if (Navigator.of(context).canPop()) return true;
  } catch (_) {}
  try {
    if (context.canPop()) return true;
  } catch (_) {}
  return false;
}

/// Returns true ONLY when a Go Back button is genuinely needed:
/// - Inside a shell with a left sidebar/drawer: hidden for all top-level sidebar
///   screens; shown only for genuine nested/pushed child screens.
/// - Outside any shell drawer: shown ONLY when there is a previous route to pop
///   to (or when [isNestedScreen] explicitly provides a parent screen jump).
bool shouldShowScreenBackButton(
  BuildContext context, {
  bool isNestedScreen = false,
}) {
  final scope = AppShellNavigationScope.maybeOf(context);
  if (scope != null) {
    if (scope.hasLeftDrawer && scope.isTopLevelDrawerRoute) {
      return false;
    }
    return isNestedScreen || canPopRoute(context);
  }
  if (Scaffold.maybeOf(context)?.hasDrawer == true) {
    return false;
  }
  return isNestedScreen || canPopRoute(context);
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

/// Returns the correct dashboard fallback route based on the active shell/location.
String dashboardFallback(BuildContext context) {
  final scopeDash =
      AppShellNavigationScope.maybeOf(context)?.defaultDashboardRoute;
  if (scopeDash != null && scopeDash.isNotEmpty) {
    return scopeDash;
  }
  String location = '';
  try {
    location = GoRouterState.of(context).uri.toString();
  } catch (_) {
    try {
      location = GoRouter.of(context).routeInformationProvider.value.uri.toString();
    } catch (_) {}
  }
  if (location.startsWith('/platform') || ApiService.isPlatformMode) {
    return '/platform/dashboard';
  }
  if (location.startsWith('/driver')) {
    return '/driver/dashboard';
  }
  if (location.startsWith('/admin')) {
    return '/admin/dashboard';
  }
  if (location.startsWith('/teacher')) {
    return '/teacher/dashboard';
  }
  if (location.startsWith('/student')) {
    return '/student/dashboard';
  }
  return '/admin/dashboard';
}
