import 'package:flutter/foundation.dart';
import '../../../../services/api_service.dart';
import '../models/broadcast_models.dart';

class BroadcastApiService {
  final ApiService _api = ApiService();

  Future<BroadcastOverviewData?> fetchOverview() async {
    try {
      final res = await _api.get('/broadcasts/overview', useCache: false);
      return BroadcastOverviewData.fromJson(res);
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchOverview error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> createBroadcast({
    required String title,
    String description = '',
    String category = 'Education',
    String privacy = 'Public',
    String streamQuality = '1080p (Full HD)',
    String bitrateMode = 'Auto (Recommended)',
    String? sessionId,
    String? hostName,
    String? meetingMode,
    String sourceMode = 'camera',
  }) async {
    try {
      return await _api.post('/broadcasts/create', {
        'title': title,
        'description': description,
        'category': category,
        'privacy': privacy,
        'streamQuality': streamQuality,
        'bitrateMode': bitrateMode,
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        if (hostName != null && hostName.isNotEmpty) 'hostName': hostName,
        if (meetingMode != null) 'meetingMode': meetingMode,
        'sourceMode': sourceMode,
      });
    } catch (e) {
      debugPrint('[BroadcastApiService] createBroadcast error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<bool> updateBroadcast(
    int broadcastId, {
    String? title,
    String? description,
    String? category,
    String? privacy,
    String? streamQuality,
    String? bitrateMode,
    String? sessionId,
    String? classSubject,
    String? meetingMode,
    String? sourceMode,
    bool clearSession = false,
  }) async {
    try {
      final res = await _api.put('/broadcasts/$broadcastId', {
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (category != null) 'category': category,
        if (privacy != null) 'privacy': privacy,
        if (streamQuality != null) 'streamQuality': streamQuality,
        if (bitrateMode != null) 'bitrateMode': bitrateMode,
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
        if (classSubject != null) 'classSubject': classSubject,
        if (meetingMode != null) 'meetingMode': meetingMode,
        if (sourceMode != null) 'sourceMode': sourceMode,
        'clearSession': clearSession,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] updateBroadcast error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>?> fetchStudioLiveKitToken(int broadcastId) async {
    try {
      return await _api.get('/broadcasts/$broadcastId/livekit-token', useCache: false);
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchStudioLiveKitToken error: $e');
      return null;
    }
  }

  Future<bool> updateMediaState(
    int broadcastId, {
    String? meetingMode,
    String? sourceMode,
    bool? isMicActive,
    bool? isCamActive,
    bool? isScreenActive,
    bool? isWhiteboardActive,
  }) async {
    try {
      final res = await _api.put('/broadcasts/$broadcastId/media-state', {
        if (meetingMode != null) 'meetingMode': meetingMode,
        if (sourceMode != null) 'sourceMode': sourceMode,
        if (isMicActive != null) 'isMicActive': isMicActive,
        if (isCamActive != null) 'isCamActive': isCamActive,
        if (isScreenActive != null) 'isScreenActive': isScreenActive,
        if (isWhiteboardActive != null) 'isWhiteboardActive': isWhiteboardActive,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] updateMediaState error: $e');
      return false;
    }
  }

  Future<bool> startBroadcast(int broadcastId) async {
    try {
      final res = await _api.post('/broadcasts/$broadcastId/start', {});
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] startBroadcast error: $e');
      return false;
    }
  }

  Future<bool> pauseBroadcast(int broadcastId) async {
    try {
      final res = await _api.post('/broadcasts/$broadcastId/pause', {});
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] pauseBroadcast error: $e');
      return false;
    }
  }

  Future<bool> resumeBroadcast(int broadcastId) async {
    try {
      final res = await _api.post('/broadcasts/$broadcastId/resume', {});
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] resumeBroadcast error: $e');
      return false;
    }
  }

  Future<bool> stopBroadcast(int broadcastId) async {
    try {
      final res = await _api.post('/broadcasts/$broadcastId/stop', {});
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] stopBroadcast error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> endAndSaveBroadcast(int broadcastId) async {
    try {
      return await _api.post('/broadcasts/$broadcastId/end-and-save', {});
    } catch (e) {
      debugPrint('[BroadcastApiService] endAndSaveBroadcast error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<Map<String, dynamic>?> sendHeartbeat(
    int broadcastId, {
    int likeDelta = 0,
  }) async {
    try {
      return await _api.post('/broadcasts/$broadcastId/heartbeat', {
        'likeDelta': likeDelta,
      });
    } catch (e) {
      debugPrint('[BroadcastApiService] sendHeartbeat error: $e');
      return null;
    }
  }

  Future<Map<String, dynamic>> fetchConnectedAccounts() async {
    try {
      final res = await _api.get('/broadcasts/accounts', useCache: false);
      final raw = (res['accounts'] as List<dynamic>?) ?? [];
      return {
        'success': res['success'] == true,
        'oauthConfigured': res['oauthConfigured'] == true,
        'accounts': raw
            .whereType<Map<String, dynamic>>()
            .map(ConnectedStreamingAccountItem.fromJson)
            .toList(),
      };
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchConnectedAccounts error: $e');
      return {'success': false, 'oauthConfigured': false, 'accounts': <ConnectedStreamingAccountItem>[]};
    }
  }

  Future<Map<String, dynamic>> connectManualAccount({
    required String platformKey,
    required String channelName,
    String? accountEmail,
    String? serverUrl,
    String? streamKey,
    String? channelUrl,
  }) async {
    try {
      return await _api.post('/broadcasts/accounts', {
        'platformKey': platformKey,
        'channelName': channelName,
        if (accountEmail != null && accountEmail.isNotEmpty) 'accountEmail': accountEmail,
        if (serverUrl != null && serverUrl.isNotEmpty) 'serverUrl': serverUrl,
        if (streamKey != null && streamKey.isNotEmpty) 'streamKey': streamKey,
        if (channelUrl != null && channelUrl.isNotEmpty) 'channelUrl': channelUrl,
      });
    } catch (e) {
      debugPrint('[BroadcastApiService] connectManualAccount error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<bool> deleteConnectedAccount(int accountId) async {
    try {
      final res = await _api.delete('/broadcasts/accounts/$accountId');
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] deleteConnectedAccount error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> startYouTubeOAuth({
    String? redirectTo,
    bool popup = true,
  }) async {
    try {
      return await _api.post('/broadcasts/oauth/youtube/start', {
        if (redirectTo != null && redirectTo.isNotEmpty) 'redirectTo': redirectTo,
        'popup': popup,
      });
    } catch (e) {
      debugPrint('[BroadcastApiService] startYouTubeOAuth error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<Map<String, dynamic>> attachAccountDestination({
    required int broadcastId,
    required int accountId,
    String? title,
    String? description,
    String? privacy,
    String? streamQuality,
  }) async {
    try {
      return await _api.post('/broadcasts/$broadcastId/destinations/from-account', {
        'accountId': accountId,
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (privacy != null) 'privacy': privacy,
        if (streamQuality != null) 'streamQuality': streamQuality,
      });
    } catch (e) {
      debugPrint('[BroadcastApiService] attachAccountDestination error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<Map<String, dynamic>> attachAllAccounts(int broadcastId) async {
    try {
      return await _api.post('/broadcasts/$broadcastId/destinations/attach-all', {});
    } catch (e) {
      debugPrint('[BroadcastApiService] attachAllAccounts error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<bool> toggleDestination(int destinationId, bool isActive) async {
    try {
      final res = await _api.post(
        '/broadcasts/destinations/$destinationId/toggle',
        {'isActive': isActive},
      );
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] toggleDestination error: $e');
      return false;
    }
  }

  Future<bool> addDestination({
    required int broadcastId,
    required String platformKey,
    required String name,
    required String rtmpUrl,
    required String streamKey,
  }) async {
    try {
      final res = await _api.post('/broadcasts/$broadcastId/destinations', {
        'platformKey': platformKey,
        'name': name,
        'rtmpUrl': rtmpUrl,
        'streamKey': streamKey,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] addDestination error: $e');
      return false;
    }
  }

  Future<bool> updateDestination({
    required int destinationId,
    required String name,
    required String rtmpUrl,
    required String streamKey,
  }) async {
    try {
      final res = await _api.put('/broadcasts/destinations/$destinationId', {
        'name': name,
        'rtmpUrl': rtmpUrl,
        'streamKey': streamKey,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] updateDestination error: $e');
      return false;
    }
  }

  Future<Map<String, dynamic>> testDestination(int destinationId) async {
    try {
      return await _api.post(
        '/broadcasts/destinations/$destinationId/test',
        {},
      );
    } catch (e) {
      debugPrint('[BroadcastApiService] testDestination error: $e');
      return {'success': false, 'message': e.toString()};
    }
  }

  Future<bool> deleteDestination(int destinationId) async {
    try {
      final res =
          await _api.delete('/broadcasts/destinations/$destinationId');
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] deleteDestination error: $e');
      return false;
    }
  }

  Future<List<ScheduledBroadcastItem>> fetchScheduledBroadcasts() async {
    try {
      final res = await _api.get('/broadcasts/scheduled', useCache: false);
      final rawList = res['data'] is List
          ? res['data'] as List
          : (res['items'] is List ? res['items'] as List : []);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(ScheduledBroadcastItem.fromJson)
          .toList();
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchScheduledBroadcasts error: $e');
      return [];
    }
  }

  Future<bool> scheduleBroadcast({
    required String title,
    String description = '',
    required String classSubject,
    required String scheduledTime,
    String platform = 'youtube',
    String privacy = 'Public',
    String quality = '1080p (Full HD)',
    String? sessionId,
  }) async {
    try {
      final res = await _api.post('/broadcasts/schedule', {
        'title': title,
        'description': description,
        'classSubject': classSubject,
        'scheduledTime': scheduledTime,
        'platform': platform,
        'privacy': privacy,
        'quality': quality,
        if (sessionId != null && sessionId.isNotEmpty) 'sessionId': sessionId,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] scheduleBroadcast error: $e');
      return false;
    }
  }

  Future<bool> updateScheduledBroadcast(
    int broadcastId, {
    String? title,
    String? description,
    String? classSubject,
    String? scheduledTime,
    String? platform,
    String? privacy,
    String? quality,
  }) async {
    try {
      final res = await _api.put('/broadcasts/scheduled/$broadcastId', {
        if (title != null) 'title': title,
        if (description != null) 'description': description,
        if (classSubject != null) 'classSubject': classSubject,
        if (scheduledTime != null) 'scheduledTime': scheduledTime,
        if (platform != null) 'platform': platform,
        if (privacy != null) 'privacy': privacy,
        if (quality != null) 'quality': quality,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] updateScheduledBroadcast error: $e');
      return false;
    }
  }

  Future<bool> goLiveScheduledBroadcast(int broadcastId) async {
    try {
      final res =
          await _api.post('/broadcasts/scheduled/$broadcastId/go-live', {});
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] goLiveScheduledBroadcast error: $e');
      return false;
    }
  }

  Future<bool> deleteScheduledBroadcast(int broadcastId) async {
    try {
      final res = await _api.delete('/broadcasts/scheduled/$broadcastId');
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] deleteScheduledBroadcast error: $e');
      return false;
    }
  }

  Future<List<PastStreamItem>> fetchPastStreams() async {
    try {
      final res = await _api.get('/broadcasts/past', useCache: false);
      final rawList = res['data'] is List
          ? res['data'] as List
          : (res['items'] is List ? res['items'] as List : []);
      return rawList
          .whereType<Map<String, dynamic>>()
          .map(PastStreamItem.fromJson)
          .toList();
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchPastStreams error: $e');
      return [];
    }
  }

  Future<bool> deletePastStream(int broadcastId) async {
    try {
      final res = await _api.delete('/broadcasts/past/$broadcastId');
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] deletePastStream error: $e');
      return false;
    }
  }

  Future<StreamAnalyticsData?> fetchAnalytics() async {
    try {
      final res = await _api.get('/broadcasts/analytics', useCache: false);
      return StreamAnalyticsData.fromJson(res);
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchAnalytics error: $e');
      return null;
    }
  }

  Future<BroadcastSettingsData?> fetchSettings() async {
    try {
      final res = await _api.get('/broadcasts/settings', useCache: false);
      return BroadcastSettingsData.fromJson(res);
    } catch (e) {
      debugPrint('[BroadcastApiService] fetchSettings error: $e');
      return null;
    }
  }

  Future<bool> updateSettings(BroadcastSettingsData settings) async {
    try {
      final res = await _api.put('/broadcasts/settings', {
        'defaultQuality': settings.defaultQuality,
        'defaultBitrateMode': settings.defaultBitrateMode,
        'defaultPrivacy': settings.defaultPrivacy,
        'defaultCategory': settings.defaultCategory,
        'autoRecord': settings.autoRecordBroadcasts,
        'lowLatency': settings.lowLatencyMode,
        'dvrEnabled': settings.dvrEnabled,
        'chatRelay': settings.enableChatRelay,
        'customRtmpUrl': settings.customRtmpUrl,
      });
      return res['success'] == true;
    } catch (e) {
      debugPrint('[BroadcastApiService] updateSettings error: $e');
      return false;
    }
  }
}
