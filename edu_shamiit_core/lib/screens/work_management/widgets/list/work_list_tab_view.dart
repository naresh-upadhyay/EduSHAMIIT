import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../providers/auth_provider.dart';
import '../../../../providers/role_provider.dart';
import '../../models/work_models.dart';
import '../../providers/work_management_provider.dart';
import '../../services/work_api_service.dart';
import '../../utils/work_sprint_date_helper.dart';
import '../../utils/work_filter_helper.dart';
import '../work_searchable_dropdown.dart';
import '../drawers/work_item_detail_drawer.dart';

class WorkListTabView extends ConsumerStatefulWidget {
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

  const WorkListTabView({
    super.key,
    required this.onOpenDetail,
    this.onOpenFilters,
    required this.onQuickAction,
    this.onCreateItem,
  });

  @override
  ConsumerState<WorkListTabView> createState() => _WorkListTabViewState();
}

class _WorkListTabViewState extends ConsumerState<WorkListTabView> {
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
    final effectiveType = type ?? (_typeFilter != 'All' ? _typeFilter : 'TASK');
    final effectiveStatus = status ??
        (_statusFilter != 'All'
            ? _statusFilter
            : (_selectedKpi != 'ALL' &&
                    _selectedKpi != 'TOTAL' &&
                    _selectedKpi != 'OVERDUE'
                ? _selectedKpi
                : null));
    final effectivePriority =
        priority ?? (_priorityFilter != 'All' ? _priorityFilter : null);
    final effectiveCategory =
        category ?? (_categoryFilter != 'All' ? _categoryFilter : null);

    if (widget.onCreateItem != null) {
      widget.onCreateItem!(
        type: effectiveType,
        status: effectiveStatus,
        priority: effectivePriority,
        category: effectiveCategory,
        sprintId: sprintId,
        parentId: parentId,
      );
    } else {
      widget.onQuickAction(effectiveType);
    }
  }

  // SHAMIIT Filter Bar State (Extra filters hidden by default under "More Filters"; Search Bar always visible)
  bool _isFilterBarOpen = false;
  String _keywordFilter = '';
  String _typeFilter = 'All';
  String _assigneeFilter = 'All';
  String _statusFilter = 'All';
  String _priorityFilter = 'All';
  String _categoryFilter = 'All';
  String _roleFilter = 'All';
  String _departmentFilter = 'All';
  String _classFilter = 'All';
  String _sectionFilter = 'All';
  String _teamFilter = 'All';
  List<WorkAcademicClassModel> _classesList = [];
  List<String> _teamsList = WorkFilterHelper.defaultTeams;

  final TextEditingController _searchController = TextEditingController();
  List<WorkAssigneeModel> _assigneesList = [];
  Timer? _searchDebounce;

  void _onKeywordSearchChanged(String v) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 250), () {
      if (mounted) {
        setState(() {
          _keywordFilter = v.trim();
          _clientPage = 1;
        });
      }
    });
  }

  int _clientPage = 1;
  int _clientPageSize = 10;

  final Set<String> _selectedItemIds = {};
  WorkItemModel? _activeDrawerItem;
  bool _isDrawerClosedByUser = false;
  String _selectedKpi = 'ALL';

  @override
  void initState() {
    super.initState();
    _loadAssignees();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final effectiveBoardId = WorkFilterHelper.resolveBoardId(_selectedBoard);
      ref
          .read(workListProvider.notifier)
          .loadPagedItems(boardId: effectiveBoardId, forceRefresh: true);
      final listState = ref.read(workListProvider);
      if (!_isDrawerClosedByUser &&
          listState.items.isNotEmpty &&
          _activeDrawerItem == null) {
        setState(() {
          _activeDrawerItem = listState.items.first;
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

  int get _extraFiltersCount {
    int count = 0;
    if (_selectedSprint != 'All Sprints') count++;
    if (_assigneeFilter != 'All') count++;
    if (_priorityFilter != 'All') count++;
    if (_categoryFilter != 'All') count++;
    if (_roleFilter != 'All') count++;
    if (_departmentFilter != 'All') count++;
    if (_classFilter != 'All') count++;
    if (_sectionFilter != 'All') count++;
    if (_teamFilter != 'All') count++;
    return count;
  }

  int get _activeFiltersCount =>
      _extraFiltersCount +
      (_keywordFilter.trim().isNotEmpty ? 1 : 0) +
      (_typeFilter != 'All' ? 1 : 0) +
      (_statusFilter != 'All' ? 1 : 0);

  void _clearAllFilters() {
    setState(() {
      _keywordFilter = '';
      _searchController.clear();
      _selectedSprint = 'All Sprints';
      _typeFilter = 'All';
      _assigneeFilter = 'All';
      _statusFilter = 'All';
      _priorityFilter = 'All';
      _categoryFilter = 'All';
      _roleFilter = 'All';
      _departmentFilter = 'All';
      _classFilter = 'All';
      _sectionFilter = 'All';
      _teamFilter = 'All';
      _selectedKpi = 'ALL';
      _clientPage = 1;
    });
    ref.read(workListProvider.notifier).setFilter(
          workType: 'All',
          status: 'All',
          clearSprint: true,
          clearAssignee: true,
        );
  }

  Color _getTypeColor(String type) {
    switch (type.toUpperCase()) {
      case 'STORY':
        return const Color(0xFF8B5CF6);
      case 'BUG':
        return const Color(0xFFEF4444);
      case 'EPIC':
        return Theme.of(context).colorScheme.primary;
      case 'TASK':
      default:
        return const Color(0xFF3B82F6);
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type.toUpperCase()) {
      case 'STORY':
        return Icons.auto_stories_outlined;
      case 'BUG':
        return Icons.bug_report_outlined;
      case 'EPIC':
        return Icons.military_tech_outlined;
      case 'TASK':
      default:
        return Icons.assignment_outlined;
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority.toUpperCase()) {
      case 'CRITICAL':
      case 'URGENT':
      case 'HIGH':
        return const Color(0xFFEF4444);
      case 'MEDIUM':
        return const Color(0xFFF59E0B);
      case 'LOW':
      default:
        return const Color(0xFF10B981);
    }
  }

  Color _getStatusDotColor(String status) {
    switch (status.toUpperCase()) {
      case 'COMPLETED':
        return const Color(0xFF8B5CF6);
      case 'RESOLVED':
        return const Color(0xFF10B981);
      case 'ACTIVE':
      case 'IN PROGRESS':
        return const Color(0xFF3B82F6);
      case 'NEW':
      default:
        return const Color(0xFF64748B);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final listState = ref.watch(workListProvider);
    final allSprintsState = ref.watch(allSprintsProvider);
    ref.watch(workBoardsProvider);
    final authUserData = ref.watch(authProvider).userData;
    final currentUserId = authUserData?['id']?.toString();
    final currentUserName = authUserData?['full_name']?.toString();

    // 0. Status mapping helpers
    bool isStatusNew(String s) =>
        s == 'NEW' ||
        s == 'OPEN' ||
        s == 'PLANNED' ||
        s == 'NOT STARTED' ||
        s == 'NOT_STARTED' ||
        s == 'TODO';
    bool isStatusActive(String s) =>
        s == 'ACTIVE' ||
        s == 'IN_PROGRESS' ||
        s == 'IN PROGRESS' ||
        s == 'DOING' ||
        s == 'CRITICAL';
    bool isStatusResolved(String s) =>
        s == 'RESOLVED' || s == 'TESTING' || s == 'QA' || s == 'CODE REVIEW';
    bool isStatusCompleted(String s) =>
        s == 'COMPLETED' || s == 'CLOSED' || s == 'DONE';

    bool matchesStatus(String itemStatus, String filter) {
      if (filter == 'All' || filter == 'All Status') return true;
      final isF = filter.trim().toUpperCase();
      final isS = itemStatus.trim().toUpperCase();
      if (isF == isS) return true;
      if (isF == 'NEW') return isStatusNew(isS);
      if (isF == 'ACTIVE' || isF == 'IN PROGRESS' || isF == 'IN_PROGRESS')
        return isStatusActive(isS);
      if (isF == 'RESOLVED') return isStatusResolved(isS);
      if (isF == 'COMPLETED') return isStatusCompleted(isS);
      return false;
    }

    // 1. Items matching all non-KPI criteria
    final baseFilteredItems = listState.items.where((item) {
      if (_keywordFilter.isNotEmpty) {
        final q = _keywordFilter.toLowerCase();
        final matchesTitle = item.title.toLowerCase().contains(q);
        final matchesNum = item.itemNumber.toLowerCase().contains(q);
        final matchesDesc = item.description.toLowerCase().contains(q);
        final matchesLabels =
            item.labels.any((l) => l.toLowerCase().contains(q));
        if (!matchesTitle && !matchesNum && !matchesDesc && !matchesLabels)
          return false;
      }
      if (_typeFilter != 'All' &&
          item.workType.toUpperCase() != _typeFilter.toUpperCase())
        return false;
      if (!matchesStatus(item.status, _statusFilter)) return false;
      if (_priorityFilter != 'All' &&
          item.priority.toUpperCase() != _priorityFilter.toUpperCase())
        return false;
      if (_categoryFilter != 'All' &&
          item.category.toLowerCase() != _categoryFilter.toLowerCase())
        return false;

      // Sprint Scope Filter
      if (_selectedSprint == 'Backlog Only') {
        if (item.sprintId != null && item.sprintId!.isNotEmpty) return false;
      } else if (_selectedSprint != 'All Sprints') {
        final matchSprint = allSprintsState.sprints
            .where((s) =>
                s.displayLabel == _selectedSprint || s.name == _selectedSprint)
            .firstOrNull;
        if (matchSprint != null && item.sprintId != matchSprint.id)
          return false;
      }

      // Assignee Filter (All, Assigned to Me, Unassigned, or specific user)
      if (_assigneeFilter != 'All') {
        if (_assigneeFilter == 'Unassigned') {
          if (item.assignees.isNotEmpty) return false;
        } else if (_assigneeFilter == 'Assigned to Me') {
          if (!WorkFilterHelper.matchesCurrentUser(
            item,
            currentUserId: currentUserId,
            currentUserName: currentUserName,
          )) {
            return false;
          }
        } else {
          final hasMatch = item.assignees.any((a) =>
              a.fullName.toLowerCase() == _assigneeFilter.toLowerCase() ||
              a.fullName.toLowerCase().contains(_assigneeFilter.toLowerCase()));
          if (!hasMatch) return false;
        }
      }

      // Advanced Filters (Role, Department, Class, Section, Team, Board)
      if (!WorkFilterHelper.matchesAdvancedFilters(
        item: item,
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

    // 2. Real-time KPI counts based on current active filters
    final hasClientOnlyFilters = _keywordFilter.isNotEmpty ||
        _categoryFilter != 'All' ||
        _selectedSprint != 'All Sprints' ||
        _assigneeFilter != 'All' ||
        _roleFilter != 'All' ||
        _departmentFilter != 'All' ||
        _classFilter != 'All' ||
        _sectionFilter != 'All' ||
        _teamFilter != 'All' ||
        _priorityFilter != 'All';

    final totalCount = !hasClientOnlyFilters && listState.kpis['total'] != null
        ? (listState.kpis['total'] as num).toInt()
        : baseFilteredItems.length;
    final newCount = !hasClientOnlyFilters && listState.kpis['new'] != null
        ? (listState.kpis['new'] as num).toInt()
        : baseFilteredItems
            .where((i) => isStatusNew(i.status.trim().toUpperCase()))
            .length;
    final activeCount =
        !hasClientOnlyFilters && listState.kpis['active'] != null
            ? (listState.kpis['active'] as num).toInt()
            : baseFilteredItems
                .where((i) => isStatusActive(i.status.trim().toUpperCase()))
                .length;
    final resolvedCount =
        !hasClientOnlyFilters && listState.kpis['resolved'] != null
            ? (listState.kpis['resolved'] as num).toInt()
            : baseFilteredItems
                .where((i) => isStatusResolved(i.status.trim().toUpperCase()))
                .length;
    final completedCount =
        !hasClientOnlyFilters && listState.kpis['completed'] != null
            ? (listState.kpis['completed'] as num).toInt()
            : baseFilteredItems
                .where((i) => isStatusCompleted(i.status.trim().toUpperCase()))
                .length;
    final overdueCount =
        !hasClientOnlyFilters && listState.kpis['overdue'] != null
            ? (listState.kpis['overdue'] as num).toInt()
            : baseFilteredItems.where((i) => i.isOverdue).length;

    // 3. Apply KPI card selection to determine table items
    final filteredItems = baseFilteredItems.where((item) {
      final s = item.status.trim().toUpperCase();
      if (_selectedKpi == 'OVERDUE') {
        if (!item.isOverdue) return false;
      } else if (_selectedKpi == 'NEW' && !isStatusNew(s)) {
        return false;
      } else if (_selectedKpi == 'ACTIVE' && !isStatusActive(s)) {
        return false;
      } else if (_selectedKpi == 'RESOLVED' && !isStatusResolved(s)) {
        return false;
      } else if (_selectedKpi == 'COMPLETED' && !isStatusCompleted(s)) {
        return false;
      }
      return true;
    }).toList();

    // If active item is not set yet and drawer was not closed by user, pick first item from filteredItems
    if (!_isDrawerClosedByUser &&
        _activeDrawerItem == null &&
        filteredItems.isNotEmpty) {
      _activeDrawerItem = filteredItems.first;
    }

    final displayCount = filteredItems.length;
    final totalPages = (displayCount / _clientPageSize).ceil().clamp(1, 9999);
    final currentPage = _clientPage.clamp(1, totalPages);
    final startIdx =
        displayCount == 0 ? 0 : (currentPage - 1) * _clientPageSize;
    final endIdx = (startIdx + _clientPageSize).clamp(0, displayCount);
    final pagedItems = displayCount == 0
        ? <WorkItemModel>[]
        : filteredItems.sublist(startIdx, endIdx);

    return SingleChildScrollView(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Primary Filters Bar (Search Bar always visible + Unique Quick Filters + More Filters)
          _buildFilterBar(context, isDark, allSprintsState),

          // 2. Inline Collapsible Extra Filters Panel ("More Filters")
          if (_isFilterBarOpen) ...[
            _buildShamiitFilterBar(isDark, allSprintsState),
            const SizedBox(height: 16),
          ] else if (_activeFiltersCount > 0) ...[
            const SizedBox(height: 10),
            _buildActiveChipsBar(isDark),
            const SizedBox(height: 12),
          ] else ...[
            const SizedBox(height: 16),
          ],

          // 3. Six Top KPI Cards (Fully responsive across all screen widths)
          _buildKpiCardsRow(
            total: totalCount,
            newCount: newCount,
            active: activeCount,
            resolved: resolvedCount,
            completed: completedCount,
            overdue: overdueCount,
            isDark: isDark,
          ),
          const SizedBox(height: 16),

          // Floating / Inline Multiselect Action Bar
          if (_selectedItemIds.isNotEmpty &&
              ref.watch(authProvider).role != UserRole.student &&
              ref.watch(authProvider).role != UserRole.parent) ...[
            _buildMultiselectActionBar(filteredItems, isDark),
            const SizedBox(height: 16),
          ],

          // 4. Main Data Grid with integrated Right Detail Drawer
          LayoutBuilder(
            builder: (context, constraints) {
              final isDesktop = constraints.maxWidth >= 1050;
              final isDrawerOpen = _activeDrawerItem != null;

              final tableContainer = Container(
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF13182C) : Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: isDark
                        ? const Color(0xFF1F293D)
                        : const Color(0xFFE2E8F0),
                  ),
                ),
                child: Column(
                  children: [
                    _buildTable(context, listState, pagedItems, isDark),
                    Divider(
                        color: isDark
                            ? const Color(0xFF1F293D)
                            : const Color(0xFFE2E8F0),
                        height: 1),
                    _buildPaginationFooter(
                      context,
                      currentPage: currentPage,
                      totalPages: totalPages,
                      totalItems: displayCount,
                      startIdx: displayCount == 0 ? 0 : startIdx + 1,
                      endIdx: endIdx,
                      isDark: isDark,
                    ),
                  ],
                ),
              );

              final drawerWidget = isDrawerOpen
                  ? WorkItemDetailDrawer(
                      item: _activeDrawerItem,
                      onUpdated: (updated) =>
                          setState(() => _activeDrawerItem = updated),
                      onClose: () => setState(() {
                        _activeDrawerItem = null;
                        _isDrawerClosedByUser = true;
                      }),
                    )
                  : const SizedBox.shrink();

              if (isDesktop) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: tableContainer),
                    if (isDrawerOpen) ...[
                      const SizedBox(width: 16),
                      drawerWidget,
                    ],
                  ],
                );
              } else {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    tableContainer,
                    if (isDrawerOpen) ...[
                      const SizedBox(height: 16),
                      drawerWidget,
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
          hintText: 'Search work items, #ID, label...',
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
                      _clientPage = 1;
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

  Widget _buildFilterBar(
      BuildContext context, bool isDark, WorkAllSprintsState allSprintsState) {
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
              setState(() {
                _selectedBoard = newB;
                _clientPage = 1;
              });
              final resolvedId = WorkFilterHelper.resolveBoardId(newB);
              ref.read(workListProvider.notifier).setFilter(
                    boardId: resolvedId,
                    clearBoard: resolvedId == null,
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
                  _clientPage = 1;
                });
                ref.read(workListProvider.notifier).setFilter(workType: v);
              },
            ),
            WorkSearchableDropdown(
              label: 'Status',
              value: _statusFilter,
              items: WorkFilterHelper.statusOptions,
              compact: false,
              itemColors: const {
                'NEW': Color(0xFF64748B),
                'ACTIVE': Color(0xFF3B82F6),
                'RESOLVED': Color(0xFF10B981),
                'COMPLETED': Color(0xFF8B5CF6),
                'BLOCKED': Color(0xFFEF4444),
                'CLOSED': Color(0xFF64748B),
              },
              onChanged: (v) {
                setState(() {
                  _statusFilter = v;
                  _clientPage = 1;
                });
                ref.read(workListProvider.notifier).setFilter(status: v);
              },
            ),
          ],
        );

        final buttons = Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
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
            const SizedBox(width: 4),
            ElevatedButton.icon(
              onPressed: () => _handleCreateItem(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Item',
                  style:
                      TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                elevation: 0,
              ),
            ),
            PopupMenuButton<String>(
              tooltip: 'List Options',
              icon: Icon(Icons.more_vert_rounded,
                  size: 19,
                  color: isDark ? Colors.white70 : const Color(0xFF64748B)),
              color: isDark ? const Color(0xFF13182C) : Colors.white,
              onSelected: (val) {
                if (val == 'REFRESH') {
                  WorkApiService.instance.invalidateCache();
                  ref
                      .read(workBoardsProvider.notifier)
                      .loadBoards(forceRefresh: true);
                  _loadAssignees();
                  ref
                      .read(workListProvider.notifier)
                      .loadPagedItems(forceRefresh: true);
                } else if (val == 'CLEAR') {
                  _clearAllFilters();
                } else if (val == 'RESET_SORT') {
                  ref.read(workListProvider.notifier).setSort('created_at');
                }
              },
              itemBuilder: (ctx) => [
                PopupMenuItem(
                  value: 'REFRESH',
                  child: Row(
                    children: [
                      Icon(Icons.refresh_rounded,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      const Text('Refresh List',
                          style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'CLEAR',
                  child: Row(
                    children: [
                      Icon(Icons.filter_alt_off_rounded,
                          size: 16, color: Color(0xFFEF4444)),
                      SizedBox(width: 8),
                      Text('Clear All Filters',
                          style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
                const PopupMenuItem(
                  value: 'RESET_SORT',
                  child: Row(
                    children: [
                      Icon(Icons.sort_rounded,
                          size: 16, color: Color(0xFF64748B)),
                      SizedBox(width: 8),
                      Text('Sort by Latest Created',
                          style: TextStyle(fontSize: 12.5)),
                    ],
                  ),
                ),
              ],
            ),
          ],
        );

        if (isCompact) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [filters, const SizedBox(height: 10), buttons],
          );
        } else {
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(child: filters),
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
      'Backlog Only',
      ...allSprintsState.sprints.map((s) => s.displayLabel),
    ];

    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 12),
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
              // 1. Assigned To (Unique unified dropdown: All, Assigned to Me, Unassigned, + users)
              _buildAssigneeFilterDropdown(isDark),

              // 2. Sprint Scope Filter
              WorkSearchableDropdown(
                label: 'Sprint',
                value: sprintOptions.contains(_selectedSprint)
                    ? _selectedSprint
                    : 'All Sprints',
                items: sprintOptions,
                icon: Icons.directions_run_rounded,
                compact: true,
                onChanged: (v) {
                  setState(() {
                    _selectedSprint = v;
                    _clientPage = 1;
                  });
                },
              ),

              // 3. Role Filter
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
                    _clientPage = 1;
                  });
                },
                isDark: isDark,
                prefixIcon: Icons.badge_outlined,
              ),

              // 4. Department Filter
              WorkFilterHelper.buildFilterDropdown(
                label: 'Department',
                value: _departmentFilter,
                items: WorkFilterHelper.defaultDepartments,
                onChanged: (v) => setState(() {
                  _departmentFilter = v ?? 'All';
                  _clientPage = 1;
                }),
                isDark: isDark,
                prefixIcon: Icons.apartment_rounded,
              ),

              // 5. Team Filter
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
                  _clientPage = 1;
                }),
                isDark: isDark,
                prefixIcon: Icons.groups_rounded,
                accentColor: Theme.of(context).colorScheme.primary,
              ),

              // 6. Cascaded Class Filter (Visible when Role is Student)
              if (_roleFilter.toLowerCase() == 'student') ...[
                WorkFilterHelper.buildFilterDropdown(
                  label: 'Class',
                  value: _classFilter,
                  items: ['All', ..._classesList.map((c) => c.name)],
                  onChanged: (v) {
                    setState(() {
                      _classFilter = v ?? 'All';
                      _sectionFilter = 'All';
                      _clientPage = 1;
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
                      _clientPage = 1;
                    }),
                    isDark: isDark,
                    prefixIcon: Icons.groups_outlined,
                    accentColor: const Color(0xFF10B981),
                  ),
              ],

              // 7. Priority
              _buildPriorityFilterDropdown(isDark),

              // 8. Area
              _buildDevOpsFilterDropdown(
                label: 'Area',
                value: _categoryFilter,
                items: WorkFilterHelper.areaOptions,
                onChanged: (v) => setState(() {
                  _categoryFilter = v!;
                  _clientPage = 1;
                }),
                isDark: isDark,
              ),

              // 9. Clear All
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
      spacing: 8,
      runSpacing: 6,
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
        if (_keywordFilter.isNotEmpty)
          _buildActiveFilterChip('Keyword: "$_keywordFilter"', () {
            _searchController.clear();
            setState(() {
              _keywordFilter = '';
              _clientPage = 1;
            });
          }),
        if (_typeFilter != 'All')
          _buildActiveFilterChip('Type: $_typeFilter', () {
            setState(() {
              _typeFilter = 'All';
              _clientPage = 1;
            });
            ref.read(workListProvider.notifier).setFilter(workType: 'All');
          }),
        if (_statusFilter != 'All')
          _buildActiveFilterChip('Status: $_statusFilter', () {
            setState(() {
              _statusFilter = 'All';
              _clientPage = 1;
            });
            ref.read(workListProvider.notifier).setFilter(status: 'All');
          }),
        if (_selectedSprint != 'All Sprints')
          _buildActiveFilterChip('Sprint: $_selectedSprint', () {
            setState(() {
              _selectedSprint = 'All Sprints';
              _clientPage = 1;
            });
          }),
        if (_assigneeFilter != 'All')
          _buildActiveFilterChip(
              'Assigned: $_assigneeFilter',
              () => setState(() {
                    _assigneeFilter = 'All';
                    _clientPage = 1;
                  })),
        if (_roleFilter != 'All')
          _buildActiveFilterChip('Role: $_roleFilter', () {
            setState(() {
              _roleFilter = 'All';
              _classFilter = 'All';
              _sectionFilter = 'All';
              _clientPage = 1;
            });
          }),
        if (_departmentFilter != 'All')
          _buildActiveFilterChip('Dept: $_departmentFilter', () {
            setState(() {
              _departmentFilter = 'All';
              _clientPage = 1;
            });
          }),
        if (_teamFilter != 'All')
          _buildActiveFilterChip('Team: $_teamFilter', () {
            setState(() {
              _teamFilter = 'All';
              _clientPage = 1;
            });
          }),
        if (_classFilter != 'All')
          _buildActiveFilterChip('Class: $_classFilter', () {
            setState(() {
              _classFilter = 'All';
              _sectionFilter = 'All';
              _clientPage = 1;
            });
          }),
        if (_sectionFilter != 'All')
          _buildActiveFilterChip('Section: $_sectionFilter', () {
            setState(() {
              _sectionFilter = 'All';
              _clientPage = 1;
            });
          }),
        if (_priorityFilter != 'All')
          _buildActiveFilterChip(
              'Priority: $_priorityFilter',
              () => setState(() {
                    _priorityFilter = 'All';
                    _clientPage = 1;
                  })),
        if (_categoryFilter != 'All')
          _buildActiveFilterChip(
              'Area: $_categoryFilter',
              () => setState(() {
                    _categoryFilter = 'All';
                    _clientPage = 1;
                  })),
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
    final allAssigneeNames = <String>['All', 'Assigned to Me', 'Unassigned'];
    for (final a in _assigneesList) {
      if (!allAssigneeNames.contains(a.fullName)) {
        allAssigneeNames.add(a.fullName);
      }
    }

    return WorkSearchableDropdown(
      label: 'Assigned to',
      value: _assigneeFilter,
      items: allAssigneeNames,
      icon: Icons.person_outline,
      compact: true,
      onChanged: (v) => setState(() {
        _assigneeFilter = v;
        _clientPage = 1;
      }),
    );
  }

  Widget _buildPriorityFilterDropdown(bool isDark) {
    const priorities = ['All', 'CRITICAL', 'URGENT', 'HIGH', 'MEDIUM', 'LOW'];

    return WorkSearchableDropdown(
      label: 'Priority',
      value: _priorityFilter,
      items: priorities,
      compact: true,
      itemColors: const {
        'CRITICAL': Color(0xFFEF4444),
        'URGENT': Color(0xFFF97316),
        'HIGH': Color(0xFFF59E0B),
        'MEDIUM': Color(0xFF3B82F6),
        'LOW': Color(0xFF10B981),
      },
      onChanged: (v) => setState(() => _priorityFilter = v),
    );
  }

  Widget _buildActiveFilterChip(String label, VoidCallback onRemove) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            label,
            style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: Theme.of(context).colorScheme.primary),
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

  Widget _buildKpiCardsRow({
    required int total,
    required int newCount,
    required int active,
    required int resolved,
    required int completed,
    required int overdue,
    required bool isDark,
  }) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          _buildKpiCard(
            title: 'Total Work Items',
            value: '$total',
            isSelected: _selectedKpi == 'ALL',
            onTap: () => setState(() {
              _selectedKpi = 'ALL';
              _clientPage = 1;
            }),
            iconWidget: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.list_alt_rounded,
                  size: 18, color: Theme.of(context).colorScheme.primary),
            ),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'New',
            value: '$newCount',
            isSelected: _selectedKpi == 'NEW',
            onTap: () => setState(() {
              _selectedKpi = _selectedKpi == 'NEW' ? 'ALL' : 'NEW';
              _clientPage = 1;
            }),
            dotColor: const Color(0xFF64748B),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Active',
            value: '$active',
            isSelected: _selectedKpi == 'ACTIVE',
            onTap: () => setState(() {
              _selectedKpi = _selectedKpi == 'ACTIVE' ? 'ALL' : 'ACTIVE';
              _clientPage = 1;
            }),
            dotColor: const Color(0xFF3B82F6),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Resolved',
            value: '$resolved',
            isSelected: _selectedKpi == 'RESOLVED',
            onTap: () => setState(() {
              _selectedKpi = _selectedKpi == 'RESOLVED' ? 'ALL' : 'RESOLVED';
              _clientPage = 1;
            }),
            dotColor: const Color(0xFF10B981),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Completed',
            value: '$completed',
            isSelected: _selectedKpi == 'COMPLETED',
            onTap: () => setState(() {
              _selectedKpi = _selectedKpi == 'COMPLETED' ? 'ALL' : 'COMPLETED';
              _clientPage = 1;
            }),
            dotColor: const Color(0xFF8B5CF6),
            isDark: isDark,
          ),
          _buildKpiCard(
            title: 'Overdue',
            value: '$overdue',
            isSelected: _selectedKpi == 'OVERDUE',
            onTap: () => setState(() {
              _selectedKpi = _selectedKpi == 'OVERDUE' ? 'ALL' : 'OVERDUE';
              _clientPage = 1;
            }),
            valueColor: const Color(0xFFEF4444),
            iconWidget: const Icon(Icons.calendar_today_outlined,
                size: 16, color: Color(0xFFEF4444)),
            isDark: isDark,
          ),
        ];

        if (constraints.maxWidth >= 1050) {
          return Row(
            children: cards.asMap().entries.map((entry) {
              final idx = entry.key;
              final card = entry.value;
              return Expanded(
                child: Padding(
                  padding:
                      EdgeInsets.only(right: idx == cards.length - 1 ? 0 : 12),
                  child: card,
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
                  const SizedBox(width: 10),
                  Expanded(child: cards[5]),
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
              Row(children: [
                Expanded(child: cards[4]),
                const SizedBox(width: 8),
                Expanded(child: cards[5])
              ]),
            ],
          );
        }
      },
    );
  }

  Widget _buildKpiCard({
    required String title,
    required String value,
    Color? dotColor,
    Color? valueColor,
    Widget? iconWidget,
    required bool isDark,
    VoidCallback? onTap,
    bool isSelected = false,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: isSelected
              ? (isDark
                  ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                  : const Color(0xFFEFF6FF))
              : (isDark ? const Color(0xFF13182C) : Colors.white),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? Theme.of(context).colorScheme.primary
                : (isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                if (iconWidget != null) ...[
                  iconWidget,
                  const SizedBox(width: 8),
                ] else if (dotColor != null) ...[
                  Container(
                    width: 8,
                    height: 8,
                    decoration:
                        BoxDecoration(color: dotColor, shape: BoxShape.circle),
                  ),
                  const SizedBox(width: 6),
                ],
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
                color: valueColor ??
                    (isDark ? Colors.white : const Color(0xFF0F172A)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTable(BuildContext context, WorkListState listState,
      List<WorkItemModel> items, bool isDark) {
    final role = ref.watch(authProvider).role;
    final isRestricted = role == UserRole.student || role == UserRole.parent;
    return Column(
      children: [
        if (listState.isLoading)
          LinearProgressIndicator(
              minHeight: 2.5,
              color: Theme.of(context).colorScheme.primary,
              backgroundColor: const Color(0xFFEFF6FF)),
        LayoutBuilder(
          builder: (context, constraints) {
            const minTableWidth = 1040.0;
            final availableWidth = constraints.maxWidth;
            final targetWidth =
                availableWidth < minTableWidth ? minTableWidth : availableWidth;
            final dynamicSpacing =
                math.max(12.0, math.min(24.0, (targetWidth - 880) / 9));
            final titleMaxWidth = targetWidth > 1200
                ? 300.0
                : (targetWidth > 1060 ? 230.0 : 190.0);

            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: BoxConstraints(minWidth: targetWidth),
                child: DataTable(
                  showCheckboxColumn: !isRestricted,
                  onSelectAll: isRestricted
                      ? null
                      : (val) {
                          setState(() {
                            if (val == true) {
                              _selectedItemIds.addAll(items.map((i) => i.id));
                            } else {
                              _selectedItemIds
                                  .removeAll(items.map((i) => i.id));
                            }
                          });
                        },
                  horizontalMargin: 16,
                  columnSpacing: dynamicSpacing,
                  headingRowHeight: 44,
                  dataRowMinHeight: 52,
                  dataRowMaxHeight: 54,
                  headingTextStyle: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                  columns: [
                    DataColumn(
                      onSort: (_, __) => ref
                          .read(workListProvider.notifier)
                          .setSort('item_number'),
                      label: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('ID',
                              style: TextStyle(
                                  color: listState.sortCol == 'item_number'
                                      ? Theme.of(context).colorScheme.primary
                                      : null)),
                          const SizedBox(width: 4),
                          Icon(
                            listState.sortCol == 'item_number'
                                ? (listState.sortDir == 'ASC'
                                    ? Icons.arrow_upward
                                    : Icons.arrow_downward)
                                : Icons.unfold_more,
                            size: 14,
                            color: listState.sortCol == 'item_number'
                                ? Theme.of(context).colorScheme.primary
                                : const Color(0xFF94A3B8),
                          ),
                        ],
                      ),
                    ),
                    DataColumn(
                      onSort: (_, __) =>
                          ref.read(workListProvider.notifier).setSort('title'),
                      label: const Text('Title'),
                    ),
                    DataColumn(
                      onSort: (_, __) => ref
                          .read(workListProvider.notifier)
                          .setSort('work_type'),
                      label: const Text('Type'),
                    ),
                    DataColumn(
                      onSort: (_, __) => ref
                          .read(workListProvider.notifier)
                          .setSort('priority'),
                      label: const Text('Priority'),
                    ),
                    DataColumn(
                      onSort: (_, __) =>
                          ref.read(workListProvider.notifier).setSort('status'),
                      label: const Text('Status'),
                    ),
                    const DataColumn(label: Text('Assignee(s)')),
                    DataColumn(
                      onSort: (_, __) => ref
                          .read(workListProvider.notifier)
                          .setSort('due_date'),
                      label: const SizedBox(
                        width: 105,
                        child: Text('Due Date'),
                      ),
                    ),
                    DataColumn(
                      onSort: (_, __) => ref
                          .read(workListProvider.notifier)
                          .setSort('progress'),
                      label: const Text('Progress'),
                    ),
                    const DataColumn(label: Text('')),
                  ],
                  rows: items.map((item) {
                    final isSelected = _selectedItemIds.contains(item.id);
                    final isActiveRow = _activeDrawerItem?.id == item.id;
                    final typeColor = _getTypeColor(item.workType);
                    final typeIcon = _getTypeIcon(item.workType);
                    final priorityColor = _getPriorityColor(item.priority);
                    final statusDotColor = _getStatusDotColor(item.status);

                    return DataRow(
                      selected: isSelected,
                      color: isActiveRow
                          ? WidgetStateProperty.all(isDark
                              ? const Color(0xFF1E3A8A).withValues(alpha: 0.25)
                              : const Color(0xFFEFF6FF))
                          : null,
                      onSelectChanged: isRestricted
                          ? null
                          : (val) {
                              setState(() {
                                if (val == true) {
                                  _selectedItemIds.add(item.id);
                                } else {
                                  _selectedItemIds.remove(item.id);
                                }
                              });
                            },
                      cells: [
                        // ID
                        DataCell(
                          InkWell(
                            onTap: () => setState(() {
                              _activeDrawerItem = item;
                              _isDrawerClosedByUser = false;
                            }),
                            child: Text(
                              item.itemNumber,
                              softWrap: false,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w600,
                                color: Theme.of(context).colorScheme.primary,
                              ),
                            ),
                          ),
                        ),

                        // Title
                        DataCell(
                          InkWell(
                            onTap: () => setState(() {
                              _activeDrawerItem = item;
                              _isDrawerClosedByUser = false;
                            }),
                            child: ConstrainedBox(
                              constraints:
                                  BoxConstraints(maxWidth: titleMaxWidth),
                              child: Text(
                                item.title,
                                maxLines: 1,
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
                          ),
                        ),

                        // Type Chip
                        DataCell(
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: typeColor.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(typeIcon, size: 13, color: typeColor),
                                const SizedBox(width: 4),
                                Text(
                                  item.workType.toUpperCase(),
                                  softWrap: false,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: typeColor,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Priority
                        DataCell(
                          Text(
                            '= ${item.priority}',
                            softWrap: false,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: priorityColor,
                            ),
                          ),
                        ),

                        // Status
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                    color: statusDotColor,
                                    shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                item.status,
                                softWrap: false,
                                maxLines: 1,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w500,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF1E293B),
                                ),
                              ),
                            ],
                          ),
                        ),

                        // Assignee(s)
                        DataCell(
                          SizedBox(
                            width: 75,
                            child: item.assignees.isEmpty
                                ? const Text('—',
                                    style: TextStyle(
                                        fontSize: 12, color: Color(0xFF94A3B8)))
                                : Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      SizedBox(
                                        height: 22,
                                        width:
                                            (item.assignees.length.clamp(1, 2) *
                                                    14.0) +
                                                12.0,
                                        child: Stack(
                                          children: item.assignees
                                              .take(2)
                                              .toList()
                                              .asMap()
                                              .entries
                                              .map((entry) {
                                            final idx = entry.key;
                                            final a = entry.value;
                                            final resolvedAvatar =
                                                a.avatarUrl != null
                                                    ? AppConfig.resolveUrl(
                                                        a.avatarUrl!)
                                                    : '';
                                            return Positioned(
                                              left: idx * 14.0,
                                              child: CircleAvatar(
                                                radius: 10,
                                                backgroundColor:
                                                    const Color(0xFFE2E8F0),
                                                backgroundImage:
                                                    resolvedAvatar.isNotEmpty
                                                        ? NetworkImage(
                                                            resolvedAvatar)
                                                        : null,
                                                onBackgroundImageError:
                                                    resolvedAvatar.isNotEmpty
                                                        ? (_, __) {}
                                                        : null,
                                                child: resolvedAvatar.isEmpty
                                                    ? Text(
                                                        a.fullName.isNotEmpty
                                                            ? a.fullName[0]
                                                                .toUpperCase()
                                                            : 'U',
                                                        style: const TextStyle(
                                                            fontSize: 9,
                                                            fontWeight:
                                                                FontWeight
                                                                    .bold),
                                                      )
                                                    : null,
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                                      if (item.assignees.length > 2)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(left: 3),
                                          child: Text(
                                            '+${item.assignees.length - 2}',
                                            style: TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.bold,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .primary),
                                          ),
                                        ),
                                    ],
                                  ),
                          ),
                        ),

                        // Due Date
                        DataCell(
                          Text(
                            item.dueDate != null && item.dueDate!.length >= 10
                                ? item.dueDate!.substring(0, 10)
                                : (item.dueDateFmt ??
                                    WorkSprintDateHelper
                                        .defaultItemDueDateFull),
                            softWrap: false,
                            maxLines: 1,
                            style: TextStyle(
                              fontSize: 12,
                              color: isDark
                                  ? const Color(0xFFCBD5E1)
                                  : const Color(0xFF475569),
                            ),
                          ),
                        ),

                        // Progress
                        DataCell(
                          SizedBox(
                            width: 112,
                            child: Row(
                              children: [
                                Expanded(
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(3),
                                    child: LinearProgressIndicator(
                                      value: item.progressPercentage / 100,
                                      backgroundColor: isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFE2E8F0),
                                      valueColor: AlwaysStoppedAnimation<Color>(
                                        item.progressPercentage >= 100
                                            ? const Color(0xFF10B981)
                                            : Theme.of(context)
                                                .colorScheme
                                                .primary,
                                      ),
                                      minHeight: 5,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  '${item.progressPercentage}%',
                                  softWrap: false,
                                  maxLines: 1,
                                  style: TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                        // Actions menu
                        DataCell(
                          IconButton(
                            icon: const Icon(Icons.more_vert, size: 16),
                            color: const Color(0xFF94A3B8),
                            onPressed: () {
                              setState(() {
                                _activeDrawerItem = item;
                                _isDrawerClosedByUser = false;
                              });
                            },
                          ),
                        ),
                      ],
                    );
                  }).toList(),
                ),
              ),
            );
          },
        ),
        if (items.isEmpty && listState.isLoading)
          Container(
            height: 220,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                SizedBox(
                  width: 24,
                  height: 24,
                  child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      color: Theme.of(context).colorScheme.primary),
                ),
                const SizedBox(height: 12),
                const Text('Loading work items...',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
              ],
            ),
          ),
        if (items.isEmpty && !listState.isLoading)
          Container(
            height: 220,
            alignment: Alignment.center,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.inventory_2_outlined,
                    size: 36,
                    color: isDark
                        ? const Color(0xFF64748B)
                        : const Color(0xFF94A3B8)),
                const SizedBox(height: 10),
                const Text('No work items found matching current filters',
                    style: TextStyle(color: Color(0xFF64748B), fontSize: 13)),
                if (!isRestricted) ...[
                  const SizedBox(height: 12),
                  OutlinedButton.icon(
                    onPressed: () => _handleCreateItem(),
                    icon: const Icon(Icons.add, size: 14),
                    label: const Text('Create Work Item',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: Theme.of(context).colorScheme.primary,
                      side: BorderSide(
                          color: Theme.of(context).colorScheme.primary),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6)),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 8),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildPaginationFooter(
    BuildContext context, {
    required int currentPage,
    required int totalPages,
    required int totalItems,
    required int startIdx,
    required int endIdx,
    required bool isDark,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final isNarrow = constraints.maxWidth < 780;
          final infoWidget = Text(
            totalItems == 0
                ? 'Showing 0 items'
                : 'Showing $startIdx - $endIdx of $totalItems items',
            style: TextStyle(
              fontSize: 12,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          );

          final controlsWidget = SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'Rows per page: ',
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                ),
                DropdownButtonHideUnderline(
                  child: AppSearchableDropdown<int>.fromMenuItems(
                    value: _clientPageSize,
                    isDense: true,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    dropdownColor:
                        isDark ? const Color(0xFF13182C) : Colors.white,
                    items: const [
                      DropdownMenuItem(value: 5, child: Text('5')),
                      DropdownMenuItem(value: 10, child: Text('10')),
                      DropdownMenuItem(value: 20, child: Text('20')),
                      DropdownMenuItem(value: 50, child: Text('50')),
                      DropdownMenuItem(value: 100, child: Text('100')),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _clientPageSize = val;
                          _clientPage = 1;
                        });
                      }
                    },
                  ),
                ),
                const SizedBox(width: 14),
                // Pagination controls
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      icon: const Icon(Icons.first_page_rounded, size: 18),
                      color: currentPage > 1
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFCBD5E1),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: currentPage > 1
                          ? () => setState(() => _clientPage = 1)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.chevron_left_rounded, size: 18),
                      color: currentPage > 1
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFCBD5E1),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: currentPage > 1
                          ? () => setState(() => _clientPage = currentPage - 1)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    ...List.generate(totalPages.clamp(1, 6), (idx) {
                      final p = idx + 1;
                      final isCurrent = p == currentPage;
                      return InkWell(
                        onTap: () => setState(() => _clientPage = p),
                        borderRadius: BorderRadius.circular(4),
                        child: Container(
                          margin: const EdgeInsets.symmetric(horizontal: 3),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: isCurrent
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            '$p',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: isCurrent
                                  ? Colors.white
                                  : (isDark
                                      ? const Color(0xFFCBD5E1)
                                      : const Color(0xFF475569)),
                            ),
                          ),
                        ),
                      );
                    }),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.chevron_right_rounded, size: 18),
                      color: currentPage < totalPages
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFCBD5E1),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: currentPage < totalPages
                          ? () => setState(() => _clientPage = currentPage + 1)
                          : null,
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      icon: const Icon(Icons.last_page_rounded, size: 18),
                      color: currentPage < totalPages
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFCBD5E1),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: currentPage < totalPages
                          ? () => setState(() => _clientPage = totalPages)
                          : null,
                    ),
                  ],
                ),
              ],
            ),
          );

          if (isNarrow) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                infoWidget,
                const SizedBox(height: 8),
                controlsWidget,
              ],
            );
          } else {
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(child: infoWidget),
                const SizedBox(width: 12),
                Flexible(child: controlsWidget),
              ],
            );
          }
        },
      ),
    );
  }

  Widget _buildMultiselectActionBar(List<WorkItemModel> items, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : const Color(0xFFEFF6FF),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.3)),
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
                  'Clear',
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

  void _openBulkChangeStatusDialog(List<String> itemIds) {
    String selectedStatus = 'ACTIVE';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text('Change Status (${itemIds.length} Items)',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: AppSearchableDropdownFormField<String>.fromMenuItems(
            initialValue: selectedStatus,
            decoration: InputDecoration(
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            items: const [
              DropdownMenuItem(value: 'NEW', child: Text('New')),
              DropdownMenuItem(
                  value: 'ACTIVE', child: Text('Active / In Progress')),
              DropdownMenuItem(value: 'RESOLVED', child: Text('Resolved')),
              DropdownMenuItem(value: 'COMPLETED', child: Text('Completed')),
              DropdownMenuItem(value: 'CLOSED', child: Text('Closed')),
            ],
            onChanged: (v) => setDlgState(() => selectedStatus = v ?? 'ACTIVE'),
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
                    await ref.read(workListProvider.notifier).bulkUpdate(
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
        ),
      ),
    );
  }

  void _openBulkChangePriorityDialog(List<String> itemIds) {
    String selectedPriority = 'HIGH';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text('Change Priority (${itemIds.length} Items)',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: AppSearchableDropdownFormField<String>.fromMenuItems(
            initialValue: selectedPriority,
            decoration: InputDecoration(
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            items: const [
              DropdownMenuItem(value: 'CRITICAL', child: Text('Critical')),
              DropdownMenuItem(value: 'HIGH', child: Text('High')),
              DropdownMenuItem(value: 'MEDIUM', child: Text('Medium')),
              DropdownMenuItem(value: 'LOW', child: Text('Low')),
            ],
            onChanged: (v) => setDlgState(() => selectedPriority = v ?? 'HIGH'),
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
                    await ref.read(workListProvider.notifier).bulkUpdate(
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
        ),
      ),
    );
  }

  void _openBulkMoveSprintDialog(List<String> itemIds) async {
    final cachedSprints = ref.read(allSprintsProvider).sprints;
    final sprints = cachedSprints.isNotEmpty
        ? cachedSprints
        : await ref.read(workApiServiceProvider).getSprints();
    String? selectedSprintId =
        sprints.isNotEmpty ? sprints.first.id : 'BACKLOG';
    if (!mounted) return;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          title: Text('Move ${itemIds.length} Items to Sprint',
              style:
                  const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
          content: AppSearchableDropdownFormField<String>.fromMenuItems(
            initialValue: selectedSprintId,
            decoration: InputDecoration(
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            ),
            items: [
              const DropdownMenuItem(
                  value: 'BACKLOG',
                  child: Text('Product Backlog (Unassign Sprint)')),
              ...sprints.map((s) =>
                  DropdownMenuItem(value: s.id, child: Text(s.displayLabel))),
            ],
            onChanged: (v) => setDlgState(() => selectedSprintId = v),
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
                    await ref.read(workListProvider.notifier).bulkUpdate(
                          itemIds: itemIds,
                          sprintId: selectedSprintId,
                        );
                if (!mounted) return;
                setState(() => _selectedItemIds.clear());
                messenger.showSnackBar(
                  SnackBar(
                      content: Text(success
                          ? 'Moved ${itemIds.length} items!'
                          : 'Failed to move items.')),
                );
              },
              child: const Text('Move Items',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        ),
      ),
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
        return await ref.read(workListProvider.notifier).bulkUpdate(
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
        return await ref.read(workListProvider.notifier).bulkUpdate(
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
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Text('Delete ${itemIds.length} Items?',
            style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Color(0xFFEF4444))),
        content: Text(
            'Are you sure you want to delete these ${itemIds.length} work items? This action cannot be undone.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFEF4444)),
            onPressed: () async {
              Navigator.pop(ctx);
              final success =
                  await ref.read(workListProvider.notifier).bulkDelete(itemIds);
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
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }
}
