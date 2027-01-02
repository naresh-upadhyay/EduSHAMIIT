import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../utils/js_helper.dart';
import '../../../utils/page_visibility_service.dart';
import 'live_chat_api_service.dart';

class LiveChatRingAlert {
  final String conversationId;
  final String referenceNumber;
  final String visitorName;
  final String visitorContact;
  final String sourcePage;
  final String summaryPreview;
  final DateTime? ringStartedAt;
  final DateTime? ringExpiresAt;
  final int ringTimeoutSeconds;
  final List<String> targetAgentIds;

  const LiveChatRingAlert({
    required this.conversationId,
    required this.referenceNumber,
    required this.visitorName,
    required this.visitorContact,
    required this.sourcePage,
    required this.summaryPreview,
    this.ringStartedAt,
    this.ringExpiresAt,
    this.ringTimeoutSeconds = 300,
    this.targetAgentIds = const [],
  });

  int get remainingSeconds {
    if (ringExpiresAt == null) return ringTimeoutSeconds;
    final diff = ringExpiresAt!.toUtc().difference(DateTime.now().toUtc()).inSeconds;
    return diff.clamp(0, 900);
  }

  factory LiveChatRingAlert.fromJson(Map<String, dynamic> json) {
    String summary = '';
    final rawSummary = json['ai_summary'];
    if (rawSummary is Map) {
      summary = (rawSummary['summary'] ?? rawSummary['topic'] ?? '').toString().trim();
      if (summary.isEmpty && rawSummary['highlights'] is List && (rawSummary['highlights'] as List).isNotEmpty) {
        summary = (rawSummary['highlights'] as List).first.toString();
      }
    } else if (rawSummary is String) {
      summary = rawSummary.trim();
    }

    DateTime? parseDt(dynamic v) => v == null ? null : DateTime.tryParse(v.toString());
    final rawTargets = json['target_agent_ids'] ?? json['ring_target_agent_ids'];
    final targets = rawTargets is List
        ? rawTargets.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    return LiveChatRingAlert(
      conversationId: (json['conversation_id'] ?? json['id'] ?? '').toString(),
      referenceNumber: (json['reference_number'] ?? '').toString(),
      visitorName: (json['visitor_name'] ?? 'Website Visitor').toString(),
      visitorContact: (json['visitor_contact'] ?? '').toString(),
      sourcePage: (json['source_page'] ?? '/').toString(),
      summaryPreview: summary,
      ringStartedAt: parseDt(json['ring_started_at']),
      ringExpiresAt: parseDt(json['ring_expires_at']),
      ringTimeoutSeconds: int.tryParse('${json['ring_timeout_seconds'] ?? 300}') ?? 300,
      targetAgentIds: targets,
    );
  }
}

/// Global singleton listening for incoming public-query Live Chat rings across
/// all Admin ERP screens. Plays a call-style bell sound via Web Audio for all
/// selected responders until 5 minutes elapse or any single agent accepts.
class LiveChatRingService {
  LiveChatRingService._();
  static final LiveChatRingService instance = LiveChatRingService._();

  final ValueNotifier<List<LiveChatRingAlert>> activeRings = ValueNotifier<List<LiveChatRingAlert>>([]);
  final ValueNotifier<bool> isMuted = ValueNotifier<bool>(false);
  final ValueNotifier<int> tickVersion = ValueNotifier<int>(0);
  final ValueNotifier<String?> statusNotice = ValueNotifier<String?>(null);

  final Set<String> _silencedLocalIds = <String>{};
  WebSocketChannel? _inboxWs;
  StreamSubscription? _wsSub;
  Timer? _countdownTimer;
  Timer? _reconnectTimer;

  String? _userId;
  String? _role;
  bool _initialized = false;
  bool _ringingAudioActive = false;
  bool _stoppedByRejection = false;
  int _reconnectAttempts = 0;
  int _consecutiveQuickRejects = 0;
  DateTime? _wsOpenedAt;
  bool _wsReceivedFrame = false;

  @visibleForTesting
  static int computeReconnectDelaySeconds(int attempt) {
    const delays = [15, 30, 60, 120, 300];
    if (attempt < 0) return delays.first;
    return attempt < delays.length ? delays[attempt] : delays.last;
  }

  @visibleForTesting
  bool get isStoppedByRejection => _stoppedByRejection;

  @visibleForTesting
  int get reconnectAttempts => _reconnectAttempts;

  static const Set<String> _supportRoles = {
    'super_admin',
    'admin',
    'director',
    'principal',
    'staff',
    'accountant',
    'hr',
    'platform_owner',
    'platform_super_admin',
    'platform_admin',
    'platform_support',
    'platform_sre',
    'platform_sales',
    'platform_ops',
    'technical_admin',
    'company_owner',
    'partner_owner',
    'partner_admin',
  };

  Future<void> initialize({required String userId, String? role, bool connectNetwork = true}) async {
    if (userId.trim().isEmpty) return;
    final normRole = (role ?? '').trim().toLowerCase();
    if (normRole.isNotEmpty && !_supportRoles.contains(normRole)) {
      dispose();
      return;
    }
    if (_initialized && _userId == userId) {
      if (normRole.isNotEmpty) _role = normRole;
      if (connectNetwork && _inboxWs == null) {
        await _connectAndSync();
      }
      return;
    }

    dispose();
    _userId = userId.trim();
    _role = normRole;
    _initialized = true;
    _stoppedByRejection = false;
    _reconnectAttempts = 0;
    _consecutiveQuickRejects = 0;
    unlockWebAudio();

    if (connectNetwork) {
      await _connectAndSync();
    }
  }

  void _syncCountdownTimer() {
    if (!_initialized || activeRings.value.isEmpty) {
      _countdownTimer?.cancel();
      _countdownTimer = null;
      return;
    }
    _countdownTimer ??= Timer.periodic(const Duration(seconds: 1), (_) {
      final current = activeRings.value;
      if (current.isEmpty) {
        _countdownTimer?.cancel();
        _countdownTimer = null;
        return;
      }
      final remaining = current.where((a) => a.remainingSeconds > 0).toList();
      if (remaining.length != current.length) {
        activeRings.value = remaining;
        _syncAudio();
        if (remaining.isEmpty) {
          _countdownTimer?.cancel();
          _countdownTimer = null;
        }
      }
      tickVersion.value = tickVersion.value + 1;
    });
  }

  Future<void> _connectAndSync() async {
    if (!_initialized || _stoppedByRejection) return;
    final prefs = await SharedPreferences.getInstance();
    final token =
        prefs.getString('platform_auth_token') ?? prefs.getString('auth_token');
    if (token == null || token.isEmpty) return;
    final decodedRole = _extractRoleFromJwt(token);
    if (decodedRole.isNotEmpty) {
      _role = decodedRole;
    }
    if (_role != null && _role!.isNotEmpty && !_supportRoles.contains(_role)) {
      dispose();
      return;
    }

    await syncActiveRings();
    if (!_initialized || _stoppedByRejection) return;
    _openWs(token);
  }

  String _extractRoleFromJwt(String token) {
    try {
      final parts = token.split('.');
      if (parts.length != 3) return '';
      final normalized = base64Url.normalize(parts[1]);
      final payload = jsonDecode(utf8.decode(base64Url.decode(normalized)));
      if (payload is Map) {
        return (payload['role'] ?? payload['app_role'] ?? '').toString().trim().toLowerCase();
      }
    } catch (_) {}
    return '';
  }

  void _openWs(String token) {
    if (!_initialized || _stoppedByRejection) return;
    _wsSub?.cancel();
    _inboxWs?.sink.close();
    _wsOpenedAt = DateTime.now();
    _wsReceivedFrame = false;
    try {
      _inboxWs = LiveChatApiService.instance.connectAdminInboxWs(token);
      _wsSub = _inboxWs!.stream.listen(
        (raw) {
          _wsReceivedFrame = true;
          _reconnectAttempts = 0;
          _consecutiveQuickRejects = 0;
          try {
            final data = jsonDecode(raw.toString());
            if (data is Map<String, dynamic>) {
              handleWsEvent(data);
            }
          } catch (_) {}
        },
        onError: (err) {
          _wsSub = null;
          final msg = err.toString().toLowerCase();
          if (msg.contains('403') || msg.contains('401') || msg.contains('forbidden') || msg.contains('unauthorized')) {
            _stoppedByRejection = true;
            dispose();
            return;
          }
          _handlePreHandshakeOrReconnect();
        },
        onDone: () {
          _wsSub = null;
          final cc = _inboxWs?.closeCode;
          if (cc == 4401 || cc == 4403 || cc == 1008) {
            _stoppedByRejection = true;
            dispose();
            return;
          }
          _handlePreHandshakeOrReconnect();
        },
        cancelOnError: false,
      );
    } catch (_) {
      _wsSub = null;
      _handlePreHandshakeOrReconnect();
    }
  }

  void _handlePreHandshakeOrReconnect() {
    if (!_initialized || _stoppedByRejection) return;
    final openedAt = _wsOpenedAt;
    final rapidPreHandshake = !_wsReceivedFrame &&
        openedAt != null &&
        DateTime.now().difference(openedAt).inSeconds < 3;
    if (rapidPreHandshake) {
      _consecutiveQuickRejects += 1;
      if (_consecutiveQuickRejects >= 2) {
        _stoppedByRejection = true;
        dispose();
        return;
      }
    }
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (!_initialized || _stoppedByRejection) return;
    if (_reconnectAttempts >= 5) return;
    _reconnectTimer?.cancel();
    final delaySec = computeReconnectDelaySeconds(_reconnectAttempts);
    _reconnectAttempts += 1;
    _reconnectTimer = Timer(Duration(seconds: delaySec), () async {
      if (!_initialized || _stoppedByRejection || !PageVisibilityService.instance.isVisible) return;
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('platform_auth_token') ??
          prefs.getString('auth_token');
      if (token != null && token.isNotEmpty) {
        _openWs(token);
      }
    });
  }

  Future<void> syncActiveRings() async {
    if (!_initialized) return;
    if (_role != null && _role!.isNotEmpty && !_supportRoles.contains(_role)) {
      dispose();
      return;
    }
    try {
      final res = await LiveChatApiService.instance.fetchActiveRings();
      if (res['success'] == true) {
        final list = (res['rings'] as List? ?? [])
            .whereType<Map>()
            .map((e) => LiveChatRingAlert.fromJson(Map<String, dynamic>.from(e)))
            .where((a) => a.conversationId.isNotEmpty && a.remainingSeconds > 0 && _shouldAlertThisUser(a.targetAgentIds))
            .toList();
        activeRings.value = list;
        _syncCountdownTimer();
        _syncAudio();
      }
    } catch (e) {
      final msg = e.toString();
      if (msg.contains('403') || msg.contains('401') || msg.contains('Forbidden')) {
        dispose();
      }
    }
  }

  bool _shouldAlertThisUser(List<String> targetIds) {
    if (_role != null && _role!.isNotEmpty && !_supportRoles.contains(_role)) {
      return false;
    }
    if (targetIds.isEmpty) return true;
    return _userId != null && targetIds.contains(_userId);
  }

  void handleWsEvent(Map<String, dynamic> event) {
    final type = event['type']?.toString();
    if (type == 'handover_ring_start') {
      final alert = LiveChatRingAlert.fromJson(event);
      if (alert.conversationId.isEmpty || alert.remainingSeconds <= 0) return;
      if (!_shouldAlertThisUser(alert.targetAgentIds)) return;
      _silencedLocalIds.remove(alert.conversationId);
      final updated = List<LiveChatRingAlert>.from(activeRings.value)
        ..removeWhere((e) => e.conversationId == alert.conversationId)
        ..insert(0, alert);
      activeRings.value = updated;
      _syncCountdownTimer();
      _syncAudio();
    } else if (type == 'handover_ring_stop') {
      final convId = event['conversation_id']?.toString() ?? '';
      if (convId.isEmpty) return;
      final existed = activeRings.value.any((e) => e.conversationId == convId);
      activeRings.value = activeRings.value.where((e) => e.conversationId != convId).toList();
      _silencedLocalIds.remove(convId);
      _syncCountdownTimer();
      _syncAudio();
      if (existed && event['reason'] == 'accepted') {
        final byName = (event['accepted_by_name'] ?? 'another agent').toString();
        if (event['accepted_by_id']?.toString() != _userId) {
          statusNotice.value = 'Public query accepted by $byName — bell turned off.';
        }
      }
    }
  }

  void toggleMute() {
    isMuted.value = !isMuted.value;
    _syncAudio();
  }

  void silenceLocally(String conversationId) {
    _silencedLocalIds.add(conversationId);
    activeRings.value = activeRings.value.where((e) => e.conversationId != conversationId).toList();
    _syncCountdownTimer();
    _syncAudio();
  }

  Future<bool> acceptAndStopRing(String conversationId) async {
    final res = await LiveChatApiService.instance.acceptHandover(conversationId);
    activeRings.value = activeRings.value.where((e) => e.conversationId != conversationId).toList();
    _silencedLocalIds.remove(conversationId);
    _syncCountdownTimer();
    _syncAudio();
    return res['success'] == true;
  }

  void _syncAudio() {
    final shouldRing = !isMuted.value &&
        activeRings.value.any((a) => !_silencedLocalIds.contains(a.conversationId) && a.remainingSeconds > 0);
    if (shouldRing && !_ringingAudioActive) {
      _ringingAudioActive = true;
      startWebRingtone();
    } else if (!shouldRing && _ringingAudioActive) {
      _ringingAudioActive = false;
      stopWebRingtone();
    }
  }

  void dispose() {
    _initialized = false;
    _userId = null;
    _role = null;
    _countdownTimer?.cancel();
    _countdownTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    _inboxWs?.sink.close();
    _inboxWs = null;
    _silencedLocalIds.clear();
    if (_ringingAudioActive) {
      _ringingAudioActive = false;
      stopWebRingtone();
    }
    activeRings.value = [];
  }
}
