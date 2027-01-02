import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../models/work_models.dart';
import '../../providers/work_management_provider.dart';
import '../../services/work_api_service.dart';
import '../../utils/work_filter_helper.dart';
import '../../utils/work_hierarchy_helper.dart';
import 'work_assignment_rules_dialog.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class CreateEditWorkItemDialog extends ConsumerStatefulWidget {
  final String? initialWorkType;
  final String? initialStatus;
  final String? initialPriority;
  final String? initialCategory;
  final String? boardId;
  final String? sprintId;
  final String? parentId;
  final WorkItemModel? existingItem;

  const CreateEditWorkItemDialog({
    super.key,
    this.initialWorkType,
    this.initialStatus,
    this.initialPriority,
    this.initialCategory,
    this.boardId,
    this.sprintId,
    this.parentId,
    this.existingItem,
  });

  @override
  ConsumerState<CreateEditWorkItemDialog> createState() =>
      _CreateEditWorkItemDialogState();
}

class _CreateEditWorkItemDialogState
    extends ConsumerState<CreateEditWorkItemDialog> {
  final _formKey = GlobalKey<FormState>();

  late String _workType;
  late String _priority;
  late String _status;
  late String _category;
  String _assignmentMode =
      'INDIVIDUAL'; // 'INDIVIDUAL', 'ROLE', 'CLASS_SECTION'

  final TextEditingController _titleController = TextEditingController();
  final TextEditingController _descController = TextEditingController();
  final TextEditingController _estimateController = TextEditingController();
  final TextEditingController _pointsController = TextEditingController();
  final TextEditingController _tagsController = TextEditingController();
  final TextEditingController _searchUserController = TextEditingController();

  // Academic specific fields
  final TextEditingController _subjectController = TextEditingController();
  final TextEditingController _maxMarksController = TextEditingController();
  final TextEditingController _xpRewardController =
      TextEditingController(text: '20');
  final TextEditingController _checklistInputController =
      TextEditingController();
  final List<Map<String, dynamic>> _checklistDrafts = [];
  final Set<String> _removedChecklistIds = <String>{};
  Map<String, int> _workTypeXpDefaults =
      Map<String, int>.from(WorkApiService.fallbackWorkTypeXpDefaults);
  bool _xpEditedManually = false;

  int _defaultXpForType([String? type]) {
    final t = (type ?? _workType).trim().toUpperCase();
    return _workTypeXpDefaults[t] ??
        WorkApiService.fallbackWorkTypeXpDefaults[t] ??
        20;
  }

  bool _countsTowardResult = false;
  bool _isAcademicEvaluationType([String? type]) {
    final t = (type ?? _workType).trim().toUpperCase();
    return t == 'HOMEWORK' || t == 'ASSIGNMENT';
  }

  DateTime? _dueDate;
  DateTime? _startDate;

  // Assignment states
  List<WorkAssigneeModel> _allUsers = [];
  List<WorkAssigneeModel> _displayedUsers = [];
  final Set<String> _selectedUserIds = {};
  final Map<String, WorkAssigneeModel> _selectedUsersMap = {};

  // Role Assignment Mode
  String _selectedRole = 'teacher';
  String _selectedRoleDept = 'All';

  // Academic Class Assignment Mode
  List<WorkAcademicClassModel> _classesList = [];
  String? _selectedClassId;
  String? _selectedClassName;
  String? _selectedSectionId;
  String? _selectedSectionName;
  String _targetClassRole = 'student';

  // Dynamic Subjects per Class and Institute
  List<Map<String, dynamic>> _allSubjects = [];
  Map<String, List<Map<String, dynamic>>> _classSubjectsMap = {};
  List<Map<String, dynamic>> _currentClassSubjects = [];
  String? _selectedSubjectId;

  // Sprints, Boards & Parent Work Items
  List<WorkBoardModel> _availableBoards = [];
  List<WorkSprintModel> _availableSprints = [];
  List<BacklogEpicModel> _availableEpics = [];
  List<WorkItemModel> _availableStories = [];
  List<WorkItemModel> _allWorkItems = [];
  String? _selectedBoardId;
  String? _selectedSprintId;
  String? _selectedParentId;
  String? _selectedTeamName;

  // Filters for Individual mode
  String _userRoleFilter = 'All';
  String _userDeptFilter = 'All';

  bool _isLoadingUsers = true;
  bool _isLoadingClasses = true;
  bool _isSubmitting = false;
  Timer? _searchDebounce;
  int _previewRequestId = 0;

  final List<String> _types = [
    'TASK',
    'STORY',
    'BUG',
    'EPIC',
    'HOMEWORK',
    'ASSIGNMENT',
  ];

  final List<String> _priorities = [
    'LOW',
    'MEDIUM',
    'HIGH',
    'URGENT',
    'CRITICAL'
  ];
  final List<String> _statuses = [
    'NEW',
    'ACTIVE',
    'RESOLVED',
    'COMPLETED',
    'BLOCKED',
    'CLOSED'
  ];

  List<String> _categories = [
    'Academic',
    'Administration',
    'Department',
    'Examination',
    'Facilities',
    'General',
    'IT Services',
    'Other',
    'Safety',
    'Student Activity',
  ];

  List<String> _departmentsList =
      List<String>.from(WorkFilterHelper.defaultDepartments);

  List<String> _rolesList =
      WorkFilterHelper.defaultRoles.where((r) => r != 'All').toList();

  @override
  void initState() {
    super.initState();
    if (ApiService.isPlatformMode) {
      _types.removeWhere((t) => t == 'HOMEWORK' || t == 'ASSIGNMENT');
      _categories = [
        'Administration',
        'Billing',
        'Compliance',
        'General',
        'Infrastructure',
        'Onboarding',
        'Release',
        'Security',
        'Support',
      ];
    }
    final rawType =
        (widget.initialWorkType ?? widget.existingItem?.workType ?? 'TASK')
            .toUpperCase();
    _workType = _types.contains(rawType) ? rawType : 'TASK';
    if (_isAcademicEvaluationType(_workType)) {
      _assignmentMode = 'CLASS_SECTION';
      _countsTowardResult = widget.existingItem?.countsTowardResult ?? true;
    } else {
      _assignmentMode = 'INDIVIDUAL';
      _countsTowardResult = false;
    }
    if (widget.existingItem == null) {
      _xpRewardController.text = '${_defaultXpForType(_workType)}';
    }

    final rawPriority =
        (widget.initialPriority ?? widget.existingItem?.priority ?? 'MEDIUM')
            .toUpperCase();
    _priority = _priorities.contains(rawPriority) ? rawPriority : 'MEDIUM';

    String rawStatus =
        (widget.initialStatus ?? widget.existingItem?.status ?? 'NEW')
            .toUpperCase();
    if (rawStatus == 'IN PROGRESS' || rawStatus == 'IN_PROGRESS')
      rawStatus = 'ACTIVE';
    if (rawStatus == 'DONE') rawStatus = 'COMPLETED';
    _status = _statuses.contains(rawStatus) ? rawStatus : 'NEW';

    _category = widget.initialCategory ??
        widget.existingItem?.category ??
        (_workType == 'HOMEWORK' || _workType == 'ASSIGNMENT'
            ? 'Academic'
            : 'General');
    if (!_categories.contains(_category))
      _categories = [..._categories, _category]..sort();
    _selectedBoardId = widget.existingItem?.boardId ?? _effectiveBoardId();
    _selectedSprintId = widget.sprintId ?? widget.existingItem?.sprintId;
    _selectedParentId = widget.parentId ?? widget.existingItem?.parentId;
    _selectedTeamName = widget.existingItem?.teamName;

    if (widget.existingItem != null) {
      final item = widget.existingItem!;
      _titleController.text = item.title;
      _descController.text = item.description;
      if (item.estimatedHours > 0)
        _estimateController.text = '${item.estimatedHours}';
      if (item.storyPoints > 0) _pointsController.text = '${item.storyPoints}';
      if (item.dueDate != null) _dueDate = DateTime.tryParse(item.dueDate!);
      if (item.startDate != null)
        _startDate = DateTime.tryParse(item.startDate!);
      if (item.labels.isNotEmpty) _tagsController.text = item.labels.join(', ');
      if (item.assignmentMode != null && item.assignmentMode!.isNotEmpty) {
        _assignmentMode = item.assignmentMode!;
      }
      if (item.classId != null) _selectedClassId = item.classId;
      if (item.className != null) _selectedClassName = item.className;
      if (item.sectionId != null) _selectedSectionId = item.sectionId;
      if (item.sectionName != null) _selectedSectionName = item.sectionName;
      if (item.targetRole != null && item.targetRole!.isNotEmpty) {
        _targetClassRole = item.targetRole!;
        _selectedRole = item.targetRole!;
      }
      if (_isAcademicEvaluationType()) {
        if (item.subjectId != null && item.subjectId!.isNotEmpty) {
          _selectedSubjectId = item.subjectId;
        }
        if (item.subjectName != null && item.subjectName!.isNotEmpty) {
          _subjectController.text = item.subjectName!;
        }
        if (item.maxMarks != null && item.maxMarks! > 0) {
          _maxMarksController.text =
              '${item.maxMarks!.toInt() == item.maxMarks! ? item.maxMarks!.toInt() : item.maxMarks}';
        }
        _countsTowardResult = item.countsTowardResult;
      } else {
        _selectedSubjectId = null;
        _subjectController.clear();
        _maxMarksController.clear();
        _countsTowardResult = false;
      }
      _xpRewardController.text = '${item.xpReward}';
      for (final cl in item.checklists) {
        _checklistDrafts.add({
          'id': cl.id,
          'title': cl.title,
          'is_completed': cl.isCompleted,
          'orig_completed': cl.isCompleted,
          'orig_title': cl.title,
        });
      }
      for (final a in item.assignees) {
        final uid = a.userId.isNotEmpty ? a.userId : a.id;
        if (uid.isNotEmpty) {
          _selectedUserIds.add(uid);
          _selectedUsersMap[uid] = a;
        }
      }
    }

    _loadInitialData();
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _titleController.dispose();
    _descController.dispose();
    _estimateController.dispose();
    _pointsController.dispose();
    _tagsController.dispose();
    _searchUserController.dispose();
    _subjectController.dispose();
    _maxMarksController.dispose();
    _xpRewardController.dispose();
    _checklistInputController.dispose();
    super.dispose();
  }

  String? _effectiveBoardId() {
    if (_selectedBoardId != null &&
        _selectedBoardId != 'all' &&
        _selectedBoardId!.isNotEmpty) {
      return _selectedBoardId;
    }
    if (widget.boardId != null &&
        widget.boardId != 'all' &&
        widget.boardId!.isNotEmpty) {
      return widget.boardId;
    }
    final boardTabState = ref.read(workBoardProvider);
    if (boardTabState.boardId != null &&
        boardTabState.boardId != 'all' &&
        boardTabState.boardId!.isNotEmpty) {
      return boardTabState.boardId;
    }
    final listTabState = ref.read(workListProvider);
    if (listTabState.boardId != null &&
        listTabState.boardId != 'all' &&
        listTabState.boardId!.isNotEmpty) {
      return listTabState.boardId;
    }
    final backlogTabState = ref.read(workBacklogProvider);
    if (backlogTabState.boardId != null &&
        backlogTabState.boardId != 'all' &&
        backlogTabState.boardId!.isNotEmpty) {
      return backlogTabState.boardId;
    }
    if (_availableBoards.isNotEmpty) {
      return _availableBoards.first.id;
    }
    return null;
  }

  Future<void> _loadInitialData() async {
    final api = ref.read(workApiServiceProvider);
    try {
      final activeBoard = _effectiveBoardId();
      final metaFuture = WorkFilterHelper.loadMetadata(api);
      final usersFuture = api.getAssignableUsers(limit: 200);
      final academicOptionsFuture = api.getAcademicOptions();
      final sprintsFuture = api.getSprints(boardId: activeBoard);
      final backlogFuture =
          api.getBacklogTree(boardId: activeBoard, pageSize: 200);
      final allItemsFuture = api.getItemsPaged(pageSize: 500);
      final deptsFuture = api.getDepartments();
      final detailFuture = widget.existingItem != null
          ? api.getItemDetail(widget.existingItem!.id)
          : Future<WorkItemModel?>.value(null);
      final xpDefaultsFuture = api.getWorkXpDefaults();

      final results = await Future.wait([
        metaFuture,
        usersFuture,
        academicOptionsFuture,
        sprintsFuture,
        backlogFuture,
        deptsFuture,
        detailFuture,
        xpDefaultsFuture,
        allItemsFuture,
      ]);
      final meta = results[0] as WorkFilterMetadata;
      final users = results[1] as List<WorkAssigneeModel>;
      final academicData = results[2] as Map<String, dynamic>;
      final sprints = results[3] as List<WorkSprintModel>;
      final backlog = results[4] as Map<String, dynamic>;
      final depts = results[5] as List<String>;
      final freshDetail = results[6] as WorkItemModel?;
      final loadedXpDefaults = results[7] as Map<String, int>;
      final pagedData = results[8] as Map<String, dynamic>;
      final pagedItems =
          (pagedData['items'] as List<WorkItemModel>?) ?? const [];
      _workTypeXpDefaults = loadedXpDefaults;
      if (widget.existingItem == null && !_xpEditedManually) {
        _xpRewardController.text = '${_defaultXpForType(_workType)}';
      }
      final epics = (backlog['epics'] as List<BacklogEpicModel>?) ?? [];
      final items = (backlog['items'] as List<WorkItemModel>?) ?? [];

      if (freshDetail != null) {
        for (final a in freshDetail.assignees) {
          final uid = a.userId.isNotEmpty ? a.userId : a.id;
          if (uid.isNotEmpty && !_selectedUserIds.contains(uid)) {
            _selectedUserIds.add(uid);
            _selectedUsersMap[uid] = a;
          }
        }
        _selectedClassId ??= freshDetail.classId;
        _selectedClassName ??= freshDetail.className;
        _selectedSectionId ??= freshDetail.sectionId;
        _selectedSectionName ??= freshDetail.sectionName;
        if (_isAcademicEvaluationType()) {
          _selectedSubjectId ??= freshDetail.subjectId;
          if (_subjectController.text.trim().isEmpty &&
              (freshDetail.subjectName ?? '').isNotEmpty) {
            _subjectController.text = freshDetail.subjectName!;
          }
          if (_maxMarksController.text.trim().isEmpty &&
              (freshDetail.maxMarks ?? 0) > 0) {
            _maxMarksController.text = '${freshDetail.maxMarks}';
          }
          _countsTowardResult = freshDetail.countsTowardResult;
        } else {
          _selectedSubjectId = null;
          _subjectController.clear();
          _maxMarksController.clear();
          _countsTowardResult = false;
        }
        if (!_xpEditedManually) {
          _xpRewardController.text = '${freshDetail.xpReward}';
        }
      }

      List<WorkAcademicClassModel> classes = [];
      if (academicData['classes'] is List) {
        classes = (academicData['classes'] as List)
            .map((c) => WorkAcademicClassModel.fromJson(c))
            .toList();
      }

      List<Map<String, dynamic>> allSubjects = [];
      if (academicData['all_subjects'] is List) {
        allSubjects = (academicData['all_subjects'] as List)
            .map((s) =>
                s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{})
            .toList();
      } else if (academicData['subjects'] is List) {
        allSubjects = (academicData['subjects'] as List)
            .map((s) =>
                s is Map ? Map<String, dynamic>.from(s) : <String, dynamic>{})
            .toList();
      }

      Map<String, List<Map<String, dynamic>>> classSubjectsMap = {};
      if (academicData['class_subjects'] is Map) {
        (academicData['class_subjects'] as Map).forEach((k, v) {
          if (v is List) {
            classSubjectsMap[k.toString()] = v
                .map((s) => s is Map
                    ? Map<String, dynamic>.from(s)
                    : <String, dynamic>{})
                .toList();
          }
        });
      }

      if (mounted) {
        setState(() {
          _availableBoards = meta.boards;
          if (_selectedBoardId == null ||
              _selectedBoardId == 'all' ||
              _selectedBoardId!.isEmpty) {
            if (freshDetail?.boardId != null &&
                freshDetail!.boardId!.isNotEmpty) {
              _selectedBoardId = freshDetail.boardId;
            } else if (_availableBoards.isNotEmpty) {
              _selectedBoardId = _availableBoards.first.id;
            }
          }
          if (meta.roles.isNotEmpty) {
            final cleanRoles = meta.roles.where((r) => r != 'All').toList();
            if (cleanRoles.isNotEmpty) {
              _rolesList = cleanRoles;
              if (!_rolesList
                  .any((r) => r.toLowerCase() == _selectedRole.toLowerCase())) {
                _selectedRole = _rolesList.firstWhere(
                  (r) => r.toLowerCase() == 'teacher',
                  orElse: () => _rolesList.first,
                );
              }
            }
          }
          final mergedDepts = <String>{
            ...WorkFilterHelper.defaultDepartments.where((d) => d != 'All'),
            ...depts.where((d) => d.trim().isNotEmpty),
          }.toList()
            ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          _departmentsList = ['All', ...mergedDepts];

          final lookupCats =
              WorkFilterHelper.areaOptions.where((c) => c != 'All').toList();
          if (lookupCats.isNotEmpty) {
            _categories = <String>{...lookupCats, 'General', _category}.toList()
              ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
          }

          _allUsers = users;
          if (_assignmentMode == 'CLASS_SECTION') {
            _displayedUsers = [];
            _isLoadingUsers = true;
          } else {
            _displayedUsers = users;
            _isLoadingUsers = false;
          }

          _classesList = classes;
          _allSubjects = allSubjects;
          _classSubjectsMap = classSubjectsMap;
          _isLoadingClasses = false;
          if (classes.isNotEmpty) {
            final preferredClass = classes.firstWhere(
              (c) => c.sections.isNotEmpty,
              orElse: () => classes.first,
            );
            _selectedClassId ??= preferredClass.id;
            _selectedClassName ??= preferredClass.name;
            final currentCls = classes.firstWhere(
              (c) => c.id == _selectedClassId,
              orElse: () => preferredClass,
            );
            if (currentCls.sections.isNotEmpty &&
                (_selectedSectionId == null ||
                    !currentCls.sections
                        .any((s) => s.id == _selectedSectionId))) {
              _selectedSectionId = currentCls.sections.first.id;
              _selectedSectionName = currentCls.sections.first.name;
            }
          }

          // Compute dynamic subjects for the selected class
          if (_selectedClassId != null &&
              _classSubjectsMap.containsKey(_selectedClassId) &&
              _classSubjectsMap[_selectedClassId]!.isNotEmpty) {
            _currentClassSubjects = _classSubjectsMap[_selectedClassId]!;
          } else {
            _currentClassSubjects = allSubjects;
          }

          // Default or match subject strictly for HOMEWORK / ASSIGNMENT
          if (_isAcademicEvaluationType()) {
            if (_subjectController.text.trim().isNotEmpty) {
              final match = _currentClassSubjects.firstWhere(
                (s) =>
                    s['name']?.toString().toLowerCase() ==
                    _subjectController.text.trim().toLowerCase(),
                orElse: () => _allSubjects.firstWhere(
                  (s) =>
                      s['name']?.toString().toLowerCase() ==
                      _subjectController.text.trim().toLowerCase(),
                  orElse: () => {},
                ),
              );
              if (match.isNotEmpty) {
                _selectedSubjectId = match['id']?.toString();
                _subjectController.text =
                    match['name']?.toString() ?? _subjectController.text;
              }
            } else if (_currentClassSubjects.isNotEmpty) {
              _selectedSubjectId =
                  _currentClassSubjects.first['id']?.toString();
              _subjectController.text =
                  _currentClassSubjects.first['name']?.toString() ?? '';
            }
          }

          _availableSprints = sprints;
          _availableEpics = epics;
          _allWorkItems = WorkHierarchyHelper.flattenDeduplicated([
            ...epics.map((e) => e.toWorkItem()),
            ...items,
            ...pagedItems,
          ]);
          _availableStories = _allWorkItems
              .where((i) => i.workType.toUpperCase() == 'STORY')
              .toList();
          if (widget.existingItem != null &&
              _checklistDrafts.isEmpty &&
              freshDetail != null &&
              freshDetail.checklists.isNotEmpty) {
            for (final cl in freshDetail.checklists) {
              _checklistDrafts.add({
                'id': cl.id,
                'title': cl.title,
                'is_completed': cl.isCompleted,
                'orig_completed': cl.isCompleted,
                'orig_title': cl.title,
              });
            }
          }

          // Auto-default Parent Epic only when CREATING a STORY while an Epic is actively selected
          if (widget.existingItem == null && _workType == 'STORY') {
            final activeEpic = ref.read(workBacklogProvider).selectedEpic;
            if (_selectedParentId == null && activeEpic != null) {
              final match = epics.firstWhere(
                (e) =>
                    (activeEpic.id.isNotEmpty && e.id == activeEpic.id) ||
                    (activeEpic.itemNumber.isNotEmpty &&
                        e.itemNumber.toUpperCase() ==
                            activeEpic.itemNumber.toUpperCase()),
                orElse: () => activeEpic,
              );
              _selectedParentId =
                  match.id.isNotEmpty ? match.id : match.itemNumber;
            } else if (_selectedParentId != null) {
              for (final e in epics) {
                if (e.id == _selectedParentId ||
                    e.itemNumber.toUpperCase() ==
                        _selectedParentId!.toUpperCase()) {
                  _selectedParentId = e.id.isNotEmpty ? e.id : e.itemNumber;
                  break;
                }
              }
            }
          }
        });

        if (mounted && _assignmentMode == 'CLASS_SECTION') {
          _refreshPreview();
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _isLoadingUsers = false;
          _isLoadingClasses = false;
        });
      }
    }
  }

  void _onSearchUserChanged(String val) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (_assignmentMode == 'CLASS_SECTION' || _assignmentMode == 'ROLE') {
        _refreshPreview();
      } else {
        _filterUsers();
      }
    });
  }

  void _filterUsers() {
    final query = _searchUserController.text.trim().toLowerCase();
    final rf = _userRoleFilter.toLowerCase().trim();
    setState(() {
      _displayedUsers = _allUsers.where((u) {
        final ur = u.role.toLowerCase().trim();
        final matchesRole = _userRoleFilter == 'All' ||
            ur == rf ||
            ur.contains(rf) ||
            rf.contains(ur);
        final matchesDept = _userDeptFilter == 'All' ||
            (u.department != null &&
                u.department!
                    .toLowerCase()
                    .contains(_userDeptFilter.toLowerCase()));
        final matchesQuery = query.isEmpty ||
            u.fullName.toLowerCase().contains(query) ||
            (u.email != null && u.email!.toLowerCase().contains(query)) ||
            (u.rollNumber != null && u.rollNumber!.contains(query)) ||
            (u.className != null && u.className!.toLowerCase().contains(query));
        return matchesRole && matchesDept && matchesQuery;
      }).toList();
    });
  }

  Future<void> _refreshPreview() async {
    final reqId = ++_previewRequestId;
    setState(() => _isLoadingUsers = true);
    final api = ref.read(workApiServiceProvider);
    try {
      List<WorkAssigneeModel> res = [];
      if (_assignmentMode == 'ROLE') {
        res = await api.previewAssignees(
          assignmentMode: 'ROLE',
          targetRole: _selectedRole,
          department: _selectedRoleDept != 'All' ? _selectedRoleDept : null,
          q: _searchUserController.text.trim(),
        );
      } else if (_assignmentMode == 'CLASS_SECTION') {
        if (_classesList.isNotEmpty) {
          final cls = _classesList.firstWhere(
            (c) => c.id == _selectedClassId,
            orElse: () => _classesList.firstWhere((c) => c.sections.isNotEmpty,
                orElse: () => _classesList.first),
          );
          if (_selectedClassId != cls.id) {
            _selectedClassId = cls.id;
            _selectedClassName = cls.name;
          }
          if (cls.sections.isNotEmpty &&
              (_selectedSectionId == null ||
                  !cls.sections.any((s) => s.id == _selectedSectionId))) {
            _selectedSectionId = cls.sections.first.id;
            _selectedSectionName = cls.sections.first.name;
          }
        }
        res = await api.previewAssignees(
          assignmentMode: 'CLASS_SECTION',
          targetRole: _targetClassRole,
          classId: _selectedClassId,
          className: _selectedClassName,
          sectionId: _selectedSectionId,
          sectionName: _selectedSectionName,
          q: _searchUserController.text.trim(),
        );
      } else {
        res = await api.getAssignableUsers(
          q: _searchUserController.text.trim(),
          role: _userRoleFilter != 'All' ? _userRoleFilter : null,
          department: _userDeptFilter != 'All' ? _userDeptFilter : null,
          limit: 150,
        );
      }

      if (mounted && reqId == _previewRequestId) {
        setState(() {
          _displayedUsers = res;
          _isLoadingUsers = false;
        });
      }
    } catch (_) {
      if (mounted && reqId == _previewRequestId) {
        setState(() => _isLoadingUsers = false);
      }
    }
  }

  void _toggleUserSelection(WorkAssigneeModel user) {
    final uid = user.userId.isNotEmpty ? user.userId : user.id;
    setState(() {
      if (_selectedUserIds.contains(uid)) {
        _selectedUserIds.remove(uid);
        _selectedUsersMap.remove(uid);
      } else {
        _selectedUserIds.add(uid);
        _selectedUsersMap[uid] = user;
      }
    });
  }

  void _selectAllDisplayedUsers() {
    setState(() {
      for (final u in _displayedUsers) {
        final uid = u.userId.isNotEmpty ? u.userId : u.id;
        _selectedUserIds.add(uid);
        _selectedUsersMap[uid] = u;
      }
    });
  }

  void _clearSelectedUsers() {
    setState(() {
      _selectedUserIds.clear();
      _selectedUsersMap.clear();
    });
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    setState(() => _isSubmitting = true);
    final api = ref.read(workApiServiceProvider);

    final bool isEdit = widget.existingItem != null;
    final isAcademicEval = _isAcademicEvaluationType();
    final payload = <String, dynamic>{
      'title': _titleController.text.trim(),
      'description': _descController.text.trim(),
      'work_type': _workType,
      'priority': _priority,
      'status': _status,
      'category': _category,
      'board_id': _effectiveBoardId(),
      'sprint_id': _selectedSprintId,
      'parent_id': _selectedParentId,
      'team_name': _selectedTeamName,
      'estimated_hours':
          double.tryParse(_estimateController.text.trim()) ?? 0.0,
      'story_points': double.tryParse(_pointsController.text.trim()) ?? 0.0,
      'start_date': _startDate?.toIso8601String().substring(0, 10),
      'due_date': _dueDate?.toIso8601String().substring(0, 10),
      'assignee_ids': _selectedUserIds.toList(),
      'assignment_mode': _assignmentMode,
      'target_role': _assignmentMode == 'ROLE'
          ? _selectedRole
          : (_assignmentMode == 'CLASS_SECTION' ? _targetClassRole : null),
      'class_id': _assignmentMode == 'CLASS_SECTION' ? _selectedClassId : null,
      'class_name':
          _assignmentMode == 'CLASS_SECTION' ? _selectedClassName : null,
      'section_id':
          _assignmentMode == 'CLASS_SECTION' ? _selectedSectionId : null,
      'section_name':
          _assignmentMode == 'CLASS_SECTION' ? _selectedSectionName : null,
      'is_class_wide': false,
      'labels': _tagsController.text.isNotEmpty
          ? _tagsController.text
              .split(',')
              .map((e) => e.trim())
              .where((e) => e.isNotEmpty)
              .toList()
          : [],
      // Academic Evaluation applies strictly to HOMEWORK and ASSIGNMENT types only
      'subject_id': isAcademicEval ? _selectedSubjectId : null,
      'subject_name':
          isAcademicEval && _subjectController.text.trim().isNotEmpty
              ? _subjectController.text.trim()
              : null,
      'max_marks': isAcademicEval && _countsTowardResult
          ? (double.tryParse(_maxMarksController.text.trim()) ?? 0.0)
          : 0.0,
      'counts_toward_result': isAcademicEval ? _countsTowardResult : false,
      // XP reward is strictly create-only
      if (!isEdit)
        'xp_reward': int.tryParse(_xpRewardController.text.trim()) ?? 0,
      if (!isEdit && _checklistDrafts.isNotEmpty)
        'checklists': _checklistDrafts
            .map((c) => {
                  'title': (c['title'] ?? '').toString().trim(),
                  'is_completed': c['is_completed'] == true,
                })
            .where((c) => (c['title'] as String).isNotEmpty)
            .toList(),
    };

    final Map<String, dynamic> result;
    if (isEdit) {
      final updateRes =
          await api.updateItemDetailed(widget.existingItem!.id, payload);
      final success = updateRes['success'] == true;
      if (success) {
        final itemId = widget.existingItem!.id;
        for (final delId in _removedChecklistIds) {
          await api.deleteChecklistEntry(delId);
        }
        for (final cl in _checklistDrafts) {
          final cid = cl['id']?.toString() ?? '';
          final cTitle = (cl['title'] ?? '').toString().trim();
          final cDone = cl['is_completed'] == true;
          if (cTitle.isEmpty) continue;
          if (cid.isEmpty) {
            await api.addChecklistEntry(itemId, cTitle);
          } else if (cDone != (cl['orig_completed'] == true) ||
              cTitle != (cl['orig_title'] ?? '').toString()) {
            await api.updateChecklistEntry(
              cid,
              title: cTitle,
              isCompleted: cDone,
            );
          }
        }
      }
      result = {
        'success': success,
        if (updateRes['error'] != null) 'error': updateRes['error'],
        'item_number': widget.existingItem!.itemNumber,
        if (api.lastXpDisbursement != null) 'xp_disbursement': api.lastXpDisbursement,
      };
    } else {
      result = await api.createWorkItem(payload);
    }

    if (result.isNotEmpty &&
        (result['success'] == true ||
            result.containsKey('item_id') ||
            result.containsKey('id'))) {
      api.invalidateCache();
      ref.read(workBoardProvider.notifier).loadBoard(forceRefresh: true);
      ref.read(workListProvider.notifier).loadPagedItems(forceRefresh: true);
      ref.read(workBacklogProvider.notifier).loadBacklog(forceRefresh: true);
      ref
          .read(workSprintDashboardProvider.notifier)
          .loadSprintDashboard(forceRefresh: true);
      ref.read(allSprintsProvider.notifier).loadSprints(forceRefresh: true);
      final teamNotifier = ref.read(workSprintTeamProvider.notifier);
      teamNotifier.loadTeams(silent: true, forceRefresh: true);
      final teamState = ref.read(workSprintTeamProvider);
      if (teamState.selectedTeamId != null) {
        teamNotifier.loadTeamDetail(teamState.selectedTeamId!, silent: true);
      }
      ref.read(workOverviewProvider.notifier).loadOverview();
      if (mounted) {
        final xpDisb = result['xp_disbursement'] as Map<String, dynamic>?;
        final xpMsg = (xpDisb != null && xpDisb['newly_awarded'] == true)
            ? ' ⚡ Disbursed ${xpDisb['per_member_xp']} XP each to ${xpDisb['awarded_count']} member(s)!'
            : '';
        Navigator.of(context).pop(true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (isEdit
                      ? 'Updated ${widget.existingItem!.itemNumber} successfully!'
                      : 'Created ${result['item_number'] ?? 'Work Item'} assigned to ${_selectedUserIds.length} member(s)!') +
                  xpMsg,
            ),
            backgroundColor: const Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } else {
      if (mounted) {
        setState(() => _isSubmitting = false);
        final errText = result['error']?.toString();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              (errText != null && errText.isNotEmpty)
                  ? errText
                  : 'Failed to save work item. Please verify fields and try again.',
            ),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    }
  }

  Color _getRoleColor(String role) {
    switch (role.toLowerCase()) {
      case 'admin':
      case 'super_admin':
        return const Color(0xFF8B5CF6); // Purple
      case 'teacher':
        return const Color(0xFF10B981); // Emerald
      case 'student':
        return const Color(0xFF3B82F6); // Blue
      case 'staff':
      case 'support':
        return const Color(0xFFF59E0B); // Amber
      case 'hostel':
        return const Color(0xFF14B8A6); // Teal
      case 'security':
        return const Color(0xFFF97316); // Orange
      default:
        return const Color(0xFF64748B); // Slate
    }
  }

  Color _getTypeColor(String type) {
    switch (type.toUpperCase()) {
      case 'TASK':
        return Theme.of(context).colorScheme.primary;
      case 'STORY':
        return const Color(0xFF059669);
      case 'BUG':
        return const Color(0xFFE11D48);
      case 'EPIC':
        return const Color(0xFF7C3AED);
      case 'HOMEWORK':
        return Theme.of(context).colorScheme.primary;
      case 'ASSIGNMENT':
        return Theme.of(context).colorScheme.primary;
      default:
        return const Color(0xFF0284C7);
    }
  }

  IconData _getTypeIcon(String type) {
    switch (type.toUpperCase()) {
      case 'TASK':
        return Icons.check_circle_outline_rounded;
      case 'STORY':
        return Icons.bookmark_border_rounded;
      case 'BUG':
        return Icons.bug_report_outlined;
      case 'EPIC':
        return Icons.stars_rounded;
      case 'HOMEWORK':
        return Icons.menu_book_rounded;
      case 'ASSIGNMENT':
        return Icons.assignment_outlined;
      default:
        return Icons.work_outline_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final isWide = screenWidth > 820;

    return Dialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      backgroundColor: isDark ? const Color(0xFF13182C) : Colors.white,
      insetPadding: EdgeInsets.symmetric(
        horizontal: screenWidth < 600 ? 10 : 20,
        vertical: screenWidth < 600 ? 12 : 20,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 980,
          maxHeight: MediaQuery.of(context).size.height * 0.92,
        ),
        child: Form(
          key: _formKey,
          child: Column(
            children: [
              // 1. Top Header Bar
              _buildTopHeader(isDark),

              // 2. Type Selector Pills Bar
              _buildTypeSelectorBar(isDark),

              const Divider(height: 1, color: Color(0xFF334155)),

              // 3. Main Content: 2-Column Split
              Expanded(
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          // Left Column: Work Specifications (54%)
                          Expanded(
                            flex: 54,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(22),
                              child: _buildSpecificationsColumn(isDark),
                            ),
                          ),
                          VerticalDivider(
                            width: 1,
                            thickness: 1,
                            color: isDark
                                ? const Color(0xFF13182C)
                                : const Color(0xFFE2E8F0),
                          ),
                          // Right Column: Smart Assignment Engine (46%)
                          Expanded(
                            flex: 46,
                            child: SingleChildScrollView(
                              padding: const EdgeInsets.all(22),
                              child: _buildAssignmentEngineColumn(isDark),
                            ),
                          ),
                        ],
                      )
                    : SingleChildScrollView(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          children: [
                            _buildSpecificationsColumn(isDark),
                            const SizedBox(height: 24),
                            const Divider(),
                            _buildAssignmentEngineColumn(isDark),
                          ],
                        ),
                      ),
              ),

              const Divider(height: 1, color: Color(0xFF334155)),

              // 4. Footer Summary & Action Buttons
              _buildFooter(isDark),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(bool isDark) {
    return Container(
      padding: const EdgeInsets.fromLTRB(24, 18, 16, 14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : const Color(0xFFF8FAFC),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: _getTypeColor(_workType).withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(_getTypeIcon(_workType),
                color: _getTypeColor(_workType), size: 22),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      widget.existingItem != null
                          ? 'Edit ${widget.existingItem!.itemNumber}'
                          : 'Create New Work Item',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: _getTypeColor(_workType).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: _getTypeColor(_workType)
                                .withValues(alpha: 0.3)),
                      ),
                      child: Text(
                        _workType,
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: _getTypeColor(_workType),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  'Enterprise Work Management • Define specifications, effort & dispatch to audience',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.close_rounded),
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            onPressed: () => Navigator.of(context).pop(),
          ),
        ],
      ),
    );
  }

  Widget _buildTypeSelectorBar(bool isDark) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      color: isDark ? const Color(0xFF131D31) : const Color(0xFFF1F5F9),
      child: Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Text(
              'Work Type',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color:
                    isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
              ),
            ),
          ),
          ..._types.map((type) {
            final isSelected = _workType == type;
            final color = _getTypeColor(type);
            return InkWell(
              onTap: () => setState(() {
                _workType = type;
                // Clear selected parent if it is no longer valid under the new work type
                if (_selectedParentId != null && _selectedParentId!.isNotEmpty) {
                  final eligible = WorkHierarchyHelper.eligibleParentCandidates(
                    childType: type,
                    childId: widget.existingItem?.id,
                    allItems: _allWorkItems,
                  );
                  final stillValid = eligible.any((c) =>
                      c.id == _selectedParentId ||
                      c.itemNumber.toUpperCase() ==
                          _selectedParentId!.toUpperCase());
                  if (!stillValid) {
                    _selectedParentId = null;
                  }
                }
                if (widget.existingItem == null &&
                    type == 'STORY' &&
                    _selectedParentId == null) {
                  final activeEpic = ref.read(workBacklogProvider).selectedEpic;
                  if (activeEpic != null) {
                    final match = _availableEpics.firstWhere(
                      (e) =>
                          (activeEpic.id.isNotEmpty && e.id == activeEpic.id) ||
                          (activeEpic.itemNumber.isNotEmpty &&
                              e.itemNumber.toUpperCase() ==
                                  activeEpic.itemNumber.toUpperCase()),
                      orElse: () => activeEpic,
                    );
                    _selectedParentId =
                        match.id.isNotEmpty ? match.id : match.itemNumber;
                  }
                }
                if (_isAcademicEvaluationType(type)) {
                  _category = 'Academic';
                  _assignmentMode = 'CLASS_SECTION';
                  _countsTowardResult = (widget.existingItem != null &&
                          widget.existingItem!.workType.toUpperCase() ==
                              type.toUpperCase())
                      ? widget.existingItem!.countsTowardResult
                      : true;
                  if (!_xpEditedManually && widget.existingItem == null) {
                    _xpRewardController.text = '${_defaultXpForType(type)}';
                  }
                  if (_classesList.isNotEmpty) {
                    final cls = _classesList.firstWhere(
                      (c) => c.id == _selectedClassId,
                      orElse: () => _classesList.firstWhere(
                          (c) => c.sections.isNotEmpty,
                          orElse: () => _classesList.first),
                    );
                    _selectedClassId = cls.id;
                    _selectedClassName = cls.name;
                    if (cls.sections.isNotEmpty &&
                        (_selectedSectionId == null ||
                            !cls.sections
                                .any((s) => s.id == _selectedSectionId))) {
                      _selectedSectionId = cls.sections.first.id;
                      _selectedSectionName = cls.sections.first.name;
                    }
                  }
                  if (_subjectController.text.trim().isEmpty &&
                      _currentClassSubjects.isNotEmpty) {
                    _selectedSubjectId =
                        _currentClassSubjects.first['id']?.toString();
                    _subjectController.text =
                        _currentClassSubjects.first['name']?.toString() ?? '';
                  }
                  _selectedUserIds.clear();
                  _selectedUsersMap.clear();
                  _displayedUsers = [];
                  _isLoadingUsers = true;
                  _refreshPreview();
                } else {
                  _countsTowardResult = false;
                  _selectedSubjectId = null;
                  _subjectController.clear();
                  _maxMarksController.clear();
                  if (!_xpEditedManually && widget.existingItem == null) {
                    _xpRewardController.text = '${_defaultXpForType(type)}';
                  }
                  _assignmentMode = 'INDIVIDUAL';
                  _filterUsers();
                }
              }),
              borderRadius: BorderRadius.circular(8),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: isSelected
                      ? color
                      : (isDark ? const Color(0xFF13182C) : Colors.white),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isSelected
                        ? color
                        : (isDark
                            ? const Color(0xFF1F293D)
                            : const Color(0xFFCBD5E1)),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      _getTypeIcon(type),
                      size: 15,
                      color: isSelected
                          ? Colors.white
                          : (isDark
                              ? const Color(0xFFCBD5E1)
                              : const Color(0xFF475569)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      type,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight:
                            isSelected ? FontWeight.w700 : FontWeight.w500,
                        color: isSelected
                            ? Colors.white
                            : (isDark
                                ? const Color(0xFFCBD5E1)
                                : const Color(0xFF475569)),
                      ),
                    ),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _responsivePair(Widget left, Widget right, {double breakpoint = 400}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < breakpoint) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              left,
              const SizedBox(height: 12),
              right,
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: left),
            const SizedBox(width: 14),
            Expanded(child: right),
          ],
        );
      },
    );
  }

  Widget _buildSpecificationsColumn(bool isDark) {
    final isAcademic = _isAcademicEvaluationType();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(
            'Work Item Specifications', Icons.tune_rounded, isDark),
        const SizedBox(height: 14),

        // Title
        _buildLabel('Title *', isDark),
        const SizedBox(height: 6),
        TextFormField(
          controller: _titleController,
          validator: (v) =>
              v == null || v.trim().isEmpty ? 'Title is required' : null,
          style: TextStyle(
              fontSize: 13, color: isDark ? Colors.white : Colors.black),
          decoration: _inputDecoration(
            'e.g., Prepare and submit Unit-3 Mathematics Assignment',
            isDark,
            prefixIcon: Icons.title_rounded,
          ),
        ),
        const SizedBox(height: 16),

        // Description
        Wrap(
          spacing: 6,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          alignment: WrapAlignment.spaceBetween,
          children: [
            _buildLabel('Description', isDark),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: [
                _buildTemplateSnippet('Acceptance Criteria', isDark),
                _buildTemplateSnippet('Steps', isDark),
              ],
            ),
          ],
        ),
        const SizedBox(height: 6),
        TextFormField(
          controller: _descController,
          maxLines: 4,
          style: TextStyle(
              fontSize: 13, color: isDark ? Colors.white : Colors.black),
          decoration: _inputDecoration(
            'Detailed instructions, deliverables, requirements or acceptance criteria...',
            isDark,
          ),
        ),
        const SizedBox(height: 18),

        // Status & Priority Row
        _responsivePair(
          _buildStatusDropdown(isDark),
          _buildPriorityDropdown(isDark),
        ),
        const SizedBox(height: 16),

        // Category & Target Team Row
        _responsivePair(
          _buildDropdown(
            label: 'Category',
            value:
                _categories.contains(_category) ? _category : _categories.first,
            items: _categories,
            onChanged: (v) => setState(() => _category = v!),
            isDark: isDark,
          ),
          _buildTeamDropdown(isDark),
        ),
        const SizedBox(height: 16),

        // Effort & Story Points
        _responsivePair(
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildLabel('Story Points', isDark),
              const SizedBox(height: 6),
              TextFormField(
                controller: _pointsController,
                keyboardType: TextInputType.number,
                style: TextStyle(
                    fontSize: 13, color: isDark ? Colors.white : Colors.black),
                decoration: _inputDecoration('e.g., 5', isDark,
                    prefixIcon: Icons.star_border_rounded),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildLabel('Estimated Hours', isDark),
              const SizedBox(height: 6),
              TextFormField(
                controller: _estimateController,
                keyboardType: TextInputType.number,
                style: TextStyle(
                    fontSize: 13, color: isDark ? Colors.white : Colors.black),
                decoration: _inputDecoration('e.g., 16', isDark,
                    prefixIcon: Icons.schedule_rounded),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Start Date & Due Date Row
        _responsivePair(
          _buildDatePicker(
            label: 'Start Date',
            selectedDate: _startDate,
            onSelect: (d) => setState(() => _startDate = d),
            isDark: isDark,
          ),
          _buildDatePicker(
            label: 'Due Date',
            selectedDate: _dueDate,
            onSelect: (d) => setState(() => _dueDate = d),
            isDark: isDark,
          ),
        ),
        const SizedBox(height: 16),

        // Target Board & Sprint Row
        _buildBoardDropdown(isDark),
        const SizedBox(height: 16),

        // Target Sprint & Parent Work Item Row
        _responsivePair(
          _buildSprintDropdown(isDark),
          _buildParentDropdown(isDark),
        ),
        const SizedBox(height: 16),

        // Academic Extra Fields (Strictly shown ONLY for HOMEWORK & ASSIGNMENT)
        if (isAcademic) ...[
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: isDark
                  ? const Color(0xFF13182C).withValues(alpha: 0.6)
                  : const Color(0xFFF1F5F9),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: const Color(0xFF3B82F6).withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.school_rounded,
                        color: Color(0xFF3B82F6), size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Academic Evaluation Specifications',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                LayoutBuilder(
                  builder: (context, constraints) {
                    final subjectCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildLabel('Subject', isDark),
                        const SizedBox(height: 4),
                        _buildSubjectDropdown(isDark),
                      ],
                    );
                    final maxMarksCol = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildLabel('Max Marks', isDark),
                        const SizedBox(height: 4),
                        TextFormField(
                          controller: _maxMarksController,
                          keyboardType: TextInputType.number,
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white : Colors.black),
                          decoration:
                              _inputDecoration('Marks (e.g. 50)', isDark),
                        ),
                      ],
                    );
                    if (constraints.maxWidth < 430) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          subjectCol,
                          if (_countsTowardResult) ...[
                            const SizedBox(height: 10),
                            maxMarksCol,
                          ],
                        ],
                      );
                    }
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: subjectCol),
                        if (_countsTowardResult) ...[
                          const SizedBox(width: 12),
                          Expanded(child: maxMarksCol),
                        ],
                      ],
                    );
                  },
                ),
                const SizedBox(height: 8),
                Text(
                  'Academic Year is automatically derived from Start / Due Date in Results & Assessment.',
                  style: TextStyle(
                      fontSize: 10.5,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B)),
                ),
                const SizedBox(height: 10),
                Material(
                  color: _countsTowardResult
                      ? const Color(0xFF10B981).withValues(alpha: 0.08)
                      : const Color(0xFFF59E0B).withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                        color: (_countsTowardResult
                                ? const Color(0xFF10B981)
                                : const Color(0xFFF59E0B))
                            .withValues(alpha: 0.35),
                      ),
                    ),
                    child: SwitchListTile.adaptive(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      value: _countsTowardResult,
                      onChanged: (v) => setState(() => _countsTowardResult = v),
                      title: Text(
                        _countsTowardResult
                            ? 'Counts Toward Academic Results & Report Card'
                            : 'XP Improvement / Practice Only (Excluded from Results)',
                        style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A)),
                      ),
                      subtitle: Text(
                        _countsTowardResult
                            ? 'Syncs into Results & Assessment and earns XP on completion'
                            : 'Students earn XP Points without affecting official academic grades',
                        style: TextStyle(
                            fontSize: 10.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // XP Reward Points & Leaderboard Equal Split (Available for ALL Work Item Types)
        Builder(
          builder: (context) {
            final poolXp = int.tryParse(_xpRewardController.text.trim()) ?? 0;
            final typeDef = _defaultXpForType(_workType);
            final effectiveCount = _selectedUserIds.isNotEmpty
                ? _selectedUserIds.length
                : (_assignmentMode != 'INDIVIDUAL' ? _displayedUsers.length : 0);
            final perMember = effectiveCount > 1 && poolXp > 0
                ? (poolXp >= effectiveCount ? (poolXp ~/ effectiveCount) : 1)
                : poolXp;
            return Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1A152E).withValues(alpha: 0.7)
                    : const Color(0xFFFFFBEB),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.bolt_rounded,
                          color: Color(0xFFD97706), size: 17),
                      const SizedBox(width: 6),
                      Expanded(
                        child: Text(
                          widget.existingItem != null
                              ? 'Leaderboard XP Reward (Locked after creation)'
                              : 'Leaderboard XP Reward ($_workType)',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: isDark
                                ? Colors.white
                                : const Color(0xFF0F172A),
                          ),
                        ),
                      ),
                      if (widget.existingItem == null)
                        TextButton(
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 2),
                            minimumSize: Size.zero,
                            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                          ),
                          onPressed: () {
                            setState(() {
                              _xpEditedManually = false;
                              _xpRewardController.text = '$typeDef';
                            });
                          },
                          child: Text(
                            'Default: $typeDef XP',
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w700),
                          ),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: const Text(
                            'Create-only',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFFB45309),
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: TextFormField(
                          controller: _xpRewardController,
                          enabled: widget.existingItem == null,
                          readOnly: widget.existingItem != null,
                          keyboardType: TextInputType.number,
                          onChanged: (_) =>
                              setState(() => _xpEditedManually = true),
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: widget.existingItem != null
                                  ? (isDark
                                      ? const Color(0xFF94A3B8)
                                      : const Color(0xFF64748B))
                                  : (isDark ? Colors.white : Colors.black)),
                          decoration: _inputDecoration('e.g., $typeDef', isDark,
                              prefixIcon: widget.existingItem != null
                                  ? Icons.lock_outline_rounded
                                  : Icons.emoji_events_outlined),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                          decoration: BoxDecoration(
                            color: isDark
                                ? const Color(0xFF13182C)
                                : Colors.white,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: const Color(0xFFF59E0B)
                                  .withValues(alpha: 0.25),
                            ),
                          ),
                          child: Text(
                            poolXp <= 0
                                ? '0 XP • No leaderboard payout'
                                : (effectiveCount > 1
                                    ? 'Even Split: $perMember XP × $effectiveCount members'
                                    : (effectiveCount == 1
                                        ? '$poolXp XP → 1 assignee on Complete'
                                        : '$poolXp XP pool • Disburses on Complete')),
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: isDark
                                  ? const Color(0xFFFDE68A)
                                  : const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
        const SizedBox(height: 16),

        // Tags / Labels
        _buildLabel('Tags / Labels (comma separated)', isDark),
        const SizedBox(height: 6),
        TextFormField(
          controller: _tagsController,
          style: TextStyle(
              fontSize: 13, color: isDark ? Colors.white : Colors.black),
          decoration: _inputDecoration(
              ApiService.isPlatformMode
                  ? 'e.g., Release, Infrastructure, Billing'
                  : 'e.g., Mathematics, Homework, Term-1',
              isDark,
              prefixIcon: Icons.local_offer_outlined),
        ),
        const SizedBox(height: 16),

        // Checklist Items (Editable on both Create and Edit)
        _buildLabel('Checklist Items (${_checklistDrafts.length})', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF13182C) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0),
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _checklistInputController,
                      style: TextStyle(
                          fontSize: 12.5,
                          color: isDark ? Colors.white : Colors.black),
                      onSubmitted: (_) {
                        final txt = _checklistInputController.text.trim();
                        if (txt.isEmpty) return;
                        setState(() {
                          _checklistDrafts.add({
                            'id': '',
                            'title': txt,
                            'is_completed': false,
                          });
                          _checklistInputController.clear();
                        });
                      },
                      decoration: _inputDecoration(
                          'Add a checklist step...', isDark,
                          prefixIcon: Icons.checklist_rounded),
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: () {
                      final txt = _checklistInputController.text.trim();
                      if (txt.isEmpty) return;
                      setState(() {
                        _checklistDrafts.add({
                          'id': '',
                          'title': txt,
                          'is_completed': false,
                        });
                        _checklistInputController.clear();
                      });
                    },
                    icon: const Icon(Icons.add, size: 15),
                    label: const Text('Add', style: TextStyle(fontSize: 12)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 11),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
              if (_checklistDrafts.isNotEmpty) ...[
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 160),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _checklistDrafts.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 4),
                    itemBuilder: (_, idx) {
                      final cl = _checklistDrafts[idx];
                      final done = cl['is_completed'] == true;
                      return Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color:
                              isDark ? const Color(0xFF0B0F19) : Colors.white,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: isDark
                                ? const Color(0xFF1F293D)
                                : const Color(0xFFE2E8F0),
                          ),
                        ),
                        child: Row(
                          children: [
                            if (widget.existingItem != null)
                              Checkbox(
                                value: done,
                                visualDensity: VisualDensity.compact,
                                materialTapTargetSize:
                                    MaterialTapTargetSize.shrinkWrap,
                                onChanged: (v) {
                                  setState(() {
                                    cl['is_completed'] = v == true;
                                  });
                                },
                              )
                            else
                              const Padding(
                                padding: EdgeInsets.only(right: 6),
                                child: Icon(Icons.check_box_outline_blank,
                                    size: 16, color: Color(0xFF64748B)),
                              ),
                            Expanded(
                              child: Text(
                                (cl['title'] ?? '').toString(),
                                style: TextStyle(
                                  fontSize: 12,
                                  decoration:
                                      done ? TextDecoration.lineThrough : null,
                                  color: done
                                      ? const Color(0xFF94A3B8)
                                      : (isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A)),
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: 'Remove item',
                              visualDensity: VisualDensity.compact,
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(
                                  minWidth: 26, minHeight: 26),
                              icon: const Icon(Icons.close_rounded,
                                  size: 15, color: Color(0xFFEF4444)),
                              onPressed: () {
                                setState(() {
                                  final cid = cl['id']?.toString() ?? '';
                                  if (cid.isNotEmpty) {
                                    _removedChecklistIds.add(cid);
                                  }
                                  _checklistDrafts.removeAt(idx);
                                });
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAssignmentEngineColumn(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildSectionTitle(
            'Smart Assignment Engine', Icons.group_add_rounded, isDark),
        const SizedBox(height: 12),

        // Assignment Mode Segmented Control
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF13182C) : const Color(0xFFE2E8F0),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Row(
            children: [
              _buildModeSegment('INDIVIDUAL', 'Individual Users',
                  Icons.person_rounded, isDark),
              _buildModeSegment(
                  'ROLE', 'By Role / Group', Icons.badge_rounded, isDark),
              if (!ApiService.isPlatformMode)
                _buildModeSegment('CLASS_SECTION', 'Class & Section',
                    Icons.school_rounded, isDark),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Mode-specific configuration view
        if (_assignmentMode == 'INDIVIDUAL')
          _buildIndividualAssignmentControls(isDark),
        if (_assignmentMode == 'ROLE') _buildRoleAssignmentControls(isDark),
        if (_assignmentMode == 'CLASS_SECTION')
          _buildClassSectionAssignmentControls(isDark),

        const SizedBox(height: 12),

        // Selected Assignees Summary Bar (always allows inspecting & deselecting tagged people on Edit)
        if (_selectedUserIds.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(8),
            margin: const EdgeInsets.only(bottom: 10),
            decoration: BoxDecoration(
              color: Theme.of(context)
                  .colorScheme
                  .primary
                  .withValues(alpha: isDark ? 0.14 : 0.07),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.3)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Currently Tagged (${_selectedUserIds.length}) — click × to remove',
                  style: TextStyle(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w700,
                      color: isDark
                          ? const Color(0xFF93C5FD)
                          : const Color(0xFF1D4ED8)),
                ),
                const SizedBox(height: 6),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 68),
                  child: SingleChildScrollView(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: _selectedUserIds.map((uid) {
                        final u = _selectedUsersMap[uid];
                        final name = u?.fullName ??
                            'User ${uid.substring(0, uid.length > 6 ? 6 : uid.length)}';
                        return InputChip(
                          label: Text(name,
                              style: TextStyle(
                                  fontSize: 11,
                                  color: isDark
                                      ? Colors.white
                                      : const Color(0xFF0F172A))),
                          backgroundColor:
                              isDark ? const Color(0xFF1E293B) : Colors.white,
                          deleteIconColor: const Color(0xFFEF4444),
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                          onDeleted: () => setState(() {
                            _selectedUserIds.remove(uid);
                            _selectedUsersMap.remove(uid);
                          }),
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Roster / User List Header
        Row(
          children: [
            Expanded(
              child: Text(
                '${_assignmentMode == 'CLASS_SECTION' ? (_targetClassRole.toLowerCase() == 'teacher' ? 'Teacher Roster' : 'Student Roster') : (_assignmentMode == 'ROLE' ? 'Role Members' : 'Assignable Users')} (${_displayedUsers.length})',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark
                      ? const Color(0xFFCBD5E1)
                      : const Color(0xFF475569),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            TextButton(
              onPressed: _selectAllDisplayedUsers,
              style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2)),
              child: const Text('Select All',
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
            ),
            TextButton(
              onPressed: _clearSelectedUsers,
              style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2)),
              child: const Text('Clear',
                  style: TextStyle(fontSize: 11, color: Color(0xFFEF4444))),
            ),
          ],
        ),

        // User Selection List Box (Sized to show up to 5 users without scroll)
        Container(
          height: 270,
          decoration: BoxDecoration(
            color: isDark
                ? const Color(0xFF13182C).withValues(alpha: 0.5)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          clipBehavior: Clip.antiAlias,
          child: _isLoadingUsers
              ? const Center(child: CircularProgressIndicator())
              : _displayedUsers.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(Icons.search_off_rounded,
                              size: 36,
                              color: isDark
                                  ? const Color(0xFF64748B)
                                  : const Color(0xFF94A3B8)),
                          const SizedBox(height: 8),
                          Text(
                            _assignmentMode == 'CLASS_SECTION'
                                ? (_targetClassRole.toLowerCase() == 'teacher'
                                    ? 'No teachers assigned to this class / section'
                                    : 'No students enrolled in this class / section')
                                : 'No matching users found',
                            style: TextStyle(
                                fontSize: 12,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF64748B)),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    )
                  : ListView.builder(
                      primary: false,
                      shrinkWrap: true,
                      itemCount: _displayedUsers.length,
                      itemBuilder: (context, index) {
                        final user = _displayedUsers[index];
                        final uid =
                            user.userId.isNotEmpty ? user.userId : user.id;
                        final isSelected = _selectedUserIds.contains(uid);
                        final roleColor = _getRoleColor(user.role);

                        return InkWell(
                          onTap: () => _toggleUserSelection(user),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? (isDark
                                      ? Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: 0.15)
                                      : const Color(0xFFEFF6FF))
                                  : Colors.transparent,
                              border: Border(
                                bottom: BorderSide(
                                  color: isDark
                                      ? const Color(0xFF1F293D)
                                          .withValues(alpha: 0.5)
                                      : const Color(0xFFE2E8F0),
                                ),
                              ),
                            ),
                            child: Row(
                              children: [
                                Checkbox(
                                  value: isSelected,
                                  onChanged: (_) => _toggleUserSelection(user),
                                  activeColor:
                                      Theme.of(context).colorScheme.primary,
                                  materialTapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                  visualDensity: VisualDensity.compact,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(4)),
                                ),
                                const SizedBox(width: 4),
                                Builder(
                                  builder: (context) {
                                    final resolvedAvatar = user.avatarUrl != null
                                        ? AppConfig.resolveUrl(user.avatarUrl!)
                                        : '';
                                    return CircleAvatar(
                                      radius: 15,
                                      backgroundColor:
                                          roleColor.withValues(alpha: 0.2),
                                      backgroundImage: resolvedAvatar.isNotEmpty
                                          ? NetworkImage(resolvedAvatar)
                                          : null,
                                      onBackgroundImageError:
                                          resolvedAvatar.isNotEmpty
                                              ? (_, __) {}
                                              : null,
                                      child: resolvedAvatar.isEmpty
                                          ? Text(
                                              user.fullName.isNotEmpty
                                                  ? user.fullName[0]
                                                      .toUpperCase()
                                                  : '?',
                                              style: TextStyle(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.bold,
                                                  color: roleColor),
                                            )
                                          : null,
                                    );
                                  },
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        user.fullName,
                                        style: TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF0F172A),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      Row(
                                        children: [
                                          if (user.email != null)
                                            Expanded(
                                              child: Text(
                                                user.email!,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  color: isDark
                                                      ? const Color(0xFF94A3B8)
                                                      : const Color(0xFF64748B),
                                                ),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                          if (user.className != null)
                                            Text(
                                              'Class: ${user.className}',
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Color(0xFF3B82F6),
                                                  fontWeight: FontWeight.w600),
                                            ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: roleColor.withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                        color:
                                            roleColor.withValues(alpha: 0.3)),
                                  ),
                                  child: Text(
                                    user.role.toUpperCase(),
                                    style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: roleColor),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
        ),

        // Selected Chips Summary
        if (_selectedUserIds.isNotEmpty) ...[
          const SizedBox(height: 10),
          Text(
            'Selected (${_selectedUserIds.length} assignees):',
            style: TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w700,
              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 4),
          SizedBox(
            height: 32,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: _selectedUsersMap.values.map((u) {
                final roleColor = _getRoleColor(u.role);
                return Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: roleColor.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: roleColor.withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        u.fullName,
                        style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: roleColor),
                      ),
                      const SizedBox(width: 4),
                      InkWell(
                        onTap: () => _toggleUserSelection(u),
                        child: Icon(Icons.close_rounded,
                            size: 14, color: roleColor),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildModeSegment(
      String mode, String label, IconData icon, bool isDark) {
    final isSelected = _assignmentMode == mode;
    final primary = Theme.of(context).colorScheme.primary;
    return Expanded(
      child: InkWell(
        onTap: () {
          setState(() {
            _assignmentMode = mode;
            if (widget.existingItem == null) {
              _selectedUserIds.clear();
              _selectedUsersMap.clear();
            }
            if (mode == 'CLASS_SECTION' && _classesList.isNotEmpty) {
              final cls = _classesList.firstWhere(
                (c) => c.id == _selectedClassId,
                orElse: () => _classesList.firstWhere(
                    (c) => c.sections.isNotEmpty,
                    orElse: () => _classesList.first),
              );
              _selectedClassId = cls.id;
              _selectedClassName = cls.name;
              if (cls.sections.isNotEmpty &&
                  (_selectedSectionId == null ||
                      !cls.sections.any((s) => s.id == _selectedSectionId))) {
                _selectedSectionId = cls.sections.first.id;
                _selectedSectionName = cls.sections.first.name;
              }
            }
            _displayedUsers = [];
            _isLoadingUsers = true;
          });
          _refreshPreview();
        },
        borderRadius: BorderRadius.circular(8),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color: isSelected
                ? (isDark ? primary : Colors.white)
                : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            boxShadow: isSelected && !isDark
                ? [
                    const BoxShadow(
                        color: Colors.black12,
                        blurRadius: 4,
                        offset: Offset(0, 1))
                  ]
                : null,
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                icon,
                size: 14,
                color: isSelected
                    ? (isDark ? Colors.white : primary)
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
              ),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                    color: isSelected
                        ? (isDark ? Colors.white : primary)
                        : (isDark
                            ? const Color(0xFFCBD5E1)
                            : const Color(0xFF475569)),
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildIndividualAssignmentControls(bool isDark) {
    return Column(
      children: [
        // Search bar
        TextField(
          controller: _searchUserController,
          onChanged: _onSearchUserChanged,
          style: TextStyle(
              fontSize: 12, color: isDark ? Colors.white : Colors.black),
          decoration: _inputDecoration(
            ApiService.isPlatformMode
                ? 'Search platform staff by name or email...'
                : 'Search any user by name, email, roll number...',
            isDark,
            prefixIcon: Icons.search_rounded,
          ),
        ),
        const SizedBox(height: 8),
        _responsivePair(
          _buildFilterDropdown(
            label: 'Role',
            value: _userRoleFilter,
            items: ['All', ..._rolesList],
            onChanged: (v) {
              setState(() => _userRoleFilter = v!);
              _filterUsers();
            },
            isDark: isDark,
          ),
          _buildFilterDropdown(
            label: 'Department',
            value: _userDeptFilter,
            items: _departmentsList,
            onChanged: (v) {
              setState(() => _userDeptFilter = v!);
              _filterUsers();
            },
            isDark: isDark,
          ),
          breakpoint: 360,
        ),
      ],
    );
  }

  Widget _buildRoleAssignmentControls(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF8B5CF6).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border:
            Border.all(color: const Color(0xFF8B5CF6).withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flash_on_rounded,
                  color: Color(0xFF8B5CF6), size: 16),
              const SizedBox(width: 8),
              Text(
                'Bulk Role Assignment Engine',
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Select institutional members holding the target role and department from the roster below.',
            style: TextStyle(
                fontSize: 11,
                color:
                    isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),
          _responsivePair(
            _buildFilterDropdown(
              label: 'Target Role',
              value: _selectedRole,
              items: _rolesList,
              onChanged: (v) {
                setState(() => _selectedRole = v!);
                _refreshPreview();
              },
              isDark: isDark,
            ),
            _buildFilterDropdown(
              label: 'Department (Optional)',
              value: _selectedRoleDept,
              items: _departmentsList,
              onChanged: (v) {
                setState(() => _selectedRoleDept = v!);
                _refreshPreview();
              },
              isDark: isDark,
            ),
            breakpoint: 360,
          ),
        ],
      ),
    );
  }

  Widget _buildClassSectionAssignmentControls(bool isDark) {
    // Current class sections
    final currentClass = _classesList.firstWhere(
      (c) => c.id == _selectedClassId,
      orElse: () => _classesList.firstWhere(
        (c) => c.sections.isNotEmpty,
        orElse: () => _classesList.isNotEmpty
            ? _classesList.first
            : const WorkAcademicClassModel(
                id: '', name: 'Class 5', sections: []),
      ),
    );
    final sections = currentClass.sections;
    if (_selectedClassId != currentClass.id) {
      _selectedClassId = currentClass.id;
      _selectedClassName = currentClass.name;
    }
    if (sections.isNotEmpty &&
        (_selectedSectionId == null ||
            !sections.any((s) => s.id == _selectedSectionId))) {
      _selectedSectionId = sections.first.id;
      _selectedSectionName = sections.first.name;
    }

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: const Color(0xFF3B82F6).withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(10),
        border:
            Border.all(color: const Color(0xFF3B82F6).withValues(alpha: 0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.school_rounded,
                  color: Color(0xFF3B82F6), size: 16),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Academic Class & Section Assignment',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Select enrolled students in the selected class and section from the roster below.',
            style: TextStyle(
                fontSize: 11,
                color:
                    isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
          ),
          const SizedBox(height: 10),
          _responsivePair(
            _isLoadingClasses
                ? const LinearProgressIndicator()
                : _buildClassDropdown(isDark),
            _buildSectionDropdown(sections, isDark),
            breakpoint: 360,
          ),
          const SizedBox(height: 8),
          // Target Role within Class
          Row(
            children: [
              Expanded(
                child: _buildFilterDropdown(
                  label: 'Target Audience in Class',
                  value: _targetClassRole,
                  items: SystemLookupService.instance.cachedCodes('ATTENDEE_ROLE', platformMode: false, fallback: const ['student', 'teacher']),
                  onChanged: (v) {
                    if (v == null) return;
                    setState(() {
                      _targetClassRole = v;
                      if (widget.existingItem == null) {
                        _selectedUserIds.clear();
                        _selectedUsersMap.clear();
                      }
                      _displayedUsers = [];
                      _isLoadingUsers = true;
                    });
                    _refreshPreview();
                  },
                  isDark: isDark,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildClassDropdown(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Class', isDark),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: _classesList.any((c) => c.id == _selectedClassId)
                  ? _selectedClassId
                  : (_classesList.isNotEmpty ? _classesList.first.id : null),
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              icon: const Icon(Icons.arrow_drop_down_rounded),
              items: _classesList.map((c) {
                return DropdownMenuItem<String>(
                  value: c.id,
                  child: Text(
                    c.name,
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white : Colors.black),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (val) {
                if (val == null) return;
                final cls = _classesList.firstWhere((c) => c.id == val);
                setState(() {
                  _selectedClassId = cls.id;
                  _selectedClassName = cls.name;
                  if (cls.sections.isNotEmpty) {
                    _selectedSectionId = cls.sections.first.id;
                    _selectedSectionName = cls.sections.first.name;
                  } else {
                    _selectedSectionId = null;
                    _selectedSectionName = null;
                  }

                  // Dynamically update subjects for this selected class
                  if (_classSubjectsMap.containsKey(cls.id) &&
                      _classSubjectsMap[cls.id]!.isNotEmpty) {
                    _currentClassSubjects = _classSubjectsMap[cls.id]!;
                  } else {
                    _currentClassSubjects = _allSubjects;
                  }
                  if (_currentClassSubjects.isNotEmpty) {
                    _selectedSubjectId =
                        _currentClassSubjects.first['id']?.toString();
                    _subjectController.text =
                        _currentClassSubjects.first['name']?.toString() ?? '';
                  } else {
                    _selectedSubjectId = null;
                    _subjectController.clear();
                  }

                  // Only reset auto-selected roster when creating new item; on Edit preserve existing tagged assignees so user can adjust freely
                  if (widget.existingItem == null) {
                    _selectedUserIds.clear();
                    _selectedUsersMap.clear();
                  }
                  _displayedUsers = [];
                  _isLoadingUsers = true;
                });
                _refreshPreview();
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionDropdown(
      List<WorkAcademicSectionModel> sections, bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Section', isDark),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: sections.any((s) => s.id == _selectedSectionId)
                  ? _selectedSectionId
                  : (sections.isNotEmpty ? sections.first.id : null),
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              icon: const Icon(Icons.arrow_drop_down_rounded),
              items: sections.map((s) {
                return DropdownMenuItem<String>(
                  value: s.id,
                  child: Text(
                    s.name,
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white : Colors.black),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (val) {
                if (val == null) return;
                final sec = sections.firstWhere((s) => s.id == val);
                setState(() {
                  _selectedSectionId = sec.id;
                  _selectedSectionName = sec.name;
                  if (widget.existingItem == null) {
                    _selectedUserIds.clear();
                    _selectedUsersMap.clear();
                  }
                  _displayedUsers = [];
                  _isLoadingUsers = true;
                });
                _refreshPreview();
              },
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFooter(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : const Color(0xFFF8FAFC),
        borderRadius: const BorderRadius.vertical(bottom: Radius.circular(16)),
      ),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          spacing: 12,
          runSpacing: 10,
          children: [
            // Dynamic Summary Badge
            Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  _assignmentMode == 'CLASS_SECTION'
                      ? Icons.school_rounded
                      : Icons.people_alt_rounded,
                  size: 14,
                  color: const Color(0xFF3B82F6),
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    'Assigning to ${_selectedUserIds.length} member(s)',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: Text(
                    'Cancel',
                    style: TextStyle(
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                  ),
                ),
                ElevatedButton(
                  onPressed: _isSubmitting ? null : _submit,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 18, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10)),
                    elevation: 2,
                  ),
                  child: _isSubmitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                                widget.existingItem != null
                                    ? Icons.save_rounded
                                    : Icons.add_task_rounded,
                                size: 16),
                            const SizedBox(width: 6),
                            Text(
                              widget.existingItem != null
                                  ? 'Update Work Item'
                                  : 'Create Work Item',
                              style:
                                  const TextStyle(fontWeight: FontWeight.w700),
                            ),
                          ],
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // --- Reusable UI Helpers ---

  Widget _buildSectionTitle(String title, IconData icon, bool isDark) {
    return Row(
      children: [
        Icon(icon, size: 18, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildLabel(String text, bool isDark) {
    return Text(
      text,
      style: TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569),
      ),
    );
  }

  Widget _buildTemplateSnippet(String label, bool isDark) {
    return InkWell(
      onTap: () {
        if (label == 'Acceptance Criteria') {
          _descController.text +=
              '\n\nAcceptance Criteria:\n- [ ] Deliverable verified\n- [ ] Quality criteria satisfied';
        } else if (label == 'Steps to Reproduce') {
          _descController.text +=
              '\n\nSteps to Reproduce:\n1. Navigate to module\n2. Perform action\n3. Observed behavior';
        }
      },
      borderRadius: BorderRadius.circular(4),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF13182C) : const Color(0xFFE2E8F0),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          '+ $label',
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w600,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
        ),
      ),
    );
  }

  Widget _buildStatusDropdown(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Status', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: _statuses.contains(_status) ? _status : 'NEW',
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: _statuses.map((s) {
                Color sColor;
                switch (s) {
                  case 'NEW':
                    sColor = const Color(0xFF3B82F6);
                    break;
                  case 'ACTIVE':
                    sColor = const Color(0xFFF59E0B);
                    break;
                  case 'RESOLVED':
                    sColor = const Color(0xFF10B981);
                    break;
                  case 'COMPLETED':
                    sColor = const Color(0xFF8B5CF6);
                    break;
                  case 'BLOCKED':
                    sColor = const Color(0xFFEF4444);
                    break;
                  case 'CLOSED':
                    sColor = const Color(0xFF64748B);
                    break;
                  default:
                    sColor = const Color(0xFF3B82F6);
                }
                return DropdownMenuItem<String>(
                  value: s,
                  child: Row(
                    children: [
                      Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                              color: sColor, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Text(s,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: sColor)),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _status = v!),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildPriorityDropdown(bool isDark) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Priority', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: _priorities.contains(_priority) ? _priority : 'MEDIUM',
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: _priorities.map((p) {
                Color pColor;
                switch (p) {
                  case 'CRITICAL':
                    pColor = const Color(0xFFEF4444);
                    break;
                  case 'URGENT':
                    pColor = const Color(0xFFF97316);
                    break;
                  case 'HIGH':
                    pColor = const Color(0xFFF59E0B);
                    break;
                  case 'LOW':
                    pColor = const Color(0xFF64748B);
                    break;
                  default:
                    pColor = const Color(0xFF3B82F6);
                }
                return DropdownMenuItem<String>(
                  value: p,
                  child: Row(
                    children: [
                      Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                              color: pColor, shape: BoxShape.circle)),
                      const SizedBox(width: 8),
                      Text(p,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: pColor)),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _priority = v!),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(label, isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: items.contains(value) ? value : items.first,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: items.map((e) {
                return DropdownMenuItem<String>(
                  value: e,
                  child: Text(e,
                      style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white : Colors.black)),
                );
              }).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBoardDropdown(bool isDark) {
    final providerBoards = ref.watch(workBoardsProvider);
    final effectiveBoards = providerBoards.isNotEmpty
        ? providerBoards
        : (_availableBoards.isNotEmpty
            ? _availableBoards
            : WorkFilterHelper.cachedBoards);
    if (effectiveBoards.isEmpty) {
      return const SizedBox.shrink();
    }
    final hasMatch = effectiveBoards.any((b) => b.id == _selectedBoardId);
    final effectiveValue =
        hasMatch ? _selectedBoardId : effectiveBoards.first.id;
    _selectedBoardId ??= effectiveValue;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Work Board (Lookup SSOT)', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String?>.fromMenuItems(
              value: effectiveValue,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: effectiveBoards.map((b) {
                return DropdownMenuItem<String?>(
                  value: b.id,
                  child: Row(
                    children: [
                      Icon(Icons.dashboard_outlined,
                          size: 15,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          b.code.isNotEmpty ? '${b.name} (${b.code})' : b.name,
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white : Colors.black),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _selectedBoardId = v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSprintDropdown(bool isDark) {
    final providerSprints = ref.watch(allSprintsProvider).sprints;
    final effectiveSprints =
        providerSprints.isNotEmpty ? providerSprints : _availableSprints;
    final sprintOptions = [
      {'id': null, 'label': 'Product Backlog (Unassigned)'},
      ...effectiveSprints.map((s) => {'id': s.id, 'label': s.displayLabel}),
    ];
    final hasMatch = sprintOptions.any((opt) => opt['id'] == _selectedSprintId);
    final effectiveValue = hasMatch ? _selectedSprintId : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Target Sprint', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String?>.fromMenuItems(
              value: effectiveValue,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: sprintOptions.map((opt) {
                return DropdownMenuItem<String?>(
                  value: opt['id'],
                  child: Text(
                    opt['label']!,
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white : Colors.black),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _selectedSprintId = v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildParentDropdown(bool isDark) {
    final eligibleParents = WorkHierarchyHelper.eligibleParentCandidates(
      childType: _workType,
      childId: widget.existingItem?.id,
      allItems: _allWorkItems.isNotEmpty
          ? _allWorkItems
          : [
              ..._availableEpics.map((e) => e.toWorkItem()),
              ..._availableStories,
            ],
    )..sort((a, b) {
        final cmp = WorkHierarchyHelper.tierOf(a.workType)
            .compareTo(WorkHierarchyHelper.tierOf(b.workType));
        if (cmp != 0) return cmp;
        return a.itemNumber.compareTo(b.itemNumber);
      });

    final List<Map<String, String?>> parentOptions = [
      {'id': null, 'itemNumber': null, 'label': 'None (Top Level)'},
      ...eligibleParents.map((p) => {
            'id': p.id.isNotEmpty ? p.id : p.itemNumber,
            'itemNumber': p.itemNumber,
            'label': '[${p.workType}] ${p.itemNumber}: ${p.title}',
          }),
    ];

    String? effectiveValue;
    if (_selectedParentId != null) {
      for (final opt in parentOptions) {
        if (opt['id'] == _selectedParentId ||
            (opt['itemNumber'] != null &&
                opt['itemNumber']!.toUpperCase() ==
                    _selectedParentId!.toUpperCase())) {
          effectiveValue = opt['id'];
          break;
        }
      }
    }

    if (effectiveValue == null &&
        widget.existingItem == null &&
        _workType == 'STORY' &&
        _availableEpics.isNotEmpty) {
      final activeEpic = ref.read(workBacklogProvider).selectedEpic;
      if (activeEpic != null) {
        for (final opt in parentOptions) {
          if (opt['id'] == activeEpic.id ||
              (opt['itemNumber'] != null &&
                  opt['itemNumber']!.toUpperCase() ==
                      activeEpic.itemNumber.toUpperCase())) {
            effectiveValue = opt['id'];
            break;
          }
        }
      }
      _selectedParentId = effectiveValue;
    }

    final allowedParentTypes =
        WorkHierarchyHelper.allowedParentTypes(_workType).join(', ');

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            _buildLabel('Parent Epic / Work Item', isDark),
            const WorkAssignmentRulesInfoButton(compact: true),
          ],
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String?>.fromMenuItems(
              value: effectiveValue,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: parentOptions.map((opt) {
                return DropdownMenuItem<String?>(
                  value: opt['id'],
                  child: Text(
                    opt['label'] ?? '',
                    style: TextStyle(
                        fontSize: 12,
                        color: isDark ? Colors.white : Colors.black),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _selectedParentId = v),
            ),
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Allowed parent types for $_workType: $allowedParentTypes (cycle-free tree)',
          style: TextStyle(
            fontSize: 10.5,
            color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          ),
        ),
      ],
    );
  }

  Widget _buildSubjectDropdown(bool isDark) {
    final availableSubjects =
        _currentClassSubjects.isNotEmpty ? _currentClassSubjects : _allSubjects;

    final hasMatch = availableSubjects.any((s) =>
        s['name']?.toString().toLowerCase() ==
        _subjectController.text.trim().toLowerCase());
    final effectiveValue = hasMatch
        ? availableSubjects
            .firstWhere((s) =>
                s['name']?.toString().toLowerCase() ==
                _subjectController.text.trim().toLowerCase())['name']
            ?.toString()
        : (availableSubjects.isNotEmpty
            ? availableSubjects.first['name']?.toString()
            : null);

    if (effectiveValue != null &&
        _subjectController.text.trim() != effectiveValue) {
      _subjectController.text = effectiveValue;
      final match = availableSubjects.firstWhere(
          (s) => s['name']?.toString() == effectiveValue,
          orElse: () => {});
      _selectedSubjectId = match['id']?.toString();
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF13182C) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: effectiveValue,
          isExpanded: true,
          dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
          icon: const Icon(Icons.arrow_drop_down_rounded),
          hint: Text('Select Subject',
              style: TextStyle(
                  fontSize: 12,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B))),
          items: availableSubjects.map((s) {
            final name = s['name']?.toString() ?? '';
            final code = s['code']?.toString() ?? '';
            return DropdownMenuItem<String>(
              value: name,
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      name,
                      style: TextStyle(
                          fontSize: 12,
                          color: isDark ? Colors.white : Colors.black,
                          fontWeight: FontWeight.w500),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  if (code.isNotEmpty)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF3B82F6).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        code,
                        style: const TextStyle(
                            fontSize: 10,
                            color: Color(0xFF3B82F6),
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                ],
              ),
            );
          }).toList(),
          onChanged: (v) {
            if (v != null) {
              setState(() {
                _subjectController.text = v;
                final match = availableSubjects.firstWhere(
                    (s) => s['name']?.toString() == v,
                    orElse: () => {});
                _selectedSubjectId = match['id']?.toString();
              });
            }
          },
        ),
      ),
    );
  }

  Widget _buildTeamDropdown(bool isDark) {
    final dynamicTeams = ref.watch(workTeamsListProvider);
    final teamNames = <String>{
      ...dynamicTeams.where((t) => t != 'All' && t != 'All Teams'),
      ...WorkFilterHelper.defaultTeams
          .where((t) => t != 'All' && t != 'All Teams'),
      if (_selectedTeamName != null &&
          _selectedTeamName!.isNotEmpty &&
          _selectedTeamName != 'Unassigned')
        _selectedTeamName!,
      if (widget.existingItem?.teamName != null &&
          widget.existingItem!.teamName!.isNotEmpty &&
          widget.existingItem!.teamName != 'Unassigned')
        widget.existingItem!.teamName!,
    }.toList();

    final teamOptions = [
      {'name': null, 'label': 'No Team (Unassigned)'},
      ...teamNames.map((t) => {'name': t, 'label': t}),
    ];
    final hasMatch = teamOptions.any((opt) => opt['name'] == _selectedTeamName);
    final effectiveValue = hasMatch ? _selectedTeamName : null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel('Target Team', isDark),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String?>.fromMenuItems(
              value: effectiveValue,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: teamOptions.map((opt) {
                return DropdownMenuItem<String?>(
                  value: opt['name'],
                  child: Row(
                    children: [
                      if (opt['name'] != null) ...[
                        Icon(Icons.groups_rounded,
                            size: 15,
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: Text(
                          opt['label']!,
                          style: TextStyle(
                              fontSize: 12,
                              color: isDark ? Colors.white : Colors.black),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
              onChanged: (v) => setState(() => _selectedTeamName = v),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildFilterDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(label, isDark),
        const SizedBox(height: 4),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: items.contains(value) ? value : items.first,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
              items: items.map((e) {
                return DropdownMenuItem<String>(
                  value: e,
                  child: Text(
                    e.toUpperCase(),
                    style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white : Colors.black),
                    overflow: TextOverflow.ellipsis,
                  ),
                );
              }).toList(),
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildDatePicker({
    required String label,
    required DateTime? selectedDate,
    required ValueChanged<DateTime> onSelect,
    required bool isDark,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _buildLabel(label, isDark),
        const SizedBox(height: 6),
        InkWell(
          onTap: () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: selectedDate ?? DateTime.now(),
              firstDate: DateTime(2020),
              lastDate: DateTime(2030),
            );
            if (picked != null) onSelect(picked);
          },
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                  color: isDark
                      ? const Color(0xFF1F293D)
                      : const Color(0xFFCBD5E1)),
            ),
            child: Row(
              children: [
                Icon(Icons.calendar_today_rounded,
                    size: 14,
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
                const SizedBox(width: 8),
                Text(
                  selectedDate != null
                      ? '${selectedDate.year}-${selectedDate.month.toString().padLeft(2, '0')}-${selectedDate.day.toString().padLeft(2, '0')}'
                      : 'Select Date',
                  style: TextStyle(
                    fontSize: 12,
                    color: selectedDate != null
                        ? (isDark ? Colors.white : Colors.black)
                        : const Color(0xFF94A3B8),
                  ),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  InputDecoration _inputDecoration(String hint, bool isDark,
      {IconData? prefixIcon}) {
    return InputDecoration(
      hintText: hint,
      hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
      prefixIcon: prefixIcon != null
          ? Icon(prefixIcon, size: 16, color: const Color(0xFF94A3B8))
          : null,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      filled: true,
      fillColor: isDark ? const Color(0xFF13182C) : const Color(0xFFF8FAFC),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary, width: 1.5),
      ),
    );
  }
}
