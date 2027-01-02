import '../models/work_models.dart';

/// Shared governance & tree-validation rules for work-item hierarchy and links.
///
/// Tier hierarchy:
/// - Tier 1 (Top Level): EPIC
/// - Tier 2 (Mid Level): STORY, FEATURE
/// - Tier 3 (Execution / Leaf Level): TASK, BUG, ISSUE, INCIDENT, HOMEWORK, ASSIGNMENT
///
/// Rules:
/// 1. Parent tier must be <= child tier (`canBeChildOf(parentType, childType)`).
///    Upper levels can contain same-level or lower-level items; lower-level
///    items cannot contain upper-level items.
/// 2. Tree invariant: same-level nesting is allowed, but self-parenting and
///    closed loops (cycles) are forbidden.
/// 3. Already-tagged child exclusion: a work item that already has a `parentId`
///    cannot be attached under another parent until it is unlinked first.
/// 4. Related links (`RELATED`, `RELATES_TO`, `BLOCKS`, `BLOCKED_BY`, etc.)
///    may link any two distinct work items regardless of type or parent status.
class WorkHierarchyHelper {
  WorkHierarchyHelper._();

  static String normalizeType(String? workType) {
    final raw = (workType ?? 'TASK').trim().toUpperCase();
    return raw.isEmpty ? 'TASK' : raw;
  }

  static int tierOf(String? workType) {
    switch (normalizeType(workType)) {
      case 'EPIC':
        return 1;
      case 'STORY':
      case 'FEATURE':
        return 2;
      default:
        return 3;
    }
  }

  static String tierLabel(String? workType) {
    switch (tierOf(workType)) {
      case 1:
        return 'Tier 1 • Top Level';
      case 2:
        return 'Tier 2 • Mid Level';
      default:
        return 'Tier 3 • Execution';
    }
  }

  /// True iff [parentType] can validly be the parent of [childType].
  static bool canBeChildOf(String? parentType, String? childType) {
    return tierOf(parentType) <= tierOf(childType);
  }

  static bool isHierarchyLinkType(String? linkType) {
    final norm = (linkType ?? '').trim().toUpperCase();
    return norm == 'CHILD' ||
        norm == 'PARENT' ||
        norm == 'SUBTASK' ||
        norm == 'SUB_TASK' ||
        norm == 'CHILD_OF' ||
        norm == 'PARENT_OF' ||
        norm == 'CONTAINS' ||
        norm == 'BELONGS_TO';
  }

  static List<String> allowedChildTypes(
    String? parentType, {
    bool includeAcademic = false,
  }) {
    final parentNorm = normalizeType(parentType);
    final ordered = <String>[
      if (parentNorm == 'EPIC') ...['STORY', 'TASK', 'BUG', 'FEATURE', 'ISSUE', 'EPIC']
      else if (parentNorm == 'STORY' || parentNorm == 'FEATURE') ...['TASK', 'BUG', 'STORY', 'FEATURE', 'ISSUE']
      else ...['TASK', 'BUG', 'ISSUE'],
      if (includeAcademic) ...['HOMEWORK', 'ASSIGNMENT'],
    ];
    return ordered.where((t) => canBeChildOf(parentNorm, t)).toList();
  }

  static List<String> allowedParentTypes(String? childType) {
    const base = ['EPIC', 'STORY', 'FEATURE', 'TASK', 'BUG', 'ISSUE'];
    return base.where((p) => canBeChildOf(p, childType)).toList();
  }

  /// Flattens top-level items and nested [WorkItemModel.children] recursively,
  /// deduplicating by ID and inferring missing [parentId] from parent edges.
  static List<WorkItemModel> flattenDeduplicated(Iterable<WorkItemModel> items) {
    final byId = <String, WorkItemModel>{};
    final inferredParentByChild = <String, String>{};

    void visit(WorkItemModel item, String? inferredParentId) {
      final pid = (item.parentId != null && item.parentId!.trim().isNotEmpty)
          ? item.parentId!.trim()
          : inferredParentId;
      if (pid != null && pid.isNotEmpty && pid != item.id) {
        inferredParentByChild.putIfAbsent(item.id, () => pid);
      }

      final existing = byId[item.id];
      if (existing == null) {
        byId[item.id] = (pid != null &&
                pid.isNotEmpty &&
                (item.parentId == null || item.parentId!.isEmpty))
            ? item.copyWith(parentId: pid)
            : item;
      } else {
        final mergedParent =
            (existing.parentId != null && existing.parentId!.trim().isNotEmpty)
                ? existing.parentId
                : pid;
        final mergedChildren =
            existing.children.isNotEmpty ? existing.children : item.children;
        final mergedDeps =
            existing.dependencies.isNotEmpty ? existing.dependencies : item.dependencies;
        byId[item.id] = existing.copyWith(
          parentId: mergedParent,
          parentCode: existing.parentCode ?? item.parentCode,
          parentTitle: existing.parentTitle ?? item.parentTitle,
          children: mergedChildren,
          dependencies: mergedDeps,
        );
      }

      for (final child in item.children) {
        visit(child, item.id);
      }
    }

    for (final item in items) {
      visit(item, null);
    }

    // Apply any inferred parent discovered while traversing children lists
    inferredParentByChild.forEach((childId, pid) {
      final cur = byId[childId];
      if (cur != null && (cur.parentId == null || cur.parentId!.trim().isEmpty)) {
        byId[childId] = cur.copyWith(parentId: pid);
      }
    });

    return byId.values.toList();
  }

  static Map<String, WorkItemModel> indexById(Iterable<WorkItemModel> items) {
    final flat = flattenDeduplicated(items);
    return {for (final item in flat) item.id: item};
  }

  static String? effectiveParentId(
    String itemId,
    Map<String, WorkItemModel> byId,
  ) {
    final item = byId[itemId];
    if (item != null &&
        item.parentId != null &&
        item.parentId!.trim().isNotEmpty &&
        item.parentId != itemId) {
      return item.parentId!.trim();
    }
    for (final entry in byId.values) {
      if (entry.id != itemId && entry.children.any((c) => c.id == itemId)) {
        return entry.id;
      }
    }
    return null;
  }

  static Set<String> ancestorIdsOf(
    String itemId,
    Map<String, WorkItemModel> byId,
  ) {
    final ancestors = <String>{};
    var cur = effectiveParentId(itemId, byId);
    var steps = 0;
    while (cur != null && cur.isNotEmpty && steps < 50) {
      if (cur == itemId || !ancestors.add(cur)) break;
      cur = effectiveParentId(cur, byId);
      steps++;
    }
    return ancestors;
  }

  static Set<String> descendantIdsOf(
    String rootId,
    Iterable<WorkItemModel> allItems,
  ) {
    final byId = indexById(allItems);
    final childrenMap = <String, Set<String>>{};
    for (final item in byId.values) {
      final pid = effectiveParentId(item.id, byId);
      if (pid != null && pid.isNotEmpty && pid != item.id) {
        childrenMap.putIfAbsent(pid, () => <String>{}).add(item.id);
      }
      for (final c in item.children) {
        if (c.id != item.id) {
          childrenMap.putIfAbsent(item.id, () => <String>{}).add(c.id);
        }
      }
    }
    final descendants = <String>{};
    final queue = <String>[rootId];
    while (queue.isNotEmpty) {
      final cur = queue.removeAt(0);
      for (final childId in childrenMap[cur] ?? const <String>{}) {
        if (childId != rootId && descendants.add(childId)) {
          queue.add(childId);
        }
      }
    }
    return descendants;
  }

  static bool wouldCreateCycle({
    required String childId,
    required String parentId,
    required Iterable<WorkItemModel> allItems,
  }) {
    if (childId.isEmpty || parentId.isEmpty) return false;
    if (childId == parentId) return true;
    final byId = indexById(allItems);
    if (ancestorIdsOf(parentId, byId).contains(childId)) return true;
    if (descendantIdsOf(childId, byId.values).contains(parentId)) return true;
    return false;
  }

  /// Validates assigning [child] under [parent]. Returns null if valid, or a
  /// human-readable explanation if blocked.
  static String? validateParentAssignment({
    required WorkItemModel parent,
    required WorkItemModel child,
    required Iterable<WorkItemModel> allItems,
    bool requireUnassignedChild = true,
  }) {
    if (parent.id == child.id) {
      return 'A work item cannot be its own parent or child.';
    }
    final byId = indexById([parent, child, ...allItems]);
    final currentPid = effectiveParentId(child.id, byId);
    if (requireUnassignedChild && currentPid != null && currentPid.isNotEmpty) {
      final curParent = byId[currentPid];
      final parentLabel = curParent != null
          ? '${curParent.itemNumber} (${curParent.title})'
          : (child.parentCode ?? currentPid);
      return '${child.itemNumber} is already tagged to parent $parentLabel. Unlink it first.';
    }
    if (!canBeChildOf(parent.workType, child.workType)) {
      return 'Invalid hierarchy: ${normalizeType(child.workType)} (${child.itemNumber}) cannot be attached under ${normalizeType(parent.workType)} (${parent.itemNumber}). Lower-level items cannot have upper-level children.';
    }
    if (wouldCreateCycle(
      childId: child.id,
      parentId: parent.id,
      allItems: byId.values,
    )) {
      return 'Circular hierarchy blocked: this link would create a closed loop in the tree.';
    }
    return null;
  }

  /// Returns items eligible to be attached as a CHILD of [parent].
  /// Excludes self, ancestors of [parent], higher-tier types, and any item
  /// already tagged to a parent (when [excludeAlreadyAssigned] is true).
  static List<WorkItemModel> eligibleChildCandidates({
    required WorkItemModel parent,
    required Iterable<WorkItemModel> allItems,
    bool excludeAlreadyAssigned = true,
    Set<String> excludeIds = const {},
  }) {
    final byId = indexById([parent, ...allItems]);
    final ancestors = ancestorIdsOf(parent.id, byId);
    final existingChildren = {for (final c in parent.children) c.id};

    final results = <WorkItemModel>[];
    for (final candidate in byId.values) {
      if (candidate.id == parent.id) continue;
      if (excludeIds.contains(candidate.id)) continue;
      if (ancestors.contains(candidate.id)) continue;
      if (existingChildren.contains(candidate.id)) continue;
      if (!canBeChildOf(parent.workType, candidate.workType)) continue;
      if (excludeAlreadyAssigned) {
        final pid = effectiveParentId(candidate.id, byId);
        if (pid != null && pid.isNotEmpty) continue;
      }
      results.add(candidate);
    }
    return results;
  }

  /// Returns items eligible to be selected as PARENT for an item of
  /// [childType] (and optional existing [childId]).
  /// Excludes self, descendants of [childId], and lower-tier types.
  static List<WorkItemModel> eligibleParentCandidates({
    required String childType,
    String? childId,
    required Iterable<WorkItemModel> allItems,
    Set<String> excludeIds = const {},
  }) {
    final byId = indexById(allItems);
    final descendants = (childId != null && childId.isNotEmpty)
        ? descendantIdsOf(childId, byId.values)
        : <String>{};

    final results = <WorkItemModel>[];
    for (final candidate in byId.values) {
      if (childId != null && childId.isNotEmpty && candidate.id == childId) {
        continue;
      }
      if (excludeIds.contains(candidate.id)) continue;
      if (descendants.contains(candidate.id)) continue;
      if (!canBeChildOf(candidate.workType, childType)) continue;
      results.add(candidate);
    }
    return results;
  }

  static String? blockedReasonForLinkType(
    WorkItemModel source,
    String linkType, {
    Iterable<WorkItemModel> allItems = const [],
  }) {
    final norm = linkType.trim().toUpperCase();
    if (norm == 'PARENT') {
      final byId = indexById([source, ...allItems]);
      final pid = effectiveParentId(source.id, byId);
      if (pid != null && pid.isNotEmpty) {
        final p = byId[pid];
        final pLabel = p != null ? '${p.itemNumber} • ${p.title}' : (source.parentCode ?? pid);
        return '${source.itemNumber} is already tagged to parent $pLabel. Unlink the current parent first before assigning another parent.';
      }
    }
    return null;
  }

  /// Filters [allItems] for linking to [source] under [linkType].
  /// - `CHILD`: only unassigned same-level or lower-level items not in ancestors.
  /// - `PARENT`: only same-level or upper-level items not in descendants (empty if already parented).
  /// - `RELATED` / `BLOCKS` / `BLOCKED_BY`: ALL non-self items of any type!
  static List<WorkItemModel> eligibleLinkCandidates({
    required WorkItemModel source,
    required String linkType,
    required Iterable<WorkItemModel> allItems,
    Set<String> excludeIds = const {},
  }) {
    final norm = linkType.trim().toUpperCase();
    if (norm == 'CHILD' || norm == 'SUBTASK' || norm == 'SUB_TASK') {
      return eligibleChildCandidates(
        parent: source,
        allItems: allItems,
        excludeAlreadyAssigned: true,
        excludeIds: excludeIds,
      );
    }
    if (norm == 'PARENT') {
      if (blockedReasonForLinkType(source, 'PARENT', allItems: allItems) != null) {
        return const [];
      }
      return eligibleParentCandidates(
        childType: source.workType,
        childId: source.id,
        allItems: allItems,
        excludeIds: excludeIds,
      );
    }
    // RELATED / BLOCKS / BLOCKED_BY: any work item type can be linked (even if already parented)
    final flat = flattenDeduplicated(allItems);
    return flat
        .where((i) => i.id != source.id && !excludeIds.contains(i.id))
        .toList();
  }
}
