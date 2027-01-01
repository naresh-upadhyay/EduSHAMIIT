import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../../config/app_config.dart';
import '../../../../services/api_service.dart';
import '../models/message_queue_models.dart';

class MessageQueueApiService {
  static final MessageQueueApiService instance = MessageQueueApiService._();
  MessageQueueApiService._();

  final ApiService _api = ApiService();

  Future<Map<String, dynamic>> getMetadata() async {
    return await _api.get('/announcements/message-queue/metadata', useCache: false);
  }

  Future<Map<String, dynamic>> getDashboard({String? channel}) async {
    final query = <String, dynamic>{};
    if (channel != null && channel.isNotEmpty && channel != 'ALL') {
      query['channel'] = channel;
    }
    return await _api.get('/announcements/message-queue/dashboard', query: query, useCache: false);
  }

  Future<Map<String, dynamic>> listMessages({
    String? channel,
    String status = 'PENDING_QUEUE',
    String? recipientType,
    String? messageType,
    String? priority,
    String? scheduleMode,
    String? frequency,
    String? campusId,
    String? className,
    String? sectionName,
    String? department,
    String? search,
    DateTime? fromDate,
    DateTime? toDate,
    String sortBy = 'created_at',
    String sortOrder = 'DESC',
    int page = 1,
    int pageSize = 10,
  }) async {
    final query = <String, dynamic>{
      'status': status,
      'sort_by': sortBy,
      'sort_order': sortOrder,
      'page': page,
      'page_size': pageSize,
    };
    if (channel != null && channel.isNotEmpty && channel != 'ALL') query['channel'] = channel;
    if (recipientType != null && recipientType.isNotEmpty && recipientType != 'ALL') query['recipient_type'] = recipientType;
    if (messageType != null && messageType.isNotEmpty && messageType != 'ALL') query['message_type'] = messageType;
    if (priority != null && priority.isNotEmpty && priority != 'ALL') query['priority'] = priority;
    if (scheduleMode != null && scheduleMode.isNotEmpty && scheduleMode != 'ALL') query['schedule_mode'] = scheduleMode;
    if (frequency != null && frequency.isNotEmpty && frequency != 'ALL') query['frequency'] = frequency;
    if (campusId != null && campusId.isNotEmpty) query['campus_id'] = campusId;
    if (className != null && className.isNotEmpty) query['class_name'] = className;
    if (sectionName != null && sectionName.isNotEmpty) query['section_name'] = sectionName;
    if (department != null && department.isNotEmpty) query['department'] = department;
    if (search != null && search.isNotEmpty) query['search'] = search;
    if (fromDate != null) query['from_date'] = fromDate.toUtc().toIso8601String();
    if (toDate != null) query['to_date'] = toDate.toUtc().toIso8601String();

    return await _api.get('/announcements/message-queue', query: query, useCache: false);
  }

  Future<Map<String, dynamic>> getMessageDetail(String queueId) async {
    return await _api.get('/announcements/message-queue/$queueId', useCache: false);
  }

  Future<Map<String, dynamic>> previewRecipients(Map<String, dynamic> payload) async {
    return await _api.post('/announcements/message-queue/recipients/preview', payload);
  }

  Future<Map<String, dynamic>> enqueueMessages(Map<String, dynamic> payload) async {
    return await _api.post('/announcements/message-queue', payload);
  }

  Future<Map<String, dynamic>> updateMessage(String queueId, Map<String, dynamic> payload) async {
    return await _api.patch('/announcements/message-queue/$queueId', payload);
  }

  Future<Map<String, dynamic>> sendNow(String queueId) async {
    return await _api.post('/announcements/message-queue/$queueId/send', {});
  }

  Future<Map<String, dynamic>> scheduleMessage(String queueId, String scheduledAtIso, {String? priority}) async {
    return await _api.post('/announcements/message-queue/$queueId/schedule', {
      'scheduled_at': scheduledAtIso,
      if (priority != null) 'priority': priority,
    });
  }

  Future<Map<String, dynamic>> cancelMessage(String queueId) async {
    return await _api.post('/announcements/message-queue/$queueId/cancel', {});
  }

  Future<Map<String, dynamic>> retryMessage(String queueId) async {
    return await _api.post('/announcements/message-queue/$queueId/retry', {});
  }

  Future<Map<String, dynamic>> approveMessage(String queueId, {String? comments}) async {
    return await _api.post('/announcements/message-queue/$queueId/approve', {
      if (comments != null && comments.trim().isNotEmpty) 'comments': comments.trim(),
    });
  }

  Future<Map<String, dynamic>> rejectMessage(String queueId, {required String reason}) async {
    return await _api.post('/announcements/message-queue/$queueId/reject', {
      'reason': reason.trim(),
    });
  }

  Future<Map<String, dynamic>> bulkActions(List<String> queueIds, String action, {Map<String, dynamic>? params}) async {
    return await _api.post('/announcements/message-queue/bulk-actions', {
      'queue_ids': queueIds,
      'action': action,
      if (params != null) 'params': params,
    });
  }

  Future<Map<String, dynamic>> getConfiguration() async {
    return await _api.get('/announcements/message-queue/configuration', useCache: false);
  }

  Future<Map<String, dynamic>> saveConfiguration({
    DeliveryRuleModel? rule,
    Map<String, dynamic>? channelConfig,
  }) async {
    return await _api.put('/announcements/message-queue/configuration', {
      if (rule != null) 'rule': rule.toJson(),
      if (channelConfig != null) 'channel_config': channelConfig,
    });
  }

  Future<Map<String, dynamic>> testChannel(String channel, {String? recipient, String? subject, String? messageBody, bool sendReal = false}) async {
    return await _api.post('/announcements/message-queue/channels/$channel/test', {
      if (recipient != null) 'recipient': recipient,
      if (subject != null) 'subject': subject,
      if (messageBody != null) 'message_body': messageBody,
      'send_real_message': sendReal,
    });
  }

  Future<Map<String, dynamic>> processNow({int batchSize = 25}) async {
    return await _api.post('/announcements/message-queue/process-now?batch_size=$batchSize', {});
  }

  Future<List<RecurringScheduleModel>> listSchedules() async {
    final res = await _api.get('/announcements/message-queue/schedules', useCache: false);
    final list = (res['schedules'] as List<dynamic>? ?? []);
    return list.map((e) => RecurringScheduleModel.fromJson(Map<String, dynamic>.from(e as Map))).toList();
  }

  Future<Map<String, dynamic>> createSchedule(Map<String, dynamic> payload) async {
    return await _api.post('/announcements/message-queue/schedules', payload);
  }

  Future<Map<String, dynamic>> pauseSchedule(String id) async {
    return await _api.post('/announcements/message-queue/schedules/$id/pause', {});
  }

  Future<Map<String, dynamic>> resumeSchedule(String id) async {
    return await _api.post('/announcements/message-queue/schedules/$id/resume', {});
  }

  Future<Map<String, dynamic>> getAnalytics({int days = 30}) async {
    return await _api.get('/announcements/message-queue/analytics', query: {'days': days}, useCache: false);
  }

  Future<String> exportCsv({String? channel, String status = 'ALL', String? search}) async {
    final res = await _api.postRaw('/announcements/message-queue/export', {
      if (channel != null && channel != 'ALL') 'channel': channel,
      'status': status,
      if (search != null && search.isNotEmpty) 'search': search,
      'format': 'csv',
    });
    return res;
  }

  Future<WebSocketChannel?> connectWebSocket({String? instituteId}) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('auth_token') ?? '';
      final apiUri = Uri.parse(AppConfig.apiBaseUrl);
      final scheme = apiUri.scheme == 'https' ? 'wss' : 'ws';
      final wsUri = Uri(
        scheme: scheme,
        host: apiUri.host,
        port: apiUri.hasPort ? apiUri.port : null,
        path: '${apiUri.path}/announcements/message-queue/ws',
        queryParameters: {
          if (instituteId != null && instituteId.isNotEmpty) 'institute_id': instituteId,
          if (token.isNotEmpty) 'token': token,
        },
      );
      return WebSocketChannel.connect(wsUri);
    } catch (_) {
      return null;
    }
  }
}
