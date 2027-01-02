import 'dart:math' as math;
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/resizable_table.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/auth_provider.dart';
import '../../models/work_models.dart';
import '../../providers/work_management_provider.dart';
import '../../services/work_api_service.dart';
import '../../utils/work_filter_helper.dart';
import '../../utils/work_hierarchy_helper.dart';
import '../work_searchable_dropdown.dart';
import '../drawers/work_item_detail_drawer.dart';
import '../dialogs/edit_epic_dialog.dart';
import '../dialogs/create_edit_work_item_dialog.dart';
import '../dialogs/work_assignment_rules_dialog.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class WorkBacklogTabView extends ConsumerStatefulWidget {
  final Function(WorkItemModel item) onOpenDetail;
  final VoidCallback? onOpenFilters;
  final Function(String type) onQuickAction;
  final Function({
    String? type,
    String? status,
    String? priority,
    String? category,
    String? sprintId,
    String? parentId,
  })? onCreateItem;

  const WorkBacklogTabView({
    super.key,
    required this.onOpenDetail,
    this.onOpenFilters,
    required this.onQuickAction,
    this.onCreateItem,
  });

  @override
  ConsumerState<WorkBacklogTabView> createState() => _WorkBacklogTabViewState();
}

class _WorkBacklogTabViewState extends ConsumerState<WorkBacklogTabView> {
  String _selectedBoard = 'All Boards';
  String _selectedSprint = 'All Sprints';

  void _handleCreateItem({
    String? type,
    String? status,
    String? priority,
    String? category,
    String? sprintId,
    String? parentId,
  }) {
    final effectiveType =
        type ?? (_typeFilter != 'All' ? _typeFilter : 'STORY');
    final effectiveStatus = status ?? 'NEW';
    final effectivePriority =
        priority ?? (_priorityFilter != 'All' ? _priorityFilter : null);
    final effectiveCategory =
        category ?? (_categoryFilter != 'All' ? _categoryFilter : null);

    // Attach selected Epic as default parent when creating any non-Epic item inside an Epic context
    String? effectiveParentId = parentId;
    if (effectiveParentId == null && effectiveType.toUpperCase() != 'EPIC') {
      final backlogState = ref.read(workBacklogProvider);
      if (backlogState.currentEpicId != null && backlogState.currentEpicId!.isNotEmpty) {
        effectiveParentId = backlogState.currentEpicId;
      } else {
        final epics = _getEpics(backlogState);
        final activeEpic = _getActiveEpic(epics, backlogState);
        if (activeEpic != null &&
            (_selectedEpicNumber.isEmpty || activeEpic.itemNumber == _selectedEpicNumber)) {
          effectiveParentId =
              activeEpic.id.isNotEmpty ? activeEpic.id : activeEpic.itemNumber;
        }
      }
    }

    if (widget.onCreateItem != null) {
      widget.onCreateItem!(
        type: effectiveType,
        status: effectiveStatus,
        priority: effectivePriority,
        category: effectiveCategory,
        sprintId: sprintId,
        parentId: effectiveParentId,
      );
    } else {
      widget.onQuickAction(effectiveType);
    }
  }

  void _openEditEpicDialog(BacklogEpicModel epic) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => EditEpicDialog(epic: epic),
    );
    if (res == true && mounted) {
      await ref
          .read(workBacklogProvider.notifier)
          .loadBacklog(forceRefresh: true);
      ref.read(workBoardProvider.notifier).loadBoard(forceRefresh: true);
      ref.read(workListProvider.notifier).loadPagedItems(forceRefresh: true);
      ref
          .read(workSprintDashboardProvider.notifier)
          .loadSprintDashboard(forceRefresh: true);
      ref.read(allSprintsProvider.notifier).loadSprints(forceRefresh: true);
    }
  }

  void _confirmDeleteEpic(BacklogEpicModel epic) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: Color(0xFFEF4444), size: 22),
              SizedBox(width: 8),
              Text('Delete Epic',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          content: Text(
            'Are you sure you want to delete and archive epic "${epic.itemNumber} - ${epic.title}"? Stories under this epic will be unlinked.',
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () async {
                Navigator.pop(ctx);
                final epicId = epic.id.isNotEmpty ? epic.id : epic.itemNumber;
                final success = await ref
                    .read(workBacklogProvider.notifier)
                    .bulkDelete([epicId]);
                if (mounted) {
                  if (_selectedEpicNumber == epic.itemNumber) {
                    setState(() {
                      _selectedEpicNumber = '';
                      _activeDrawerItem = null;
                    });
                  }
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(success
                            ? 'Epic "${epic.itemNumber}" deleted successfully.'
                            : 'Failed to delete epic.')),
                  );
                }
              },
              child: const Text('Delete Epic',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  void _openEditWorkItemDialog(WorkItemModel item) async {
    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => CreateEditWorkItemDialog(
        existingItem: item,
        boardId: item.boardId ?? _selectedBoard,
        sprintId: item.sprintId,
        parentId: item.parentId,
      ),
    );
    if (res == true && mounted) {
      await ref
          .read(workBacklogProvider.notifier)
          .loadBacklog(forceRefresh: true);
      ref.read(workBoardProvider.notifier).loadBoard(forceRefresh: true);
      ref.read(workListProvider.notifier).loadPagedItems(forceRefresh: true);
      ref
          .read(workSprintDashboardProvider.notifier)
          .loadSprintDashboard(forceRefresh: true);
      ref.read(allSprintsProvider.notifier).loadSprints(forceRefresh: true);
    }
  }

  void _confirmDeleteItem(WorkItemModel item) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Row(
            children: [
              Icon(Icons.delete_outline_rounded, color: Color(0xFFEF4444)),
              SizedBox(width: 8),
              Text('Delete Work Item',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          content: Text(
            'Are you sure you want to delete "${item.itemNumber} - ${item.title}"? This action cannot be undone.',
            style: const TextStyle(fontSize: 13),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444)),
              onPressed: () async {
                Navigator.pop(ctx);
                final success = await ref
                    .read(workBacklogProvider.notifier)
                    .bulkDelete([item.id]);
                if (mounted) {
                  if (_activeDrawerItem?.id == item.id) {
                    setState(() => _activeDrawerItem = null);
                  }
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(success
                            ? '${item.itemNumber} deleted successfully.'
                            : 'Failed to delete item.')),
                  );
                }
              },
              child:
                  const Text('Delete', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  Future<void> _handleReparentTask(
      WorkItemModel task, WorkItemModel targetStory) async {
    final backlogState = ref.read(workBacklogProvider);
    final allTreeItems = <WorkItemModel>[
      ...backlogState.epics.map((e) => e.toWorkItem()),
      ...backlogState.stories,
    ];
    final validationError = WorkHierarchyHelper.validateParentAssignment(
      parent: targetStory,
      child: task,
      allItems: allTreeItems,
      requireUnassignedChild: false,
    );
    if (validationError != null) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFFDC2626),
            content: Row(
              children: [
                const Icon(Icons.block_rounded,
                    color: Colors.white, size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    validationError,
                    style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w600,
                        fontSize: 13),
                  ),
                ),
              ],
            ),
            duration: const Duration(seconds: 4),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
      return;
    }

    // 1. Expand target story so the user immediately sees the moved task in its new home
    if (_collapsedStoryIds.contains(targetStory.itemNumber)) {
      setState(() {
        _collapsedStoryIds.remove(targetStory.itemNumber);
      });
    }

    // 2. Update active drawer item if currently viewing this task
    if (_activeDrawerItem?.id == task.id ||
        _activeDrawerItem?.itemNumber.toUpperCase() ==
            task.itemNumber.toUpperCase()) {
      setState(() {
        _activeDrawerItem = _activeDrawerItem?.copyWith(
          parentId: targetStory.id.isNotEmpty
              ? targetStory.id
              : targetStory.itemNumber,
          parentCode: targetStory.itemNumber,
          parentTitle: targetStory.title,
        );
      });
    }

    // 3. Immediate modern SnackBar feedback
    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFF0F172A),
          content: Row(
            children: [
              const Icon(Icons.check_circle_rounded,
                  color: Color(0xFF10B981), size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Moved ${task.itemNumber} to ${targetStory.itemNumber} (${targetStory.title})',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 3),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }

    // 4. Perform optimistic reparenting & DB update via provider
    final res = await ref
        .read(workBacklogProvider.notifier)
        .reparentStoryTaskDetailed(
          task: task,
          targetStory: targetStory,
        );

    if (res['success'] != true && mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFDC2626),
          content: Row(
            children: [
              const Icon(Icons.error_outline_rounded,
                  color: Colors.white, size: 18),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  res['error']?.toString() ??
                      'Failed to move ${task.itemNumber} to ${targetStory.itemNumber}. Changes reverted.',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w600,
                      fontSize: 13),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 4),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  // SHAMIIT Filter Bar State (Collapsed by default under "More Filters"; Search Bar always visible)
  bool _isFilterBarOpen = false;
  String _keywordFilter = '';
  String _typeFilter = 'All';
  String _assigneeFilter = 'All';
  String _priorityFilter = 'All';
  String _categoryFilter = 'All';
  String _tagFilter = 'All';
  String _roleFilter = 'All';
  String _departmentFilter = 'All';
  String _classFilter = 'All';
  String _sectionFilter = 'All';
  String _teamFilter = 'All';
  List<WorkAcademicClassModel> _classesList = [];
  List<String> _teamsList = WorkFilterHelper.defaultTeams;

  int get _extraFiltersCount {
    int count = 0;
    if (_selectedSprint != 'All Sprints') count++;
    if (_assigneeFilter != 'All') count++;
    if (_priorityFilter != 'All') count++;
    if (_categoryFilter != 'All') count++;
    if (_roleFilter != 'All') count++;
    if (_departmentFilter != 'All') count++;
    if (_teamFilter != 'All') count++;
    if (_classFilter != 'All') count++;
    if (_sectionFilter != 'All') count++;
    if (_tagFilter != 'All') count++;
    return count;
  }

  int get _activeFiltersCount =>
      _extraFiltersCount +
      (_keywordFilter.trim().isNotEmpty ? 1 : 0) +
      (_typeFilter != 'All' ? 1 : 0) +
      ((ref.read(workBacklogProvider).currentEpicId ?? '').isNotEmpty ? 1 : 0);

  void _clearAllFilters() {
    final hadEpicFilter =
        (ref.read(workBacklogProvider).currentEpicId ?? '').isNotEmpty ||
        _selectedEpicNumber.isNotEmpty;
    setState(() {
      _keywordFilter = '';
      _searchController.clear();
      _selectedSprint = 'All Sprints';
      _typeFilter = 'All';
      _assigneeFilter = 'All';
      _priorityFilter = 'All';
      _categoryFilter = 'All';
      _roleFilter = 'All';
      _departmentFilter = 'All';
      _teamFilter = 'All';
      _classFilter = 'All';
      _sectionFilter = 'All';
      _tagFilter = 'All';
      _selectedEpicNumber = '';
      _currentPage = 1;
    });
    if (hadEpicFilter) {
      ref.read(workBacklogProvider.notifier).loadBacklog(
            boardId: _selectedBoard == 'All Boards'
                ? 'all'
                : WorkFilterHelper.resolveBoardId(_selectedBoard),
            clearEpic: true,
            forceRefresh: true,
          );
    }
  }

  bool _isEpicsSidebarOpen = true;
  int _currentPage = 1;
  int _pageSize = 10;
  String _selectedEpicNumber = '';
  final Set<String> _collapsedStoryIds = {};
  final Set<String> _selectedItemIds = {};
  WorkItemModel? _activeDrawerItem;
  bool _isDrawerClosedByUser = false;
  final TextEditingController _searchController = TextEditingController();
  Timer? _searchDebounce;

  void _onKeywordSearchChanged(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        setState(() {
          _keywordFilter = v.trim();
          _currentPage = 1;
        });
      }
    });
  }


  List<WorkAssigneeModel> _assigneesList = [];

  Future<void> _loadAssignees() async {
    try {
      final api = ref.read(workApiServiceProvider);
      final meta = await WorkFilterHelper.loadMetadata(api);
      if (mounted) {
        setState(() {
          _assigneesList = meta.assignees;
          _classesList = meta.classes;
          _teamsList = meta.teams;
        });
      }
    } catch (_) {}
  }

  @override
  void initState() {
    super.initState();
    _loadAssignees();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(workBacklogProvider.notifier).loadBacklog(
            boardId: _selectedBoard == 'All Boards'
                ? 'all'
                : WorkFilterHelper.resolveBoardId(_selectedBoard),
            forceRefresh: true,
          );
      final backlogState = ref.read(workBacklogProvider);
      if (backlogState.selectedEpic != null &&
          backlogState.selectedEpic!.itemNumber.isNotEmpty) {
        setState(() {
          _selectedEpicNumber = backlogState.selectedEpic!.itemNumber;
        });
      }
      if (!_isDrawerClosedByUser &&
          backlogState.stories.isNotEmpty &&
          _activeDrawerItem == null) {
        setState(() {
          _activeDrawerItem = backlogState.stories.first;
        });
      }
    });
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  List<BacklogEpicModel> _getEpics(WorkBacklogState state) {
    return state.epics;
  }

  BacklogEpicModel? _getActiveEpic(
      List<BacklogEpicModel> epics, WorkBacklogState state) {
    final selectedNum = _selectedEpicNumber.trim();
    final activeId = (state.currentEpicId ?? '').trim();
    if (selectedNum.isEmpty && activeId.isEmpty && state.selectedEpic == null) {
      return null;
    }
    if (state.selectedEpic != null) {
      for (final e in epics) {
        if (e.itemNumber == state.selectedEpic!.itemNumber ||
            (e.id.isNotEmpty && e.id == state.selectedEpic!.id)) {
          return e;
        }
      }
      return state.selectedEpic!;
    }
    for (final e in epics) {
      if ((selectedNum.isNotEmpty && e.itemNumber == selectedNum) ||
          (activeId.isNotEmpty &&
              (e.id == activeId ||
                  e.itemNumber.toUpperCase() == activeId.toUpperCase()))) {
        return e;
      }
    }
    return null;
  }

  Color _typeBadgeColor(BuildContext context, String workType) {
    switch (workType.trim().toUpperCase()) {
      case 'EPIC':
        return Theme.of(context).colorScheme.primary;
      case 'STORY':
        return const Color(0xFF8B5CF6);
      case 'BUG':
        return const Color(0xFFEF4444);
      case 'HOMEWORK':
      case 'ASSIGNMENT':
        return const Color(0xFF10B981);
      case 'TASK':
      default:
        return const Color(0xFF3B82F6);
    }
  }

  bool _matchesNonTypeFilters(
    WorkItemModel item, {
    required WorkAllSprintsState allSprintsState,
    required String? currentUserId,
    required String? currentUserName,
    bool includeChildren = false,
  }) {
    if (_priorityFilter != 'All' &&
        item.priority.toUpperCase() != _priorityFilter.toUpperCase()) {
      final hasChild = includeChildren &&
          item.children.any((c) =>
              c.priority.toUpperCase() == _priorityFilter.toUpperCase());
      if (!hasChild) return false;
    }
    if (_categoryFilter != 'All' &&
        item.category.toLowerCase() != _categoryFilter.toLowerCase()) {
      final hasChild = includeChildren &&
          item.children.any((c) =>
              c.category.toLowerCase() == _categoryFilter.toLowerCase());
      if (!hasChild) return false;
    }
    if (_selectedSprint == 'Unassigned Sprints') {
      if (item.sprintId != null && item.sprintId!.isNotEmpty) return false;
    } else if (_selectedSprint != 'All Sprints') {
      final matchSprint = allSprintsState.sprints
          .where((s) =>
              s.displayLabel == _selectedSprint || s.name == _selectedSprint)
          .firstOrNull;
      if (matchSprint != null) {
        final matchDirect = item.sprintId == matchSprint.id;
        final matchChild = includeChildren &&
            item.children.any((c) => c.sprintId == matchSprint.id);
        if (!matchDirect && !matchChild) return false;
      }
    }
    if (_keywordFilter.isNotEmpty) {
      final kw = _keywordFilter.toLowerCase();
      final matchDirect = item.title.toLowerCase().contains(kw) ||
          item.itemNumber.toLowerCase().contains(kw);
      final matchChild = includeChildren &&
          item.children.any((c) =>
              c.title.toLowerCase().contains(kw) ||
              c.itemNumber.toLowerCase().contains(kw));
      if (!matchDirect && !matchChild) return false;
    }
    if (_assigneeFilter == 'Unassigned') {
      if (item.assignees.isNotEmpty) return false;
    } else if (_assigneeFilter == 'Assigned to Me') {
      final authUserData = WorkFilterHelper.resolveCurrentUser(
        ref.read(authProvider).userData,
      );
      if (!WorkFilterHelper.matchesCurrentUser(
        item,
        currentUserId: currentUserId,
        currentUserName: currentUserName,
        authUserData: authUserData,
        includeChildren: includeChildren,
      )) {
        return false;
      }
    } else if (_assigneeFilter != 'All') {
      final matchDirect = item.assignees.any(
          (a) => a.fullName.toLowerCase() == _assigneeFilter.toLowerCase());
      final matchChild = includeChildren &&
          item.children.any((c) => c.assignees.any((a) =>
              a.fullName.toLowerCase() == _assigneeFilter.toLowerCase()));
      if (!matchDirect && !matchChild) return false;
    }
    final matchAdv = WorkFilterHelper.matchesAdvancedFilters(
      item: item,
      roleFilter: _roleFilter,
      departmentFilter: _departmentFilter,
      classFilter: _classFilter,
      sectionFilter: _sectionFilter,
      teamFilter: _teamFilter,
      boardFilter: _selectedBoard,
    );
    final matchChildAdv = includeChildren &&
        item.children.any((c) => WorkFilterHelper.matchesAdvancedFilters(
              item: c,
              roleFilter: _roleFilter,
              departmentFilter: _departmentFilter,
              classFilter: _classFilter,
              sectionFilter: _sectionFilter,
              teamFilter: _teamFilter,
              boardFilter: _selectedBoard,
            ));
    if (!matchAdv && !matchChildAdv) return false;
    if (!WorkFilterHelper.matchesTagFilter(item, _tagFilter,
        includeChildren: includeChildren)) {
      return false;
    }
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final backlogState = ref.watch(workBacklogProvider);
    final allSprintsState = ref.watch(allSprintsProvider);
    ref.watch(workBoardsProvider);
    final authUserData =
        WorkFilterHelper.resolveCurrentUser(ref.watch(authProvider).userData);
    final currentUserId = authUserData?['id']?.toString();
    final currentUserName = authUserData?['full_name']?.toString();
    final epics = _getEpics(backlogState);

    final filteredEpics = epics.where((epic) {
      if (_categoryFilter != 'All' &&
          epic.category.toLowerCase() != _categoryFilter.toLowerCase()) {
        final hasMatchingStories = (epic.itemNumber == _selectedEpicNumber) &&
            backlogState.stories.any((s) =>
                s.category.toLowerCase() == _categoryFilter.toLowerCase());
        if (!hasMatchingStories) return false;
      }
      if (_priorityFilter != 'All' &&
          epic.priority.toUpperCase() != _priorityFilter.toUpperCase()) {
        final hasMatchingStories = (epic.itemNumber == _selectedEpicNumber) &&
            backlogState.stories.any((s) =>
                s.priority.toUpperCase() == _priorityFilter.toUpperCase());
        if (!hasMatchingStories) return false;
      }
      if (_keywordFilter.isNotEmpty) {
        final kw = _keywordFilter.toLowerCase();
        final matchEpic = epic.title.toLowerCase().contains(kw) ||
            epic.itemNumber.toLowerCase().contains(kw);
        final hasMatchingStories = (epic.itemNumber == _selectedEpicNumber) &&
            backlogState.stories.any((s) =>
                s.title.toLowerCase().contains(kw) ||
                s.itemNumber.toLowerCase().contains(kw));
        if (!matchEpic && !hasMatchingStories) return false;
      }
      return true;
    }).toList();

    final effectiveEpics = (_categoryFilter != 'All' ||
            _priorityFilter != 'All' ||
            _keywordFilter.isNotEmpty)
        ? filteredEpics
        : epics;
    final activeEpic = _getActiveEpic(effectiveEpics, backlogState);
    if (effectiveEpics.isEmpty) {
      _selectedEpicNumber = '';
    } else if (!effectiveEpics.any((e) => e.itemNumber == _selectedEpicNumber) &&
        activeEpic != null) {
      _selectedEpicNumber = activeEpic.itemNumber;
    }

    // Collect deduplicated base items for KPI accuracy across all work types
    final baseFlatMap = <String, WorkItemModel>{};
    for (final s in backlogState.stories) {
      if (_matchesNonTypeFilters(
        s,
        allSprintsState: allSprintsState,
        currentUserId: currentUserId,
        currentUserName: currentUserName,
        includeChildren: false,
      )) {
        final key = s.id.isNotEmpty ? s.id : s.itemNumber;
        baseFlatMap[key] = s;
      }
      for (final c in s.children) {
        if (_matchesNonTypeFilters(
          c,
          allSprintsState: allSprintsState,
          currentUserId: currentUserId,
          currentUserName: currentUserName,
          includeChildren: false,
        )) {
          final key = c.id.isNotEmpty ? c.id : c.itemNumber;
          baseFlatMap[key] = c;
        }
      }
    }
    final baseFlatItems = baseFlatMap.values.toList();

    late final List<WorkItemModel> filteredStories;
    if (_typeFilter == 'EPIC') {
      filteredStories = filteredEpics.map((e) => e.toWorkItem()).toList();
    } else if (_typeFilter == 'All') {
      filteredStories = backlogState.stories
          .where((story) => _matchesNonTypeFilters(
                story,
                allSprintsState: allSprintsState,
                currentUserId: currentUserId,
                currentUserName: currentUserName,
                includeChildren: true,
              ))
          .toList();
    } else {
      final targetType = _typeFilter.toUpperCase();
      filteredStories = baseFlatItems
          .where((item) => item.workType.toUpperCase() == targetType)
          .map((item) => item.copyWith(children: const []))
          .toList();
    }

    // Keep right drawer synchronized with active filters instead of displaying stale excluded items
    final visibleKeys = <String>{};
    for (final s in filteredStories) {
      if (s.id.isNotEmpty) visibleKeys.add(s.id);
      if (s.itemNumber.isNotEmpty) visibleKeys.add(s.itemNumber);
      for (final c in s.children) {
        if (c.id.isNotEmpty) visibleKeys.add(c.id);
        if (c.itemNumber.isNotEmpty) visibleKeys.add(c.itemNumber);
      }
    }
    if (_activeDrawerItem != null &&
        !visibleKeys.contains(_activeDrawerItem!.id) &&
        !visibleKeys.contains(_activeDrawerItem!.itemNumber)) {
      _activeDrawerItem =
          (!_isDrawerClosedByUser && filteredStories.isNotEmpty)
              ? filteredStories.first
              : null;
    }

    // If active item not selected and drawer wasn't closed by user, pick first matching item
    if (!_isDrawerClosedByUser &&
        _activeDrawerItem == null &&
        filteredStories.isNotEmpty) {
      _activeDrawerItem = filteredStories.first;
    }

    // Dynamic count of unfiltered stories + child tasks for active epic
    int activeEpicTotalItems = 0;
    for (final s in backlogState.stories) {
      activeEpicTotalItems += 1 + s.children.length;
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Primary Filters Bar (Search Bar always visible, Board, Types, More Filters)
          _buildFilterBar(context, isDark),

          // 2. Inline Collapsible Extra Filters Panel ("More Filters")
          if (_isFilterBarOpen) ...[
            const SizedBox(height: 12),
            _buildShamiitFilterBar(isDark, allSprintsState),
            const SizedBox(height: 16),
          ] else if (_activeFiltersCount > 0) ...[
            const SizedBox(height: 10),
            _buildActiveChipsBar(isDark),
            const SizedBox(height: 12),
          ] else ...[
            const SizedBox(height: 16),
          ],

          // 3. Five Top Dynamic KPI Cards (Total, Epics, Stories, Tasks, Bugs)
          _buildKpiCardsRow(
              isDark, backlogState, effectiveEpics, baseFlatItems),
          const SizedBox(height: 16),

          // 4. Main Content: Left Epics Sidebar (Collapsible) + Center Tree + Right Drawer
          LayoutBuilder(
            builder: (context, rowConstraints) {
              final isDesktopWide = rowConstraints.maxWidth >= 1050;
              final showExpandedEpics = _isEpicsSidebarOpen;

              if (isDesktopWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Left Epics Panel (Collapsible)
                    if (showExpandedEpics) ...[
                      _buildEpicsSidebar(
                          effectiveEpics, isDark, activeEpicTotalItems),
                      const SizedBox(width: 16),
                    ] else ...[
                      _buildCollapsedEpicsSidebar(effectiveEpics, isDark),
                      const SizedBox(width: 12),
                    ],

                    // Center Backlog Tree Table
                    Expanded(
                      child: _buildCenterTreePanel(context, activeEpic,
                          backlogState, filteredStories, isDark),
                    ),

                    // Right Detail Drawer (When item selected)
                    if (_activeDrawerItem != null) ...[
                      const SizedBox(width: 16),
                      WorkItemDetailDrawer(
                        item: _activeDrawerItem,
                        onUpdated: (updated) {
                          setState(() => _activeDrawerItem = updated);
                          ref
                              .read(workBacklogProvider.notifier)
                              .updateItemLocally(updated);
                        },
                        onClose: () => setState(() {
                          _activeDrawerItem = null;
                          _isDrawerClosedByUser = true;
                        }),
                      ),
                    ],
                  ],
                );
              } else {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_isEpicsSidebarOpen) ...[
                      _buildEpicsSidebar(effectiveEpics, isDark,
                          activeEpicTotalItems, double.infinity),
                      const SizedBox(height: 14),
                    ] else ...[
                      _buildCollapsedEpicsHeader(effectiveEpics, isDark),
                      const SizedBox(height: 14),
                    ],
                    _buildCenterTreePanel(context, activeEpic, backlogState,
                        filteredStories, isDark),
                    if (_activeDrawerItem != null) ...[
                      const SizedBox(height: 16),
                      WorkItemDetailDrawer(
                        item: _activeDrawerItem,
                        onUpdated: (updated) {
                          setState(() => _activeDrawerItem = updated);
                          ref
                              .read(workBacklogProvider.notifier)
                              .updateItemLocally(updated);
                        },
                        onClose: () => setState(() {
                          _activeDrawerItem = null;
                          _isDrawerClosedByUser = true;
                        }),
                      ),
                    ],
                  ],
                );
              }
            },
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSearchField(bool isDark) {
    final borderColor =
        isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0);
    return SizedBox(
      width: 240,
      height: 36,
      child: TextField(
        controller: _searchController,
        onChanged: _onKeywordSearchChanged,
        style: TextStyle(
            fontSize: 12.5, color: isDark ? Colors.white : Colors.black),
        decoration: InputDecoration(
          hintText: 'Search epics, stories, #ID...',
          hintStyle: TextStyle(
            fontSize: 12,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
          prefixIcon: const Icon(Icons.search_rounded,
              size: 17, color: Color(0xFF3B82F6)),
          suffixIcon: _keywordFilter.isNotEmpty
              ? InkWell(
                  onTap: () {
                    _searchController.clear();
                    setState(() {
                      _keywordFilter = '';
                      _currentPage = 1;
                    });
                  },
                  child: const Icon(Icons.close_rounded, size: 15),
                )
              : null,
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          filled: true,
          fillColor: isDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC),
          border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: borderColor)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(color: borderColor)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(8),
              borderSide: BorderSide(
                  color: Theme.of(context).colorScheme.primary, width: 1.5)),
        ),
      ),
    );
  }

  Widget _buildFilterBar(BuildContext context, bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final isCompact = constraints.maxWidth < 980;
        final filters = Wrap(
          spacing: 12,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildSearchField(isDark),
            _buildSelector(
                'Board', _selectedBoard, WorkFilterHelper.boardOptions, (v) {
              final newB = v ?? 'All Boards';
              setState(() => _selectedBoard = newB);
              ref.read(workBacklogProvider.notifier).loadBacklog(
                    boardId: newB == 'All Boards'
                        ? 'all'
                        : WorkFilterHelper.resolveBoardId(newB),
                    forceRefresh: true,
                  );
            }, isDark),
            WorkSearchableDropdown(
              label: 'Types',
              value: _typeFilter,
              items: WorkFilterHelper.workTypeOptions,
              compact: false,
              onChanged: (v) {
                setState(() {
                  _typeFilter = v;
                  _currentPage = 1;
                });
              },
            ),
          ],
        );

        final buttons = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            InkWell(
              onTap: () {
                setState(() => _isFilterBarOpen = !_isFilterBarOpen);
              },
              borderRadius: BorderRadius.circular(8),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(
                  color: _isFilterBarOpen || _extraFiltersCount > 0
                      ? Theme.of(context).colorScheme.primary
                      : (isDark ? const Color(0xFF13182C) : Colors.white),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _isFilterBarOpen || _extraFiltersCount > 0
                        ? Theme.of(context).colorScheme.primary
                        : (isDark
                            ? const Color(0xFF1F293D)
                            : const Color(0xFFE2E8F0)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.tune_rounded,
                      size: 16,
                      color: _isFilterBarOpen || _extraFiltersCount > 0
                          ? Colors.white
                          : (isDark ? Colors.white70 : const Color(0xFF475569)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'More Filters',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: _isFilterBarOpen || _extraFiltersCount > 0
                            ? Colors.white
                            : (isDark ? Colors.white : const Color(0xFF334155)),
                      ),
                    ),
                    if (_extraFiltersCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$_extraFiltersCount',
                          style: TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              color: Theme.of(context).colorScheme.primary),
                        ),
                      ),
                    ],
                    const SizedBox(width: 4),
                    Icon(
                      _isFilterBarOpen
                          ? Icons.keyboard_arrow_up_rounded
                          : Icons.keyboard_arrow_down_rounded,
                      size: 16,
                      color: _isFilterBarOpen || _extraFiltersCount > 0
                          ? Colors.white
                          : (isDark ? Colors.white60 : const Color(0xFF64748B)),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 8),
            IconButton(
              onPressed: () {
                WorkApiService.instance.invalidateCache();
                ref
                    .read(workBoardsProvider.notifier)
                    .loadBoards(forceRefresh: true);
                _loadAssignees();
                ref
                    .read(workBacklogProvider.notifier)
                    .loadBacklog(forceRefresh: true);
              },
              tooltip: 'Refresh Backlog',
              icon: const Icon(Icons.refresh_rounded, size: 20),
              color: isDark ? Colors.white70 : const Color(0xFF64748B),
              style: IconButton.styleFrom(
                side: BorderSide(
                  color: isDark
                      ? const Color(0xFF1F293D)
                      : const Color(0xFFE2E8F0),
                ),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        );

        if (isCompact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              filters,
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: buttons,
              ),
            ],
          );
        } else {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(child: filters),
              const SizedBox(width: 12),
              buttons,
            ],
          );
        }
      },
    );
  }

  Widget _buildShamiitFilterBar(
      bool isDark, WorkAllSprintsState allSprintsState) {
    final bgColor = isDark ? const Color(0xFF13182C) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0);
    final sprintOptions = [
      'All Sprints',
      'Unassigned Sprints',
      ...allSprintsState.sprints.map((s) => s.displayLabel),
    ];

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.3 : 0.04),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              // 1. Sprint Scope (Merged 'Unassigned Sprints' from View + Sprints)
              WorkSearchableDropdown(
                label: 'Sprint',
                value: sprintOptions.contains(_selectedSprint)
                    ? _selectedSprint
                    : 'All Sprints',
                items: sprintOptions,
                icon: Icons.directions_run_rounded,
                compact: true,
                onChanged: (v) => setState(() {
                  _selectedSprint = v;
                  _currentPage = 1;
                }),
              ),

              // 2. Priority
              _buildPriorityFilterDropdown(isDark),

              // 3. Assigned To (Unified)
              _buildAssigneeFilterDropdown(isDark),

              // 4. Role Filter
              WorkFilterHelper.buildFilterDropdown(
                label: 'Role',
                value: _roleFilter,
                items: WorkFilterHelper.roleOptions,
                onChanged: (v) {
                  setState(() {
                    _roleFilter = v ?? 'All';
                    if (_roleFilter.toLowerCase() != 'student') {
                      _classFilter = 'All';
                      _sectionFilter = 'All';
                    }
                    _currentPage = 1;
                  });
                },
                isDark: isDark,
                prefixIcon: Icons.badge_outlined,
              ),

              // 5. Department Filter
              WorkFilterHelper.buildFilterDropdown(
                label: 'Department',
                value: _departmentFilter,
                items: WorkFilterHelper.defaultDepartments,
                onChanged: (v) => setState(() {
                  _departmentFilter = v ?? 'All';
                  _currentPage = 1;
                }),
                isDark: isDark,
                prefixIcon: Icons.apartment_rounded,
              ),

              // 6. Team Filter
              WorkFilterHelper.buildFilterDropdown(
                label: 'Team',
                value: _teamFilter,
                items: <String>{
                  'All',
                  ...ref.watch(workTeamsListProvider),
                  ..._teamsList
                }.toList(),
                onChanged: (v) => setState(() {
                  _teamFilter = v ?? 'All';
                  _currentPage = 1;
                }),
                isDark: isDark,
                prefixIcon: Icons.groups_rounded,
                accentColor: Theme.of(context).colorScheme.primary,
              ),

              // 7. Cascaded Class Filter (Visible when Role is Student)
              if (_roleFilter.toLowerCase() == 'student') ...[
                WorkFilterHelper.buildFilterDropdown(
                  label: 'Class',
                  value: _classFilter,
                  items: ['All', ..._classesList.map((c) => c.name)],
                  onChanged: (v) {
                    setState(() {
                      _classFilter = v ?? 'All';
                      _sectionFilter = 'All';
                      _currentPage = 1;
                    });
                  },
                  isDark: isDark,
                  prefixIcon: Icons.school_outlined,
                  accentColor: Theme.of(context).colorScheme.primary,
                ),

                // Cascaded Section Filter (Visible when Class is chosen)
                if (_classFilter != 'All')
                  WorkFilterHelper.buildFilterDropdown(
                    label: 'Section',
                    value: _sectionFilter,
                    items: WorkFilterHelper.getSectionsForClass(
                        _classesList, _classFilter),
                    onChanged: (v) => setState(() {
                      _sectionFilter = v ?? 'All';
                      _currentPage = 1;
                    }),
                    isDark: isDark,
                    prefixIcon: Icons.groups_outlined,
                    accentColor: const Color(0xFF10B981),
                  ),
              ],

              // 8. Area
              _buildDevOpsFilterDropdown(
                label: 'Area',
                value: _categoryFilter,
                items: WorkFilterHelper.areaOptions,
                onChanged: (v) => setState(() {
                  _categoryFilter = v!;
                  _currentPage = 1;
                }),
                isDark: isDark,
              ),

              // 9. Tag Filter
              WorkSearchableDropdown(
                label: 'Tag',
                value: _tagFilter,
                items: WorkFilterHelper.collectTagOptions(
                  ref.watch(workBacklogProvider).stories,
                  selectedTag: _tagFilter,
                ),
                icon: Icons.local_offer_outlined,
                compact: true,
                onChanged: (v) => setState(() {
                  _tagFilter = v;
                  _currentPage = 1;
                }),
              ),

              // Clear all
              if (_activeFiltersCount > 0)
                InkWell(
                  onTap: _clearAllFilters,
                  borderRadius: BorderRadius.circular(6),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: BoxDecoration(
                      color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                          color:
                              const Color(0xFFEF4444).withValues(alpha: 0.3)),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.filter_alt_off_rounded,
                            size: 14, color: Color(0xFFEF4444)),
                        SizedBox(width: 4),
                        Text(
                          'Clear all',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFEF4444)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),

          // Active Filter Chips Tray
          if (_activeFiltersCount > 0) ...[
            const SizedBox(height: 10),
            _buildActiveChipsBar(isDark),
          ],
        ],
      ),
    );
  }

  Widget _buildActiveChipsBar(bool isDark) {
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Text(
          'Active filters:',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
        ),
        if ((ref.read(workBacklogProvider).currentEpicId ?? '').isNotEmpty)
          _buildActiveFilterChip(
              'Epic: ${ref.read(workBacklogProvider).selectedEpic?.itemNumber ?? (_selectedEpicNumber.isNotEmpty ? _selectedEpicNumber : ref.read(workBacklogProvider).currentEpicId!)}',
              () {
                setState(() {
                  _selectedEpicNumber = '';
                  _currentPage = 1;
                });
                ref.read(workBacklogProvider.notifier).loadBacklog(
                      boardId: _selectedBoard == 'All Boards'
                          ? 'all'
                          : WorkFilterHelper.resolveBoardId(_selectedBoard),
                      clearEpic: true,
                      forceRefresh: true,
                    );
              },
              isDark),
        if (_keywordFilter.isNotEmpty)
          _buildActiveFilterChip('Keyword: "$_keywordFilter"', () {
            _searchController.clear();
            setState(() {
              _keywordFilter = '';
              _currentPage = 1;
            });
          }, isDark),
        if (_typeFilter != 'All')
          _buildActiveFilterChip(
              'Type: $_typeFilter',
              () => setState(() {
                    _typeFilter = 'All';
                    _currentPage = 1;
                  }),
              isDark),
        if (_tagFilter != 'All')
          _buildActiveFilterChip(
              'Tag: $_tagFilter',
              () => setState(() {
                    _tagFilter = 'All';
                    _currentPage = 1;
                  }),
              isDark),
        if (_selectedSprint != 'All Sprints')
          _buildActiveFilterChip(
              'Sprint: $_selectedSprint',
              () => setState(() {
                    _selectedSprint = 'All Sprints';
                    _currentPage = 1;
                  }),
              isDark),
        if (_priorityFilter != 'All')
          _buildActiveFilterChip(
              'Priority: $_priorityFilter',
              () => setState(() {
                    _priorityFilter = 'All';
                    _currentPage = 1;
                  }),
              isDark),
        if (_assigneeFilter != 'All')
          _buildActiveFilterChip(
              'Assigned: $_assigneeFilter',
              () => setState(() {
                    _assigneeFilter = 'All';
                    _currentPage = 1;
                  }),
              isDark),
        if (_roleFilter != 'All')
          _buildActiveFilterChip('Role: $_roleFilter', () {
            setState(() {
              _roleFilter = 'All';
              _classFilter = 'All';
              _sectionFilter = 'All';
              _currentPage = 1;
            });
          }, isDark),
        if (_departmentFilter != 'All')
          _buildActiveFilterChip('Dept: $_departmentFilter', () {
            setState(() {
              _departmentFilter = 'All';
              _currentPage = 1;
            });
          }, isDark),
        if (_teamFilter != 'All')
          _buildActiveFilterChip('Team: $_teamFilter', () {
            setState(() {
              _teamFilter = 'All';
              _currentPage = 1;
            });
          }, isDark),
        if (_classFilter != 'All')
          _buildActiveFilterChip('Class: $_classFilter', () {
            setState(() {
              _classFilter = 'All';
              _sectionFilter = 'All';
              _currentPage = 1;
            });
          }, isDark),
        if (_sectionFilter != 'All')
          _buildActiveFilterChip('Section: $_sectionFilter', () {
            setState(() {
              _sectionFilter = 'All';
              _currentPage = 1;
            });
          }, isDark),
        if (_categoryFilter != 'All')
          _buildActiveFilterChip(
              'Area: $_categoryFilter',
              () => setState(() {
                    _categoryFilter = 'All';
                    _currentPage = 1;
                  }),
              isDark),
        if (!_isFilterBarOpen && _activeFiltersCount > 0)
          TextButton(
            onPressed: _clearAllFilters,
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              minimumSize: Size.zero,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            child: const Text('Clear all',
                style: TextStyle(
                    fontSize: 11,
                    color: Color(0xFFEF4444),
                    fontWeight: FontWeight.w700)),
          ),
      ],
    );
  }

  Widget _buildDevOpsFilterDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    required bool isDark,
  }) {
    return WorkSearchableDropdown(
      label: label,
      value: value,
      items: items,
      compact: true,
      onChanged: (v) => onChanged(v),
    );
  }

  Widget _buildAssigneeFilterDropdown(bool isDark) {
    final allAssigneeNames = [
      'All',
      'Assigned to Me',
      'Unassigned',
      ..._assigneesList.map((a) => a.fullName).toSet(),
    ];

    return WorkSearchableDropdown(
      label: 'Assigned to',
      value: _assigneeFilter,
      items: allAssigneeNames,
      icon: Icons.person_outline,
      compact: true,
      onChanged: (v) => setState(() {
        _assigneeFilter = v;
        _currentPage = 1;
      }),
    );
  }

  Widget _buildPriorityFilterDropdown(bool isDark) {
    const priorities = ['All', 'CRITICAL', 'HIGH', 'MEDIUM', 'LOW'];

    return WorkSearchableDropdown(
      label: 'Priority',
      value: _priorityFilter,
      items: priorities,
      compact: true,
      itemColors: const {
        'CRITICAL': Color(0xFFEF4444),
        'HIGH': Color(0xFFF59E0B),
        'MEDIUM': Color(0xFF3B82F6),
        'LOW': Color(0xFF10B981),
      },
      onChanged: (v) => setState(() {
        _priorityFilter = v;
        _currentPage = 1;
      }),
    );
  }

  Widget _buildActiveFilterChip(
      String label, VoidCallback onRemove, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Theme.of(context).colorScheme.primary,
            ),
          ),
          const SizedBox(width: 4),
          InkWell(
            onTap: onRemove,
            child: Icon(Icons.close_rounded,
                size: 13, color: Theme.of(context).colorScheme.primary),
          ),
        ],
      ),
    );
  }

  Widget _buildSelector(
    String label,
    String value,
    List<String> items,
    ValueChanged<String?> onChanged,
    bool isDark,
  ) {
    return WorkSearchableDropdown(
      label: label,
      value: value,
      items: items,
      compact: false,
      onChanged: (v) => onChanged(v),
    );
  }

  Widget _buildKpiCardsRow(
    bool isDark,
    WorkBacklogState backlogState,
    List<BacklogEpicModel> epics,
    List<WorkItemModel> baseFlatItems,
  ) {
    final kpis = backlogState.kpis;
    final hasNonTypeFilters =
        _extraFiltersCount > 0 || _keywordFilter.trim().isNotEmpty;

    final computedStories = baseFlatItems
        .where((i) => i.workType.toUpperCase() == 'STORY')
        .length;
    final computedTasks = baseFlatItems
        .where((i) => i.workType.toUpperCase() == 'TASK')
        .length;
    final computedBugs = baseFlatItems
        .where((i) => i.workType.toUpperCase() == 'BUG')
        .length;
    final computedTotal = baseFlatItems.length + epics.length;

    final useServerKpis = !hasNonTypeFilters &&
        kpis['stories'] != null &&
        kpis['tasks'] != null &&
        kpis['bugs'] != null;

    final totalBacklog = useServerKpis
        ? (kpis['total_backlog']?.toString() ?? '$computedTotal')
        : '$computedTotal';

    final epicsCount = useServerKpis && kpis['epics'] != null
        ? kpis['epics'].toString()
        : '${epics.length}';

    final storiesCount =
        useServerKpis ? kpis['stories'].toString() : '$computedStories';

    final tasksCount =
        useServerKpis ? kpis['tasks'].toString() : '$computedTasks';

    final bugsCount =
        useServerKpis ? kpis['bugs'].toString() : '$computedBugs';

    final cards = [
      _buildKpiCard(
        'Total Backlog Items',
        totalBacklog,
        icon: Icons.layers_outlined,
        color: Theme.of(context).colorScheme.primary,
        isSelected: _typeFilter == 'All',
        onTap: () {
          final hadEpic =
              (ref.read(workBacklogProvider).currentEpicId ?? '').isNotEmpty;
          setState(() {
            _typeFilter = 'All';
            _selectedEpicNumber = '';
            _currentPage = 1;
          });
          if (hadEpic) {
            ref.read(workBacklogProvider.notifier).loadBacklog(
                  boardId: _selectedBoard == 'All Boards'
                      ? 'all'
                      : WorkFilterHelper.resolveBoardId(_selectedBoard),
                  clearEpic: true,
                  forceRefresh: true,
                );
          }
        },
        isDark: isDark,
      ),
      _buildKpiCard(
        'Epics',
        epicsCount,
        icon: Icons.military_tech_outlined,
        color: const Color(0xFF8B5CF6),
        isSelected: _typeFilter == 'EPIC',
        onTap: () => setState(() {
          if (_typeFilter == 'EPIC') {
            _typeFilter = 'All';
          } else {
            _isEpicsSidebarOpen = true;
            _typeFilter = 'EPIC';
          }
          _currentPage = 1;
        }),
        isDark: isDark,
      ),
      _buildKpiCard(
        'Stories',
        storiesCount,
        icon: Icons.auto_stories_outlined,
        color: const Color(0xFF3B82F6),
        isSelected: _typeFilter == 'STORY',
        onTap: () => setState(() {
          _typeFilter = _typeFilter == 'STORY' ? 'All' : 'STORY';
          _currentPage = 1;
        }),
        isDark: isDark,
      ),
      _buildKpiCard(
        'Tasks',
        tasksCount,
        icon: Icons.assignment_outlined,
        color: const Color(0xFF0EA5E9),
        isSelected: _typeFilter == 'TASK',
        onTap: () => setState(() {
          _typeFilter = _typeFilter == 'TASK' ? 'All' : 'TASK';
          _currentPage = 1;
        }),
        isDark: isDark,
      ),
      _buildKpiCard(
        'Bugs',
        bugsCount,
        icon: Icons.bug_report_outlined,
        color: const Color(0xFFEF4444),
        isSelected: _typeFilter == 'BUG',
        onTap: () => setState(() {
          _typeFilter = _typeFilter == 'BUG' ? 'All' : 'BUG';
          _currentPage = 1;
        }),
        isDark: isDark,
      ),
    ];

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 980) {
          return Row(
            children: cards.asMap().entries.map((entry) {
              final idx = entry.key;
              return Expanded(
                child: Padding(
                  padding:
                      EdgeInsets.only(right: idx == cards.length - 1 ? 0 : 12),
                  child: entry.value,
                ),
              );
            }).toList(),
          );
        } else if (constraints.maxWidth >= 550) {
          return Column(
            children: [
              Row(
                children: [
                  Expanded(child: cards[0]),
                  const SizedBox(width: 10),
                  Expanded(child: cards[1]),
                  const SizedBox(width: 10),
                  Expanded(child: cards[2]),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(child: cards[3]),
                  const SizedBox(width: 10),
                  Expanded(child: cards[4]),
                ],
              ),
            ],
          );
        } else {
          return Column(
            children: [
              Row(children: [
                Expanded(child: cards[0]),
                const SizedBox(width: 8),
                Expanded(child: cards[1])
              ]),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: cards[2]),
                const SizedBox(width: 8),
                Expanded(child: cards[3])
              ]),
              const SizedBox(height: 8),
              cards[4],
            ],
          );
        }
      },
    );
  }

  Widget _buildKpiCard(
    String title,
    String value, {
    required IconData icon,
    required Color color,
    required VoidCallback onTap,
    bool isSelected = false,
    required bool isDark,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isDark
              ? (isSelected
                  ? color.withValues(alpha: 0.15)
                  : const Color(0xFF13182C))
              : (isSelected ? color.withValues(alpha: 0.08) : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? color
                : (isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1.0,
          ),
          boxShadow: isSelected
              ? [
                  BoxShadow(
                    color: color.withValues(alpha: 0.12),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  )
                ]
              : null,
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Icon(icon, size: 16, color: color),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                      fontWeight: FontWeight.w500,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              value,
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEpicsSidebar(List<BacklogEpicModel> epics, bool isDark,
      [int? activeEpicCount, double? customWidth]) {
    return Container(
      width: customWidth ?? 260,
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Epics (${epics.length})',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const WorkAssignmentRulesInfoButton(compact: true),
                const SizedBox(width: 6),
                Tooltip(
                  message: 'Create New Epic',
                  child: InkWell(
                    onTap: () => _handleCreateItem(type: 'EPIC'),
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 3),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.add,
                              size: 13,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 2),
                          Text('New',
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color:
                                      Theme.of(context).colorScheme.primary)),
                        ],
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                InkWell(
                  onTap: () => setState(() => _isEpicsSidebarOpen = false),
                  child: Tooltip(
                    message: 'Collapse Epics',
                    child: Icon(Icons.chevron_left_rounded,
                        size: 18,
                        color:
                            isDark ? Colors.white70 : const Color(0xFF64748B)),
                  ),
                ),
              ],
            ),
          ),
          Divider(
              color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
              height: 1),
          if (epics.isEmpty)
            Padding(
              padding: const EdgeInsets.all(16),
              child: Text(
                'No Epics found. Click + New to create an Epic.',
                style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
              ),
            )
          else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: epics.length,
            separatorBuilder: (_, __) => Divider(
              color: isDark
                  ? const Color(0xFF1F293D).withValues(alpha: 0.5)
                  : const Color(0xFFF1F5F9),
              height: 1,
            ),
            itemBuilder: (context, idx) {
              final epic = epics[idx];
              final num = epic.itemNumber;
              final title = epic.title;
              final activeEpicId = ref.read(workBacklogProvider).currentEpicId;
              final isSelected =
                  (activeEpicId != null &&
                      (epic.id == activeEpicId ||
                          num.toUpperCase() == activeEpicId.toUpperCase())) ||
                  (_selectedEpicNumber.isNotEmpty && num == _selectedEpicNumber);
              final count = epic.count;

              return InkWell(
                onTap: () {
                  if (isSelected) {
                    setState(() {
                      _selectedEpicNumber = '';
                      _currentPage = 1;
                      _selectedItemIds.clear();
                    });
                    ref.read(workBacklogProvider.notifier).loadBacklog(
                          boardId: _selectedBoard == 'All Boards'
                              ? 'all'
                              : WorkFilterHelper.resolveBoardId(_selectedBoard),
                          clearEpic: true,
                          forceRefresh: true,
                        );
                  } else {
                    setState(() {
                      _selectedEpicNumber = num;
                      _currentPage = 1;
                      _selectedItemIds.clear();
                    });
                    ref.read(workBacklogProvider.notifier).selectEpic(epic);
                    ref.read(workBacklogProvider.notifier).loadBacklog(
                          boardId: _selectedBoard == 'All Boards'
                              ? 'all'
                              : WorkFilterHelper.resolveBoardId(_selectedBoard),
                          epicId: epic.id.isNotEmpty ? epic.id : num,
                          forceRefresh: true,
                        );
                  }
                },
                child: Container(
                  color: isSelected
                      ? (isDark
                          ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                          : const Color(0xFFEFF6FF))
                      : Colors.transparent,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      Icon(
                        Icons.military_tech_outlined,
                        size: 15,
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : const Color(0xFF8B5CF6),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                            ),
                            children: [
                              TextSpan(
                                text: '$num ',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : (isDark
                                          ? Colors.white70
                                          : const Color(0xFF475569)),
                                ),
                              ),
                              TextSpan(
                                text: title,
                                style: TextStyle(
                                  fontWeight: isSelected
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1.5),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : (isDark
                                  ? const Color(0xFF1F293D)
                                  : const Color(0xFFF1F5F9)),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: isSelected
                                ? Colors.white
                                : (isDark
                                    ? Colors.white70
                                    : const Color(0xFF64748B)),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _openEditEpicDialog(epic),
                        borderRadius: BorderRadius.circular(4),
                        child: Tooltip(
                          message: 'Edit Epic Information',
                          child: Padding(
                            padding: const EdgeInsets.all(2),
                            child: Icon(
                              Icons.edit_outlined,
                              size: 13,
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : (isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B)),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 2),
                      PopupMenuButton<String>(
                        tooltip: 'Epic Options',
                        icon: Icon(
                          Icons.more_vert,
                          size: 14,
                          color: isSelected
                              ? Theme.of(context).colorScheme.primary
                              : const Color(0xFF94A3B8),
                        ),
                        color: isDark ? const Color(0xFF13182C) : Colors.white,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(minWidth: 160),
                        onSelected: (val) {
                          if (val == 'EDIT') {
                            _openEditEpicDialog(epic);
                          } else if (val == 'DRAWER') {
                            setState(() {
                              _activeDrawerItem = epic.toWorkItem();
                              _isDrawerClosedByUser = false;
                            });
                          } else if (val == 'ADD_STORY') {
                            _handleCreateItem(
                                type: 'STORY',
                                parentId: epic.id.isNotEmpty
                                    ? epic.id
                                    : epic.itemNumber);
                          } else if (val == 'DELETE') {
                            _confirmDeleteEpic(epic);
                          }
                        },
                        itemBuilder: (ctx) => [
                          const PopupMenuItem(
                            value: 'EDIT',
                            child: Row(
                              children: [
                                Icon(Icons.edit_outlined,
                                    size: 15, color: Color(0xFF8B5CF6)),
                                SizedBox(width: 8),
                                Text('Edit Epic Info',
                                    style: TextStyle(fontSize: 12.5)),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'DRAWER',
                            child: Row(
                              children: [
                                Icon(Icons.open_in_new_rounded,
                                    size: 15,
                                    color:
                                        Theme.of(context).colorScheme.primary),
                                const SizedBox(width: 8),
                                const Text('View Details in Drawer',
                                    style: TextStyle(fontSize: 12.5)),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'ADD_STORY',
                            child: Row(
                              children: [
                                Icon(Icons.add_rounded,
                                    size: 15, color: Color(0xFF10B981)),
                                SizedBox(width: 8),
                                Text('Add Story under Epic',
                                    style: TextStyle(fontSize: 12.5)),
                              ],
                            ),
                          ),
                          const PopupMenuItem(
                            value: 'DELETE',
                            child: Row(
                              children: [
                                Icon(Icons.delete_outline_rounded,
                                    size: 15, color: Color(0xFFEF4444)),
                                SizedBox(width: 8),
                                Text('Delete Epic',
                                    style: TextStyle(
                                        fontSize: 12.5,
                                        color: Color(0xFFEF4444))),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedEpicsSidebar(
      List<BacklogEpicModel> epics, bool isDark) {
    return Container(
      width: 44,
      padding: const EdgeInsets.symmetric(vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          IconButton(
            icon: const Icon(Icons.chevron_right_rounded, size: 20),
            color: Theme.of(context).colorScheme.primary,
            tooltip: 'Expand Epics',
            onPressed: () => setState(() => _isEpicsSidebarOpen = true),
          ),
          const SizedBox(height: 12),
          RotatedBox(
            quarterTurns: 3,
            child: Text(
              'EPICS (${epics.length})',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color:
                    isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                letterSpacing: 0.8,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedEpicsHeader(List<BacklogEpicModel> epics, bool isDark) {
    return InkWell(
      onTap: () => setState(() => _isEpicsSidebarOpen = true),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF13182C) : Colors.white,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color:
                  isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.military_tech_outlined,
                size: 16, color: Color(0xFF8B5CF6)),
            const SizedBox(width: 8),
            Text(
              'Epics (${epics.length})',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(width: 6),
            Icon(Icons.keyboard_arrow_down_rounded,
                size: 18, color: Theme.of(context).colorScheme.primary),
          ],
        ),
      ),
    );
  }

  List<WorkItemModel> _filterChildren(WorkItemModel story) {
    if (_activeFiltersCount == 0) return story.children;
    return story.children.where((child) {
      if (_typeFilter != 'All' && _typeFilter != 'EPIC') {
        if (child.workType.toUpperCase() != _typeFilter.toUpperCase())
          return false;
      }
      if (_priorityFilter != 'All') {
        if (child.priority.toUpperCase() != _priorityFilter.toUpperCase())
          return false;
      }
      if (_keywordFilter.isNotEmpty) {
        final kw = _keywordFilter.toLowerCase();
        final match = child.title.toLowerCase().contains(kw) ||
            child.itemNumber.toLowerCase().contains(kw);
        if (!match) return false;
      }
      if (_assigneeFilter == 'Unassigned') {
        if (child.assignees.isNotEmpty) return false;
      } else if (_assigneeFilter == 'Assigned to Me') {
        final authUserData = WorkFilterHelper.resolveCurrentUser(
          ref.read(authProvider).userData,
        );
        if (!WorkFilterHelper.matchesCurrentUser(
          child,
          currentUserId: authUserData?['id']?.toString(),
          currentUserName: authUserData?['full_name']?.toString(),
          authUserData: authUserData,
          includeChildren: true,
        )) {
          return false;
        }
      } else if (_assigneeFilter != 'All') {
        final match = child.assignees.any(
            (a) => a.fullName.toLowerCase() == _assigneeFilter.toLowerCase());
        if (!match) return false;
      }
      if (!WorkFilterHelper.matchesAdvancedFilters(
        item: child,
        roleFilter: _roleFilter,
        departmentFilter: _departmentFilter,
        classFilter: _classFilter,
        sectionFilter: _sectionFilter,
        teamFilter: _teamFilter,
        boardFilter: _selectedBoard,
      )) {
        return false;
      }

      return true;
    }).toList();
  }

  Widget _buildCenterTreePanel(
    BuildContext context,
    BacklogEpicModel? activeEpic,
    WorkBacklogState backlogState,
    List<WorkItemModel> filteredStories,
    bool isDark,
  ) {
    final isEpicMode = _typeFilter.toUpperCase() == 'EPIC';
    // Dynamic calculation of matching visible items
    int totalVisibleItems = 0;
    if (isEpicMode) {
      totalVisibleItems = filteredStories.length;
    } else if (_typeFilter == 'All') {
      for (final s in filteredStories) {
        final matchingChildren = _filterChildren(s);
        totalVisibleItems += 1 + matchingChildren.length;
      }
    } else {
      totalVisibleItems = filteredStories.length;
    }
    final calculatedActiveEpicTotal = backlogState.stories
        .fold<int>(0, (sum, s) => sum + 1 + s.children.length);
    final effectiveTotal = isEpicMode
        ? filteredStories.length
        : (_activeFiltersCount > 0
            ? totalVisibleItems
            : (calculatedActiveEpicTotal > 0
                ? calculatedActiveEpicTotal
                : (activeEpic != null && activeEpic.count > 0
                    ? activeEpic.count
                    : totalVisibleItems)));

    final totalStories = filteredStories.length;
    final totalPages = (totalStories / _pageSize).ceil().clamp(1, 9999);
    final currentPage = _currentPage.clamp(1, totalPages);
    final startIndex = totalStories == 0 ? 0 : (currentPage - 1) * _pageSize;
    final endIndex = (startIndex + _pageSize).clamp(0, totalStories);
    final pagedStories = totalStories == 0
        ? <WorkItemModel>[]
        : filteredStories.sublist(startIndex, endIndex);

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Active Epic Banner
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Responsive Active Epic Banner
                LayoutBuilder(
                  builder: (context, bannerConstraints) {
                    final actionButtons = Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (activeEpic != null && !isEpicMode) ...[
                          OutlinedButton.icon(
                            onPressed: () => _openEditEpicDialog(activeEpic),
                            icon: const Icon(Icons.edit_outlined, size: 13),
                            label: const Text('Edit Epic',
                                style: TextStyle(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: const Color(0xFF8B5CF6),
                              side: BorderSide(
                                  color: const Color(0xFF8B5CF6)
                                      .withValues(alpha: 0.5)),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6)),
                            ),
                          ),
                          Tooltip(
                            message: 'Open Epic in Detail Drawer',
                            child: InkWell(
                              onTap: () {
                                setState(() {
                                  _activeDrawerItem = activeEpic.toWorkItem();
                                  _isDrawerClosedByUser = false;
                                });
                              },
                              borderRadius: BorderRadius.circular(6),
                              child: Container(
                                padding: const EdgeInsets.all(5),
                                decoration: BoxDecoration(
                                  border: Border.all(
                                      color: isDark
                                          ? const Color(0xFF1F293D)
                                          : const Color(0xFFE2E8F0)),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Icon(Icons.open_in_new_rounded,
                                    size: 14,
                                    color: isDark
                                        ? Colors.white70
                                        : const Color(0xFF64748B)),
                              ),
                            ),
                          ),
                        ],
                        const Icon(Icons.keyboard_arrow_up_rounded,
                            size: 20, color: Color(0xFF64748B)),
                      ],
                    );

                    final bannerHeading = isEpicMode
                        ? 'All Matching Epics'
                        : (activeEpic != null
                            ? '${activeEpic.itemNumber}  ${activeEpic.title}'
                            : 'All Backlog Items');

                    final titleInfo = Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.military_tech_outlined,
                                size: 20, color: Color(0xFF8B5CF6)),
                            const SizedBox(width: 8),
                            Flexible(
                              fit: FlexFit.loose,
                              child: Text(
                                bannerHeading,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 15,
                                  fontWeight: FontWeight.w700,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A),
                                ),
                              ),
                            ),
                          ],
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFEFF6FF),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Text(
                            '$effectiveTotal work items',
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                          ),
                        ),
                        if (!isEpicMode && activeEpic != null)
                          InkWell(
                            onTap: () {
                              setState(() {
                                _selectedEpicNumber = '';
                                _currentPage = 1;
                                _selectedItemIds.clear();
                              });
                              ref.read(workBacklogProvider.notifier).loadBacklog(
                                    boardId: _selectedBoard == 'All Boards'
                                        ? 'all'
                                        : WorkFilterHelper.resolveBoardId(
                                            _selectedBoard),
                                    clearEpic: true,
                                    forceRefresh: true,
                                  );
                            },
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF64748B)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.close_rounded,
                                      size: 12, color: Color(0xFF475569)),
                                  SizedBox(width: 3),
                                  Text(
                                    'Show All Backlog',
                                    style: TextStyle(
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w600,
                                      color: Color(0xFF475569),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    );

                    return Wrap(
                      spacing: 12,
                      runSpacing: 8,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        titleInfo,
                        actionButtons,
                      ],
                    );
                  },
                ),
                if (!isEpicMode &&
                    activeEpic != null &&
                    activeEpic.description.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    activeEpic.description,
                    style: TextStyle(
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ],
                const SizedBox(height: 14),

                // Responsive Actions Toolbar (Add, Reorder, Bulk Actions — Search stays in primary bar above)
                Align(
                  alignment: Alignment.centerRight,
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _buildAddWorkItemButton(activeEpic),
                      const WorkAssignmentRulesInfoButton(
                        label: 'Rules',
                        compact: true,
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _openReorderBacklogDialog(filteredStories),
                        icon: const Icon(Icons.swap_vert_rounded,
                            size: 14, color: Color(0xFF64748B)),
                        label: Text(
                          'Reorder',
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569)),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          side: BorderSide(
                              color: isDark
                                  ? const Color(0xFF1F293D)
                                  : const Color(0xFFE2E8F0)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _openBulkActionsDialog(filteredStories),
                        icon: const Icon(Icons.checklist_rounded,
                            size: 14, color: Color(0xFF64748B)),
                        label: Text(
                          _selectedItemIds.isNotEmpty
                              ? 'Bulk Actions (${_selectedItemIds.length})'
                              : 'Bulk Actions',
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? Colors.white70
                                  : const Color(0xFF475569)),
                        ),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          side: BorderSide(
                              color: isDark
                                  ? const Color(0xFF1F293D)
                                  : const Color(0xFFE2E8F0)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ],
                  ),
                ),

                // Active Multiselect Floating Action Bar
                if (_selectedItemIds.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  _buildMultiselectActionBar(filteredStories, isDark),
                ],
              ],
            ),
          ),

          Divider(
              color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
              height: 1),

          // Tree Table (Wrapped in Horizontal Scroll to guarantee ZERO RenderFlex overflow)
          LayoutBuilder(
            builder: (context, constraints) {
              const minWidth = 920.0;
              final targetWidth = constraints.maxWidth < minWidth
                  ? minWidth
                  : constraints.maxWidth;
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: SizedBox(
                  width: targetWidth,
                  child: _buildBacklogTree(context, backlogState, pagedStories,
                      filteredStories, isDark),
                ),
              );
            },
          ),

          Divider(
              color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
              height: 1),

          // Interactive Better Pagination Footer
          _buildPaginationFooter(
            totalStories: totalStories,
            effectiveTotal: effectiveTotal,
            epicNumber: isEpicMode
                ? 'Epics'
                : (activeEpic?.itemNumber ?? 'Backlog'),
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildMultiselectActionBar(
      List<WorkItemModel> allStories, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: const Color(0xFF93C5FD)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.primary,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '${_selectedItemIds.length}',
                  style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: Colors.white),
                ),
              ),
              const SizedBox(width: 8),
              const Text(
                'items selected',
                style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF1E3A8A)),
              ),
              const SizedBox(width: 8),
              InkWell(
                onTap: () => setState(() => _selectedItemIds.clear()),
                child: Text(
                  'Clear selection',
                  style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary,
                      decoration: TextDecoration.underline),
                ),
              ),
            ],
          ),
          OutlinedButton.icon(
            onPressed: () =>
                _openBulkMoveSprintDialog(_selectedItemIds.toList()),
            icon: Icon(Icons.arrow_forward_rounded,
                size: 14, color: Theme.of(context).colorScheme.primary),
            label: const Text('Move to Sprint',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF1E3A8A))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFBFDBFE)),
              backgroundColor: Colors.white,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () =>
                _openBulkChangeStatusDialog(_selectedItemIds.toList()),
            icon: Icon(Icons.sync_alt_rounded,
                size: 14, color: Theme.of(context).colorScheme.primary),
            label: const Text('Change Status',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF1E3A8A))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFBFDBFE)),
              backgroundColor: Colors.white,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () =>
                _openBulkChangePriorityDialog(_selectedItemIds.toList()),
            icon: Icon(Icons.priority_high_rounded,
                size: 14, color: Theme.of(context).colorScheme.primary),
            label: const Text('Change Priority',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF1E3A8A))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFBFDBFE)),
              backgroundColor: Colors.white,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => _openBulkAssignDialog(_selectedItemIds.toList()),
            icon: Icon(Icons.person_outline_rounded,
                size: 14, color: Theme.of(context).colorScheme.primary),
            label: const Text('Assign',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF1E3A8A))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFBFDBFE)),
              backgroundColor: Colors.white,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => _openBulkTagTeamDialog(_selectedItemIds.toList()),
            icon: Icon(Icons.groups_rounded,
                size: 14, color: Theme.of(context).colorScheme.primary),
            label: const Text('Tag Team',
                style: TextStyle(fontSize: 11.5, color: Color(0xFF4338CA))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFC7D2FE)),
              backgroundColor: Colors.white,
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => _confirmBulkDelete(_selectedItemIds.toList()),
            icon: const Icon(Icons.delete_outline_rounded,
                size: 14, color: Color(0xFFEF4444)),
            label: const Text('Delete',
                style: TextStyle(fontSize: 11.5, color: Color(0xFFEF4444))),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              side: const BorderSide(color: Color(0xFFFECACA)),
              backgroundColor: Colors.white,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter({
    required int totalStories,
    required int effectiveTotal,
    required String epicNumber,
    required bool isDark,
  }) {
    final currentPage = _currentPage.clamp(
      1,
      (totalStories / _pageSize).ceil().clamp(1, 9999),
    );
    final currentCount = totalStories == 0
        ? 0
        : (currentPage * _pageSize).clamp(0, totalStories) -
            ((currentPage - 1) * _pageSize);
    return AppPaginationBar(
      currentPage: currentPage,
      totalItems: totalStories,
      pageSize: _pageSize,
      currentItemCount: currentCount,
      pageSizes: const [5, 10, 20, 50, 100],
      itemLabel: 'stories ($effectiveTotal items under $epicNumber)',
      showContainer: false,
      onPageChanged: (p) => setState(() => _currentPage = p),
      onPageSizeChanged: (val) => setState(() {
        _pageSize = val;
        _currentPage = 1;
      }),
    );
  }

  Widget _buildAddWorkItemButton([BacklogEpicModel? activeEpic]) {
    final defaultType = _typeFilter != 'All' ? _typeFilter : 'STORY';
    final pId = activeEpic != null
        ? (activeEpic.id.isNotEmpty ? activeEpic.id : activeEpic.itemNumber)
        : null;
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary,
        borderRadius: BorderRadius.circular(8),
        boxShadow: [
          BoxShadow(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.28),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: () => _handleCreateItem(type: defaultType, parentId: pId),
              borderRadius:
                  const BorderRadius.horizontal(left: Radius.circular(8)),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.add_rounded,
                        size: 16, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(
                      _typeFilter != 'All'
                          ? 'Add $defaultType'
                          : 'Add Work Item',
                      style: const TextStyle(
                          fontSize: 12.5,
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.2),
                    ),
                  ],
                ),
              ),
            ),
          ),
          Container(
            width: 1,
            height: 20,
            color: Colors.white.withValues(alpha: 0.25),
          ),
          Material(
            color: Colors.transparent,
            child: PopupMenuButton<String>(
              tooltip: 'Select Work Item Type',
              color: isDark ? const Color(0xFF13182C) : Colors.white,
              elevation: 8,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(10),
                side: BorderSide(
                    color: isDark
                        ? const Color(0xFF1E293D)
                        : const Color(0xFFE2E8F0)),
              ),
              offset: const Offset(0, 38),
              icon: const Icon(Icons.keyboard_arrow_down_rounded,
                  color: Colors.white, size: 18),
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                  style: IconButton.styleFrom(minimumSize: const Size(28, 28), fixedSize: const Size(28, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              onSelected: (t) => _handleCreateItem(type: t, parentId: pId),
              itemBuilder: (context) => [
                _buildWorkTypePopupItem('STORY', 'User Story',
                    Icons.bookmark_rounded, const Color(0xFF8B5CF6), isDark),
                _buildWorkTypePopupItem(
                    'TASK',
                    'Task',
                    Icons.check_circle_outline_rounded,
                    const Color(0xFF3B82F6),
                    isDark),
                _buildWorkTypePopupItem('BUG', 'Bug', Icons.bug_report_rounded,
                    const Color(0xFFEF4444), isDark),
                _buildWorkTypePopupItem(
                    'EPIC',
                    'Epic',
                    Icons.military_tech_rounded,
                    Theme.of(context).colorScheme.primary,
                    isDark),
                if (!ApiService.isPlatformMode) ...[
                  _buildWorkTypePopupItem('HOMEWORK', 'Homework',
                      Icons.menu_book_rounded, const Color(0xFF10B981), isDark),
                  _buildWorkTypePopupItem(
                      'ASSIGNMENT',
                      'Assignment',
                      Icons.assignment_rounded,
                      const Color(0xFF14B8A6),
                      isDark),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  PopupMenuItem<String> _buildWorkTypePopupItem(
      String type, String label, IconData icon, Color color, bool isDark) {
    return PopupMenuItem<String>(
      value: type,
      height: 38,
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(6),
            ),
            child: Icon(icon, size: 14, color: color),
          ),
          const SizedBox(width: 10),
          Text(
            label,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableHeader(List<WorkItemModel> stories, bool isDark) {
    // Gather all item IDs in this view
    final allVisibleIds = <String>{};
    for (final s in stories) {
      allVisibleIds.add(s.id);
      for (final c in s.children) {
        allVisibleIds.add(c.id);
      }
    }

    final isAllSelected = allVisibleIds.isNotEmpty &&
        allVisibleIds.every((id) => _selectedItemIds.contains(id));
    final isSomeSelected =
        allVisibleIds.any((id) => _selectedItemIds.contains(id)) &&
            !isAllSelected;

    return Container(
      color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      child: Row(
        children: [
          // Master Checkbox
          SizedBox(
            width: 24,
            height: 24,
            child: Checkbox(
              value: isAllSelected ? true : (isSomeSelected ? null : false),
              tristate: true,
              activeColor: Theme.of(context).colorScheme.primary,
              onChanged: (val) {
                setState(() {
                  if (val == true) {
                    _selectedItemIds.addAll(allVisibleIds);
                  } else {
                    _selectedItemIds.removeAll(allVisibleIds);
                  }
                });
              },
            ),
          ),
          const SizedBox(width: 8),
          // ID Header
          const SizedBox(
            width: 85,
            child: Text(
              'ID',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          const SizedBox(width: 10),
          // Title Header
          const Expanded(
            flex: 3,
            child: Text(
              'TITLE',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          // Type Header
          const SizedBox(
            width: 65,
            child: Text(
              'TYPE',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          const SizedBox(width: 12),
          // Priority Header
          const SizedBox(
            width: 75,
            child: Text(
              'PRIORITY',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          // Estimate Header
          const SizedBox(
            width: 50,
            child: Text(
              'EST',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          // Status Header
          const SizedBox(
            width: 110,
            child: Text(
              'STATUS',
              softWrap: false,
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
          // Assignees Header - 80px width so ASSIGNEE never wraps to second line
          const SizedBox(
            width: 80,
            child: Text(
              'ASSIGNEE',
              softWrap: false,
              overflow: TextOverflow.visible,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
                letterSpacing: 0.3,
              ),
            ),
          ),
          // Actions Header
          const SizedBox(
            width: 28,
            child: Text(
              '',
              style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w700,
                  color: Color(0xFF64748B)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildAssigneesCell(WorkItemModel item, bool isDark) {
    if (item.assignees.isEmpty) {
      return Tooltip(
        message: 'Unassigned',
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9),
            shape: BoxShape.circle,
            border: Border.all(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
              width: 1,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            'U',
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
        ),
      );
    }

    if (item.assignees.length == 1) {
      final a = item.assignees.first;
      final initial = a.fullName.trim().isNotEmpty
          ? a.fullName.trim()[0].toUpperCase()
          : 'U';
      final tooltip =
          a.role.isNotEmpty ? '${a.fullName} (${a.role})' : a.fullName;
      return Tooltip(
        message: tooltip,
        child: Container(
          width: 22,
          height: 22,
          decoration: BoxDecoration(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
            shape: BoxShape.circle,
            border: Border.all(color: const Color(0xFF3B82F6), width: 1.2),
          ),
          alignment: Alignment.center,
          child: () {
            final resolvedAvatar = a.avatarUrl != null
                ? AppConfig.resolveUrl(a.avatarUrl!)
                : '';
            return resolvedAvatar.isNotEmpty
                ? ClipOval(
                    child: Image.network(
                      resolvedAvatar,
                      width: 22,
                      height: 22,
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => Text(
                        initial,
                        style: const TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: Color(0xFF3B82F6)),
                      ),
                    ),
                  )
                : Text(
                    initial,
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF3B82F6)),
                  );
          }(),
        ),
      );
    }

    // 2 or more assignees
    final first = item.assignees[0];
    final initial1 = first.fullName.trim().isNotEmpty
        ? first.fullName.trim()[0].toUpperCase()
        : 'U';
    final remaining = item.assignees.length - 1;
    final allNames = item.assignees.map((a) => a.fullName).join(', ');

    return Tooltip(
      message: allNames,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color:
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
              shape: BoxShape.circle,
              border: Border.all(color: const Color(0xFF3B82F6), width: 1.2),
            ),
            alignment: Alignment.center,
            child: () {
              final resolvedFirst = first.avatarUrl != null
                  ? AppConfig.resolveUrl(first.avatarUrl!)
                  : '';
              return resolvedFirst.isNotEmpty
                  ? ClipOval(
                      child: Image.network(
                        resolvedFirst,
                        width: 20,
                        height: 20,
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => Text(
                          initial1,
                          style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF3B82F6)),
                        ),
                      ),
                    )
                  : Text(
                      initial1,
                      style: const TextStyle(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF3B82F6)),
                    );
            }(),
          ),
          const SizedBox(width: 3),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1.5),
            decoration: BoxDecoration(
              color:
                  Theme.of(context).colorScheme.primary.withValues(alpha: 0.2),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.4),
                  width: 0.8),
            ),
            child: Text(
              '+$remaining',
              style: const TextStyle(
                fontSize: 9.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF60A5FA),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRowActionsMenu(WorkItemModel item, bool isDark) {
    return PopupMenuButton<String>(
      icon: const Icon(Icons.more_vert, size: 16),
      color: isDark ? const Color(0xFF13182C) : Colors.white,
      elevation: 6,
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                  style: IconButton.styleFrom(minimumSize: const Size(28, 28), fixedSize: const Size(28, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(8),
        side: BorderSide(
            color: isDark ? const Color(0xFF1E293D) : const Color(0xFFE2E8F0)),
      ),
      onSelected: (val) {
        if (val == 'DRAWER') {
          setState(() {
            _activeDrawerItem = item;
            _isDrawerClosedByUser = false;
          });
        } else if (val == 'EDIT') {
          _openEditWorkItemDialog(item);
        } else if (val == 'DELETE') {
          _confirmDeleteItem(item);
        }
      },
      itemBuilder: (context) => [
        PopupMenuItem(
          value: 'DRAWER',
          height: 34,
          child: Row(
            children: [
              Icon(Icons.view_sidebar_outlined,
                  size: 15,
                  color: isDark ? Colors.white70 : const Color(0xFF475569)),
              const SizedBox(width: 8),
              const Text('Open Details Drawer', style: TextStyle(fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem(
          value: 'EDIT',
          height: 34,
          child: Row(
            children: [
              Icon(Icons.edit_outlined,
                  size: 15, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 8),
              Text('Edit Work Item',
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Theme.of(context).colorScheme.primary)),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'DELETE',
          height: 34,
          child: Row(
            children: [
              Icon(Icons.delete_outline_rounded,
                  size: 15, color: Color(0xFFEF4444)),
              SizedBox(width: 8),
              Text('Delete',
                  style: TextStyle(fontSize: 12, color: Color(0xFFEF4444))),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBacklogTree(
    BuildContext context,
    WorkBacklogState backlogState,
    List<WorkItemModel> stories,
    List<WorkItemModel> allStories,
    bool isDark,
  ) {
    if (backlogState.isLoading && stories.isEmpty) {
      return Container(
        height: 280,
        alignment: Alignment.center,
        child: CircularProgressIndicator(
            color: Theme.of(context).colorScheme.primary),
      );
    }
    if (stories.isEmpty) {
      final defaultType = _typeFilter != 'All' ? _typeFilter : 'Story';
      return Container(
        height: 240,
        alignment: Alignment.center,
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(Icons.inventory_2_outlined,
                size: 36,
                color:
                    isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8)),
            const SizedBox(height: 10),
            const Text('No backlog items found matching the current filters',
                style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (_activeFiltersCount > 0)
                  ElevatedButton.icon(
                    onPressed: _clearAllFilters,
                    icon: const Icon(Icons.filter_alt_off_rounded,
                        size: 14, color: Colors.white),
                    label: const Text('Reset All Filters',
                        style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                      elevation: 0,
                    ),
                  ),
                OutlinedButton.icon(
                  onPressed: () => _handleCreateItem(),
                  icon: const Icon(Icons.add, size: 14),
                  label: Text('Create $defaultType',
                      style: const TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Theme.of(context).colorScheme.primary,
                    side: BorderSide(
                        color: Theme.of(context).colorScheme.primary),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    // Gather visible IDs recursively for master checkbox
    final allVisibleIds = <String>{};
    void collectVisibleIds(WorkItemModel node, Set<String> seen) {
      if (!seen.add(node.id)) return;
      allVisibleIds.add(node.id);
      for (final c in node.children) {
        collectVisibleIds(c, seen);
      }
    }
    for (final s in stories) {
      collectVisibleIds(s, <String>{});
    }
    final isAllSelected = allVisibleIds.isNotEmpty &&
        allVisibleIds.every((id) => _selectedItemIds.contains(id));
    final isSomeSelected =
        allVisibleIds.any((id) => _selectedItemIds.contains(id)) &&
            !isAllSelected;

    // Recursively flatten visible tree (parent -> expanded descendants -> add_task footer)
    final isTreeMode = _typeFilter == 'All';
    final flatEntries = <Map<String, dynamic>>[];
    final allTreeScope = <WorkItemModel>[
      ...ref.read(workBacklogProvider).epics.map((e) => e.toWorkItem()),
      ...stories,
    ];

    void appendSubtree(
      WorkItemModel node,
      int depth,
      Set<String> visited,
    ) {
      final isExpanded =
          isTreeMode && !_collapsedStoryIds.contains(node.itemNumber);
      final filteredKids =
          isTreeMode ? _filterChildren(node) : const <WorkItemModel>[];
      if (depth == 0) {
        flatEntries.add({
          'kind': 'story',
          'story': node,
          'children': filteredKids,
          'isExpanded': isExpanded,
          'depth': 0,
        });
      }
      if (isExpanded) {
        for (final child in filteredKids) {
          if (visited.contains(child.id)) continue;
          final grandKids = _filterChildren(child);
          final isChildExpanded =
              !_collapsedStoryIds.contains(child.itemNumber);
          flatEntries.add({
            'kind': 'child',
            'story': node,
            'child': child,
            'children': grandKids,
            'isExpanded': isChildExpanded,
            'depth': depth + 1,
          });
          if (grandKids.isNotEmpty && isChildExpanded) {
            appendSubtree(child, depth + 1, {...visited, child.id});
          }
        }
      }
      if (depth == 0 && isTreeMode && node.workType.toUpperCase() == 'STORY') {
        flatEntries.add({
          'kind': 'add_task',
          'story': node,
          'depth': depth + 1,
        });
      }
    }

    for (final story in stories) {
      appendSubtree(story, 0, {story.id});
    }

    return ResizableFlexTable(
      storageKey: 'work_backlog_tree_table',
      headerHeight: 38,
      leadingWidth: 44,
      headerColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      divider: Divider(
          color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
          height: 1),
      leadingHeader: Center(
        child: SizedBox(
          width: 24,
          height: 24,
          child: Checkbox(
            value: isAllSelected ? true : (isSomeSelected ? null : false),
            tristate: true,
            activeColor: Theme.of(context).colorScheme.primary,
            onChanged: (val) {
              setState(() {
                if (val == true) {
                  _selectedItemIds.addAll(allVisibleIds);
                } else {
                  _selectedItemIds.removeAll(allVisibleIds);
                }
              });
            },
          ),
        ),
      ),
      leadingCellBuilder: (context, idx) {
        final entry = flatEntries[idx];
        final kind = entry['kind'] as String;
        if (kind == 'add_task') return const SizedBox.shrink();
        final story = entry['story'] as WorkItemModel;
        if (kind == 'story') {
          final children = entry['children'] as List<WorkItemModel>;
          final isStorySelected = _selectedItemIds.contains(story.id);
          final someChildrenSelected =
              children.any((c) => _selectedItemIds.contains(c.id));
          final allChildrenSelected = children.isNotEmpty &&
              children.every((c) => _selectedItemIds.contains(c.id));
          return Center(
            child: SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: isStorySelected
                    ? true
                    : (someChildrenSelected && !allChildrenSelected
                        ? null
                        : (allChildrenSelected ? true : false)),
                tristate: true,
                activeColor: Theme.of(context).colorScheme.primary,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedItemIds.add(story.id);
                      for (final c in story.children) {
                        _selectedItemIds.add(c.id);
                      }
                    } else {
                      _selectedItemIds.remove(story.id);
                      for (final c in story.children) {
                        _selectedItemIds.remove(c.id);
                      }
                    }
                  });
                },
              ),
            ),
          );
        }
        final child = entry['child'] as WorkItemModel;
        final childDepth = (entry['depth'] as int?) ?? 1;
        final isChildSelected = _selectedItemIds.contains(child.id);
        return Center(
          child: Padding(
            padding: EdgeInsets.only(left: 10.0 + ((childDepth - 1).clamp(0, 5) * 14.0)),
            child: SizedBox(
              width: 22,
              height: 22,
              child: Checkbox(
                value: isChildSelected,
                activeColor: Theme.of(context).colorScheme.primary,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedItemIds.add(child.id);
                    } else {
                      _selectedItemIds.remove(child.id);
                    }
                  });
                },
              ),
            ),
          ),
        );
      },
      columns: const [
        ResizableFlexColumn(key: 'id', flex: 12, initialWidth: 112, minWidth: 84),
        ResizableFlexColumn(key: 'title', flex: 34, initialWidth: 280, minWidth: 150),
        ResizableFlexColumn(key: 'type', flex: 9, initialWidth: 78, minWidth: 62),
        ResizableFlexColumn(key: 'priority', flex: 10, initialWidth: 88, minWidth: 68),
        ResizableFlexColumn(key: 'est', flex: 7, initialWidth: 60, minWidth: 48),
        ResizableFlexColumn(key: 'status', flex: 13, initialWidth: 116, minWidth: 80),
        ResizableFlexColumn(key: 'assignee', flex: 10, initialWidth: 88, minWidth: 68),
        ResizableFlexColumn(key: 'actions', flex: 6, initialWidth: 48, minWidth: 42, resizable: false),
      ],
      headerCellsBuilder: (context, widths) => const [
        Text('ID',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('TITLE',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('TYPE',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('PRIORITY',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('EST',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('STATUS',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B))),
        Text('ASSIGNEE',
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: Color(0xFF64748B),
                letterSpacing: 0.3)),
        SizedBox.shrink(),
      ],
      rowCount: flatEntries.length,
      rowWrapper: (context, idx, rowWidget) {
        final entry = flatEntries[idx];
        final kind = entry['kind'] as String;
        final story = entry['story'] as WorkItemModel;

        if (kind == 'add_task') {
          return DragTarget<WorkItemModel>(
            onWillAcceptWithDetails: (details) {
              final dragged = details.data;
              if (dragged.parentId == story.id ||
                  dragged.parentId == story.itemNumber ||
                  dragged.id == story.id ||
                  dragged.itemNumber.toUpperCase() ==
                      story.itemNumber.toUpperCase()) {
                return false;
              }
              return WorkHierarchyHelper.validateParentAssignment(
                    parent: story,
                    child: dragged,
                    allItems: allTreeScope,
                    requireUnassignedChild: false,
                  ) ==
                  null;
            },
            onAcceptWithDetails: (details) {
              _handleReparentTask(details.data, story);
            },
            builder: (context, candidateData, rejectedData) {
              final isHovered = candidateData.isNotEmpty;
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (isHovered)
                    Container(
                      margin: const EdgeInsets.only(
                          left: 44, top: 4, bottom: 4, right: 14),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                            width: 1.5),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.add_task_rounded,
                              size: 16,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            'Drop to tag task to ${story.itemNumber}',
                            style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: Theme.of(context).colorScheme.primary),
                          ),
                        ],
                      ),
                    ),
                  Container(
                    margin:
                        const EdgeInsets.only(left: 44, top: 4, bottom: 6),
                    child: InkWell(
                      onTap: () => _handleCreateItem(
                        type: 'TASK',
                        parentId: story.id,
                        sprintId: story.sprintId,
                        category: story.category,
                      ),
                      borderRadius: BorderRadius.circular(6),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.add_rounded,
                                size: 14,
                                color: Theme.of(context).colorScheme.primary),
                            const SizedBox(width: 4),
                            Text(
                              'Add Task to ${story.itemNumber}',
                              style: TextStyle(
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w600,
                                  color: Theme.of(context).colorScheme.primary),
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

        if (kind == 'story') {
          final isActive = _activeDrawerItem?.id == story.id;
          final isStorySelected = _selectedItemIds.contains(story.id);
          return DragTarget<WorkItemModel>(
            onWillAcceptWithDetails: (details) {
              final dragged = details.data;
              if (dragged.parentId == story.id ||
                  dragged.parentId == story.itemNumber ||
                  dragged.id == story.id ||
                  dragged.itemNumber.toUpperCase() ==
                      story.itemNumber.toUpperCase()) {
                return false;
              }
              return WorkHierarchyHelper.validateParentAssignment(
                    parent: story,
                    child: dragged,
                    allItems: allTreeScope,
                    requireUnassignedChild: false,
                  ) ==
                  null;
            },
            onAcceptWithDetails: (details) {
              _handleReparentTask(details.data, story);
            },
            builder: (context, candidateData, rejectedData) {
              final isStoryTargetHovered = candidateData.isNotEmpty;
              return InkWell(
                onTap: () {
                  setState(() {
                    _activeDrawerItem = story;
                    _isDrawerClosedByUser = false;
                  });
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  decoration: BoxDecoration(
                    color: isStoryTargetHovered
                        ? Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: isDark ? 0.28 : 0.14)
                        : (isActive
                            ? (isDark
                                ? const Color(0xFF1E3A8A)
                                    .withValues(alpha: 0.3)
                                : const Color(0xFFEFF6FF))
                            : (isStorySelected
                                ? (isDark
                                    ? const Color(0xFF1E3A8A)
                                        .withValues(alpha: 0.18)
                                    : const Color(0xFFF0FDF4))
                                : (isDark
                                    ? const Color(0xFF13182C)
                                    : Colors.white))),
                  ),
                  foregroundDecoration: isStoryTargetHovered
                      ? BoxDecoration(
                          border: Border.all(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.5),
                        )
                      : null,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: rowWidget,
                ),
              );
            },
          );
        }

        final child = entry['child'] as WorkItemModel;
        final isChildActive = _activeDrawerItem?.id == child.id;
        final isChildSelected = _selectedItemIds.contains(child.id);
        Widget buildChildWrap({bool isHoveredTarget = false}) => InkWell(
              onTap: () {
                setState(() {
                  _activeDrawerItem = child;
                  _isDrawerClosedByUser = false;
                });
              },
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 150),
                decoration: BoxDecoration(
                  color: isHoveredTarget
                      ? Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: isDark ? 0.28 : 0.14)
                      : (isChildActive
                          ? (isDark
                              ? const Color(0xFF1E3A8A)
                                  .withValues(alpha: 0.2)
                              : const Color(0xFFEFF6FF))
                          : (isChildSelected
                              ? (isDark
                                  ? const Color(0xFF1E3A8A)
                                      .withValues(alpha: 0.15)
                                  : const Color(0xFFF0FDF4))
                              : (isDark
                                  ? const Color(0xFF0B0F19)
                                      .withValues(alpha: 0.6)
                                  : const Color(0xFFF8FAFC)))),
                ),
                foregroundDecoration: isHoveredTarget
                    ? BoxDecoration(
                        border: Border.all(
                            color: Theme.of(context).colorScheme.primary,
                            width: 1.5),
                      )
                    : null,
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: rowWidget,
              ),
            );

        return DragTarget<WorkItemModel>(
          onWillAcceptWithDetails: (details) {
            final dragged = details.data;
            if (dragged.parentId == story.id ||
                dragged.parentId == story.itemNumber ||
                dragged.id == story.id ||
                dragged.id == child.id ||
                dragged.itemNumber.toUpperCase() ==
                    story.itemNumber.toUpperCase()) {
              return false;
            }
            return WorkHierarchyHelper.validateParentAssignment(
                  parent: story,
                  child: dragged,
                  allItems: allTreeScope,
                  requireUnassignedChild: false,
                ) ==
                null;
          },
          onAcceptWithDetails: (details) {
            _handleReparentTask(details.data, story);
          },
          builder: (context, candidateData, rejectedData) {
            final isChildTargetHovered = candidateData.isNotEmpty;
            return Draggable<WorkItemModel>(
              data: child,
              dragAnchorStrategy: pointerDragAnchorStrategy,
              feedback: Material(
                elevation: 10,
                color: Colors.transparent,
                borderRadius: BorderRadius.circular(8),
                child: Container(
                  width: 340,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E3A8A) : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: Theme.of(context).colorScheme.primary,
                        width: 1.5),
                    boxShadow: [
                      BoxShadow(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.3),
                        blurRadius: 16,
                        offset: const Offset(0, 4),
                      ),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.drag_indicator,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF3B82F6).withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          child.itemNumber,
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          child.title,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: const Color(0xFF3B82F6).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          child.workType.toUpperCase(),
                          style: const TextStyle(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF3B82F6)),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              childWhenDragging: Opacity(
                opacity: 0.3,
                child: buildChildWrap(),
              ),
              child: buildChildWrap(isHoveredTarget: isChildTargetHovered),
            );
          },
        );
      },
      rowCellsBuilder: (context, idx, widths) {
        final entry = flatEntries[idx];
        final kind = entry['kind'] as String;
        if (kind == 'add_task') {
          return List.generate(8, (_) => const SizedBox.shrink());
        }
        final story = entry['story'] as WorkItemModel;
        if (kind == 'story') {
          final isExpanded = entry['isExpanded'] as bool;
          final children = entry['children'] as List<WorkItemModel>;
          final itemTypeUpper = story.workType.toUpperCase();
          final typeColor = _typeBadgeColor(context, itemTypeUpper);
          final canExpand =
              isTreeMode && (itemTypeUpper == 'STORY' || children.isNotEmpty);
          final defaultEst = itemTypeUpper == 'STORY' ? 40 : 8;
          return [
            Row(
              children: [
                if (canExpand)
                  InkWell(
                    onTap: () {
                      setState(() {
                        if (isExpanded) {
                          _collapsedStoryIds.add(story.itemNumber);
                        } else {
                          _collapsedStoryIds.remove(story.itemNumber);
                        }
                      });
                    },
                    child: Icon(
                      isExpanded
                          ? Icons.keyboard_arrow_down_rounded
                          : Icons.keyboard_arrow_right_rounded,
                      size: 18,
                      color: const Color(0xFF64748B),
                    ),
                  )
                else
                  const SizedBox(width: 18),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    story.itemNumber,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      color: typeColor,
                    ),
                  ),
                ),
              ],
            ),
            Text(
              story.title,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
              overflow: TextOverflow.ellipsis,
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: typeColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  itemTypeUpper,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: typeColor),
                ),
              ),
            ),
            Text(
              '= ${story.priority}',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: story.priority == 'HIGH'
                    ? const Color(0xFFEF4444)
                    : const Color(0xFFF59E0B),
              ),
            ),
            Text(
              '${story.estimatedHours > 0 ? story.estimatedHours.toInt() : defaultEst}h',
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: isDark ? Colors.white70 : const Color(0xFF475569),
              ),
            ),
            Row(
              children: [
                Container(
                  width: 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: story.status == 'ACTIVE'
                        ? const Color(0xFF3B82F6)
                        : (story.status == 'COMPLETED'
                            ? const Color(0xFF10B981)
                            : const Color(0xFF64748B)),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    story.status.replaceAll('_', ' '),
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11.5,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                ),
              ],
            ),
            Align(
              alignment: Alignment.centerLeft,
              child: _buildAssigneesCell(story, isDark),
            ),
            Center(child: _buildRowActionsMenu(story, isDark)),
          ];
        }

        final child = entry['child'] as WorkItemModel;
        final childDepth = (entry['depth'] as int?) ?? 1;
        final grandKids =
            (entry['children'] as List<WorkItemModel>?) ?? const <WorkItemModel>[];
        final isChildExpanded = (entry['isExpanded'] as bool?) ?? true;
        final childTypeUpper = child.workType.toUpperCase();
        final childTypeColor = _typeBadgeColor(context, childTypeUpper);
        return [
          Row(
            children: [
              SizedBox(width: 6.0 + ((childDepth - 1).clamp(0, 5) * 14.0)),
              if (grandKids.isNotEmpty)
                InkWell(
                  onTap: () {
                    setState(() {
                      if (isChildExpanded) {
                        _collapsedStoryIds.add(child.itemNumber);
                      } else {
                        _collapsedStoryIds.remove(child.itemNumber);
                      }
                    });
                  },
                  child: Icon(
                    isChildExpanded
                        ? Icons.keyboard_arrow_down_rounded
                        : Icons.keyboard_arrow_right_rounded,
                    size: 16,
                    color: const Color(0xFF64748B),
                  ),
                ),
              MouseRegion(
                cursor: SystemMouseCursors.grab,
                child: Tooltip(
                  message: 'Drag to tag under an eligible parent',
                  child: Icon(
                    Icons.drag_indicator,
                    size: 14,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                ),
              ),
              const Icon(Icons.subdirectory_arrow_right_rounded,
                  size: 13, color: Color(0xFF94A3B8)),
              const SizedBox(width: 3),
              Flexible(
                child: Text(
                  child.itemNumber,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: childTypeColor,
                  ),
                ),
              ),
            ],
          ),
          Text(
            child.title,
            style: TextStyle(
              fontSize: 12.5,
              color:
                  isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B),
            ),
            overflow: TextOverflow.ellipsis,
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: childTypeColor.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                childTypeUpper,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: childTypeColor),
              ),
            ),
          ),
          Text(
            '= ${child.priority}',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: child.priority == 'HIGH'
                  ? const Color(0xFFEF4444)
                  : const Color(0xFFF59E0B),
            ),
          ),
          Text(
            '${child.estimatedHours > 0 ? child.estimatedHours.toInt() : 8}h',
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 11.5,
              color:
                  isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
          Row(
            children: [
              Container(
                width: 6,
                height: 6,
                decoration: BoxDecoration(
                  color: child.status == 'ACTIVE'
                      ? const Color(0xFF3B82F6)
                      : (child.status == 'COMPLETED'
                          ? const Color(0xFF10B981)
                          : const Color(0xFF64748B)),
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  child.status.replaceAll('_', ' '),
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: isDark ? Colors.white70 : const Color(0xFF475569),
                  ),
                ),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: _buildAssigneesCell(child, isDark),
          ),
          Center(child: _buildRowActionsMenu(child, isDark)),
        ];
      },
    );
  }

  // ==========================================
  // BULK ACTIONS & REORDER DIALOGS
  // ==========================================

  void _openBulkActionsDialog(List<WorkItemModel> allStories) {
    final targetIds = _selectedItemIds.isNotEmpty
        ? _selectedItemIds.toList()
        : allStories.map((s) => s.id).toList();

    if (targetIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('No work items available to perform bulk actions.')),
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Row(
            children: [
              Icon(Icons.checklist_rounded,
                  color: Theme.of(context).colorScheme.primary, size: 22),
              const SizedBox(width: 8),
              Text('Bulk Actions (${targetIds.length} items)',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                  'Select an operation to apply to all chosen work items:'),
              const SizedBox(height: 16),
              ListTile(
                leading: Icon(Icons.arrow_forward_rounded,
                    color: Theme.of(context).colorScheme.primary),
                title: const Text('Move to Sprint',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                    'Assign selected items to a sprint or return to Product Backlog'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBulkMoveSprintDialog(targetIds);
                },
              ),
              ListTile(
                leading: const Icon(Icons.sync_alt_rounded,
                    color: Color(0xFF10B981)),
                title: const Text('Change Status',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                    'Update status to NEW, ACTIVE, RESOLVED, or COMPLETED'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBulkChangeStatusDialog(targetIds);
                },
              ),
              ListTile(
                leading: const Icon(Icons.priority_high_rounded,
                    color: Color(0xFFF59E0B)),
                title: const Text('Change Priority',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                    'Set priority to CRITICAL, HIGH, MEDIUM, or LOW'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBulkChangePriorityDialog(targetIds);
                },
              ),
              ListTile(
                leading: const Icon(Icons.person_outline_rounded,
                    color: Color(0xFF8B5CF6)),
                title: const Text('Assign Owner',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                    'Assign all selected items to an authorized team member'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBulkAssignDialog(targetIds);
                },
              ),
              ListTile(
                leading: Icon(Icons.groups_rounded,
                    color: Theme.of(context).colorScheme.primary),
                title: const Text('Tag to Team',
                    style: TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text(
                    'Assign selected work items to an agile sprint team'),
                onTap: () {
                  Navigator.pop(ctx);
                  _openBulkTagTeamDialog(targetIds);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded,
                    color: Color(0xFFEF4444)),
                title: const Text('Delete / Archive',
                    style: TextStyle(
                        fontWeight: FontWeight.w600, color: Color(0xFFEF4444))),
                subtitle: const Text('Safely archive selected work items'),
                onTap: () {
                  Navigator.pop(ctx);
                  _confirmBulkDelete(targetIds);
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
          ],
        );
      },
    );
  }

  void _openBulkMoveSprintDialog(List<String> itemIds) async {
    final sprints = await WorkApiService.instance.getSprints();
    String? selectedSprintId =
        sprints.isNotEmpty ? sprints.first.id : 'BACKLOG';

    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              title: Text('Move ${itemIds.length} Items to Sprint',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select target destination:'),
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: selectedSprintId,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    items: [
                      const DropdownMenuItem(
                          value: 'BACKLOG',
                          child: Text('Product Backlog (Unassign Sprint)')),
                      ...sprints.map((s) => DropdownMenuItem(
                          value: s.id, child: Text('${s.name} (${s.status})'))),
                    ],
                    onChanged: (v) => setDlgState(() => selectedSprintId = v),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    final success =
                        await ref.read(workBacklogProvider.notifier).bulkUpdate(
                              itemIds: itemIds,
                              sprintId: selectedSprintId,
                            );
                    if (!mounted) return;
                    setState(() => _selectedItemIds.clear());
                    messenger.showSnackBar(
                      SnackBar(
                          content: Text(success
                              ? 'Successfully moved ${itemIds.length} items!'
                              : 'Failed to move items.')),
                    );
                  },
                  child: const Text('Move Items',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openBulkChangeStatusDialog(List<String> itemIds) {
    String selectedStatus = 'ACTIVE';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              title: Text('Change Status (${itemIds.length} Items)',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select new status:'),
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: selectedStatus,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    items: SystemLookupService.instance.cachedOptions('WORK_STATUS', platformMode: false, fallback: const [SystemLookupOption(code: 'NEW', label: 'New'), SystemLookupOption(code: 'ACTIVE', label: 'Active / In Progress'), SystemLookupOption(code: 'RESOLVED', label: 'Resolved'), SystemLookupOption(code: 'COMPLETED', label: 'Completed'), SystemLookupOption(code: 'CLOSED', label: 'Closed')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) =>
                        setDlgState(() => selectedStatus = v ?? 'ACTIVE'),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    final success =
                        await ref.read(workBacklogProvider.notifier).bulkUpdate(
                              itemIds: itemIds,
                              status: selectedStatus,
                            );
                    if (!mounted) return;
                    setState(() => _selectedItemIds.clear());
                    messenger.showSnackBar(
                      SnackBar(
                          content: Text(success
                              ? 'Status updated for ${itemIds.length} items!'
                              : 'Failed to update status.')),
                    );
                  },
                  child: const Text('Apply Status',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openBulkChangePriorityDialog(List<String> itemIds) {
    String selectedPriority = 'HIGH';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              title: Text('Change Priority (${itemIds.length} Items)',
                  style: const TextStyle(
                      fontSize: 16, fontWeight: FontWeight.w700)),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Select new priority level:'),
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: selectedPriority,
                    decoration: InputDecoration(
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8)),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                    ),
                    items: SystemLookupService.instance.cachedOptions('WORK_PRIORITY', platformMode: false, fallback: const [SystemLookupOption(code: 'CRITICAL', label: 'Critical'), SystemLookupOption(code: 'HIGH', label: 'High'), SystemLookupOption(code: 'MEDIUM', label: 'Medium'), SystemLookupOption(code: 'LOW', label: 'Low')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) =>
                        setDlgState(() => selectedPriority = v ?? 'HIGH'),
                  ),
                ],
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    final success =
                        await ref.read(workBacklogProvider.notifier).bulkUpdate(
                              itemIds: itemIds,
                              priority: selectedPriority,
                            );
                    if (!mounted) return;
                    setState(() => _selectedItemIds.clear());
                    messenger.showSnackBar(
                      SnackBar(
                          content: Text(success
                              ? 'Priority updated for ${itemIds.length} items!'
                              : 'Failed to update priority.')),
                    );
                  },
                  child: const Text('Apply Priority',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _openBulkAssignDialog(List<String> itemIds) {
    WorkFilterHelper.openManageAssigneesDialog(
      context: context,
      itemIds: itemIds,
      availableUsers: _assigneesList,
      api: ref.read(workApiServiceProvider),
      onApply: ({
        required List<String> itemIds,
        required List<String> selectedUserIds,
        required List<WorkAssigneeModel> selectedUsers,
      }) async {
        return await ref.read(workBacklogProvider.notifier).bulkUpdate(
              itemIds: itemIds,
              assigneeIds: selectedUserIds,
              assignees: selectedUsers,
            );
      },
      onSuccess: () {
        if (mounted) {
          setState(() => _selectedItemIds.clear());
        }
      },
    );
  }

  void _openBulkTagTeamDialog(List<String> itemIds) {
    WorkFilterHelper.openBulkTagTeamDialog(
      context: context,
      itemIds: itemIds,
      isDark: Theme.of(context).brightness == Brightness.dark,
      onApply: ({required List<String> itemIds, String? teamName}) async {
        return await ref.read(workBacklogProvider.notifier).bulkUpdate(
              itemIds: itemIds,
              teamName: teamName,
            );
      },
      onSuccess: () {
        if (mounted) setState(() => _selectedItemIds.clear());
      },
    );
  }

  void _confirmBulkDelete(List<String> itemIds) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: const Row(
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: Color(0xFFEF4444), size: 22),
              SizedBox(width: 8),
              Text('Delete Work Items',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
            ],
          ),
          content: Text(
              'Are you sure you want to delete and archive ${itemIds.length} selected work items? This action cannot be easily undone.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              onPressed: () async {
                Navigator.pop(ctx);
                final success = await ref
                    .read(workBacklogProvider.notifier)
                    .bulkDelete(itemIds);
                if (mounted) {
                  setState(() => _selectedItemIds.clear());
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text(success
                            ? 'Deleted ${itemIds.length} items successfully!'
                            : 'Failed to delete items.')),
                  );
                }
              },
              child:
                  const Text('Delete', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  void _openReorderBacklogDialog(List<WorkItemModel> stories) {
    if (stories.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('No work items to reorder in the current view.')),
      );
      return;
    }

    final reorderList = List<WorkItemModel>.from(stories);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            return AlertDialog(
              insetPadding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(12)),
              title: Row(
                children: [
                  Icon(Icons.swap_vert_rounded,
                      color: Theme.of(context).colorScheme.primary, size: 22),
                  const SizedBox(width: 8),
                  const Expanded(
                    child: Text('Reorder Backlog Items',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              content: SizedBox(
                width: math.min(480, MediaQuery.sizeOf(ctx).width - 80),
                height: math.min(380, MediaQuery.sizeOf(ctx).height * 0.65),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                        'Adjust priority ranking by moving items up or down:',
                        style:
                            TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                    const SizedBox(height: 12),
                    Expanded(
                      child: ListView.separated(
                        itemCount: reorderList.length,
                        separatorBuilder: (_, __) => const Divider(height: 1),
                        itemBuilder: (context, idx) {
                          final item = reorderList[idx];
                          return ListTile(
                            dense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            leading: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xFF8B5CF6)
                                    .withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(item.itemNumber,
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: Color(0xFF8B5CF6))),
                            ),
                            title: Text(item.title,
                                style: const TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.arrow_upward_rounded,
                                      size: 16),
                                  color: idx > 0
                                      ? Theme.of(context).colorScheme.primary
                                      : const Color(0xFFCBD5E1),
                                  onPressed: idx > 0
                                      ? () {
                                          setDlgState(() {
                                            final temp = reorderList[idx];
                                            reorderList[idx] =
                                                reorderList[idx - 1];
                                            reorderList[idx - 1] = temp;
                                          });
                                        }
                                      : null,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.arrow_downward_rounded,
                                      size: 16),
                                  color: idx < reorderList.length - 1
                                      ? Theme.of(context).colorScheme.primary
                                      : const Color(0xFFCBD5E1),
                                  onPressed: idx < reorderList.length - 1
                                      ? () {
                                          setDlgState(() {
                                            final temp = reorderList[idx];
                                            reorderList[idx] =
                                                reorderList[idx + 1];
                                            reorderList[idx + 1] = temp;
                                          });
                                        }
                                      : null,
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () async {
                    final messenger = ScaffoldMessenger.of(context);
                    Navigator.pop(ctx);
                    final ok = await ref
                        .read(workBacklogProvider.notifier)
                        .reorderItemsBatch(reorderList);
                    if (!mounted) return;
                    messenger.showSnackBar(
                      SnackBar(
                        content: Text(ok
                            ? 'Backlog priority order saved successfully!'
                            : 'Could not save backlog priority order.'),
                        backgroundColor: ok ? null : Colors.redAccent,
                      ),
                    );
                  },
                  child: const Text('Save Order',
                      style: TextStyle(color: Colors.white)),
                ),
              ],
            );
          },
        );
      },
    );
  }
}
