import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../utils/tab_url_sync.dart';
import 'providers/class_provider.dart';
import 'widgets/class_header_bar.dart';
import 'widgets/class_tabs_bar.dart';
import 'widgets/classes_tab_view.dart';
import 'widgets/sections_tab_view.dart';
import 'widgets/subjects_tab_view.dart';

class ClassManagementScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const ClassManagementScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<ClassManagementScreen> createState() =>
      _ClassManagementScreenState();
}

class _ClassManagementScreenState
    extends ConsumerState<ClassManagementScreen> {
  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  void _applyTab(int tabIndex, {bool updateUrl = false}) {
    final target = tabIndex.clamp(0, 2);
    if (updateUrl) {
      updateTabUrl('/admin/classes', target);
    }
    if (ref.read(classProvider).activeTab != target) {
      ref.read(classProvider.notifier).setActiveTab(target);
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyTab(widget.initialTab, updateUrl: true);
    });
    _tabSyncSub = listenTabSyncForPath('/admin/classes', (tab) {
      if (!mounted) return;
      _applyTab(tab);
    });
  }

  @override
  void didUpdateWidget(covariant ClassManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _applyTab(widget.initialTab, updateUrl: true);
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(classProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    // Listen for error messages
    ref.listen<ClassState>(classProvider, (previous, next) {
      if (next.errorMessage != null && next.errorMessage != previous?.errorMessage) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.error_outline, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Expanded(child: Text(next.errorMessage!)),
              ],
            ),
            backgroundColor: const Color(0xFFDC2626),
            behavior: SnackBarBehavior.floating,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        );
      }
    });

    return Scaffold(
      backgroundColor: isDark ? const Color(0xFF0B1120) : const Color(0xFFF1F5F9),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. Top ERP Header Bar
          const ClassHeaderBar(),

          // 2. Exact 3 Tabs Pill Bar ([ Classes ] [ Sections ] [ Subjects ])
          const ClassTabsBar(),

          // 3. Tab Body with 3 academic views
          Expanded(
            child: IndexedStack(
              index: state.activeTab.clamp(0, 2),
              children: const [
                ClassesTabView(),
                SectionsTabView(),
                SubjectsTabView(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
