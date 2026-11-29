import '../../../config/app_config.dart';
import '../../../services/api_service.dart';
import '../../../services/lookup_event_bus.dart';
import '../models/leaderboard_xp_models.dart';

class LeaderboardXpApiService {
  static final LeaderboardXpApiService instance = LeaderboardXpApiService._internal();
  factory LeaderboardXpApiService() => instance;
  LeaderboardXpApiService._internal() {
    LookupEventBus.instance.addListener(() {
      _cachedOptions = null;
    });
  }

  final ApiService _api = ApiService();
  XpFilterOptions? _cachedOptions;

  void invalidateLookups() {
    _cachedOptions = null;
    _api.clearCache();
  }

  Future<XpFilterOptions> getFilterOptions({bool forceRefresh = false}) async {
    if (!forceRefresh && _cachedOptions != null) {
      return _cachedOptions!;
    }
    final res = await _api.get('/v1/xp/filters/options', useCache: false);
    final data = res['data'] is Map ? Map<String, dynamic>.from(res['data'] as Map) : res;
    _cachedOptions = XpFilterOptions.fromJson(data);
    return _cachedOptions!;
  }

  // ---- TAB 1: OVERVIEW ----
  Future<Map<String, dynamic>> getOverview({
    String? institutionId,
    String? campusId,
    String? academicYear,
    String? term,
    String? recipientType,
    String? department,
    String? className,
    String? categoryCode,
    String? startDate,
    String? endDate,
  }) async {
    final res = await _api.get(
      '/v1/xp/overview',
      query: {
        if (institutionId != null && institutionId.isNotEmpty) 'institution_id': institutionId,
        if (campusId != null && campusId.isNotEmpty) 'campus_id': campusId,
        if (academicYear != null && academicYear.isNotEmpty) 'academic_year': academicYear,
        if (term != null && term.isNotEmpty) 'term': term,
        if (recipientType != null && recipientType.isNotEmpty) 'recipient_type': recipientType,
        if (department != null && department.isNotEmpty) 'department': department,
        if (className != null && className.isNotEmpty) 'class_name': className,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (startDate != null && startDate.isNotEmpty) 'start_date': startDate,
        if (endDate != null && endDate.isNotEmpty) 'end_date': endDate,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  // ---- TAB 2: LEADERBOARD ----
  Future<Map<String, dynamic>> getLeaderboard({
    required String recipientType,
    String? institutionId,
    String? campusId,
    String? className,
    String? sectionName,
    String? department,
    String? designation,
    String? categoryCode,
    String? levelName,
    String period = 'CURRENT_TERM',
    String sortMode = 'total_xp',
    String sortBy = 'rank',
    String sortOrder = 'ASC',
    String? financialYear,
    String? search,
    int page = 1,
    int pageSize = 10,
  }) async {
    final res = await _api.get(
      '/v1/xp/leaderboard',
      query: {
        'recipient_type': recipientType,
        if (institutionId != null && institutionId.isNotEmpty) 'institution_id': institutionId,
        if (campusId != null && campusId.isNotEmpty) 'campus_id': campusId,
        if (className != null && className.isNotEmpty) 'class_name': className,
        if (sectionName != null && sectionName.isNotEmpty) 'section_name': sectionName,
        if (department != null && department.isNotEmpty) 'department': department,
        if (designation != null && designation.isNotEmpty) 'designation': designation,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (levelName != null && levelName.isNotEmpty) 'level_name': levelName,
        if (financialYear != null && financialYear.isNotEmpty) 'financial_year': financialYear,
        'period': period,
        'sort_mode': sortMode,
        'sort_by': sortBy,
        'sort_order': sortOrder,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> getRecipientDetail(String recipientId) async {
    final res = await _api.get('/v1/xp/leaderboard/$recipientId', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<void> captureSnapshot({String periodCode = 'CURRENT_TERM'}) async {
    await _api.post('/v1/xp/leaderboard/snapshots/capture?period_code=$periodCode', {});
  }

  // ---- XP TRANSACTIONS & RULES ----
  Future<Map<String, dynamic>> getTransactions({
    String? recipientId,
    String? recipientType,
    String? approvalStatus,
    int page = 1,
    int pageSize = 20,
  }) async {
    final res = await _api.get(
      '/v1/xp/transactions',
      query: {
        if (recipientId != null) 'recipient_id': recipientId,
        if (recipientType != null) 'recipient_type': recipientType,
        if (approvalStatus != null) 'approval_status': approvalStatus,
        'page': page,
        'page_size': pageSize,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> awardXp(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/award', payload);
  }

  Future<Map<String, dynamic>> reverseXp(String transactionId, String reason) async {
    return await _api.post('/v1/xp/reverse', {'transaction_id': transactionId, 'reason': reason});
  }

  Future<Map<String, dynamic>> approveXp(String transactionId, {String comments = ''}) async {
    return await _api.post('/v1/xp/transactions/$transactionId/approve', {'comments': comments});
  }

  Future<Map<String, dynamic>> rejectXp(String transactionId, {String comments = ''}) async {
    return await _api.post('/v1/xp/transactions/$transactionId/reject', {'comments': comments});
  }

  Future<List<Map<String, dynamic>>> getRules({String? recipientType}) async {
    final res = await _api.get(
      '/v1/xp/rules',
      query: {if (recipientType != null) 'recipient_type': recipientType},
      useCache: false,
    );
    final list = res['data'] as List? ?? [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createRule(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/rules', payload);
  }

  Future<Map<String, dynamic>> updateRule(String ruleId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/rules/$ruleId', payload);
  }

  Future<Map<String, dynamic>> deleteRule(String ruleId) async {
    return await _api.delete('/v1/xp/rules/$ruleId');
  }

  // ---- TAB 3: COMPETITIONS ----
  Future<Map<String, dynamic>> getCompetitions({
    String recipientType = 'ALL',
    String status = 'ALL',
    String? categoryCode,
    String? competitionType,
    String? financialYear,
    String? search,
    bool myOnly = false,
    int page = 1,
    int pageSize = 20,
    String sortBy = 'featured',
    String sortOrder = 'DESC',
  }) async {
    final res = await _api.get(
      '/v1/xp/competitions',
      query: {
        'recipient_type': recipientType,
        'status': status,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (competitionType != null && competitionType.isNotEmpty) 'competition_type': competitionType,
        if (financialYear != null && financialYear.isNotEmpty) 'financial_year': financialYear,
        if (search != null && search.isNotEmpty) 'search': search,
        if (myOnly) 'my_only': true,
        'page': page,
        'page_size': pageSize,
        'sort_by': sortBy,
        'sort_order': sortOrder,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> createCompetition(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/competitions', payload);
  }

  Future<Map<String, dynamic>> updateCompetition(String compId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/competitions/$compId', payload);
  }

  Future<Map<String, dynamic>> deleteCompetition(String compId) async {
    return await _api.delete('/v1/xp/competitions/$compId');
  }

  Future<Map<String, dynamic>> getCompetitionDetail(String compId) async {
    final res = await _api.get('/v1/xp/competitions/$compId', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> transitionCompetition(String compId, String targetStatus) async {
    return await _api.post('/v1/xp/competitions/$compId/transition', {'target_status': targetStatus});
  }

  Future<Map<String, dynamic>> joinCompetition(String compId, {String? teamName}) async {
    return await _api.post('/v1/xp/competitions/$compId/join', {
      if (teamName != null && teamName.isNotEmpty) 'team_name': teamName,
    });
  }

  Future<Map<String, dynamic>> leaveCompetition(String compId) async {
    return await _api.post('/v1/xp/competitions/$compId/leave', {});
  }

  Future<Map<String, dynamic>> submitCompetitionEvidence(String compId, Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/competitions/$compId/submit', payload);
  }

  Future<Map<String, dynamic>> reviewCompetitionSubmission(String compId, String subId, String decision, {double? scoreAwarded, String comments = ''}) async {
    return await _api.post('/v1/xp/competitions/$compId/submissions/$subId/review', {
      'decision': decision,
      if (scoreAwarded != null) 'score_awarded': scoreAwarded,
      'comments': comments,
    });
  }

  Future<Map<String, dynamic>> finalizeCompetitionResults(String compId) async {
    return await _api.post('/v1/xp/competitions/$compId/finalize-results', {});
  }

  // ---- TAB 4: GOALS & OKRs ----
  Future<Map<String, dynamic>> getGoals({
    String recipientType = 'ALL',
    String statusCode = 'ALL',
    String? categoryCode,
    String? financialYear,
    String? search,
    int page = 1,
    int pageSize = 20,
    String sortBy = 'featured',
    String sortOrder = 'DESC',
  }) async {
    final res = await _api.get(
      '/v1/xp/goals',
      query: {
        'recipient_type': recipientType,
        'status_code': statusCode,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (financialYear != null && financialYear.isNotEmpty) 'financial_year': financialYear,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
        'sort_by': sortBy,
        'sort_order': sortOrder,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> createGoal(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/goals', payload);
  }

  Future<Map<String, dynamic>> updateGoal(String goalId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/goals/$goalId', payload);
  }

  Future<Map<String, dynamic>> deleteGoal(String goalId) async {
    return await _api.delete('/v1/xp/goals/$goalId');
  }

  Future<Map<String, dynamic>> addGoalKeyResult(String goalId, Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/goals/$goalId/key-results', payload);
  }

  Future<Map<String, dynamic>> updateGoalKeyResult(String goalId, String krId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/goals/$goalId/key-results/$krId', payload);
  }

  Future<Map<String, dynamic>> deleteGoalKeyResult(String goalId, String krId) async {
    return await _api.delete('/v1/xp/goals/$goalId/key-results/$krId');
  }

  Future<Map<String, dynamic>> getGoalDetail(String goalId) async {
    final res = await _api.get('/v1/xp/goals/$goalId', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> recordGoalProgress(String goalId, Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/goals/$goalId/progress', payload);
  }

  Future<Map<String, dynamic>> syncGoalFromErp(String goalId) async {
    return await _api.post('/v1/xp/goals/$goalId/sync-erp', {});
  }

  Future<Map<String, dynamic>> addGoalMilestone(String goalId, Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/goals/$goalId/milestones', payload);
  }

  Future<Map<String, dynamic>> updateGoalMilestone(String goalId, String milestoneId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/goals/$goalId/milestones/$milestoneId', payload);
  }

  Future<Map<String, dynamic>> approveGoalMilestone(String goalId, String milestoneId) async {
    return await _api.post('/v1/xp/goals/$goalId/milestones/$milestoneId/approve', {});
  }

  Future<Map<String, dynamic>> deleteGoalMilestone(String goalId, String milestoneId) async {
    return await _api.delete('/v1/xp/goals/$goalId/milestones/$milestoneId');
  }

  Future<Map<String, dynamic>> addGoalComment(String goalId, String text) async {
    return await _api.post('/v1/xp/goals/$goalId/comments', {'comment_text': text});
  }

  Future<Map<String, dynamic>> completeGoal(String goalId) async {
    return await _api.post('/v1/xp/goals/$goalId/complete', {});
  }

  // ---- TAB 5: ACHIEVEMENTS ----
  Future<Map<String, dynamic>> getAchievements({
    String recipientType = 'ALL',
    String? categoryCode,
    String? search,
    int page = 1,
    int pageSize = 20,
    String sortBy = 'featured',
    String sortOrder = 'DESC',
  }) async {
    final res = await _api.get(
      '/v1/xp/achievements',
      query: {
        'recipient_type': recipientType,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
        'sort_by': sortBy,
        'sort_order': sortOrder,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> createAchievement(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/achievements', payload);
  }

  Future<Map<String, dynamic>> updateAchievement(String achievementId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/achievements/$achievementId', payload);
  }

  Future<Map<String, dynamic>> deleteAchievement(String achievementId) async {
    return await _api.delete('/v1/xp/achievements/$achievementId');
  }

  Future<Map<String, dynamic>> awardAchievement(String achievementId, String recipientId, {String? evidenceUrl}) async {
    return await _api.post('/v1/xp/achievements/$achievementId/award', {
      'recipient_id': recipientId,
      if (evidenceUrl != null) 'evidence_url': evidenceUrl,
    });
  }

  Future<Map<String, dynamic>> revokeAchievement(String achievementId, String recipientId, String reason) async {
    return await _api.post('/v1/xp/achievements/$achievementId/revoke', {
      'recipient_id': recipientId,
      'reason': reason,
    });
  }

  // ---- TAB 6: REWARDS & WALLETS ----
  Future<Map<String, dynamic>> getRewards({
    String recipientType = 'ALL',
    String? categoryCode,
    String availability = 'ACTIVE',
    String? search,
    int page = 1,
    int pageSize = 20,
    String sortBy = 'featured',
    String sortOrder = 'DESC',
  }) async {
    final res = await _api.get(
      '/v1/xp/rewards',
      query: {
        'recipient_type': recipientType,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        'availability': availability,
        if (search != null && search.isNotEmpty) 'search': search,
        'page': page,
        'page_size': pageSize,
        'sort_by': sortBy,
        'sort_order': sortOrder,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> createReward(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/rewards', payload);
  }

  Future<Map<String, dynamic>> updateReward(String rewardId, Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/rewards/$rewardId', payload);
  }

  Future<Map<String, dynamic>> deleteReward(String rewardId) async {
    return await _api.delete('/v1/xp/rewards/$rewardId');
  }

  Future<Map<String, dynamic>> rateRedemption(String redemptionId, int rating, {String feedback = ''}) async {
    return await _api.post('/v1/xp/rewards/redemptions/$redemptionId/rate', {
      'rating': rating,
      'feedback': feedback,
    });
  }

  Future<Map<String, dynamic>> getWallet(String recipientId) async {
    final res = await _api.get('/v1/xp/rewards/wallet/$recipientId', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> redeemReward(String rewardId, {int quantity = 1, String? recipientId}) async {
    return await _api.post('/v1/xp/rewards/redeem', {
      'reward_id': rewardId,
      'quantity': quantity,
      if (recipientId != null) 'recipient_id': recipientId,
      'idempotency_key': 'redeem_${rewardId}_${DateTime.now().millisecondsSinceEpoch}',
    });
  }

  Future<List<Map<String, dynamic>>> getRedemptions({String statusCode = 'ALL'}) async {
    final res = await _api.get('/v1/xp/rewards/redemptions', query: {'status_code': statusCode}, useCache: false);
    final list = res['data'] as List? ?? [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> handleRedemptionAction(String redemptionId, String action, {String comments = '', String? deliveryRef}) async {
    return await _api.post('/v1/xp/rewards/redemptions/$redemptionId/$action', {
      'comments': comments,
      if (deliveryRef != null) 'delivery_reference': deliveryRef,
    });
  }

  // ---- TAB 7: ANALYTICS & EXPORT ----
  Future<Map<String, dynamic>> getAnalyticsSummary({
    String? institutionId,
    String recipientType = 'ALL',
    String? financialYear,
  }) async {
    final res = await _api.get(
      '/v1/xp/analytics/summary',
      query: {
        if (institutionId != null) 'institution_id': institutionId,
        'recipient_type': recipientType,
        if (financialYear != null && financialYear.isNotEmpty) 'financial_year': financialYear,
      },
      useCache: false,
    );
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<List<int>> exportReportBytes(String format, {String recipientType = 'STUDENT'}) async {
    return await _api.getBytes(
      '/v1/xp/analytics/export',
      query: {'format': format, 'recipient_type': recipientType},
    );
  }

  // ---- TAB 8: SETTINGS, LEVELS, APPROVALS, APPEALS & EVIDENCE ----
  Future<Map<String, dynamic>> getSettings() async {
    final res = await _api.get('/v1/xp/settings', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<Map<String, dynamic>> updateSettings(Map<String, dynamic> payload) async {
    return await _api.put('/v1/xp/settings', payload);
  }

  Future<Map<String, dynamic>> upsertLevel(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/settings/levels', payload);
  }

  Future<Map<String, dynamic>> deleteLevel(String levelId) async {
    return await _api.delete('/v1/xp/settings/levels/$levelId');
  }

  Future<Map<String, dynamic>> getApprovals() async {
    final res = await _api.get('/v1/xp/approvals', useCache: false);
    return Map<String, dynamic>.from((res['data'] as Map?) ?? {});
  }

  Future<List<Map<String, dynamic>>> getAppeals() async {
    final res = await _api.get('/v1/xp/appeals', useCache: false);
    final list = res['data'] as List? ?? [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  Future<Map<String, dynamic>> createAppeal(Map<String, dynamic> payload) async {
    return await _api.post('/v1/xp/appeals', payload);
  }

  Future<Map<String, dynamic>> resolveAppeal(String appealId, String decision, String notes) async {
    return await _api.post('/v1/xp/appeals/$appealId/resolve', {'decision': decision, 'resolution_notes': notes});
  }

  Future<Map<String, dynamic>> deleteAppeal(String appealId) async {
    return await _api.delete('/v1/xp/appeals/$appealId');
  }

  Future<Map<String, dynamic>> uploadEvidenceBytes(List<int> bytes, String filename) async {
    final res = await _api.multipartPostBytes('/v1/xp/evidence/upload', bytes, filename, 'file');
    if (res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
    return res;
  }

  String resolveMediaUrl(String? rawUrl) => AppConfig.resolveUrl(rawUrl);
}
