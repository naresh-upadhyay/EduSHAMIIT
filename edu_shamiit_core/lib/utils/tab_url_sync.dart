import 'dart:async';

import 'tab_url_sync_stub.dart'
    if (dart.library.html) 'tab_url_sync_web.dart';

class TabSyncEvent {
  final String path;
  final int tabIndex;
  const TabSyncEvent(this.path, this.tabIndex);
}

final StreamController<TabSyncEvent> _tabSyncController =
    StreamController<TabSyncEvent>.broadcast();

final Map<String, int> _lastTabByPath = <String, int>{};

const Map<String, String> _tabRouteAliases = <String, String>{
  '/classes': '/admin/classes',
  '/attendance': '/admin/attendance',
  '/library': '/admin/library',
  '/hostel': '/admin/hostel',
  '/visitors': '/admin/visitors',
  '/inventory': '/admin/inventory',
  '/campus': '/admin/campus',
  '/work': '/admin/work',
  '/notices': '/admin/announcements',
  '/admin/notices': '/admin/announcements',
  '/results-assessment': '/admin/results-assessment',
  '/leaderboard-xp': '/admin/leaderboard-xp',
  '/live-classes': '/admin/live-classes',
  '/admin/modules': '/platform/modules',
};

String normalizeTabRoutePath(String rawPath) {
  var clean = rawPath.split('?').first.split('#').first.trim();
  if (clean.length > 1 && clean.endsWith('/')) {
    clean = clean.substring(0, clean.length - 1);
  }
  return _tabRouteAliases[clean] ?? clean;
}

Stream<TabSyncEvent> get tabSyncStream => _tabSyncController.stream;

int? getLastSyncedTab(String routePath) =>
    _lastTabByPath[normalizeTabRoutePath(routePath)];

void clearSyncedTabsExcept(String currentRoutePath) {
  final keep = normalizeTabRoutePath(currentRoutePath);
  _lastTabByPath.removeWhere((k, _) => k != keep);
}

StreamSubscription<TabSyncEvent> listenTabSyncForPath(
  String routePath,
  void Function(int tabIndex) onTab,
) {
  final target = normalizeTabRoutePath(routePath);
  return _tabSyncController.stream.listen((event) {
    if (normalizeTabRoutePath(event.path) == target) {
      onTab(event.tabIndex);
    }
  });
}

StreamSubscription<TabSyncEvent> listenTabSyncForPaths(
  List<String> routePaths,
  void Function(int tabIndex) onTab,
) {
  final targets = routePaths.map(normalizeTabRoutePath).toSet();
  return _tabSyncController.stream.listen((event) {
    if (targets.contains(normalizeTabRoutePath(event.path))) {
      onTab(event.tabIndex);
    }
  });
}

void updateTabUrl(String path, int tabIndex) {
  final cleanPath = path.split('?').first.split('#').first;
  final normalized = normalizeTabRoutePath(cleanPath);
  _lastTabByPath[normalized] = tabIndex;
  _tabSyncController.add(TabSyncEvent(normalized, tabIndex));
  syncTabUrl(cleanPath, tabIndex);
}

void dispatchTabChanged() {
  notifyTabChanged();
}
