import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../config/app_config.dart';
import '../../../services/api_service.dart';
import '../../../services/tenant_domain_service.dart';
import '../../../utils/download_helper.dart';

class LiveChatApiService {
  LiveChatApiService._();
  static final LiveChatApiService instance = LiveChatApiService._();

  final ApiService _api = ApiService();
  static const String _sessionKey = 'public_live_chat_session_token';

  Future<String?> getStoredSessionToken() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString(_sessionKey);
  }

  Future<void> saveSessionToken(String token) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_sessionKey, token);
  }

  Future<void> clearStoredSessionToken() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_sessionKey);
  }

  Map<String, dynamic> _decodeJsonMap(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return <String, dynamic>{};
    try {
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) return Map<String, dynamic>.from(decoded);
      return <String, dynamic>{};
    } catch (_) {
      return <String, dynamic>{};
    }
  }

  WebSocketChannel connectAdminInboxWs(String token) {
    final url = buildWsUrl('/api/ws/live-chat/admin/inbox', {'token': token});
    return WebSocketChannel.connect(Uri.parse(url));
  }

  WebSocketChannel connectAdminConversationWs(String conversationId, String token) {
    final url = buildWsUrl('/api/ws/live-chat/$conversationId', {'token': token});
    return WebSocketChannel.connect(Uri.parse(url));
  }

  String buildWsUrl(String path, Map<String, String> query) {
    final apiUri = Uri.parse(AppConfig.apiBaseUrl);
    final wsScheme = apiUri.scheme == 'https' ? 'wss' : 'ws';
    return Uri(
      scheme: wsScheme,
      host: apiUri.host,
      port: apiUri.hasPort ? apiUri.port : null,
      path: path,
      queryParameters: query,
    ).toString();
  }

  // =========================================================================
  // PUBLIC WIDGET APIs
  // =========================================================================
  Future<Map<String, dynamic>> fetchPublicBootstrap({String? sessionToken, String sourcePage = '/'}) async {
    final tds = TenantDomainService.instance;
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/bootstrap').replace(
      queryParameters: {
        'source_page': sourcePage,
        if (sessionToken != null && sessionToken.isNotEmpty) 'session_token': sessionToken,
        if (tds.activeHost.isNotEmpty) 'host': tds.activeHost,
        if (tds.isPartnerDomain && tds.partnerId != null && tds.partnerId!.isNotEmpty) 'partner_id': tds.partnerId!,
        if (!tds.isPartnerDomain && tds.instituteId != null && tds.instituteId!.isNotEmpty) 'institute_id': tds.instituteId!,
      },
    );
    final res = await http.get(uri, headers: tds.tenantHeaders).timeout(AppConfig.apiTimeout);
    final decoded = _decodeJsonMap(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300) {
      return decoded;
    }
    throw Exception(decoded['detail']?.toString() ?? 'Failed to initialize support chat (${res.statusCode})');
  }

  Future<Map<String, dynamic>> startOrResumeConversation({
    String? sessionToken,
    String? conversationId,
    String mode = 'HYBRID',
    String categoryCode = 'GENERAL',
    String sourcePage = '/',
    String? fullName,
    String? email,
    String? mobileNumber,
    bool forceNew = false,
  }) async {
    final tds = TenantDomainService.instance;
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations'),
          headers: {
            'Content-Type': 'application/json',
            ...tds.tenantHeaders,
          },
          body: jsonEncode({
            if (sessionToken != null && sessionToken.isNotEmpty) 'session_token': sessionToken,
            if (conversationId != null) 'conversation_id': conversationId,
            if (tds.activeHost.isNotEmpty) 'host': tds.activeHost,
            if (tds.isPartnerDomain && tds.partnerId != null && tds.partnerId!.isNotEmpty) 'partner_id': tds.partnerId,
            if (!tds.isPartnerDomain && tds.instituteId != null && tds.instituteId!.isNotEmpty) 'institute_id': tds.instituteId,
            'mode': mode,
            'category_code': categoryCode,
            'source_page': sourcePage,
            if (fullName != null) 'full_name': fullName,
            if (email != null) 'email': email,
            if (mobileNumber != null) 'mobile_number': mobileNumber,
            'force_new': forceNew,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = _decodeJsonMap(res.body);
    if (res.statusCode >= 200 && res.statusCode < 300 && decoded['conversation'] is Map) {
      if (decoded['session_token'] != null) {
        await saveSessionToken(decoded['session_token'].toString());
      }
      return decoded;
    }
    throw Exception(decoded['detail']?.toString() ?? decoded['error']?.toString() ?? 'Failed to open conversation (${res.statusCode})');
  }

  Future<Map<String, dynamic>> fetchPublicMessages(String conversationId, String sessionToken) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations/$conversationId/messages')
        .replace(queryParameters: {'session_token': sessionToken});
    final res = await http.get(uri).timeout(AppConfig.apiTimeout);
    return _decodeJsonMap(res.body);
  }

  Future<Map<String, dynamic>> sendPublicMessage({
    required String conversationId,
    required String sessionToken,
    required String text,
    String language = 'English',
    String? clientMsgId,
    List<String> attachmentIds = const [],
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations/$conversationId/messages'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'session_token': sessionToken,
            'message_text': text,
            'language': language,
            if (clientMsgId != null) 'client_msg_id': clientMsgId,
            'attachment_ids': attachmentIds,
          }),
        )
        .timeout(const Duration(seconds: 60));
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'Message send failed');
  }

  Future<Map<String, dynamic>> uploadPublicAttachment(
    Uint8List bytes,
    String filename,
    String sessionToken, {
    String? conversationId,
  }) async {
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/attachments');
    final req = http.MultipartRequest('POST', uri);
    req.fields['session_token'] = sessionToken;
    if (conversationId != null) req.fields['conversation_id'] = conversationId;
    req.files.add(http.MultipartFile.fromBytes('file', bytes, filename: filename));
    final streamed = await req.send().timeout(AppConfig.apiTimeout);
    final resp = await http.Response.fromStream(streamed);
    final decoded = jsonDecode(resp.body) as Map<String, dynamic>;
    if (resp.statusCode >= 200 && resp.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'Upload failed');
  }

  Future<Map<String, dynamic>> requestHumanHandover({
    required String conversationId,
    required String sessionToken,
    String? fullName,
    String? email,
    String? mobileNumber,
    String? categoryCode,
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations/$conversationId/handover'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'session_token': sessionToken,
            if (fullName != null) 'full_name': fullName,
            if (email != null) 'email': email,
            if (mobileNumber != null) 'mobile_number': mobileNumber,
            if (categoryCode != null) 'category_code': categoryCode,
          }),
        )
        .timeout(const Duration(seconds: 40));
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'Handover failed');
  }

  Future<void> submitPublicFeedback({
    required String conversationId,
    required String sessionToken,
    String? messageId,
    String? feedback,
    int? csatRating,
    String? csatComment,
  }) async {
    await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations/$conversationId/feedback'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'session_token': sessionToken,
            if (messageId != null) 'message_id': messageId,
            if (feedback != null) 'feedback': feedback,
            if (csatRating != null) 'csat_rating': csatRating,
            if (csatComment != null) 'csat_comment': csatComment,
          }),
        )
        .timeout(AppConfig.apiTimeout);
  }

  Future<Map<String, dynamic>> publicConvertToEnquiry({
    required String conversationId,
    required String sessionToken,
    required String fullName,
    required String email,
    String? mobileNumber,
    String? subject,
    String? categoryCode,
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/conversations/$conversationId/convert-enquiry'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'session_token': sessionToken,
            'full_name': fullName,
            'email': email,
            if (mobileNumber != null) 'mobile_number': mobileNumber,
            if (subject != null) 'subject': subject,
            if (categoryCode != null) 'category_code': categoryCode,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'Conversion failed');
  }

  // =========================================================================
  // ADMIN ERP APIs
  // =========================================================================
  Future<Map<String, dynamic>> fetchAdminLookups() => _api.get('/live-chat/admin/lookups', useCache: false);
  Future<Map<String, dynamic>> fetchActiveRings() => _api.get('/live-chat/admin/active-rings', useCache: false);
  Future<Map<String, dynamic>> fetchInbox({
    String tab = 'ALL',
    String? status,
    String? priority,
    String? search,
    int page = 1,
    int pageSize = 15,
    String sortBy = 'last_activity_at',
    bool sortAsc = false,
  }) =>
      _api.get('/live-chat/admin/conversations', useCache: false, query: {
        'tab': tab,
        if (status != null) 'status': status,
        if (priority != null) 'priority': priority,
        if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
        'page': page,
        'page_size': pageSize,
        'sort_by': sortBy,
        'sort_dir': sortAsc ? 'ASC' : 'DESC',
        'sort_order': sortAsc ? 'ASC' : 'DESC',
      });
  Future<Map<String, dynamic>> fetchDetail(String convId) => _api.get('/live-chat/admin/conversations/$convId', useCache: false);
  Future<Map<String, dynamic>> acceptHandover(String convId) => _api.post('/live-chat/admin/conversations/$convId/accept', {});
  Future<Map<String, dynamic>> handoverToAi(String convId, {String? reason}) =>
      _api.post('/live-chat/admin/conversations/$convId/handover-ai', {if (reason != null && reason.trim().isNotEmpty) 'reason': reason.trim()});
  Future<Map<String, dynamic>> sendAgentReplyOrNote(String convId, Map<String, dynamic> payload) =>
      _api.post('/live-chat/admin/conversations/$convId/reply', payload);
  Future<Map<String, dynamic>> fetchAiSuggestion(String convId) => _api.post('/live-chat/admin/conversations/$convId/ai-suggest', {});
  Future<Map<String, dynamic>> assignConversation(String convId, Map<String, dynamic> payload) =>
      _api.patch('/live-chat/admin/conversations/$convId/assign', payload);
  Future<Map<String, dynamic>> updateStatus(String convId, Map<String, dynamic> payload) =>
      _api.patch('/live-chat/admin/conversations/$convId/status', payload);
  Future<Map<String, dynamic>> updateSummary(String convId, Map<String, dynamic> summary) =>
      _api.patch('/live-chat/admin/conversations/$convId/summary', {'ai_summary': summary, 'verified': true});
  Future<Map<String, dynamic>> adminConvertToEnquiry(String convId, Map<String, dynamic> payload) =>
      _api.post('/live-chat/admin/conversations/$convId/convert-enquiry', payload);
  Future<Map<String, dynamic>> toggleBlockVisitor(String visitorId, bool blocked) =>
      _api.post('/live-chat/admin/visitors/$visitorId/block', {'is_blocked': blocked});

  Future<Map<String, dynamic>> fetchVisitors({
    String sortBy = 'last_seen_at',
    bool sortAsc = false,
  }) =>
      _api.get(
        '/live-chat/admin/visitors',
        useCache: false,
        query: {
          'sort_by': sortBy,
          'sort_dir': sortAsc ? 'ASC' : 'DESC',
          'sort_order': sortAsc ? 'ASC' : 'DESC',
        },
      );
  Future<Map<String, dynamic>> fetchAgentsAndTeams() => _api.get('/live-chat/admin/agents', useCache: false);
  Future<Map<String, dynamic>> saveAgentProfile(String profileId, Map<String, dynamic> payload) =>
      _api.post('/live-chat/admin/agents/$profileId', payload);
  Future<Map<String, dynamic>> removeAgent(String profileId, {bool removeFromTeams = true}) =>
      _api.delete('/live-chat/admin/agents/$profileId?remove_from_teams=$removeFromTeams');
  Future<Map<String, dynamic>> bulkAgentsAction(Map<String, dynamic> payload) =>
      _api.post('/live-chat/admin/agents/bulk', payload);
  Future<Map<String, dynamic>> saveTeam(Map<String, dynamic> payload) => _api.post('/live-chat/admin/teams', payload);
  Future<Map<String, dynamic>> deleteTeam(String teamId) => _api.delete('/live-chat/admin/teams/$teamId');
  Future<Map<String, dynamic>> removeTeamMember(String teamId, String profileId) =>
      _api.delete('/live-chat/admin/teams/$teamId/members/$profileId');

  Future<Map<String, dynamic>> fetchCannedResponses() => _api.get('/live-chat/admin/canned-responses', useCache: false);
  Future<Map<String, dynamic>> saveCannedResponse(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/live-chat/admin/canned-responses', payload) : _api.put('/live-chat/admin/canned-responses/$id', payload);
  Future<Map<String, dynamic>> deleteCannedResponse(String id) => _api.delete('/live-chat/admin/canned-responses/$id');

  Future<Map<String, dynamic>> fetchKnowledgeBase({String? search}) {
    final q = search?.trim() ?? '';
    final path = q.isEmpty
        ? '/live-chat/admin/knowledge-base'
        : '/live-chat/admin/knowledge-base?search=${Uri.encodeQueryComponent(q)}';
    return _api.get(path, useCache: false);
  }
  Future<Map<String, dynamic>> saveKnowledgeArticle(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/live-chat/admin/knowledge-base', payload) : _api.put('/live-chat/admin/knowledge-base/$id', payload);
  Future<Map<String, dynamic>> deleteKnowledgeArticle(String id) => _api.delete('/live-chat/admin/knowledge-base/$id');
  Future<Map<String, dynamic>> seedRecommendedKnowledgeBase() =>
      _api.post('/live-chat/admin/knowledge-base/seed-recommended', {});
  Future<Map<String, dynamic>> bulkKnowledgeBaseAction(List<String> ids, String action) =>
      _api.post('/live-chat/admin/knowledge-base/bulk-action', {'ids': ids, 'action': action});
  Future<Map<String, dynamic>> testKnowledgeRetrieval(String query, {bool simulateAi = false}) =>
      _api.post('/live-chat/admin/knowledge-base/test-retrieval', {'query': query, 'simulate_ai': simulateAi});

  Future<Map<String, dynamic>> fetchAutomationRules() => _api.get('/live-chat/admin/automation-rules', useCache: false);
  Future<Map<String, dynamic>> fetchAutomationLogs({int limit = 50}) =>
      _api.get('/live-chat/admin/automation-logs', useCache: false, query: {'limit': limit});
  Future<Map<String, dynamic>> seedRecommendedAutomationRules() =>
      _api.post('/live-chat/admin/automation-rules/seed-recommended', {});
  Future<Map<String, dynamic>> saveAutomationRule(Map<String, dynamic> payload, {String? id}) =>
      id == null ? _api.post('/live-chat/admin/automation-rules', payload) : _api.put('/live-chat/admin/automation-rules/$id', payload);
  Future<Map<String, dynamic>> deleteAutomationRule(String id) => _api.delete('/live-chat/admin/automation-rules/$id');

  Future<Map<String, dynamic>> sendVisitorOtp({
    required String channel,
    required String targetValue,
    String? conversationId,
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/send-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'channel': channel,
            'target_value': targetValue,
            if (conversationId != null) 'conversation_id': conversationId,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'Failed to dispatch OTP');
  }

  Future<Map<String, dynamic>> verifyVisitorOtp({
    required String channel,
    required String targetValue,
    required String otpCode,
    String? conversationId,
  }) async {
    final res = await http
        .post(
          Uri.parse('${AppConfig.apiBaseUrl}/live-chat/public/verify-otp'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'channel': channel,
            'target_value': targetValue,
            'otp_code': otpCode,
            if (conversationId != null) 'conversation_id': conversationId,
          }),
        )
        .timeout(AppConfig.apiTimeout);
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    if (res.statusCode >= 200 && res.statusCode < 300) return decoded;
    throw Exception(decoded['detail']?.toString() ?? 'OTP verification failed');
  }

  Future<Map<String, dynamic>> fetchConfig() => _api.get('/live-chat/admin/config', useCache: false);
  Future<Map<String, dynamic>> saveConfigDraft(Map<String, dynamic> payload) => _api.put('/live-chat/admin/config/draft', payload);
  Future<Map<String, dynamic>> publishConfig() => _api.post('/live-chat/admin/config/publish', {});
  Future<Map<String, dynamic>> revertConfig() => _api.post('/live-chat/admin/config/revert', {});
  Future<Map<String, dynamic>> runAiPlayground(String question, {String language = 'English', String? modelName}) =>
      _api.post('/live-chat/admin/ai/playground', {'question': question, 'language': language, if (modelName != null) 'model_name': modelName});

  Future<Map<String, dynamic>> fetchReports({
    int days = 14,
    String? dateFrom,
    String? dateTo,
  }) =>
      _api.get(
        '/live-chat/admin/reports',
        useCache: false,
        query: {
          'days': days,
          if (dateFrom != null && dateFrom.isNotEmpty) 'date_from': dateFrom,
          if (dateTo != null && dateTo.isNotEmpty) 'date_to': dateTo,
        },
      );
  Future<Map<String, dynamic>> fetchAuditLogs({int limit = 150, String? category}) => _api.get(
        '/live-chat/admin/audit-logs',
        useCache: false,
        query: {
          'limit': limit,
          if (category != null && category.isNotEmpty && category != 'ALL') 'category': category,
        },
      );

  Future<void> exportConversations({String format = 'csv', String tab = 'ALL'}) async {
    final prefs = await SharedPreferences.getInstance();
    final token = ApiService.isPlatformMode
        ? (prefs.getString('platform_auth_token') ?? prefs.getString('auth_token'))
        : (prefs.getString('auth_token') ?? prefs.getString('platform_auth_token'));
    final uri = Uri.parse('${AppConfig.apiBaseUrl}/live-chat/admin/export').replace(queryParameters: {'format': format, 'tab': tab});
    final res = await http.get(uri, headers: {if (token != null) 'Authorization': 'Bearer $token'}).timeout(AppConfig.apiTimeout);
    if (res.statusCode < 200 || res.statusCode >= 300) throw Exception('Export failed');
    await getDownloadHelper().downloadBytes(res.bodyBytes, 'live_chat_conversations.${format == 'xlsx' ? 'xlsx' : 'csv'}');
  }
}
