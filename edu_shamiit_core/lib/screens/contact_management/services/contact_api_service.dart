import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../config/app_config.dart';
import '../../../services/api_service.dart';
import '../../../services/tenant_domain_service.dart';
import '../../../utils/download_helper.dart';
import '../models/contact_models.dart';

class ContactApiService {
  ContactApiService._();
  static final ContactApiService instance = ContactApiService._();

  final ApiService _api = ApiService();

  Map<String, String> _tenantQueryParams({String? instituteId, String? partnerId}) {
    final tds = TenantDomainService.instance;
    final params = <String, String>{};
    final host = tds.activeHost;
    if (host.isNotEmpty) {
      params['host'] = host;
    }
    final effPartner = (partnerId != null && partnerId.isNotEmpty)
        ? partnerId
        : (tds.isPartnerDomain && tds.partnerId != null && tds.partnerId!.isNotEmpty ? tds.partnerId : null);
    if (effPartner != null && effPartner.isNotEmpty) {
      params['partner_id'] = effPartner;
    }
    final effInst = (instituteId != null && instituteId.isNotEmpty)
        ? instituteId
        : (!tds.isPartnerDomain && tds.instituteId != null && tds.instituteId!.isNotEmpty ? tds.instituteId : null);
    if (effInst != null && effInst.isNotEmpty) {
      params['institute_id'] = effInst;
    }
    return params;
  }

  // =========================================================================
  // PUBLIC ENDPOINTS
  // =========================================================================
  Future<Map<String, dynamic>> fetchPublicMetadata({String? instituteId, String? partnerId}) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/contact/public/metadata').replace(
      queryParameters: _tenantQueryParams(instituteId: instituteId, partnerId: partnerId),
    );
    final res = await http
        .get(uri, headers: TenantDomainService.instance.tenantHeaders)
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded is Map<String, dynamic>) {
      return decoded;
    }
    throw Exception('Failed to load contact metadata');
  }

  Future<ContactAttachmentItem> uploadPublicAttachment(
    Uint8List bytes,
    String filename, {
    String? instituteId,
    String? partnerId,
  }) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/contact/public/attachments');
    final req = http.MultipartRequest('POST', uri);
    req.headers.addAll(TenantDomainService.instance.tenantHeaders);
    final tParams = _tenantQueryParams(instituteId: instituteId, partnerId: partnerId);
    req.fields.addAll(tParams);
    final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
    MediaType? mediaType;
    if (ext == 'pdf') {
      mediaType = MediaType('application', 'pdf');
    } else if (ext == 'png') {
      mediaType = MediaType('image', 'png');
    } else if (ext == 'jpg' || ext == 'jpeg') {
      mediaType = MediaType('image', 'jpeg');
    }
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename, contentType: mediaType));
    final streamed = await req.send().timeout(AppConfig.apiTimeout);
    final resp = await http.Response.fromStream(streamed);
    final decoded = jsonDecode(resp.body);
    if (resp.statusCode >= 200 && resp.statusCode < 300 && decoded['success'] == true) {
      return ContactAttachmentItem.fromJson(Map<String, dynamic>.from(decoded['attachment']));
    }
    throw Exception(decoded['detail']?.toString() ?? 'Attachment upload failed');
  }

  Future<Map<String, dynamic>> submitPublicEnquiry(Map<String, dynamic> payload) async {
    final tds = TenantDomainService.instance;
    final bodyPayload = Map<String, dynamic>.from(payload);
    if (tds.isPartnerDomain && tds.partnerId != null && tds.partnerId!.isNotEmpty) {
      bodyPayload.putIfAbsent('partner_id', () => tds.partnerId);
    } else if (tds.instituteId != null && tds.instituteId!.isNotEmpty) {
      bodyPayload.putIfAbsent('institute_id', () => tds.instituteId);
    }
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/contact/submit'),
          headers: {
            'Content-Type': 'application/json',
            ...tds.tenantHeaders,
          },
          body: jsonEncode(bodyPayload),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded['success'] == true) {
      return decoded;
    }
    return {
      'success': false,
      'statusCode': res.statusCode,
      'detail': decoded['detail']?.toString() ?? 'Submission failed',
    };
  }

  Future<Map<String, dynamic>> requestTrackingOtp(String referenceNumber, String contactIdentifier) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/contact/track/request-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'reference_number': referenceNumber,
            'contact_identifier': contactIdentifier,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw Exception(decoded['detail']?.toString() ?? 'Tracking lookup failed');
  }

  Future<Map<String, dynamic>> verifyTrackingOtp({
    required String referenceNumber,
    required String contactIdentifier,
    String? otpCode,
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/contact/track/verify'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'reference_number': referenceNumber,
            'contact_identifier': contactIdentifier,
            'otp_code': otpCode,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw Exception(decoded['detail']?.toString() ?? 'Verification failed');
  }

  // =========================================================================
  // ADMIN INBOX & DETAIL ENDPOINTS
  // =========================================================================
  Future<Map<String, dynamic>> fetchAdminLookups() {
    return _api.get('/contact/admin/lookups', useCache: false);
  }

  Future<Map<String, dynamic>> fetchInbox({
    String tab = 'ALL',
    String? status,
    String? priority,
    String? categoryCode,
    String? departmentCode,
    String? campusId,
    String? sourceChannel,
    String? slaStatus,
    String? assignedTo,
    String? search,
    String sortBy = 'created_at',
    String sortOrder = 'desc',
    int page = 1,
    int pageSize = 10,
  }) {
    return _api.get(
      '/contact/admin/queries',
      useCache: false,
      query: {
        'tab': tab,
        if (status != null && status.isNotEmpty) 'status': status,
        if (priority != null && priority.isNotEmpty) 'priority': priority,
        if (categoryCode != null && categoryCode.isNotEmpty) 'category_code': categoryCode,
        if (departmentCode != null && departmentCode.isNotEmpty) 'department_code': departmentCode,
        if (campusId != null && campusId.isNotEmpty) 'campus_id': campusId,
        if (sourceChannel != null && sourceChannel.isNotEmpty) 'source_channel': sourceChannel,
        if (slaStatus != null && slaStatus.isNotEmpty) 'sla_status': slaStatus,
        if (assignedTo != null && assignedTo.isNotEmpty) 'assigned_to': assignedTo,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        'sort_by': sortBy,
        'sort_order': sortOrder,
        'page': page,
        'page_size': pageSize,
      },
    );
  }

  Future<Map<String, dynamic>> fetchQueryDetail(String queryId) {
    return _api.get('/contact/admin/queries/$queryId', useCache: false);
  }

  Future<Map<String, dynamic>> updateStatusAndMeta(String queryId, Map<String, dynamic> payload) {
    return _api.patch('/contact/admin/queries/$queryId/status', payload);
  }

  Future<Map<String, dynamic>> assignQuery(String queryId, Map<String, dynamic> payload) {
    return _api.patch('/contact/admin/queries/$queryId/assign', payload);
  }

  Future<Map<String, dynamic>> postReplyOrNote(String queryId, Map<String, dynamic> payload) {
    return _api.post('/contact/admin/queries/$queryId/reply', payload);
  }

  Future<ContactAttachmentItem> uploadAdminAttachment(
    String queryId,
    Uint8List bytes,
    String filename, {
    bool isPublic = true,
  }) async {
    final res = await _api.multipartPostBytes(
      '/contact/admin/queries/$queryId/attachments',
      bytes,
      filename,
      'file',
      fields: {'is_public': isPublic.toString()},
    );
    return ContactAttachmentItem.fromJson(Map<String, dynamic>.from(res['attachment']));
  }

  Future<Map<String, dynamic>> bulkAction(Map<String, dynamic> payload) {
    return _api.post('/contact/admin/queries/bulk', payload);
  }

  // =========================================================================
  // DEPARTMENTS, CHANNELS, OFFICES, TEMPLATES, CONFIG, SLA, AUTOMATION, REPORTS
  // =========================================================================
  Future<Map<String, dynamic>> fetchDepartmentMappings() => _api.get('/contact/admin/departments', useCache: false);
  Future<Map<String, dynamic>> saveDepartmentMapping(Map<String, dynamic> payload) => _api.post('/contact/admin/departments', payload);
  Future<Map<String, dynamic>> deleteDepartmentMapping(String id) => _api.delete('/contact/admin/departments/$id');

  Future<Map<String, dynamic>> fetchChannels() => _api.get('/contact/admin/channels', useCache: false);

  Future<Map<String, dynamic>> fetchOffices() => _api.get('/contact/admin/offices', useCache: false);
  Future<Map<String, dynamic>> saveOffice(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/contact/admin/offices', payload) : _api.put('/contact/admin/offices/$id', payload);

  Future<Map<String, dynamic>> fetchTemplates() => _api.get('/contact/admin/templates', useCache: false);
  Future<Map<String, dynamic>> saveTemplate(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/contact/admin/templates', payload) : _api.put('/contact/admin/templates/$id', payload);
  Future<Map<String, dynamic>> deleteTemplate(String id) => _api.delete('/contact/admin/templates/$id');
  Future<Map<String, dynamic>> previewTemplate(Map<String, dynamic> payload) => _api.post('/contact/admin/templates/preview', payload);

  Future<Map<String, dynamic>> fetchConfig() => _api.get('/contact/admin/config', useCache: false);
  Future<Map<String, dynamic>> saveDraftConfig(Map<String, dynamic> payload) => _api.put('/contact/admin/config/draft', payload);
  Future<Map<String, dynamic>> publishConfig() => _api.post('/contact/admin/config/publish', {});
  Future<Map<String, dynamic>> revertConfig() => _api.post('/contact/admin/config/revert', {});

  Future<Map<String, dynamic>> fetchSlaPolicies() => _api.get('/contact/admin/sla-policies', useCache: false);
  Future<Map<String, dynamic>> saveSlaPolicy(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/contact/admin/sla-policies', payload) : _api.put('/contact/admin/sla-policies/$id', payload);
  Future<Map<String, dynamic>> deleteSlaPolicy(String id) => _api.delete('/contact/admin/sla-policies/$id');
  Future<Map<String, dynamic>> evaluateSla() => _api.post('/contact/admin/sla/evaluate', {});

  Future<Map<String, dynamic>> fetchAutomationRules() => _api.get('/contact/admin/automation-rules', useCache: false);
  Future<Map<String, dynamic>> saveAutomationRule(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/contact/admin/automation-rules', payload) : _api.put('/contact/admin/automation-rules/$id', payload);
  Future<Map<String, dynamic>> deleteAutomationRule(String id) => _api.delete('/contact/admin/automation-rules/$id');

  Future<Map<String, dynamic>> fetchSavedViews() => _api.get('/contact/admin/saved-views', useCache: false);
  Future<Map<String, dynamic>> createSavedView(Map<String, dynamic> payload) => _api.post('/contact/admin/saved-views', payload);
  Future<Map<String, dynamic>> deleteSavedView(String id) => _api.delete('/contact/admin/saved-views/$id');

  Future<Map<String, dynamic>> fetchReports({String? dateFrom, String? dateTo}) =>
      _api.get('/contact/admin/reports', useCache: false, query: {if (dateFrom != null) 'date_from': dateFrom, if (dateTo != null) 'date_to': dateTo});

  Future<Map<String, dynamic>> fetchAuditLogs({int limit = 50}) =>
      _api.get('/contact/admin/audit-logs', useCache: false, query: {'limit': limit});

  Future<void> exportQueries({String format = 'csv', String tab = 'ALL', String? search}) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token');
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/contact/admin/export').replace(
      queryParameters: {
        'format': format,
        'tab': tab,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
      },
    );
    final res = await http.get(
      uri,
      headers: {
        if (token != null) 'Authorization': 'Bearer $token',
      },
    ).timeout(AppConfig.apiTimeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Export failed (${res.statusCode})');
    }
    final ext = format == 'xlsx' ? 'xlsx' : (format == 'json' ? 'json' : 'csv');
    await getDownloadHelper().downloadBytes(res.bodyBytes, 'contact_enquiries.$ext');
  }

  Future<void> downloadAttachment(String attachmentId, String filename, {String? referenceNumber}) async {
    final prefs = await SharedPreferences.getInstance();
    final token = prefs.getString('auth_token');
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/contact/attachments/$attachmentId/download').replace(
      queryParameters: {
        if (referenceNumber != null && referenceNumber.isNotEmpty) 'reference_number': referenceNumber,
      },
    );
    final res = await http.get(
      uri,
      headers: {
        if (token != null) 'Authorization': 'Bearer $token',
      },
    ).timeout(AppConfig.apiTimeout);
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw Exception('Attachment download failed (${res.statusCode})');
    }
    await getDownloadHelper().downloadBytes(res.bodyBytes, filename);
  }
}
