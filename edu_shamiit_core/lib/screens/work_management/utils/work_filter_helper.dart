import 'dart:math' as math;
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import '../../../services/lookup_event_bus.dart';
import '../../../utils/date_formatter.dart';
import '../models/work_models.dart';
import '../services/work_api_service.dart';
import '../widgets/work_searchable_dropdown.dart';

class WorkFilterMetadata {
  final List<WorkAssigneeModel> assignees;
  final List<WorkAcademicClassModel> classes;
  final List<String> teams;
  final List<String> roles;
  final List<Map<String, dynamic>> rolesData;
  final List<WorkBoardModel> boards;
  final Map<String, List<Map<String, String>>> lookups;

  const WorkFilterMetadata({
    this.assignees = const [],
    this.classes = const [],
    this.teams = const [],
    this.roles = const [],
    this.rolesData = const [],
    this.boards = const [],
    this.lookups = const {},
  });
}

/// Helper utility for Enterprise Advance Filters across Work Management screens.
/// Supports cascading Role -> (if Student) -> Class -> (if Class selected) -> Section
/// and Lookup-backed Boards/Work Types/Priorities/Statuses/Categories from DB tables.
class WorkFilterHelper {
  static WorkFilterMetadata? _cachedMetadata;
  static DateTime? _cachedMetadataAt;
  static Future<WorkFilterMetadata>? _inFlightMetadataFuture;
  static const Duration _metadataCacheTtl = Duration(seconds: 120);
  static List<String>? _cachedTeams;
  static List<WorkAcademicClassModel>? _cachedClasses;
  static List<String>? _cachedRoles;
  static List<Map<String, dynamic>>? _cachedRolesData;
  static List<WorkBoardModel>? _cachedBoards;
  static Map<String, List<Map<String, String>>>? _cachedLookups;
  static bool _busListenerAttached = false;

  static void _ensureBusListener() {
    if (_busListenerAttached) return;
    _busListenerAttached = true;
    LookupEventBus.instance.addListener(() {
      clearCache();
    });
  }

  /// Clears in-memory caches to force live re-fetch from database
  static void clearCache() {
    _cachedMetadata = null;
    _cachedMetadataAt = null;
    _inFlightMetadataFuture = null;
    _cachedTeams = null;
    _cachedClasses = null;
    _cachedRoles = null;
    _cachedRolesData = null;
    _cachedBoards = null;
    _cachedLookups = null;
  }

  /// Loads and caches assignable users, classes, teams, roles, boards, and lookups in a single deduped batch.
  static Future<WorkFilterMetadata> loadMetadata(WorkApiService api, {bool forceRefresh = false}) async {
    _ensureBusListener();
    final isFresh = _cachedMetadata != null &&
        _cachedMetadataAt != null &&
        DateTime.now().difference(_cachedMetadataAt!) < _metadataCacheTtl;
    if (!forceRefresh && isFresh) {
      return _cachedMetadata!;
    }
    if (!forceRefresh && _inFlightMetadataFuture != null) {
      return _inFlightMetadataFuture!;
    }

    _inFlightMetadataFuture = _fetchMetadataInternal(api, forceRefresh: forceRefresh);
    final result = await _inFlightMetadataFuture!;
    _cachedMetadata = result;
    _cachedMetadataAt = DateTime.now();
    _inFlightMetadataFuture = null;
    return result;
  }

  static Future<WorkFilterMetadata> _fetchMetadataInternal(WorkApiService api, {bool forceRefresh = false}) async {
    try {
      final usersFuture = api.getAssignableUsers(limit: 200);
      final classesFuture = fetchAcademicClasses(api, forceRefresh: forceRefresh);
      final teamsFuture = fetchTeamNames(api, forceRefresh: forceRefresh);
      final rolesFuture = fetchRoles(api, forceRefresh: forceRefresh);
      final boardsFuture = fetchBoards(api, forceRefresh: forceRefresh);
      final lookupsFuture = api.getLookups();
      final results = await Future.wait([
        usersFuture,
        classesFuture,
        teamsFuture,
        rolesFuture,
        boardsFuture,
        lookupsFuture,
      ]);
      final lookupsMap = results[5] as Map<String, List<Map<String, String>>>;
      _cachedLookups = lookupsMap;
      return WorkFilterMetadata(
        assignees: results[0] as List<WorkAssigneeModel>,
        classes: results[1] as List<WorkAcademicClassModel>,
        teams: results[2] as List<String>,
        roles: results[3] as List<String>,
        rolesData: _cachedRolesData ?? const [],
        boards: results[4] as List<WorkBoardModel>,
        lookups: lookupsMap,
      );
    } catch (_) {
      return const WorkFilterMetadata(
        assignees: [],
        classes: [],
        teams: defaultTeams,
        roles: defaultRoles,
        rolesData: [],
        boards: [],
        lookups: {},
      );
    }
  }

  static const List<String> _fallbackBoardNames = [
    'All Boards',
    'Academic Board',
    'Institute Work Board',
    'IT & Infra Board',
  ];

  /// Dynamic sorted Work Board options sourced from Lookup Key-Value API ('WORK_BOARD').
  static List<String> get boardOptions {
    if (_cachedBoards != null && _cachedBoards!.isNotEmpty) {
      final names = _cachedBoards!
          .where((b) => b.isActive && b.name.trim().isNotEmpty)
          .map((b) => b.name.trim())
          .toSet()
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return ['All Boards', ...names];
    }
    return _fallbackBoardNames;
  }

  /// Dynamic cached Board models.
  static List<WorkBoardModel> get cachedBoards => _cachedBoards ?? const [];

  /// Dynamic lookup-driven Work Types, Priorities, Statuses, Categories (sorted with 'All' first).
  static List<String> get workTypeOptions {
    final raw = _cachedLookups?['WORK_ITEM_TYPE'];
    final list = (raw != null && raw.isNotEmpty)
        ? (raw
            .map((e) => (e['code'] ?? e['name'] ?? '').trim().toUpperCase())
            .where((e) =>
                e.isNotEmpty &&
                e != 'ALL' &&
                e != 'IMPROVEMENT' &&
                e != 'ISSUE')
            .toSet()
            .toList()
          ..sort())
        : [
            'ASSIGNMENT',
            'BUG',
            'EPIC',
            'HOMEWORK',
            'MILESTONE',
            'REQUEST',
            'STORY',
            'SUBTASK',
            'TASK',
          ];
    if (ApiService.isPlatformMode) {
      list.removeWhere((t) => t == 'HOMEWORK' || t == 'ASSIGNMENT');
    }
    return ['All', ...list];
  }

  static List<String> get priorityOptions {
    final raw = _cachedLookups?['WORK_ITEM_PRIORITY'];
    if (raw != null && raw.isNotEmpty) {
      final codes = raw
          .map((e) => (e['code'] ?? e['name'] ?? '').trim().toUpperCase())
          .where((e) => e.isNotEmpty && e != 'ALL')
          .toSet()
          .toList()
        ..sort();
      return ['All', ...codes];
    }
    return const ['All', 'CRITICAL', 'HIGH', 'LOW', 'MEDIUM', 'URGENT'];
  }

  static List<String> get statusOptions {
    final raw = _cachedLookups?['WORK_ITEM_STATUS'];
    if (raw != null && raw.isNotEmpty) {
      final codes = raw
          .map((e) => (e['code'] ?? e['name'] ?? '').trim().toUpperCase())
          .where((e) => e.isNotEmpty && e != 'ALL')
          .toSet()
          .toList();
      codes.addAll(['BLOCKED', 'CLOSED']);
      final unique = codes.toSet().toList()..sort();
      return ['All', ...unique];
    }
    return const ['All', 'ACTIVE', 'BLOCKED', 'CLOSED', 'COMPLETED', 'NEW', 'RESOLVED'];
  }

  static List<String> get areaOptions {
    final raw = _cachedLookups?['WORK_ITEM_CATEGORY'];
    if (raw != null && raw.isNotEmpty) {
      final names = raw
          .map((e) => (e['name'] ?? e['code'] ?? '').trim())
          .where((e) => e.isNotEmpty && e.toLowerCase() != 'all')
          .toSet()
          .toList()
        ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
      return ['All', ...names];
    }
    return const [
      'All',
      'Academic',
      'Administration',
      'Department',
      'Examination',
      'Facilities',
      'IT Services',
      'Other',
      'Safety',
      'Student Activity',
    ];
  }

  /// Loads Boards dynamically from Lookup Key-Value API endpoint ('WORK_BOARD').
  static Future<List<WorkBoardModel>> fetchBoards(WorkApiService api, {bool forceRefresh = false}) async {
    _ensureBusListener();
    if (!forceRefresh && _cachedBoards != null && _cachedBoards!.isNotEmpty) {
      return _cachedBoards!;
    }
    try {
      final boards = await api.getBoards(forceRefresh: forceRefresh);
      if (boards.isNotEmpty) {
        _cachedBoards = boards;
        return boards;
      }
    } catch (_) {}
    return _cachedBoards ?? const [];
  }

  static String? resolveBoardId(String? boardNameOrId) {
    if (boardNameOrId == null ||
        boardNameOrId.trim().isEmpty ||
        boardNameOrId.trim().toLowerCase() == 'all' ||
        boardNameOrId.trim().toLowerCase() == 'all boards') {
      return null;
    }
    final q = boardNameOrId.trim().toLowerCase();
    for (final b in _cachedBoards ?? const <WorkBoardModel>[]) {
      if (b.id.toLowerCase() == q ||
          (b.lookupValueId?.toLowerCase() == q) ||
          b.name.trim().toLowerCase() == q ||
          b.code.trim().toLowerCase() == q) {
        return b.id.isNotEmpty ? b.id : b.code;
      }
    }
    return boardNameOrId;
  }

  /// Default full set of 27 roles matching DB/institute ERP architecture, sorted alphabetically with 'All' first.
  static const List<String> defaultRoles = [
    'All',
    'Academic Admin',
    'Accountant',
    'Auditor',
    'Campus Administrator',
    'Campus Security',
    'Department Head',
    'Device Administrator',
    'Director',
    'Driver',
    'Examination Controller',
    'Facility Manager',
    'Front Office',
    'Hostel Warden',
    'HR Manager',
    'Institution Admin',
    'IoT Operator',
    'IT/IoT Administrator',
    'Librarian',
    'Maintenance Staff',
    'Sports Coach',
    'Staff Member',
    'Student',
    'Student (Parent)',
    'Super Admin',
    'Teacher',
    'Transport Manager',
    'View Only',
  ];

  /// Canonical roles accessor - provides dynamic cached roles or full default 27 roles list.
  static List<String> get roleOptions => _cachedRoles ?? defaultRoles;

  /// Loads all 27 roles dynamically from the backend API/DB with in-memory caching and alphabetical sorting.
  static Future<List<String>> fetchRoles(WorkApiService api, {bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedRoles != null && _cachedRoles!.isNotEmpty) {
      return _cachedRoles!;
    }
    try {
      final rawRoles = await api.getWorkRoles();
      if (rawRoles.isNotEmpty) {
        _cachedRolesData = rawRoles;
        final labels = <String>{};
        for (final r in rawRoles) {
          final label = (r['label'] ?? r['name'] ?? r['code'] ?? '').toString().trim();
          if (label.isNotEmpty && label.toLowerCase() != 'all') {
            labels.add(label);
          }
        }
        final sortedList = labels.toList()..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
        final result = ['All', ...sortedList];
        _cachedRoles = result;
        return result;
      }
    } catch (_) {}
    _cachedRoles = defaultRoles;
    return defaultRoles;
  }

  /// Canonical institute departments.
  static const List<String> defaultDepartments = [
    'All',
    'Academic',
    'IT Services',
    'Administration',
    'Facilities',
    'Examination',
    'Security',
    'Finance',
    'Student Activity',
    'Hostel',
    'Library',
  ];

  /// Canonical institute teams matching SHAMIIT Sprint Teams from DB.
  static const List<String> defaultTeams = [
    'All',
    'Academic Systems Team',
    'Digital Campus Team',
    'Examination Team',
    'Infrastructure & Maintenance Team',
    'IT Operations Team',
    'Library Systems Team',
  ];

  /// Loads teams dynamically from the backend API/DB with in-memory caching.
  static Future<List<String>> fetchTeamNames(WorkApiService api, {bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedTeams != null && _cachedTeams!.isNotEmpty) {
      return _cachedTeams!;
    }
    try {
      final resp = await api.getTeamsDirectory(limit: 100, forceRefresh: forceRefresh);
      if (resp != null && resp.teams.isNotEmpty) {
        final names = resp.teams
            .where((t) => t.status.toUpperCase() != 'ARCHIVED' && t.isActive)
            .map((t) => t.name)
            .toList();
        final combined = <String>{'All', ...names, ...defaultTeams}.toList();
        _cachedTeams = combined;
        return combined;
      }
    } catch (_) {}
    _cachedTeams = defaultTeams;
    return defaultTeams;
  }

  /// Loads academic classes and nested sections directly from the backend API/DB with in-memory caching.
  static Future<List<WorkAcademicClassModel>> fetchAcademicClasses(WorkApiService api, {bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedClasses != null && _cachedClasses!.isNotEmpty) {
      return _cachedClasses!;
    }
    try {
      final classes = await api.getAcademicClasses();
      if (classes.isNotEmpty) {
        _cachedClasses = classes;
        return classes;
      }
    } catch (_) {}

    // Fallback classes matching institute database schema
    _cachedClasses = const [
      WorkAcademicClassModel(
        id: 'cls-5',
        name: 'Class 5',
        sections: [
          WorkAcademicSectionModel(id: 'sec-5-1', name: 'NEWSUB2'),
          WorkAcademicSectionModel(id: 'sec-5-2', name: 'Section A'),
          WorkAcademicSectionModel(id: 'sec-5-3', name: 'Section B'),
        ],
      ),
      WorkAcademicClassModel(
        id: 'cls-6',
        name: 'Class 6',
        sections: [
          WorkAcademicSectionModel(id: 'sec-6-1', name: 'Section A'),
          WorkAcademicSectionModel(id: 'sec-6-2', name: 'Section B'),
        ],
      ),
      WorkAcademicClassModel(
        id: 'cls-7',
        name: 'Class 7',
        sections: [
          WorkAcademicSectionModel(id: 'sec-7-1', name: 'Section A'),
          WorkAcademicSectionModel(id: 'sec-7-2', name: 'Section B'),
        ],
      ),
      WorkAcademicClassModel(
        id: 'cls-8',
        name: 'Class 8',
        sections: [
          WorkAcademicSectionModel(id: 'sec-8-1', name: 'Section A'),
          WorkAcademicSectionModel(id: 'sec-8-2', name: 'Section B'),
        ],
      ),
      WorkAcademicClassModel(
        id: 'cls-9',
        name: 'Class 9',
        sections: [
          WorkAcademicSectionModel(id: 'sec-9-1', name: 'Section A'),
          WorkAcademicSectionModel(id: 'sec-9-2', name: 'Section B'),
        ],
      ),
      WorkAcademicClassModel(
        id: 'cls-10',
        name: 'Class 10',
        sections: [
          WorkAcademicSectionModel(id: 'sec-10-1', name: '10A'),
          WorkAcademicSectionModel(id: 'sec-10-2', name: '10B'),
          WorkAcademicSectionModel(id: 'sec-10-3', name: '10C'),
        ],
      ),
    ];
    return _cachedClasses!;
  }

  /// Extracts sections for a selected class name.
  static List<String> getSectionsForClass(List<WorkAcademicClassModel> classes, String className) {
    if (className == 'All' || className.isEmpty) return const ['All'];
    final cls = classes.firstWhere(
      (c) => c.name.toLowerCase() == className.toLowerCase(),
      orElse: () => const WorkAcademicClassModel(id: '', name: '', sections: []),
    );
    final secNames = cls.sections.map((s) => s.name).where((n) => n.isNotEmpty).toList();
    return ['All', ...secNames];
  }

  /// Resolves the effective signed-in user record across both Tenant and Platform modes.
  static Map<String, dynamic>? resolveCurrentUser(Map<String, dynamic>? authUserData) {
    final plat = ApiService.platformUser;
    if (ApiService.isPlatformMode && plat != null) {
      if (authUserData == null) return plat;
      return {...authUserData, ...plat};
    }
    if (authUserData != null && plat != null) {
      return {...plat, ...authUserData};
    }
    return authUserData ?? plat;
  }

  static Set<String> _collectUserIds({
    String? currentUserId,
    Map<String, dynamic>? authUserData,
  }) {
    final ids = <String>{};
    void addId(dynamic raw) {
      final s = (raw ?? '').toString().trim().toLowerCase();
      if (s.isNotEmpty && s != 'null' && s != 'none') ids.add(s);
    }

    addId(currentUserId);
    for (final src in [authUserData, ApiService.platformUser]) {
      if (src == null) continue;
      for (final k in const [
        'id',
        'user_id',
        'auth_user_id',
        'master_user_id',
        'platform_user_id',
      ]) {
        addId(src[k]);
      }
    }
    return ids;
  }

  static String _collectUserEmail({Map<String, dynamic>? authUserData}) {
    final e1 = ApiService.platformUser?['email']?.toString().trim().toLowerCase() ?? '';
    if (e1.isNotEmpty) return e1;
    return authUserData?['email']?.toString().trim().toLowerCase() ?? '';
  }

  /// True when [status] represents a resolved, in-review, completed, closed, or cancelled state.
  static bool isClosedStatus(String? status) {
    final s = (status ?? '').trim().toUpperCase().replaceAll(' ', '_');
    return const {
      'COMPLETED',
      'RESOLVED',
      'DONE',
      'CLOSED',
      'IN_REVIEW',
      'REVIEW',
      'CANCELLED',
      'TESTING',
      'QA',
      'CODE_REVIEW',
    }.contains(s);
  }

  /// True when [item] is past its due date (calendar day) and not resolved/completed/closed.
  static bool isItemOverdue(WorkItemModel item) {
    if (isClosedStatus(item.status)) {
      return false;
    }
    if (item.dueDate != null && item.dueDate!.trim().isNotEmpty) {
      final parsed = DateFormatter.parse(
        item.dueDate!.trim(),
        preserveMidnightDate: true,
      );
      if (parsed != null) {
        final nowWall = DateFormatter.wallNowInConfig();
        final today = DateTime.utc(nowWall.year, nowWall.month, nowWall.day);
        final due = DateTime.utc(parsed.year, parsed.month, parsed.day);
        return due.isBefore(today);
      }
    }
    return item.isOverdue;
  }

  /// True when [item] is due within the next 7 calendar days and not resolved/completed/closed.
  static bool isItemDueThisWeek(WorkItemModel item) {
    if (isClosedStatus(item.status)) {
      return false;
    }
    if (item.dueDate == null || item.dueDate!.trim().isEmpty) return false;
    final parsed = DateFormatter.parse(
      item.dueDate!.trim(),
      preserveMidnightDate: true,
    );
    if (parsed == null) return false;
    final nowWall = DateFormatter.wallNowInConfig();
    final today = DateTime.utc(nowWall.year, nowWall.month, nowWall.day);
    final due = DateTime.utc(parsed.year, parsed.month, parsed.day);
    return !due.isBefore(today) && !due.isAfter(today.add(const Duration(days: 7)));
  }

  /// Evaluates whether [item] was created/reported by the signed-in user.
  static bool isCreatedByCurrentUser(
    WorkItemModel item, {
    String? currentUserId,
    String? currentUserName,
    Map<String, dynamic>? authUserData,
    bool includeChildren = false,
  }) {
    final idSet = _collectUserIds(currentUserId: currentUserId, authUserData: authUserData);
    final uname = (currentUserName ??
            authUserData?['full_name']?.toString() ??
            ApiService.platformUser?['full_name']?.toString() ??
            '')
        .trim()
        .toLowerCase();
    bool check(WorkItemModel w) {
      final repId = (w.reporterId ?? '').trim().toLowerCase();
      if (repId.isNotEmpty && idSet.contains(repId)) {
        return true;
      }
      if (uname.isNotEmpty &&
          (w.reporterName ?? '').trim().toLowerCase() == uname) {
        return true;
      }
      return false;
    }

    if (check(item)) return true;
    if (includeChildren && item.children.any(check)) return true;
    return false;
  }

  /// Evaluates whether a work item is assigned to the currently authenticated user.
  static bool matchesCurrentUser(
    WorkItemModel item, {
    String? currentUserId,
    String? currentUserName,
    Map<String, dynamic>? authUserData,
    bool includeChildren = false,
  }) {
    final idSet = _collectUserIds(currentUserId: currentUserId, authUserData: authUserData);
    final emailL = _collectUserEmail(authUserData: authUserData);
    final uname = (currentUserName ??
            authUserData?['full_name']?.toString() ??
            ApiService.platformUser?['full_name']?.toString() ??
            '')
        .trim()
        .toLowerCase();

    bool checkAssignees(List<WorkAssigneeModel> list) {
      if (list.isEmpty) return false;
      if (idSet.isNotEmpty &&
          list.any((a) => [
                a.userId,
                a.id,
                a.platformUserId,
                a.masterUserId,
                a.authUserId,
              ].any((v) {
                final s = (v ?? '').trim().toLowerCase();
                return s.isNotEmpty && idSet.contains(s);
              }))) {
        return true;
      }
      if (emailL.isNotEmpty &&
          list.any((a) => (a.email ?? '').trim().toLowerCase() == emailL)) {
        return true;
      }
      if (uname.isNotEmpty &&
          list.any((a) {
            final fn = a.fullName.trim().toLowerCase();
            return fn == uname || fn.contains(uname);
          })) {
        return true;
      }
      if (idSet.isEmpty && uname.isEmpty && emailL.isEmpty) {
        return list.any((a) =>
            a.fullName.toLowerCase().contains('king') ||
            a.fullName.toLowerCase().contains('doe'));
      }
      return false;
    }

    if (checkAssignees(item.assignees)) return true;
    if (includeChildren && item.children.any((c) => matchesCurrentUser(
          c,
          currentUserId: currentUserId,
          currentUserName: currentUserName,
          authUserData: authUserData,
          includeChildren: true,
        ))) {
      return true;
    }
    return false;
  }

  /// Evaluates whether an item matches the active advanced audience filters.
  static bool matchesAdvancedFilters({
    required WorkItemModel item,
    required String roleFilter,
    required String departmentFilter,
    required String classFilter,
    required String sectionFilter,
    String teamFilter = 'All',
    String? boardFilter,
  }) {
    // 0. Board Filter
    if (boardFilter != null && boardFilter.isNotEmpty && boardFilter != 'All' && boardFilter != 'All Boards') {
      final bf = boardFilter.trim().toLowerCase();
      final resolvedId = resolveBoardId(boardFilter)?.toLowerCase();
      final matchedBoard = _cachedBoards?.where((b) =>
          b.name.trim().toLowerCase() == bf ||
          b.code.trim().toLowerCase() == bf ||
          b.id.trim().toLowerCase() == bf ||
          (b.lookupValueId?.trim().toLowerCase() == bf)).firstOrNull;
      final expectedUuid = (matchedBoard?.id ?? resolvedId)?.toLowerCase();
      final expectedName = matchedBoard?.name.trim().toLowerCase();
      final itemBoard = (item.boardName ?? '').trim().toLowerCase();
      final itemBoardId = (item.boardId ?? '').trim().toLowerCase();

      bool boardMatches(String bName, String bId) {
        if (expectedUuid != null && expectedUuid.isNotEmpty && bId == expectedUuid) return true;
        if (expectedName != null && expectedName.isNotEmpty && (bName == expectedName || bName.contains(expectedName))) return true;
        if (bName.isNotEmpty && (bName == bf || bName.contains(bf) || bf.contains(bName))) return true;
        if (bf.contains('institute') && bName.contains('institute')) return true;
        if (bf.contains('academic') && bName.contains('academic')) return true;
        if (bf.contains('infra') && (bName.contains('infra') || bName.contains('it'))) return true;
        return false;
      }

      final hasDirectBoard = boardMatches(itemBoard, itemBoardId);
      final hasChildBoard = item.children.any((c) =>
          boardMatches((c.boardName ?? '').trim().toLowerCase(), (c.boardId ?? '').trim().toLowerCase()));

      if (!hasDirectBoard && !hasChildBoard && (itemBoard.isNotEmpty || itemBoardId.isNotEmpty)) {
        return false;
      }
    }

    // 1. Role Filter
    if (roleFilter != 'All') {
      final rf = roleFilter.toLowerCase().trim();
      final validTokens = <String>{rf};

      // Extract matching aliases from cached roles data (code, name, label)
      for (final rd in _cachedRolesData ?? const <Map<String, dynamic>>[]) {
        final l = (rd['label'] ?? '').toString().toLowerCase().trim();
        final n = (rd['name'] ?? '').toString().toLowerCase().trim();
        final c = (rd['code'] ?? '').toString().toLowerCase().trim();
        if (l == rf || n == rf || c == rf || (l.isNotEmpty && rf.contains(l)) || (rf.isNotEmpty && l.contains(rf))) {
          if (l.isNotEmpty) validTokens.add(l);
          if (n.isNotEmpty) validTokens.add(n);
          if (c.isNotEmpty) validTokens.add(c);
        }
      }

      // Canonical role aliases
      if (rf == 'staff' || rf == 'staff member') {
        validTokens.addAll(['staff', 'staff member', 'staff_member']);
      }
      if (rf == 'admin' || rf == 'institution admin') {
        validTokens.addAll(['admin', 'institution admin', 'institution_admin', 'institution_administrator']);
      }
      if (rf == 'super admin') {
        validTokens.addAll(['super admin', 'super_admin', 'superadmin']);
      }
      if (rf == 'security' || rf == 'campus security') {
        validTokens.addAll(['security', 'campus security', 'campus_security']);
      }
      if (rf == 'hostel' || rf == 'hostel warden') {
        validTokens.addAll(['hostel', 'hostel warden', 'hostel_warden']);
      }
      if (rf == 'teacher' || rf == 'faculty') {
        validTokens.addAll(['teacher', 'faculty']);
      }
      if (rf == 'academic admin' || rf == 'principal') {
        validTokens.addAll(['academic admin', 'principal', 'academic_admin']);
      }

      bool assigneeMatchesRole(WorkAssigneeModel a) {
        final aRole = a.role.toLowerCase().trim();
        if (validTokens.contains(aRole)) return true;
        for (final token in validTokens) {
          if (aRole.contains(token) || token.contains(aRole)) return true;
        }
        if (validTokens.contains('student') && a.className != null) return true;
        return false;
      }

      final hasRoleAssignee = item.assignees.any(assigneeMatchesRole);
      final hasChildRoleAssignee = item.children.any((c) => c.assignees.any(assigneeMatchesRole));

      final itemTargetRole = (item.targetRole ?? '').toLowerCase().trim();
      final isItemRoleTarget = itemTargetRole.isNotEmpty && (
        validTokens.contains(itemTargetRole) ||
        validTokens.any((t) => itemTargetRole.contains(t) || t.contains(itemTargetRole))
      );

      final isStudentTarget = validTokens.contains('student') &&
          (item.workType.toUpperCase() == 'HOMEWORK' ||
              item.workType.toUpperCase() == 'ASSIGNMENT' ||
              item.category.toLowerCase().contains('student') ||
              item.className != null ||
              item.classId != null);

      if (!hasRoleAssignee && !hasChildRoleAssignee && !isItemRoleTarget && !isStudentTarget) {
        return false;
      }
    }

    // 2. Department Filter
    if (departmentFilter != 'All') {
      final df = departmentFilter.toLowerCase();
      final hasDeptAssignee = item.assignees.any((a) => (a.department ?? '').toLowerCase().contains(df));
      final hasChildDept = item.children.any((c) => c.assignees.any((a) => (a.department ?? '').toLowerCase().contains(df)));
      final hasCategoryDept = item.category.toLowerCase().contains(df);
      if (!hasDeptAssignee && !hasChildDept && !hasCategoryDept) {
        return false;
      }
    }

    // 3. Class Filter (Applicable when Role == 'Student' or Class is explicitly chosen)
    if (classFilter != 'All') {
      final cf = classFilter.toLowerCase();
      bool classMatches(String? cls) {
        if (cls == null || cls.trim().isEmpty) return false;
        final c1 = cls.trim().toLowerCase();
        final c2 = cf.trim().toLowerCase();
        if (c1 == c2) return true;
        if (c1.contains(c2) || c2.contains(c1)) return true;
        final num1 = RegExp(r'\d+').firstMatch(c1)?.group(0);
        final num2 = RegExp(r'\d+').firstMatch(c2)?.group(0);
        if (num1 != null && num2 != null && num1 == num2) return true;
        return false;
      }

      final itemDirectClassMatch = classMatches(item.className) || item.classId == classFilter;
      final hasClassAssignee = item.assignees.any((a) => classMatches(a.className));
      final hasChildClass = item.children.any((c) =>
          classMatches(c.className) ||
          c.assignees.any((a) => classMatches(a.className)));
      final textMatches = item.title.toLowerCase().contains(cf) || item.description.toLowerCase().contains(cf);

      if (!itemDirectClassMatch && !hasClassAssignee && !hasChildClass && !textMatches) {
        return false;
      }
    }

    // 4. Section Filter (Applicable when Class != 'All' and Section != 'All')
    if (sectionFilter != 'All') {
      final sf = sectionFilter.trim().toLowerCase();
      bool sectionMatches(String? sec) {
        if (sec == null || sec.trim().isEmpty) return false;
        final s1 = sec.trim().toLowerCase().replaceAll('section', '').replaceAll('sec', '').replaceAll('-', '').trim();
        final s2 = sf.trim().toLowerCase().replaceAll('section', '').replaceAll('sec', '').replaceAll('-', '').trim();
        if (s1 == s2) return true;
        final clean = sec.trim().toLowerCase();
        return clean == sf || clean.contains(sf) || sf.contains(clean);
      }

      final itemDirectSectionMatch = sectionMatches(item.sectionName) || item.sectionId == sectionFilter;
      final hasSectionAssignee = item.assignees.any((a) => sectionMatches(a.sectionName));
      final hasChildSection = item.children.any((c) =>
          sectionMatches(c.sectionName) ||
          c.assignees.any((a) => sectionMatches(a.sectionName)));
      final textMatches = item.title.toLowerCase().contains('section $sf') ||
          item.title.toLowerCase().contains('sec $sf') ||
          item.title.toLowerCase().contains('sec-$sf') ||
          item.title.toLowerCase().contains('section-$sf') ||
          item.description.toLowerCase().contains('section $sf') ||
          item.description.toLowerCase().contains('sec $sf');

      if (!itemDirectSectionMatch && !hasSectionAssignee && !hasChildSection && !textMatches) {
        return false;
      }
    }

    // 5. Team Filter
    if (teamFilter.isNotEmpty &&
        teamFilter != 'All' &&
        teamFilter != 'All Teams' &&
        teamFilter.toLowerCase() != 'all' &&
        teamFilter.toLowerCase() != 'all teams') {
      final tf = teamFilter.trim().toLowerCase();
      final itemTeam = (item.teamName ?? '').trim().toLowerCase();
      final hasMatchingTeam = itemTeam == tf || itemTeam.contains(tf) || item.teamId == teamFilter;
      final hasChildTeam = item.children.any((c) {
        final ct = (c.teamName ?? '').trim().toLowerCase();
        return ct == tf || ct.contains(tf) || c.teamId == teamFilter;
      });
      if (!hasMatchingTeam && !hasChildTeam) {
        return false;
      }
    }

    return true;
  }

  /// Builds a reusable modern searchable dropdown for the SHAMIIT filter bar.
  static Widget buildFilterDropdown({
    required String label,
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    required bool isDark,
    IconData? prefixIcon,
    Color? accentColor,
    double? width,
  }) {
    return WorkSearchableDropdown(
      label: label,
      value: value,
      items: items,
      icon: prefixIcon,
      width: width,
      compact: true,
      onChanged: (v) => onChanged(v),
    );
  }

  /// Displays an enterprise modal dialog to tag multiple work items to a team.
  static Future<void> openBulkTagTeamDialog({
    required BuildContext context,
    required List<String> itemIds,
    required bool isDark,
    required Future<bool> Function({required List<String> itemIds, String? teamName}) onApply,
    VoidCallback? onSuccess,
  }) async {
    if (itemIds.isEmpty) return;

    final teamsList = (_cachedTeams ?? defaultTeams).where((t) => t != 'All' && t != 'All Teams').toList();
    String selectedTeam = teamsList.isNotEmpty ? teamsList.first : 'Academic Systems Team';
    bool isUnassign = false;

    await showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF13182C) : Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.groups_rounded, color: Color(0xFF6366F1), size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Tag ${itemIds.length} Work Items to Team',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                ],
              ),
              content: SizedBox(
                width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
                child: SingleChildScrollView(
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Select the team responsible for delivering these items across sprints and boards.',
                      style: TextStyle(
                        fontSize: 12,
                        color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Text(
                      'Target Team',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: isDark ? Colors.white70 : const Color(0xFF334155),
                      ),
                    ),
                    const SizedBox(height: 6),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: isDark ? const Color(0xFF1F293D) : const Color(0xFFCBD5E1)),
                      ),
                      child: DropdownButtonHideUnderline(
                        child: AppSearchableDropdown<String>.fromMenuItems(
                          value: isUnassign ? null : selectedTeam,
                          isExpanded: true,
                          hint: const Text('None (Unassigned)'),
                          dropdownColor: isDark ? const Color(0xFF13182C) : Colors.white,
                          style: TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                          onChanged: (val) {
                            if (val != null) {
                              setDialogState(() {
                                selectedTeam = val;
                                isUnassign = false;
                              });
                            }
                          },
                          items: teamsList.map((t) {
                            return DropdownMenuItem<String>(
                              value: t,
                              child: Row(
                                children: [
                                  const Icon(Icons.people_alt_outlined, size: 16, color: Color(0xFF6366F1)),
                                  const SizedBox(width: 8),
                                  Text(t),
                                ],
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Checkbox(
                          value: isUnassign,
                          activeColor: const Color(0xFFEF4444),
                          onChanged: (val) {
                            setDialogState(() {
                              isUnassign = val ?? false;
                            });
                          },
                        ),
                        GestureDetector(
                          onTap: () {
                            setDialogState(() {
                              isUnassign = !isUnassign;
                            });
                          },
                          child: Text(
                            'Remove from any team (Unassign)',
                            style: TextStyle(
                              fontSize: 12,
                              color: isUnassign ? const Color(0xFFEF4444) : (isDark ? Colors.white70 : const Color(0xFF475569)),
                              fontWeight: isUnassign ? FontWeight.w600 : FontWeight.normal,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    Navigator.pop(ctx);
                    final targetTeam = isUnassign ? 'UNASSIGN' : selectedTeam;
                    final ok = await onApply(itemIds: itemIds, teamName: targetTeam);
                    if (!context.mounted) return;
                    if (ok) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text(
                            isUnassign
                                ? 'Unassigned ${itemIds.length} items from teams.'
                                : 'Successfully tagged ${itemIds.length} items to $selectedTeam.',
                          ),
                          backgroundColor: isUnassign ? const Color(0xFFF59E0B) : const Color(0xFF10B981),
                        ),
                      );
                      onSuccess?.call();
                    } else {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Failed to update team tagging. Please try again.'),
                          backgroundColor: Color(0xFFEF4444),
                        ),
                      );
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: isUnassign ? const Color(0xFFEF4444) : const Color(0xFF6366F1),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(
                    isUnassign ? 'Unassign Team' : 'Tag to Team',
                    style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Unified "Manage Assignees" dialog for single and bulk work item assignment.
  /// Features search, role filters, user list with avatars/departments/emails, and multiselect.
  static Future<void> openManageAssigneesDialog({
    required BuildContext context,
    required List<String> itemIds,
    List<WorkAssigneeModel>? availableUsers,
    WorkApiService? api,
    Set<String>? initialSelectedUserIds,
    required Future<bool> Function({
      required List<String> itemIds,
      required List<String> selectedUserIds,
      required List<WorkAssigneeModel> selectedUsers,
    }) onApply,
    VoidCallback? onSuccess,
  }) async {
    List<WorkAssigneeModel> users = List<WorkAssigneeModel>.from(availableUsers ?? []);
    if (users.isEmpty && api != null) {
      final meta = await loadMetadata(api);
      users = meta.assignees;
    }
    if (!context.mounted) return;

    final selectedIds = Set<String>.from(initialSelectedUserIds ?? {});
    final searchCtrl = TextEditingController();
    String roleFilter = 'All';
    bool isSaving = false;

    await showDialog<bool>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDlgState) {
            final isDark = Theme.of(ctx).brightness == Brightness.dark;
            final q = searchCtrl.text.trim().toLowerCase();
            final availableRoles = <String>{
              ...roleOptions,
              ...users.map((u) => u.role.trim()).where((r) => r.isNotEmpty),
            }.toList();
            final filteredUsers = users.where((u) {
              if (roleFilter != 'All') {
                final rf = roleFilter.toLowerCase().trim();
                final ur = u.role.toLowerCase().trim();
                final matches = ur == rf || ur.contains(rf) || rf.contains(ur);
                if (!matches) return false;
              }
              if (q.isNotEmpty) {
                final mName = u.fullName.toLowerCase().contains(q);
                final mEmail = (u.email ?? '').toLowerCase().contains(q);
                final mRole = u.role.toLowerCase().contains(q);
                final mDept = (u.department ?? '').toLowerCase().contains(q);
                if (!mName && !mEmail && !mRole && !mDept) return false;
              }
              return true;
            }).toList();

            final screenWidth = MediaQuery.of(ctx).size.width;
            final dialogWidth = screenWidth > 560 ? 480.0 : (screenWidth - 32).clamp(280.0, 480.0);

            return AlertDialog(
              backgroundColor: isDark ? const Color(0xFF13182C) : Colors.white,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14),
                side: BorderSide(color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
              ),
              title: Row(
                children: [
                  const Icon(Icons.group_add_rounded, color: Color(0xFF2563EB), size: 22),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Manage Assignees (${selectedIds.length} selected)',
                      style: TextStyle(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  if (selectedIds.isNotEmpty)
                    TextButton(
                      onPressed: () => setDlgState(() => selectedIds.clear()),
                      child: const Text('Clear all', style: TextStyle(fontSize: 12, color: Color(0xFFEF4444))),
                    ),
                ],
              ),
              content: SizedBox(
                width: dialogWidth,
                height: 440,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: searchCtrl,
                      onChanged: (_) => setDlgState(() {}),
                      style: TextStyle(fontSize: 13, color: isDark ? Colors.white : Colors.black),
                      decoration: InputDecoration(
                        hintText: 'Search teachers, students, staff by name, role, email...',
                        hintStyle: const TextStyle(fontSize: 12, color: Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded, size: 18, color: Color(0xFF3B82F6)),
                        filled: true,
                        fillColor: isDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC),
                        isDense: true,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: isDark ? const Color(0xFF1F293D) : const Color(0xFFE2E8F0)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: WorkSearchableDropdown(
                            label: 'Role',
                            value: roleFilter,
                            items: availableRoles,
                            icon: Icons.badge_outlined,
                            compact: true,
                            onChanged: (val) => setDlgState(() => roleFilter = val),
                          ),
                        ),
                        const SizedBox(width: 8),
                        if (filteredUsers.isNotEmpty)
                          TextButton(
                            onPressed: () => setDlgState(() {
                              for (final u in filteredUsers) {
                                final uid = u.userId.isNotEmpty ? u.userId : u.id;
                                if (uid.isNotEmpty) selectedIds.add(uid);
                              }
                            }),
                            child: Text(
                              'Select visible (${filteredUsers.length})',
                              style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Expanded(
                      child: filteredUsers.isEmpty
                          ? const Center(
                              child: Text('No matching users found.', style: TextStyle(color: Color(0xFF94A3B8))),
                            )
                          : ListView.separated(
                              itemCount: filteredUsers.length,
                              separatorBuilder: (_, __) => Divider(
                                height: 1,
                                color: isDark ? const Color(0xFF1F293D) : const Color(0xFFF1F5F9),
                              ),
                              itemBuilder: (context, idx) {
                                final u = filteredUsers[idx];
                                final uid = u.userId.isNotEmpty ? u.userId : u.id;
                                final isChecked = selectedIds.contains(uid);
                                return CheckboxListTile(
                                  value: isChecked,
                                  dense: true,
                                  activeColor: const Color(0xFF2563EB),
                                  controlAffinity: ListTileControlAffinity.leading,
                                  title: Text(
                                    u.fullName,
                                    style: TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                                    ),
                                  ),
                                  subtitle: Text(
                                    '${u.role.toUpperCase()}${u.department != null && u.department!.isNotEmpty ? ' • ${u.department}' : ''}${u.email != null && u.email!.isNotEmpty ? ' • ${u.email}' : ''}',
                                    style: const TextStyle(fontSize: 11, color: Color(0xFF94A3B8)),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  secondary: Builder(
                                    builder: (context) {
                                      final resolvedAvatar = u.avatarUrl != null
                                          ? AppConfig.resolveUrl(u.avatarUrl!)
                                          : '';
                                      return CircleAvatar(
                                        radius: 14,
                                        backgroundColor: const Color(0xFF2563EB).withValues(alpha: 0.15),
                                        backgroundImage: resolvedAvatar.isNotEmpty
                                            ? NetworkImage(resolvedAvatar)
                                            : null,
                                        onBackgroundImageError: resolvedAvatar.isNotEmpty
                                            ? (_, __) {}
                                            : null,
                                        child: resolvedAvatar.isEmpty
                                            ? Text(
                                                u.fullName.isNotEmpty ? u.fullName[0].toUpperCase() : 'U',
                                                style: const TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF2563EB),
                                                ),
                                              )
                                            : null,
                                      );
                                    },
                                  ),
                                  onChanged: (val) {
                                    setDlgState(() {
                                      if (val == true) {
                                        selectedIds.add(uid);
                                      } else {
                                        selectedIds.remove(uid);
                                      }
                                    });
                                  },
                                );
                              },
                            ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSaving ? null : () => Navigator.pop(ctx, false),
                  child: const Text('Cancel'),
                ),
                ElevatedButton.icon(
                  onPressed: isSaving
                      ? null
                      : () async {
                          setDlgState(() => isSaving = true);
                          final selUsers = users.where((u) {
                            final uid = u.userId.isNotEmpty ? u.userId : u.id;
                            return selectedIds.contains(uid);
                          }).toList();
                          final ok = await onApply(
                            itemIds: itemIds,
                            selectedUserIds: selectedIds.toList(),
                            selectedUsers: selUsers,
                          );
                          if (!context.mounted) return;
                          Navigator.pop(ctx, true);
                          if (ok) {
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(
                                  selectedIds.isEmpty
                                      ? 'Unassigned assignees from ${itemIds.length} items.'
                                      : 'Updated assignees for ${itemIds.length} items (${selectedIds.length} assigned).',
                                ),
                                backgroundColor: const Color(0xFF10B981),
                              ),
                            );
                            onSuccess?.call();
                          } else {
                            ScaffoldMessenger.of(context).showSnackBar(
                              const SnackBar(
                                content: Text('Failed to update assignees. Please try again.'),
                                backgroundColor: Color(0xFFEF4444),
                              ),
                            );
                          }
                        },
                  icon: const Icon(Icons.check_rounded, size: 16, color: Colors.white),
                  label: Text('Save (${selectedIds.length})', style: const TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2563EB),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
  }

  /// Collects sorted distinct tag/label options from a collection of work items.
  static List<String> collectTagOptions(
    Iterable<WorkItemModel> items, {
    String selectedTag = 'All',
  }) {
    final tags = <String>{};
    for (final item in items) {
      for (final raw in item.labels) {
        final t = raw.trim();
        if (t.isNotEmpty) tags.add(t);
      }
      for (final child in item.children) {
        for (final raw in child.labels) {
          final t = raw.trim();
          if (t.isNotEmpty) tags.add(t);
        }
      }
    }
    if (selectedTag != 'All' && selectedTag.trim().isNotEmpty) {
      tags.add(selectedTag.trim());
    }
    final sorted = tags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...sorted];
  }

  /// Returns true when the work item (or any child if requested) carries [tagFilter].
  static bool matchesTagFilter(
    WorkItemModel item,
    String tagFilter, {
    bool includeChildren = false,
  }) {
    if (tagFilter == 'All' || tagFilter.trim().isEmpty) return true;
    final target = tagFilter.trim().toLowerCase();
    if (item.labels.any((l) => l.trim().toLowerCase() == target)) {
      return true;
    }
    if (includeChildren) {
      return item.children
          .any((c) => c.labels.any((l) => l.trim().toLowerCase() == target));
    }
    return false;
  }
}
