import 'package:flutter/foundation.dart';
import '../../../services/api_service.dart';
import '../models/work_models.dart';
import '../utils/work_sprint_date_helper.dart';
import '../utils/work_filter_helper.dart';

class WorkApiService {
  static final WorkApiService instance = WorkApiService();
  WorkApiService();

  final ApiService _api = ApiService();

  /// Clears in-memory cache and revalidates fresh data
  void invalidateCache() {
    _api.clearCache();
    WorkFilterHelper.clearCache();
  }

  // 1. Overview KPIs & Analytics
  Future<Map<String, dynamic>> getOverview({String? boardId, String? sprintId, bool forceRefresh = false}) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{};
      if (boardId != null) query['board_id'] = boardId;
      if (sprintId != null) query['sprint_id'] = sprintId;
      final res = await _api.get('/v1/work/overview', query: query, useCache: !forceRefresh);
      return res;
    } catch (e) {
      return {};
    }
  }

  // 2. Boards (Sourced dynamically from Lookup Key-Value Table API Endpoint 'WORK_BOARD')
  Future<List<WorkBoardModel>> getBoards({bool forceRefresh = false}) async {
    try {
      if (forceRefresh) invalidateCache();
      // Primary SSOT: Universal Lookup Key-Value endpoint (/v1/lookups/code/WORK_BOARD)
      final lookupRes = await _api.get(
        '/v1/lookups/code/WORK_BOARD',
        query: {'include_inactive': false},
        useCache: !forceRefresh,
      );
      if (lookupRes['success'] == true && lookupRes['values'] is List) {
        final boards = (lookupRes['values'] as List)
            .whereType<Map>()
            .map((b) => WorkBoardModel.fromJson(Map<String, dynamic>.from(b)))
            .where((b) => b.name.isNotEmpty && b.isActive)
            .toList()
          ..sort((a, b) {
            final cmp = a.sortOrder.compareTo(b.sortOrder);
            return cmp != 0 ? cmp : a.name.toLowerCase().compareTo(b.name.toLowerCase());
          });
        if (boards.isNotEmpty) {
          return boards;
        }
      }
    } catch (_) {}

    try {
      final res = await _api.get('/v1/work/boards', useCache: !forceRefresh);
      if (res['boards'] is List) {
        final boards = (res['boards'] as List)
            .whereType<Map>()
            .map((b) => WorkBoardModel.fromJson(Map<String, dynamic>.from(b)))
            .where((b) => b.name.isNotEmpty && b.isActive)
            .toList()
          ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        if (boards.isNotEmpty) {
          return boards;
        }
      }
    } catch (_) {}

    return [
      const WorkBoardModel(id: '31dacd93-15ee-4eed-8994-56973fd81245', name: 'Institute Work Board', code: 'IWB'),
    ];
  }

  // 3. Board Kanban Columns
  Future<List<KanbanColumnModel>> getBoardKanban(
    String boardId, {
    String? sprintId,
    String? view = 'All',
    String? groupBy = 'Status',
    String? search,
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{
        'view': view,
        'group_by': groupBy,
      };
      if (sprintId != null) query['sprint_id'] = sprintId;
      if (search != null && search.isNotEmpty) query['search'] = search;

      final res = await _api.get('/v1/work/boards/$boardId/kanban', query: query, useCache: !forceRefresh);
      if (res['columns'] is List) {
        return (res['columns'] as List)
            .map((c) => KanbanColumnModel.fromJson(c))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Map<String, dynamic>? lastXpDisbursement;

  static const Map<String, int> fallbackWorkTypeXpDefaults = {
    'TASK': 20,
    'STORY': 40,
    'BUG': 30,
    'EPIC': 100,
    'HOMEWORK': 25,
    'ASSIGNMENT': 30,
  };

  Future<Map<String, int>> getWorkXpDefaults() async {
    final result = Map<String, int>.from(fallbackWorkTypeXpDefaults);
    try {
      final res = await _api.get('/v1/work/xp-defaults', useCache: false);
      final rawDefaults = res['defaults'];
      if (rawDefaults is Map) {
        rawDefaults.forEach((k, v) {
          final wt = k.toString().toUpperCase();
          if (v is Map && v['xp_amount'] != null) {
            result[wt] = (v['xp_amount'] as num).toInt();
          } else if (v is num) {
            result[wt] = v.toInt();
          }
        });
      }
    } catch (_) {}
    return result;
  }

  // 4. Kanban Reorder
  Future<bool> reorderKanban(String boardId, String itemId, String newStatus, double newRank) async {
    try {
      lastXpDisbursement = null;
      final res = await _api.post('/v1/work/boards/$boardId/reorder', {
        'item_id': itemId,
        'new_status': newStatus,
        'new_rank': newRank,
      });
      if (res['xp_disbursement'] is Map) {
        lastXpDisbursement = Map<String, dynamic>.from(res['xp_disbursement'] as Map);
      }
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 5. List Tab Paged Items
  Future<Map<String, dynamic>> getItemsPaged({
    String? boardId,
    String? sprintId,
    String type = 'All',
    String status = 'All',
    String? assigneeId,
    String priority = 'All',
    String? search,
    String sortCol = 'created_at',
    String sortDir = 'DESC',
    int page = 1,
    int pageSize = 100,
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{
        'type': type,
        'status': status,
        'priority': priority,
        'sort_col': sortCol,
        'sort_dir': sortDir,
        'page': page,
        'page_size': pageSize,
      };
      if (boardId != null) query['board_id'] = boardId;
      if (sprintId != null) query['sprint_id'] = sprintId;
      if (assigneeId != null) query['assignee_id'] = assigneeId;
      if (search != null && search.isNotEmpty) query['search'] = search;

      final res = await _api.get('/v1/work/items', query: query, useCache: !forceRefresh);
      List<WorkItemModel> items = [];
      if (res['items'] is List) {
        items = (res['items'] as List)
            .map((i) => WorkItemModel.fromJson(i))
            .toList();
      }
      return {
        'total': (res['total'] as num?)?.toInt() ?? items.length,
        'page': page,
        'pageSize': pageSize,
        'kpis': res['kpis'] ?? {},
        'items': items,
      };
    } catch (_) {
      return {'total': 0, 'page': page, 'pageSize': pageSize, 'kpis': {}, 'items': <WorkItemModel>[]};
    }
  }

  // 6. Item Detail
  Future<WorkItemModel?> getItemDetail(String itemId, {bool forceRefresh = true}) async {
    try {
      if (forceRefresh) invalidateCache();
      final res = await _api.get('/v1/work/items/$itemId', useCache: !forceRefresh);
      if (res['item'] != null) {
        return WorkItemModel.fromJson(res['item']);
      }
    } catch (_) {}
    return null;
  }

  // 7. Create Work Item
  Future<Map<String, dynamic>> createItem(Map<String, dynamic> data) async {
    try {
      final res = await _api.post('/v1/work/items', data);
      if (res['success'] == true || res.containsKey('item')) {
        invalidateCache();
      }
      return res;
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  // 8. Update Work Item
  Future<Map<String, dynamic>> updateItemDetailed(
      String itemId, Map<String, dynamic> data) async {
    try {
      lastXpDisbursement = null;
      final res = await _api.patch('/v1/work/items/$itemId', data);
      if (res['xp_disbursement'] is Map) {
        lastXpDisbursement = Map<String, dynamic>.from(res['xp_disbursement'] as Map);
      }
      if (res['success'] == true || res['id'] != null) {
        invalidateCache();
        return {'success': true, ...res};
      }
      return {
        'success': false,
        'error': res['error']?.toString() ?? res['detail']?.toString() ?? 'Failed to update work item',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> updateItem(String itemId, Map<String, dynamic> data) async {
    final res = await updateItemDetailed(itemId, data);
    return res['success'] == true;
  }

  // 9. Delete Work Item
  Future<bool> deleteItem(String itemId) async {
    try {
      final res = await _api.delete('/v1/work/items/$itemId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 10. Transition Status
  Future<bool> transitionStatus(String itemId, String newStatus, {String? notes}) async {
    try {
      lastXpDisbursement = null;
      final res = await _api.post('/v1/work/items/$itemId/transition', {
        'new_status': newStatus,
        'notes': notes,
      });
      if (res['xp_disbursement'] is Map) {
        lastXpDisbursement = Map<String, dynamic>.from(res['xp_disbursement'] as Map);
      }
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 11. Backlog Tree
  Future<Map<String, dynamic>> getBacklogTree({
    String? boardId,
    String? epicId,
    String? search,
    String type = 'All',
    String? assigneeId,
    int page = 1,
    int pageSize = 200,
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{
        'type': type,
        'page': page,
        'page_size': pageSize,
      };
      if (boardId != null) query['board_id'] = boardId;
      if (epicId != null) query['epic_id'] = epicId;
      if (search != null && search.isNotEmpty) query['search'] = search;
      if (assigneeId != null) query['assignee_id'] = assigneeId;

      final res = await _api.get('/v1/work/backlog', query: query, useCache: !forceRefresh);
      List<BacklogEpicModel> epics = [];
      if (res['epics'] is List) {
        epics = (res['epics'] as List).map((e) => BacklogEpicModel.fromJson(e)).toList();
      }
      List<WorkItemModel> items = [];
      final rawItems = res['items'] ?? res['stories'];
      if (rawItems is List) {
        items = rawItems.map((i) => WorkItemModel.fromJson(i)).toList();
      }

      return {
        'kpis': res['kpis'] ?? {},
        'epics': epics,
        'selected_epic': res['selected_epic'] ?? {},
        'total_items': (res['total_items'] as num?)?.toInt() ?? items.length,
        'page': page,
        'pageSize': pageSize,
        'items': items,
        'stories': items,
      };
    } catch (_) {
      return {'kpis': {}, 'epics': <BacklogEpicModel>[], 'selected_epic': {}, 'items': <WorkItemModel>[]};
    }
  }

  // 11b. Backlog Reorder
  Future<Map<String, dynamic>> reorderBacklogItemDetailed({
    required String itemId,
    required double newRank,
    String? newParentId,
  }) async {
    try {
      final payload = <String, dynamic>{
        'item_id': itemId,
        'new_rank': newRank,
      };
      if (newParentId != null) {
        payload['new_parent_id'] = newParentId;
      }
      final res = await _api.post('/v1/work/backlog/reorder', payload);
      if (res['success'] == true) {
        invalidateCache();
        return {'success': true, ...res};
      }
      return {
        'success': false,
        'error': res['error']?.toString() ?? res['detail']?.toString() ?? 'Failed to reorder work item',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> reorderBacklogItem({
    required String itemId,
    required double newRank,
    String? newParentId,
  }) async {
    final res = await reorderBacklogItemDetailed(
      itemId: itemId,
      newRank: newRank,
      newParentId: newParentId,
    );
    return res['success'] == true;
  }

  /// Batch reorder backlog items in exact priority order without clearing parent_id.
  Future<bool> reorderBacklogBatch(List<Map<String, dynamic>> entries) async {
    if (entries.isEmpty) return true;
    try {
      if (ApiService.isPlatformMode) {
        final res = await _api.post('/v1/work/backlog/reorder-batch', {
          'items': entries,
        });
        if (res['success'] == true) {
          invalidateCache();
          return true;
        }
      }
      bool allOk = true;
      for (final entry in entries) {
        final itemId = entry['item_id']?.toString() ?? '';
        final rank = (entry['new_rank'] as num?)?.toDouble() ?? 0.0;
        final parentId = entry['new_parent_id']?.toString();
        if (itemId.isEmpty) continue;
        final payload = <String, dynamic>{
          'item_id': itemId,
          'new_rank': rank,
        };
        if (parentId != null) {
          payload['new_parent_id'] = parentId;
        }
        final res = await _api.post('/v1/work/backlog/reorder', payload);
        if (res['success'] != true) allOk = false;
      }
      invalidateCache();
      return allOk;
    } catch (_) {
      return false;
    }
  }

  // 11c. Work Items Bulk Update
  Future<bool> bulkUpdateWorkItems({
    required List<String> itemIds,
    String? status,
    String? priority,
    String? assigneeId,
    List<String>? assigneeIds,
    String? sprintId,
    String? teamId,
    String? teamName,
  }) async {
    try {
      final payload = <String, dynamic>{'item_ids': itemIds};
      if (status != null) payload['status'] = status;
      if (priority != null) payload['priority'] = priority;
      if (assigneeId != null) payload['assignee_id'] = assigneeId;
      if (assigneeIds != null) payload['assignee_ids'] = assigneeIds;
      if (sprintId != null) payload['sprint_id'] = sprintId;
      if (teamId != null) payload['team_id'] = teamId;
      if (teamName != null) payload['team_name'] = teamName;

      final res = await _api.post('/v1/work/items/bulk-update', payload);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 11d. Work Items Bulk Delete
  Future<bool> bulkDeleteWorkItems(List<String> itemIds) async {
    try {
      final res = await _api.post('/v1/work/items/bulk-delete', {'item_ids': itemIds});
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 12. Sprints List
  Future<List<WorkSprintModel>> getSprints({
    String? boardId,
    bool forceRefresh = false,
    bool includeArchived = false,
    String sortBy = 'sprint_number',
    bool sortAsc = true,
  }) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{
        'sort_by': sortBy,
        'sort_dir': sortAsc ? 'ASC' : 'DESC',
        'sort_order': sortAsc ? 'ASC' : 'DESC',
        if (includeArchived) 'include_archived': 'true',
      };
      if (boardId != null) query['board_id'] = boardId;
      final res = await _api.get('/v1/work/sprints', query: query, useCache: !forceRefresh);
      if (res['sprints'] is List) {
        return (res['sprints'] as List)
            .map((s) => WorkSprintModel.fromJson(s))
            .toList();
      }
    } catch (_) {}
    return [
      const WorkSprintModel(id: 's8', name: 'Sprint 8', status: 'ACTIVE', sprintNumber: 8),
    ];
  }

  // 13. Sprint Dashboard
  Future<Map<String, dynamic>> getSprintDashboard(
    String sprintId, {
    String? boardId,
    String? team = 'All Teams',
    String? search,
    int page = 1,
    int pageSize = 200,
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{
        'team': team,
        'page': page,
        'page_size': pageSize,
      };
      if (boardId != null) query['board_id'] = boardId;
      if (search != null && search.isNotEmpty) query['search'] = search;

      final res = await _api.get('/v1/work/sprints/$sprintId', query: query, useCache: !forceRefresh);
      List<WorkItemModel> items = [];
      if (res['items'] is List) {
        items = (res['items'] as List).map((i) => WorkItemModel.fromJson(i)).toList();
      }
      List<BurndownPointModel> burndown = [];
      if (res['burndown'] is List) {
        burndown = (res['burndown'] as List).map((b) => BurndownPointModel.fromJson(b)).toList();
      }

      List<SprintMemberModel> teamMembers = [];
      if (res['team_members'] is List) {
        teamMembers = (res['team_members'] as List).map((m) => SprintMemberModel.fromJson(m)).toList();
      }
      List<SprintBlockerModel> blockers = [];
      if (res['blockers'] is List) {
        blockers = (res['blockers'] as List).map((b) => SprintBlockerModel.fromJson(b)).toList();
      }

      final s = res['sprint'] is Map<String, dynamic> ? res['sprint'] as Map<String, dynamic> : null;
      final rawStartFmt = s?['start_date_fmt'] ?? res['start_date_fmt'];
      final rawEndFmt = s?['end_date_fmt'] ?? res['end_date_fmt'];

      int durationDays = (s?['duration_days'] ?? res['duration_days'] as num?)?.toInt() ?? 0;
      if (durationDays <= 0) {
        final sStr = (s?['start_date'] ?? res['start_date'])?.toString();
        final eStr = (s?['end_date'] ?? res['end_date'])?.toString();
        if (sStr != null && eStr != null) {
          final sDate = DateTime.tryParse(sStr);
          final eDate = DateTime.tryParse(eStr);
          if (sDate != null && eDate != null) {
            final diff = eDate.difference(sDate).inDays + 1;
            if (diff > 0) durationDays = diff;
          }
        }
      }
      if (durationDays <= 0) durationDays = 14;

      return {
        'sprint': s,
        'sprint_id': s?['id']?.toString() ?? res['sprint_id']?.toString() ?? sprintId,
        'sprint_name': s?['name'] ?? res['sprint_name'] ?? 'Sprint 8',
        'sprint_number': (s?['sprint_number'] ?? res['sprint_number'] as num?)?.toInt() ?? 8,
        'status': s?['status'] ?? res['status'] ?? 'ACTIVE',
        'board_id': s?['board_id']?.toString() ?? res['board_id']?.toString(),
        'board_name': s?['board_name'] ?? res['board_name'] ?? 'Institute Work Board',
        'team_name': s?['team_name'] ?? res['team_name'] ?? 'Digital Campus Team',
        'goal': s?['goal'] ?? res['goal'] ?? '',
        'start_date_fmt': rawStartFmt != null && rawStartFmt.toString().isNotEmpty
            ? rawStartFmt
            : WorkSprintDateHelper.currentSprintStartFmt,
        'end_date_fmt': rawEndFmt != null && rawEndFmt.toString().isNotEmpty
            ? rawEndFmt
            : WorkSprintDateHelper.currentSprintEndFmt,
        'duration_days': durationDays,
        'capacity_hours': (s?['capacity_hours'] ?? res['capacity_hours'] as num?)?.toDouble() ?? 160.0,
        'working_days': (s?['working_days'] ?? res['working_days'] as num?)?.toInt() ?? 10,
        'working_hours_per_day': (s?['working_hours_per_day'] ?? res['working_hours_per_day'] as num?)?.toDouble() ?? 8.0,
        'owner_name': s?['owner_name'] ?? res['owner_name'],
        'capacity_unit': s?['capacity_unit'] ?? res['capacity_unit'] ?? 'HOURS',
        'color': s?['color'] ?? res['color'] ?? '#2563EB',
        'kpis': res['kpis'] ?? res['metrics'] ?? {},
        'burndown': burndown,
        'progress_by_type': res['progress_by_type'] ?? [],
        'upcoming_sprints': res['upcoming_sprints'] ?? [],
        'team_members': teamMembers,
        'blockers': blockers,
        'retrospective': res['retrospective'] ?? {},
        'total_items_count': (res['total_items_count'] as num?)?.toInt() ?? items.length,
        'page': page,
        'pageSize': pageSize,
        'items': items,
      };
    } catch (_) {
      return {};
    }
  }

  // 14. Sprint Lifecycle & Management
  Future<bool> createSprint(Map<String, dynamic> data) async {
    try {
      final res = await _api.post('/v1/work/sprints', data);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateSprint(String sprintId, Map<String, dynamic> data) async {
    try {
      final res = await _api.patch('/v1/work/sprints/$sprintId', data);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteSprint(String sprintId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> restoreSprint(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/restore', {});
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> duplicateSprint(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/duplicate', {});
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startSprint(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/start', {});
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> completeSprint(String sprintId, {String? moveIncompleteToSprintId, String? notes}) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/complete', {
        'move_incomplete_to_sprint_id': moveIncompleteToSprintId,
        'retrospective_notes': notes,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> cancelSprint(String sprintId, {String? reason}) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/cancel', {
        'action': 'CANCEL',
        'notes': reason,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addItemsToSprint(String sprintId, List<String> itemIds) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/work-items', {
        'item_ids': itemIds,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> removeItemFromSprint(String sprintId, String itemId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/work-items/$itemId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> moveItemsToSprint(String sprintId, String targetSprintId, List<String> itemIds) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/work-items/move', {
        'target_sprint_id': targetSprintId,
        'item_ids': itemIds,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> manageSprintMember(
    String sprintId, {
    required String userId,
    String? role,
    double? availableHours,
    String action = 'UPSERT',
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/members', {
        'user_id': userId,
        'role': role,
        'available_hours': availableHours,
        'action': action,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> removeSprintMember(String sprintId, String userId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/members/$userId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> manageSprintBlocker(
    String sprintId, {
    String? blockerId,
    String? workItemId,
    required String title,
    String? description,
    String severity = 'HIGH',
    String status = 'OPEN',
    String? ownerId,
    String? expectedResolutionDate,
    String? resolutionNotes,
    String action = 'CREATE',
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/blockers', {
        'blocker_id': blockerId,
        'work_item_id': workItemId,
        'title': title,
        'description': description,
        'severity': severity,
        'status': status,
        'owner_id': ownerId,
        'expected_resolution_date': expectedResolutionDate,
        'resolution_notes': resolutionNotes,
        'action': action,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteSprintBlocker(String sprintId, String blockerId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/blockers/$blockerId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 15. Sprints Retrospective Enterprise Operations
  Future<SprintRetroWorkspaceModel?> getSprintRetrospectiveWorkspace(
    String sprintId, {
    String? teamId,
  }) async {
    try {
      final query = <String, dynamic>{};
      if (teamId != null && teamId.isNotEmpty && teamId.toLowerCase() != 'all' && teamId.toLowerCase() != 'all teams') {
        query['team_id'] = teamId;
      }
      final res = await _api.get(
        '/v1/work/sprints/$sprintId/retrospective',
        query: query,
        useCache: false,
      );
      if (res.isNotEmpty && (res.containsKey('retrospective') || res.containsKey('went_well') || res.containsKey('session_title'))) {
        return SprintRetroWorkspaceModel.fromJson(res);
      }
    } catch (_) {}
    return null;
  }

  Future<bool> updateSprintRetroSession(String sprintId, Map<String, dynamic> data) async {
    try {
      final res = await _api.patch('/v1/work/sprints/$sprintId/retrospective', data);
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startSprintRetroSession(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/start', {});
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> closeSprintRetroSession(String sprintId, {String? summary}) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/close', {
        if (summary != null) 'summary': summary,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> reopenSprintRetroSession(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/reopen', {});
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> startNewSprintRetroSession(
    String sprintId, {
    String? title,
    int? durationMinutes,
    String? sprintGoal,
    String? summary,
    String? notes,
    String? facilitatorId,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/start-new', {
        if (title != null) 'title': title,
        if (durationMinutes != null) 'duration_minutes': durationMinutes,
        if (sprintGoal != null) 'sprint_goal': sprintGoal,
        if (summary != null) 'summary': summary,
        if (notes != null) 'notes': notes,
        if (facilitatorId != null) 'facilitator_id': facilitatorId,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> resetSprintRetroBoard(String sprintId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/reset', {});
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addTeamMemberDirect(String teamId, String userId, {String role = 'Member'}) async {
    try {
      final res = await _api.post('/v1/work/teams/$teamId/members', {
        'user_id': userId,
        'role': role,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addRetroEntry(
    String sprintId, {
    required String category,
    required String content,
    String? teamId,
    String? teamName,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/entries', {
        'category': category,
        'content': content,
        'action': 'ADD',
        if (teamId != null) 'team_id': teamId,
        if (teamName != null) 'team_name': teamName,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateRetroEntry(
    String sprintId,
    String entryId, {
    required String category,
    required String content,
    String? teamId,
    String? teamName,
  }) async {
    try {
      final res = await _api.patch('/v1/work/sprints/$sprintId/retrospective/entries/$entryId', {
        'category': category,
        'content': content,
        if (teamId != null) 'team_id': teamId,
        if (teamName != null) 'team_name': teamName,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteRetroEntry(String sprintId, String entryId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/retrospective/entries/$entryId');
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>?> voteRetroEntry(String sprintId, String entryId) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/entries/$entryId/vote', {});
      if (res['success'] == true) {
        return res;
      }
    } catch (_) {}
    return null;
  }

  Future<List<SprintRetroCommentModel>> getRetroEntryComments(String sprintId, String entryId) async {
    try {
      final res = await _api.get(
        '/v1/work/sprints/$sprintId/retrospective/entries/$entryId/comments',
        useCache: false,
      );
      if (res['success'] == true && res['comments'] is List) {
        return (res['comments'] as List)
            .map((c) => SprintRetroCommentModel.fromJson(c as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<SprintRetroCommentModel?> addRetroEntryComment(
    String sprintId,
    String entryId, {
    required String content,
  }) async {
    try {
      final res = await _api.post(
        '/v1/work/sprints/$sprintId/retrospective/entries/$entryId/comments',
        {'content': content},
      );
      if (res['success'] == true && res['comment'] != null) {
        return SprintRetroCommentModel.fromJson(res['comment'] as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  Future<bool> deleteRetroEntryComment(String sprintId, String entryId, String commentId) async {
    try {
      final res = await _api.delete(
        '/v1/work/sprints/$sprintId/retrospective/entries/$entryId/comments/$commentId',
      );
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addActionItem(
    String sprintId, {
    required String title,
    String? itemKey,
    String? description,
    String? ownerId,
    String? dueDate,
    String priority = 'MEDIUM',
    String status = 'OPEN',
    int progress = 0,
    String? linkedWorkItemId,
    String? sourceEntryId,
    String? teamId,
    String? teamName,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/action-items', {
        'title': title,
        'item_key': itemKey,
        'description': description,
        'owner_id': ownerId,
        'due_date': dueDate,
        'priority': priority,
        'status': status,
        'progress': progress,
        'linked_work_item_id': linkedWorkItemId,
        'source_entry_id': sourceEntryId,
        'team_id': teamId,
        'team_name': teamName,
        'action': 'ADD',
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateActionItem(
    String sprintId,
    String actionItemId,
    Map<String, dynamic> data,
  ) async {
    try {
      final res = await _api.patch('/v1/work/sprints/$sprintId/retrospective/action-items/$actionItemId', data);
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteActionItem(String sprintId, String actionItemId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/retrospective/action-items/$actionItemId');
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> convertActionItemToWorkItem(
    String sprintId,
    String actionItemId, {
    String? title,
    String? description,
    String? ownerId,
    String? priority,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/action-items/$actionItemId/convert-to-work-item', {
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (ownerId != null) 'owner_id': ownerId,
        if (priority != null) 'priority': priority,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[convertActionItemToWorkItem Error]: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> linkActionItemToWorkItem(
    String sprintId,
    String actionItemId, {
    String? workItemId,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/action-items/$actionItemId/link-work-item', {
        'work_item_id': workItemId,
      });
      return res;
    } catch (e) {
      debugPrint('[linkActionItemToWorkItem Error]: $e');
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> bulkUpdateActionItems(
    String sprintId, {
    required List<String> actionItemIds,
    String? status,
    String? priority,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/action-items/bulk-update', {
        'action_item_ids': actionItemIds,
        if (status != null) 'status': status,
        if (priority != null) 'priority': priority,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> submitRetroFeedback(
    String sprintId, {
    required String category,
    required int rating,
    String? content,
    String? suggestedImprovement,
    bool isAnonymous = false,
  }) async {
    try {
      final res = await _api.post('/v1/work/sprints/$sprintId/retrospective/feedback', {
        'category': category,
        'rating': rating,
        'content': content,
        'suggested_improvement': suggestedImprovement,
        'is_anonymous': isAnonymous,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateRetroFeedback(
    String sprintId,
    String feedbackId, {
    required String category,
    required int rating,
    String? content,
    String? suggestedImprovement,
    bool isAnonymous = false,
  }) async {
    try {
      final res = await _api.patch('/v1/work/sprints/$sprintId/retrospective/feedback/$feedbackId', {
        'category': category,
        'rating': rating,
        'content': content,
        'suggested_improvement': suggestedImprovement,
        'is_anonymous': isAnonymous,
      });
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteRetroFeedback(String sprintId, String feedbackId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/retrospective/feedback/$feedbackId');
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  Future<String?> exportSprintRetroCsv(String sprintId) async {
    try {
      final res = await _api.get('/v1/work/sprints/$sprintId/retrospective/export', useCache: false);
      if (res['data'] is String) return res['data'] as String;
      if (res['csv'] is String) return res['csv'] as String;
      return res.toString();
    } catch (_) {}
    return null;
  }

  // 16. Comments & Checklists
  Future<bool> addComment(
    String itemId,
    String commentText, {
    List<String>? mentionedUserIds,
  }) async {
    try {
      final res = await _api.post('/v1/work/items/$itemId/comments', {
        'comment_text': commentText,
        if (mentionedUserIds != null && mentionedUserIds.isNotEmpty)
          'mentioned_user_ids': mentionedUserIds,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> toggleChecklist(String entryId, bool isCompleted) async {
    try {
      final res = await _api.post('/v1/work/checklists/$entryId/toggle', {
        'is_completed': isCompleted,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> addChecklistEntry(String itemId, String title) async {
    try {
      final res = await _api.post('/v1/work/items/$itemId/checklists', {
        'title': title,
      });
      if (res['success'] == true) {
        invalidateCache();
      }
      return res;
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> updateChecklistEntry(String entryId, {String? title, bool? isCompleted}) async {
    try {
      final body = <String, dynamic>{};
      if (title != null) body['title'] = title;
      if (isCompleted != null) body['is_completed'] = isCompleted;
      final res = await _api.patch('/v1/work/checklists/$entryId', body);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteChecklistEntry(String entryId) async {
    try {
      final res = await _api.delete('/v1/work/checklists/$entryId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  // 17. Users for Selectors
  Future<List<WorkAssigneeModel>> getAssignableUsers({
    String? q,
    String? role,
    String? department,
    int limit = 100,
  }) async {
    try {
      final query = <String, dynamic>{'limit': limit};
      if (q != null && q.isNotEmpty) query['q'] = q;
      if (role != null && role != 'All') query['role'] = role;
      if (department != null && department != 'All') query['department'] = department;

      final res = await _api.get('/v1/work/users', query: query, useCache: true);
      if (res['users'] is List) {
        return (res['users'] as List)
            .map((u) => WorkAssigneeModel.fromJson(u))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<WorkAssigneeModel>> previewAssignees({
    required String assignmentMode,
    String? targetRole,
    String? classId,
    String? className,
    String? sectionId,
    String? sectionName,
    String? department,
    String? q,
    int limit = 150,
  }) async {
    try {
      final payload = <String, dynamic>{
        'assignment_mode': assignmentMode,
        'limit': limit,
      };
      if (targetRole != null && targetRole != 'All') payload['target_role'] = targetRole;
      if (classId != null) payload['class_id'] = classId;
      if (className != null) payload['class_name'] = className;
      if (sectionId != null) payload['section_id'] = sectionId;
      if (sectionName != null) payload['section_name'] = sectionName;
      if (department != null && department != 'All') payload['department'] = department;
      if (q != null && q.trim().isNotEmpty) payload['q'] = q.trim();

      final res = await _api.post('/v1/work/preview-assignees', payload);
      if (res['users'] is List) {
        return (res['users'] as List)
            .map((u) => WorkAssigneeModel.fromJson(u))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<List<WorkAcademicClassModel>> getAcademicClasses() async {
    try {
      final res = await _api.get('/v1/work/academic-options', useCache: true);
      if (res['classes'] is List) {
        return (res['classes'] as List)
            .map((c) => WorkAcademicClassModel.fromJson(c))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  // 18. Lookups
  Future<Map<String, List<Map<String, String>>>> getLookups() async {
    try {
      final res = await _api.get('/v1/work/lookups', useCache: true);
      if (res['lookups'] is Map) {
        final Map<String, List<Map<String, String>>> result = {};
        (res['lookups'] as Map).forEach((k, v) {
          if (v is List) {
            result[k.toString()] = v
                .map((item) => {
                      'code': item['code']?.toString() ?? '',
                      'name': item['name']?.toString() ?? '',
                    })
                .toList();
          }
        });
        return result;
      }
    } catch (_) {}
    return {};
  }

  // 19. Academic Options
  Future<Map<String, dynamic>> getAcademicOptions({String? classId}) async {
    try {
      final query = <String, dynamic>{};
      if (classId != null && classId.isNotEmpty) query['class_id'] = classId;
      final res = await _api.get('/v1/work/academic-options', query: query, useCache: classId == null);
      return res;
    } catch (_) {
      return {'classes': [], 'subjects': [], 'all_subjects': [], 'class_subjects': {}};
    }
  }

  // Convenience Aliases for UI Components
  Future<Map<String, dynamic>> getWorkItemDetail(String itemId, {bool forceRefresh = true}) async {
    try {
      if (forceRefresh) invalidateCache();
      final res = await _api.get('/v1/work/items/$itemId', useCache: !forceRefresh);
      if (res['id'] == null && res['item'] is Map) {
        return Map<String, dynamic>.from(res['item'] as Map);
      }
      return res;
    } catch (_) {
      return {};
    }
  }

  Future<Map<String, dynamic>> createWorkItem(Map<String, dynamic> data) async {
    return await createItem(data);
  }

  Future<bool> toggleChecklistEntry(String entryId, bool isCompleted) async {
    return await toggleChecklist(entryId, isCompleted);
  }

  // 20. SHAMIIT Work Management Enhancements
  Future<Map<String, dynamic>> copyWorkItem(
    String itemId, {
    String? newTitle,
    bool includeChildren = true,
    bool includeAttachments = true,
  }) async {
    try {
      final res = await _api.post('/v1/work/items/$itemId/copy', {
        if (newTitle != null && newTitle.isNotEmpty) 'new_title': newTitle,
        'include_children': includeChildren,
        'include_attachments': includeAttachments,
      });
      return res;
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> linkWorkItems(String sourceId, String targetId, String linkType) async {
    final res = await linkWorkItemDetailed(sourceId, targetId, linkType);
    return res['success'] == true;
  }

  Future<Map<String, dynamic>> linkWorkItemDetailed(
    String sourceId,
    String targetRef,
    String linkType,
  ) async {
    try {
      final res = await _api.post('/v1/work/items/$sourceId/links', {
        'target_id': targetRef,
        'link_type': linkType,
      });
      if (res['success'] == true) {
        invalidateCache();
      }
      return res;
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> unlinkWorkItems(String sourceId, String targetId) async {
    try {
      final res = await _api.delete('/v1/work/items/$sourceId/links/$targetId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<Map<String, dynamic>> updateLinkRelationshipDetailed(
      String sourceId, String targetId, String newLinkType) async {
    try {
      final res = await _api.put('/v1/work/items/$sourceId/links/$targetId', {
        'link_type': newLinkType,
      });
      if (res['success'] == true) {
        invalidateCache();
        return {'success': true, ...res};
      }
      return {
        'success': false,
        'error': res['error']?.toString() ?? res['detail']?.toString() ?? 'Failed to update link relationship',
      };
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<bool> updateLinkRelationship(String sourceId, String targetId, String newLinkType) async {
    final res = await updateLinkRelationshipDetailed(sourceId, targetId, newLinkType);
    return res['success'] == true;
  }

  Future<Map<String, dynamic>> addAttachment(
    String itemId,
    String fileName,
    String fileUrl, {
    int fileSizeBytes = 0,
    String fileType = 'document',
  }) async {
    try {
      final res = await _api.post('/v1/work/items/$itemId/attachments', {
        'file_name': fileName,
        'file_url': fileUrl,
        'file_size_bytes': fileSizeBytes,
        'file_type': fileType,
      });
      return res;
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<Map<String, dynamic>> uploadAttachment(
    String itemId,
    List<int> bytes,
    String filename,
  ) async {
    try {
      final res = await _api.multipartPostBytes(
        '/v1/work/items/$itemId/attachments/upload',
        bytes,
        filename,
        'file',
      );
      return res;
    } on ApiException catch (e) {
      return {'success': false, 'error': e.message};
    } catch (e) {
      return {'success': false, 'error': e.toString()};
    }
  }

  Future<List<int>> downloadAttachmentBytes(String attachmentId) async {
    return _api.getBytes('/v1/work/attachments/$attachmentId/download');
  }

  Future<bool> deleteAttachment(String attachmentId) async {
    try {
      final res = await _api.delete('/v1/work/attachments/$attachmentId');
      return res['success'] == true;
    } catch (_) {
      return false;
    }
  }

  // 24. Capacity Management Endpoints
  Future<SprintCapacityDashboardModel?> getSprintCapacityDashboard(
    String sprintId, {
    String? team,
    String? search,
    int? page,
    int? limit,
    String? sortBy,
    String? sortOrder,
    String? role,
    String? status,
    bool forceRefresh = false,
  }) async {
    try {
      final query = <String, dynamic>{};
      if (team != null && team.isNotEmpty) query['team'] = team;
      if (search != null && search.isNotEmpty) query['search'] = search;
      if (page != null) query['page'] = page;
      if (limit != null) query['limit'] = limit;
      if (sortBy != null && sortBy.isNotEmpty) query['sort_by'] = sortBy;
      if (sortOrder != null && sortOrder.isNotEmpty) query['sort_order'] = sortOrder;
      if (role != null && role.isNotEmpty && role != 'All') query['role'] = role;
      if (status != null && status.isNotEmpty && status != 'All') query['status'] = status;
      final res = await _api.get(
        '/v1/work/sprints/$sprintId/capacity',
        query: query,
        useCache: !forceRefresh,
      );
      if (res['success'] == true) {
        return SprintCapacityDashboardModel.fromJson(res);
      }
    } catch (_) {}
    return null;
  }

  Future<List<SprintCapacityTeamModel>> getCapacityTeams({bool forceRefresh = false}) async {
    try {
      if (forceRefresh) invalidateCache();
      final res = await _api.get('/v1/work/capacity/teams', useCache: !forceRefresh);
      if (res['teams'] is List) {
        return (res['teams'] as List)
            .map((t) => SprintCapacityTeamModel.fromJson(t as Map<String, dynamic>))
            .toList();
      }
    } catch (_) {}
    return [];
  }

  Future<bool> manageMemberCapacity(
    String sprintId, {
    required String userId,
    required double capacityHours,
    double? dailyWorkingHours,
    int? workingDays,
    double? daysOff,
    String? role,
    String? teamName,
    String? teamId,
    double? overrideValue,
    String? overrideReason,
    String? notes,
  }) async {
    try {
      final body = <String, dynamic>{
        'user_id': userId,
        'available_hours': capacityHours,
        'capacity_hours': capacityHours,
        if (dailyWorkingHours != null) 'daily_hours': dailyWorkingHours,
        if (workingDays != null) 'working_days': workingDays,
        if (daysOff != null) 'days_off': daysOff,
        if (role != null) 'role': role,
        if (teamName != null) 'team_name': teamName,
        if (teamId != null) 'team_id': teamId,
        if (overrideValue != null) 'override_value': overrideValue,
        if (overrideReason != null) 'override_reason': overrideReason,
        if (notes != null) 'notes': notes,
      };
      final res = await _api.post('/v1/work/sprints/$sprintId/capacity/members', body);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<List<Map<String, dynamic>>> getWorkRoles() async {
    try {
      final res = await _api.get('/v1/work/roles', useCache: true);
      if (res['roles'] is List) {
        return (res['roles'] as List).cast<Map<String, dynamic>>();
      }
    } catch (_) {}
    return [];
  }

  Future<bool> removeCapacityMember(String sprintId, String userId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/capacity/members/$userId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> manageCapacityAvailability(
    String sprintId, {
    required String userId,
    required String startDate,
    required String endDate,
    double unavailableHours = 8.0,
    String? reason,
    String? availabilityType = 'LEAVE',
  }) async {
    try {
      final body = <String, dynamic>{
        'user_id': userId,
        'start_date': startDate,
        'end_date': endDate,
        'unavailable_hours': unavailableHours,
        'availability_type': availabilityType,
        if (reason != null) 'reason': reason,
      };
      final res = await _api.post('/v1/work/sprints/$sprintId/capacity/availability', body);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteCapacityAvailability(String sprintId, String availabilityId) async {
    try {
      final res = await _api.delete('/v1/work/sprints/$sprintId/capacity/availability/$availabilityId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> rebalanceWorkload(
    String sprintId, {
    required String workItemId,
    required String fromUserId,
    required String toUserId,
    String? reason,
  }) async {
    try {
      final body = <String, dynamic>{
        'work_item_id': workItemId,
        'from_user_id': fromUserId,
        'to_user_id': toUserId,
        'reason': reason ?? 'Workload rebalancing',
      };
      final res = await _api.post('/v1/work/sprints/$sprintId/capacity/rebalance', body);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> exportCapacityCsv(String sprintId, {String? team}) async {
    try {
      final query = <String, dynamic>{};
      if (team != null && team.isNotEmpty) query['team'] = team;
      final res = await _api.get('/v1/work/sprints/$sprintId/capacity/export', query: query, useCache: false);
      if (res['data'] is String) return res['data'] as String;
      if (res['csv'] is String) return res['csv'] as String;
      return res.toString();
    } catch (_) {}
    return null;
  }

  // 25. Enterprise Team Administration Endpoints
  Future<TeamDirectoryResponseModel?> getTeamsDirectory({
    String? sprintId,
    String? status,
    String? department,
    String? search,
    String? sortBy,
    int page = 1,
    int limit = 10,
    bool forceRefresh = false,
  }) async {
    try {
      if (forceRefresh) {
        invalidateCache();
        WorkFilterHelper.clearCache();
      }
      final query = <String, dynamic>{
        'page': page,
        'limit': limit,
      };
      if (sprintId != null && sprintId.isNotEmpty) query['sprint_id'] = sprintId;
      if (status != null && status.isNotEmpty) query['status'] = status;
      if (department != null && department.isNotEmpty) query['department'] = department;
      if (search != null && search.isNotEmpty) query['search'] = search;
      if (sortBy != null && sortBy.isNotEmpty) query['sort_by'] = sortBy;

      final res = await _api.get('/v1/work/teams', query: query, useCache: !forceRefresh);
      if (res['success'] == true) {
        return TeamDirectoryResponseModel.fromJson(res);
      }
    } catch (_) {}
    return null;
  }

  Future<TeamDetailModel?> getTeamDetail(String teamId, {String? sprintId, bool forceRefresh = false}) async {
    try {
      if (forceRefresh) invalidateCache();
      final query = <String, dynamic>{};
      if (sprintId != null && sprintId.isNotEmpty) query['sprint_id'] = sprintId;
      final res = await _api.get('/v1/work/teams/$teamId', query: query, useCache: !forceRefresh);
      if (res['success'] == true && res['team'] != null) {
        return TeamDetailModel.fromJson(res['team'] as Map<String, dynamic>);
      }
    } catch (_) {}
    return null;
  }

  Future<bool> createWorkTeam(Map<String, dynamic> data) async {
    try {
      final res = await _api.post('/v1/work/teams', data);
      if (res['success'] == true) {
        invalidateCache();
        WorkFilterHelper.clearCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> updateWorkTeam(String teamId, Map<String, dynamic> data) async {
    try {
      final res = await _api.patch('/v1/work/teams/$teamId', data);
      if (res['success'] == true) {
        invalidateCache();
        WorkFilterHelper.clearCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> duplicateWorkTeam(String teamId, {String? newName, String? newKey}) async {
    try {
      final body = <String, dynamic>{
        if (newName != null) 'new_name': newName,
        if (newKey != null) 'new_key': newKey,
      };
      final res = await _api.post('/v1/work/teams/$teamId/duplicate', body);
      if (res['success'] == true) {
        invalidateCache();
        WorkFilterHelper.clearCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> deleteWorkTeam(String teamId, {bool hard = false}) async {
    try {
      final res = await _api.delete('/v1/work/teams/$teamId${hard ? "?hard=true" : ""}');
      if (res['success'] == true) {
        invalidateCache();
        WorkFilterHelper.clearCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> restoreWorkTeam(String teamId) async {
    try {
      final res = await _api.post('/v1/work/teams/$teamId/restore', {});
      if (res['success'] == true) {
        invalidateCache();
        WorkFilterHelper.clearCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addTeamMember(String teamId, Map<String, dynamic> data) async {
    try {
      final res = await _api.post('/v1/work/teams/$teamId/members', data);
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<bool> addTeamMembers(String teamId, List<String> userIds) async {
    try {
      final res = await _api.post('/v1/work/teams/$teamId/members', {
        'user_ids': userIds,
      });
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<List<String>> getDepartments({bool forceRefresh = false}) async {
    try {
      final res = await _api.get('/v1/departments', useCache: !forceRefresh);
      if (res['departments'] is List) {
        final list = (res['departments'] as List)
            .map((d) {
              if (d is Map) {
                return (d['name'] ?? d['department_name'] ?? d['title'] ?? '').toString();
              }
              return d.toString();
            })
            .where((d) => d.trim().isNotEmpty)
            .toList();
        if (list.isNotEmpty) return list;
      }
    } catch (_) {}
    return [
      'Academic / Teaching',
      'Administration',
      'Mathematics',
      'Science',
      'English / Languages',
      'Social Studies & Humanities',
      'Computer Science & IT',
      'Finance & Accounts',
      'Human Resources',
      'Library & Information',
      'Physical Education & Sports',
      'Arts & Performing Arts',
      'Transport & Fleet',
      'Hostel & Residential',
      'Security & Safety',
      'Medical & Health Clinic',
      'Maintenance & Facilities',
      'Examination & Assessment',
      'Student Affairs & Admissions',
      'General / Unassigned',
    ];
  }

  Future<bool> removeTeamMember(String teamId, String userId) async {
    try {
      final res = await _api.delete('/v1/work/teams/$teamId/members/$userId');
      if (res['success'] == true) {
        invalidateCache();
        return true;
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  Future<String?> exportTeamsCsv({String? sprintId, String? status, String? department, String? search}) async {
    try {
      final query = <String, dynamic>{};
      if (sprintId != null && sprintId.isNotEmpty) query['sprint_id'] = sprintId;
      if (status != null && status.isNotEmpty) query['status'] = status;
      if (department != null && department.isNotEmpty) query['department'] = department;
      if (search != null && search.isNotEmpty) query['search'] = search;
      final res = await _api.get('/v1/work/teams/export', query: query, useCache: false);
      if (res['data'] is String) return res['data'] as String;
      if (res['csv'] is String) return res['csv'] as String;
      return res.toString();
    } catch (_) {}
    return null;
  }
}
