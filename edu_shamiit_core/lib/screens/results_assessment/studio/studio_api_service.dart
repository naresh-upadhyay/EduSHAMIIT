import 'dart:typed_data';
import '../../../services/api_service.dart';

/// Client API adapter for Reports & Templates Studio (`/api/v1/results-assessment/studio`).
class StudioApiService {
  StudioApiService._();
  static final StudioApiService instance = StudioApiService._();

  final ApiService _api = ApiService();
  static const String _base = '/v1/results-assessment/studio';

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

  Map<String, dynamic> _unwrap(dynamic res) {
    if (res is Map<String, dynamic>) {
      if (res['data'] is Map<String, dynamic>) return Map<String, dynamic>.from(res['data'] as Map);
      return res;
    }
    return <String, dynamic>{};
  }

  Future<Map<String, dynamic>> getLookups({String? institutionId}) async {
    final res = await _api.get('$_base/lookups${_qs({'institution_id': institutionId})}', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> listTemplates({
    String? institutionId,
    String? search,
    String? category,
    String? status,
    String? tier,
    bool favoritesOnly = false,
    bool includeArchived = false,
    String sortBy = 'updated_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 12,
  }) async {
    final q = _qs({
      'institution_id': institutionId,
      'search': search,
      'category': category,
      'status': status,
      'tier': tier,
      'favorites_only': favoritesOnly,
      'include_archived': includeArchived,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    });
    final res = await _api.get('$_base/templates$q', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> getTemplateDetail(String templateId) async {
    final res = await _api.get('$_base/templates/$templateId', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> saveTemplate(Map<String, dynamic> payload, {String? institutionId}) async {
    final res = await _api.post('$_base/templates${_qs({'institution_id': institutionId})}', payload);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> duplicateTemplate(
    String templateId, {
    String? newName,
    bool copyTheme = true,
    bool copyBindings = true,
    bool copyRules = true,
  }) async {
    final res = await _api.post('$_base/templates/$templateId/duplicate', {
      'new_name': newName,
      'copy_theme': copyTheme,
      'copy_bindings': copyBindings,
      'copy_rules': copyRules,
    });
    return _unwrap(res);
  }

  Future<void> toggleFavorite(String templateId, bool isFavorite) async {
    await _api.post('$_base/templates/$templateId/favorite', {'is_favorite': isFavorite});
  }

  Future<void> archiveTemplate(String templateId) async {
    await _api.post('$_base/templates/$templateId/archive', {});
  }

  Future<void> restoreTemplate(String templateId) async {
    await _api.post('$_base/templates/$templateId/restore', {});
  }

  Future<void> deleteTemplate(String templateId) async {
    await _api.delete('$_base/templates/$templateId');
  }

  Future<Map<String, dynamic>> exportTemplate(String templateId) async {
    final res = await _api.get('$_base/templates/$templateId/export', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> importTemplate(Map<String, dynamic> packageJson, {bool commit = true}) async {
    final res = await _api.post('$_base/templates/import?commit=$commit', packageJson);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> validateTemplate(String templateId, {Map<String, dynamic>? draftPayload}) async {
    final res = await _api.post('$_base/templates/$templateId/validate', draftPayload ?? {});
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> approvalAction(String templateId, String action, {String comments = ''}) async {
    final res = await _api.post('$_base/templates/$templateId/approval', {'action': action, 'comments': comments});
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> compareVersions(String templateId, int v1, int v2) async {
    final res = await _api.get('$_base/templates/$templateId/versions/compare?v1=$v1&v2=$v2', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> restoreVersion(String templateId, int versionNo) async {
    final res = await _api.post('$_base/templates/$templateId/versions/$versionNo/restore', {});
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> listThemes() async {
    final res = await _api.get('$_base/themes', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> upsertTheme(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/themes', payload);
    return _unwrap(res);
  }

  Future<void> deleteTheme(String themeId) async {
    await _api.delete('$_base/themes/$themeId');
  }

  Future<Map<String, dynamic>> applyTheme(String themeId, List<String> templateIds, {String scope = 'GLOBAL'}) async {
    final res = await _api.post('$_base/themes/$themeId/apply', {'template_ids': templateIds, 'scope': scope});
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> listBlocks() async {
    final res = await _api.get('$_base/blocks', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> upsertBlock(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/blocks', payload);
    return _unwrap(res);
  }

  Future<void> deleteBlock(String blockId) async {
    await _api.delete('$_base/blocks/$blockId');
  }

  Future<Map<String, dynamic>> previewBindings({String? resultId, Map<String, dynamic>? conditions}) async {
    final res = await _api.post('$_base/data-binding/preview', {
      if (resultId != null) 'result_id': resultId,
      if (conditions != null) 'conditions': conditions,
    });
    return _unwrap(res);
  }

  Future<Uint8List> renderPreviewPdfBytes(Map<String, dynamic> templatePayload, {String? resultId}) async {
    final bytes = await _api.postBytes('$_base/render-preview.pdf', {
      'template': templatePayload,
      if (resultId != null) 'result_id': resultId,
    });
    return Uint8List.fromList(bytes);
  }

  Future<Map<String, dynamic>> listAssignments({
    String? templateId,
    String? academicYear,
    String sortBy = 'priority_score',
    String sortOrder = 'desc',
  }) async {
    final res = await _api.get(
      '$_base/assignments${_qs({'template_id': templateId, 'academic_year': academicYear, 'sort_by': sortBy, 'sort_order': sortOrder})}',
      useCache: false,
    );
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> previewAssignmentConflicts(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/assignments/preview-conflicts', payload);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> upsertAssignment(Map<String, dynamic> payload) async {
    final res = await _api.post('$_base/assignments', payload);
    return _unwrap(res);
  }

  Future<void> deleteAssignment(String assignmentId) async {
    await _api.delete('$_base/assignments/$assignmentId');
  }

  Future<Map<String, dynamic>> aiAssist({
    required String prompt,
    required String action,
    Map<String, dynamic>? currentSchema,
  }) async {
    final res = await _api.post('$_base/ai-assist', {
      'prompt': prompt,
      'action': action,
      'current_schema': currentSchema,
    });
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> startBulkGenerate({
    String? templateId,
    required String academicYear,
    String? className,
    String? sectionName,
    String? examId,
    List<String>? studentIds,
    String jobScope = 'CLASS',
  }) async {
    final res = await _api.post('$_base/documents/bulk-generate', {
      'template_id': templateId,
      'academic_year': academicYear,
      'class_name': className,
      'section_name': sectionName,
      'exam_id': examId,
      if (studentIds != null) 'student_ids': studentIds,
      'job_scope': jobScope,
    });
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> listJobs() async {
    final res = await _api.get('$_base/documents/jobs', useCache: false);
    return _unwrap(res);
  }

  Future<void> retryJob(String jobId) async {
    await _api.post('$_base/documents/jobs/$jobId/retry', {});
  }

  Future<void> cancelJob(String jobId) async {
    await _api.post('$_base/documents/jobs/$jobId/cancel', {});
  }

  Future<Uint8List> downloadJobZip(String jobId) async {
    final bytes = await _api.getBytes('$_base/documents/jobs/$jobId/download-zip');
    return Uint8List.fromList(bytes);
  }

  Future<Map<String, dynamic>> getAnalytics({String academicYear = '2026-27', String? dateFrom, String? dateTo}) async {
    final res = await _api.get('$_base/analytics${_qs({'academic_year': academicYear, 'date_from': dateFrom, 'date_to': dateTo})}', useCache: false);
    return _unwrap(res);
  }

  Future<Map<String, dynamic>> getSettings({String academicYear = '2026-27'}) async {
    final res = await _api.get('$_base/settings${_qs({'academic_year': academicYear})}', useCache: false);
    return _unwrap(res);
  }

  Future<void> saveSettings(Map<String, dynamic> payload, {String academicYear = '2026-27'}) async {
    await _api.put('$_base/settings${_qs({'academic_year': academicYear})}', payload);
  }
}
