import 'dart:typed_data';
import '../../../services/api_service.dart';
import '../models/ra_models.dart';

/// Singleton API client for the Results & Assessment module.
/// Communicates exclusively with `/api/v1/results-assessment/*` backed by PostgreSQL stored procedures.
class RaApiService {
  RaApiService._();
  static final RaApiService instance = RaApiService._();

  final ApiService _api = ApiService();
  static const String _base = '/v1/results-assessment';

  String _qs(Map<String, dynamic> params) {
    final clean = <String, String>{};
    params.forEach((k, v) {
      if (v != null && v.toString().trim().isNotEmpty && v.toString() != 'null') {
        clean[k] = v.toString();
      }
    });
    if (clean.isEmpty) return '';
    return '?${Uri(queryParameters: clean).query}';
  }

  Map<String, dynamic> _unwrapMap(dynamic res) {
    if (res is Map<String, dynamic>) {
      if (res['data'] is Map<String, dynamic>) return Map<String, dynamic>.from(res['data'] as Map);
      return res;
    }
    return <String, dynamic>{};
  }

  Future<RaFilterOptions> getFilterOptions({String? institutionId}) async {
    final res = await _api.get('$_base/filters/options${_qs({'institution_id': institutionId})}', useCache: false);
    return RaFilterOptions.fromJson(_unwrapMap(res));
  }

  Future<Map<String, dynamic>> syncErpSources({String? institutionId}) async {
    final res = await _api.post('$_base/assessments/sync-erp${_qs({'institution_id': institutionId})}', {});
    return _unwrapMap(res);
  }

  // ── Tab 1: Evaluation & Assessments ─────────────────────────────────────────
  Future<Map<String, dynamic>> listAssessments({
    String? institutionId,
    String? academicYear,
    String? termCode,
    String? assessmentSource,
    String? assessmentTypeCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? evaluationStatus,
    String? search,
    String? examId,
    String sortBy = 'assessment_date',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'assessment_source': assessmentSource,
      'assessment_type_code': assessmentTypeCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
      'evaluation_status': evaluationStatus,
      'search': search,
      'exam_id': examId,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/assessments$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertAssessment(Map<String, dynamic> payload, {String? institutionId}) async {
    final res = await _api.post('$_base/assessments${_qs({'institution_id': institutionId})}', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> deleteAssessment(String id, {bool archiveOnly = true}) async {
    final res = await _api.delete('$_base/assessments/$id?archive_only=$archiveOnly');
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> duplicateAssessment(String id) async {
    final res = await _api.post('$_base/assessments/$id/duplicate', {});
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> assignEvaluator(String id, String evaluatorId, {String? deadline, String notes = ''}) async {
    final res = await _api.post('$_base/assessments/$id/assign-evaluator', {
      'evaluator_id': evaluatorId,
      'deadline': deadline,
      'notes': notes,
    });
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> listStudentMarks(
    String assessmentId, {
    String? search,
    String? statusFilter,
    String sortBy = 'roll_number',
    String sortOrder = 'asc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'search': search,
      'status_filter': statusFilter,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/marks/$assessmentId$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> saveStudentMarks(
    String assessmentId, {
    required List<Map<String, dynamic>> entries,
    bool submitMode = false,
    String changeSource = 'EVALUATION',
    String reason = 'Marks updated',
  }) async {
    final res = await _api.put('$_base/marks/$assessmentId', {
      'entries': entries,
      'submit_mode': submitMode,
      'change_source': changeSource,
      'reason': reason,
    });
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> importMarksFile(String assessmentId, String filename, Uint8List bytes) async {
    final res = await _api.multipartPostBytes('$_base/marks/$assessmentId/import', bytes, filename, 'file');
    return _unwrapMap(res);
  }

  Future<Uint8List> downloadBytes(String relativePath) async {
    final bytes = await _api.getBytes('$_base$relativePath');
    return Uint8List.fromList(bytes);
  }

  Future<String> uploadDocument(String filename, Uint8List bytes) async {
    final res = await _api.multipartPostBytes('$_base/files/upload', bytes, filename, 'file');
    return (_unwrapMap(res)['url'] ?? '').toString();
  }

  // ── Tab 2: Results & Reports ────────────────────────────────────────────────
  Future<Map<String, dynamic>> listResults({
    String? institutionId,
    String academicYear = '2026-27',
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? resultStatus,
    String? publicationFilter,
    String? search,
    String? examId,
    String sortBy = 'percentage',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
      'result_status': resultStatus,
      'publication_filter': publicationFilter,
      'search': search,
      'exam_id': examId,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/results$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> getEligibleAssessmentsForResults({
    String? institutionId,
    String academicYear = '2026-27',
    String? termCode,
    String? className,
    String? sectionName,
    String? dateFrom,
    String? dateTo,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'date_from': dateFrom,
      'date_to': dateTo,
    });
    final res = await _api.get('$_base/results/eligible-assessments$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> calculateResults({
    required String academicYear,
    required String termCode,
    String? className,
    String? sectionName,
    bool createRevision = false,
    String revisionReason = 'Recalculated results',
    List<String>? includedAssessmentIds,
    Map<String, dynamic>? resultConfig,
  }) async {
    final res = await _api.post('$_base/results/calculate', {
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'create_revision': createRevision,
      'revision_reason': revisionReason,
      if (includedAssessmentIds != null) 'included_assessment_ids': includedAssessmentIds,
      if (resultConfig != null) 'result_config': resultConfig,
    });
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> getResultDetail(String resultId) async {
    final res = await _api.get('$_base/results/$resultId', useCache: false);
    return _unwrapMap(res);
  }

  // ── Tab 3: Analysis & Insights ──────────────────────────────────────────────
  Future<Map<String, dynamic>> getAnalyticsInsights({
    String? institutionId,
    String academicYear = '2026-27',
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
    });
    final res = await _api.get('$_base/analytics/insights$q', useCache: false);
    return _unwrapMap(res);
  }

  // ── Tab 4: Gradebook ────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getGradebookGrid({
    String? institutionId,
    String academicYear = '2026-27',
    String termCode = 'ALL',
    String? className,
    String? sectionName,
    String? subjectName,
    String? assessmentTypeCode,
    String? search,
    String sortBy = 'roll_number',
    String sortOrder = 'asc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
      'assessment_type_code': assessmentTypeCode,
      'search': search,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/gradebook$q', useCache: false);
    return _unwrapMap(res);
  }

  // ── Tab 5: Moderation & Approval ────────────────────────────────────────────
  Future<Map<String, dynamic>> getModerationQueue({
    String? institutionId,
    String? academicYear,
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? statusFilter,
    String? search,
    String sortBy = 'updated_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
      'status_filter': statusFilter,
      'search': search,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/moderation/queue$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> executeModerationAction({
    required List<String> assessmentIds,
    required String action,
    String remarks = '',
  }) async {
    final res = await _api.post('$_base/moderation/action', {
      'assessment_ids': assessmentIds,
      'action': action,
      'remarks': remarks,
    });
    return _unwrapMap(res);
  }

  // ── Tab 6: Publish Results ──────────────────────────────────────────────────
  Future<Map<String, dynamic>> validatePublication({
    String academicYear = '2026-27',
    String termCode = 'TERM_1',
    String? className,
    String? sectionName,
  }) async {
    final q = _qs({
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
    });
    final res = await _api.get('$_base/publications/validate$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> publishResults(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/publications/publish', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> listPublicationBatches({
    String? academicYear,
    String sortBy = 'created_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final res = await _api.get(
      '$_base/publications/batches${_qs({'academic_year': academicYear, 'sort_by': sortBy, 'sort_order': sortOrder, 'page': page, 'page_size': pageSize})}',
      useCache: false,
    );
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> managePublicationBatch(String batchId, String action) async {
    final res = await _api.post('$_base/publications/batches/$batchId/$action', {});
    return _unwrapMap(res);
  }

  // ── Tab 7: Revaluation & Appeal ─────────────────────────────────────────────
  Future<Map<String, dynamic>> listRevaluationRequests({
    String? academicYear,
    String? termCode,
    String? className,
    String? sectionName,
    String? subjectName,
    String? requestType,
    String? status,
    String? search,
    String sortBy = 'submitted_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) async {
    final q = _qs({
      'academic_year': academicYear,
      'term_code': termCode,
      'class_name': className,
      'section_name': sectionName,
      'subject_name': subjectName,
      'request_type': requestType,
      'status': status,
      'search': search,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/revaluation$q', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> submitRevaluation(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/revaluation', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> reviewRevaluation(String requestId, Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/revaluation/$requestId/action', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> bulkReviewRevaluation({
    required List<String> requestIds,
    required String action,
    String remarks = 'Bulk update',
  }) async {
    final res = await _api.post('$_base/revaluation/bulk-action', {
      'request_ids': requestIds,
      'action': action,
      'remarks': remarks,
    });
    return _unwrapMap(res);
  }

  // ── Tab 8: Settings, Remedial, Templates, Notifications, Access, Audit ──────
  Future<Map<String, dynamic>> saveSettingsSection(String section, Map<String, dynamic> payload) async {
    final res = await _api.put('$_base/settings/$section', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertAssessmentType(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/assessment-types', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteAssessmentType(String id) async {
    await _api.delete('$_base/settings/assessment-types/$id');
  }

  Future<Map<String, dynamic>> listWeightageRules({String? academicYear}) async {
    final res = await _api.get('$_base/settings/weightage-rules${_qs({'academic_year': academicYear})}', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertWeightageRule(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/weightage-rules', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteWeightageRule(String id) async {
    await _api.delete('$_base/settings/weightage-rules/$id');
  }

  Future<Map<String, dynamic>> listGradingSchemes() async {
    final res = await _api.get('$_base/settings/grading-schemes', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertGradingScheme(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/grading-schemes', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteGradingScheme(String id) async {
    await _api.delete('$_base/settings/grading-schemes/$id');
  }

  Future<Map<String, dynamic>> listRemedialData() async {
    final res = await _api.get('$_base/remedial', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertRemedialProgram(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/remedial/programs', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteRemedialProgram(String id) async {
    await _api.delete('$_base/remedial/programs/$id');
  }

  Future<Map<String, dynamic>> upsertRemedialAssignment(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/remedial/assignments', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> autoIdentifyAtRisk({double threshold = 40.0}) async {
    final res = await _api.post('$_base/remedial/identify-at-risk?threshold=$threshold', {});
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> listReportTemplates() async {
    final res = await _api.get('$_base/settings/report-templates', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertReportTemplate(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/report-templates', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteReportTemplate(String id) async {
    await _api.delete('$_base/settings/report-templates/$id');
  }

  Future<Map<String, dynamic>> listNotificationRules() async {
    final res = await _api.get('$_base/settings/notification-rules', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertNotificationRule(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/notification-rules', payload);
    return _unwrapMap(res);
  }

  Future<void> deleteNotificationRule(String id) async {
    await _api.delete('$_base/settings/notification-rules/$id');
  }

  Future<Map<String, dynamic>> listRoleScopes() async {
    final res = await _api.get('$_base/settings/role-scopes', useCache: false);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> upsertRoleScope(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/settings/role-scopes', payload);
    return _unwrapMap(res);
  }

  Future<Map<String, dynamic>> listAuditLogs({
    String? search,
    String? category,
    String? status,
    String sortBy = 'occurred_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 25,
  }) async {
    final q = _qs({
      'search': search,
      'category': category,
      'status': status,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/settings/audit-logs$q', useCache: false);
    return _unwrapMap(res);
  }

  // ── Student & Parent Portal ─────────────────────────────────────────────────
  Future<Map<String, dynamic>> getStudentPortalOverview({String? studentId}) async {
    final res = await _api.get('$_base/portal/overview${_qs({'student_id': studentId})}', useCache: false);
    return _unwrapMap(res);
  }
}
