import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/app_config.dart';
import '../utils/page_visibility_service.dart';
import 'api_service.dart';

/// Singleton multiplexed WebSocket event bus client backed by Redis Pub/Sub.
/// Replaces aggressive fixed-interval polling across notifications, messaging,
/// recruitment, and infra telemetry while honoring browser tab visibility.
class RealtimeEventService {
  RealtimeEventService._();

  static final RealtimeEventService instance = RealtimeEventService._();

  late final StreamController<Map<String, dynamic>> _eventsCtrl =
      StreamController<Map<String, dynamic>>.broadcast(
    onCancel: () {
      unawaited(disconnect());
    },
  );
  final ValueNotifier<bool> isConnectedNotifier = ValueNotifier<bool>(false);
  final Map<String, int> _topicRefCounts = {};

  @visibleForTesting
  void emitTestEvent(Map<String, dynamic> event) {
    if (!_eventsCtrl.isClosed) {
      _eventsCtrl.add(event);
    }
  }

  WebSocketChannel? _channel;
  StreamSubscription? _wsSub;
  StreamSubscription<bool>? _visSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;
  Timer? _readyTimeoutTimer;
  bool _connected = false;
  bool _connecting = false;
  bool _shouldBeConnected = false;
  int _reconnectAttempt = 0;

  bool get isConnected => _connected;
  Stream<Map<String, dynamic>> get events => _eventsCtrl.stream;

  Stream<Map<String, dynamic>> onPrefix(String prefix) => events.where(
        (e) => (e['type']?.toString() ?? '').startsWith(prefix),
      );

  Future<String> _resolveToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final keys = ApiService.isPlatformMode
          ? const ['platform_auth_token', 'shamiit_master_token', 'auth_token']
          : const ['auth_token', 'shamiit_master_token', 'platform_auth_token'];
      for (final k in keys) {
        final v = (prefs.getString(k) ?? '').trim();
        if (v.isNotEmpty) return v;
      }
    } catch (_) {}
    return '';
  }

  Future<String?> _resolveInstituteId() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final sid = (prefs.getString('institute_id') ?? '').trim();
      if (sid.isNotEmpty) return sid;
    } catch (_) {}
    return null;
  }

  Future<bool> ensureConnected() async {
    _shouldBeConnected = true;
    _visSub ??= PageVisibilityService.instance.onVisibilityChanged.listen((visible) {
      if (visible && _shouldBeConnected && !_connected && !_connecting) {
        ensureConnected();
      }
    });
    if (_connected) return true;
    if (_connecting) return false;
    if (!PageVisibilityService.instance.isVisible) return false;

    final token = await _resolveToken();
    if (token.isEmpty) return false;

    _connecting = true;
    try {
      await _closeChannelOnly();
      final base = AppConfig.apiBaseUrl.replaceAll(RegExp(r'/+$'), '');
      final wsBase = base.startsWith('https://')
          ? base.replaceFirst('https://', 'wss://')
          : base.replaceFirst('http://', 'ws://');
      final instId = await _resolveInstituteId();
      final params = <String, String>{
        'token': token,
        'mode': ApiService.isPlatformMode ? 'platform' : 'institute',
        if (instId != null && instId.isNotEmpty) 'institute_id': instId,
      };
      final uri = Uri.parse('$wsBase/ws/events').replace(queryParameters: params);
      final ch = WebSocketChannel.connect(uri);
      _channel = ch;

      _wsSub = ch.stream.listen(
        (raw) {
          try {
            final parsed = jsonDecode(raw.toString());
            if (parsed is Map) {
              final map = Map<String, dynamic>.from(parsed);
              if (!_eventsCtrl.isClosed) _eventsCtrl.add(map);
            }
          } catch (_) {}
        },
        onError: (_) => _scheduleReconnect(),
        onDone: () => _scheduleReconnect(),
        cancelOnError: false,
      );

      final timeoutCompleter = Completer<void>();
      _readyTimeoutTimer?.cancel();
      _readyTimeoutTimer = Timer(const Duration(seconds: 6), () {
        if (!timeoutCompleter.isCompleted) {
          timeoutCompleter.completeError(TimeoutException('WS ready timeout'));
        }
      });
      ch.ready.then((_) {
        _readyTimeoutTimer?.cancel();
        if (!timeoutCompleter.isCompleted) timeoutCompleter.complete();
      }, onError: (Object e, StackTrace st) {
        _readyTimeoutTimer?.cancel();
        if (!timeoutCompleter.isCompleted) timeoutCompleter.completeError(e, st);
      });
      await timeoutCompleter.future;
      if (_channel != ch || !_shouldBeConnected) return false;

      _connected = true;
      _reconnectAttempt = 0;
      isConnectedNotifier.value = true;

      if (_topicRefCounts.isNotEmpty) {
        _sendJson({'action': 'subscribe', 'topics': _topicRefCounts.keys.toList()});
      }
      _pingTimer?.cancel();
      _pingTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_connected && PageVisibilityService.instance.isVisible) {
          _sendJson({'type': 'ping'});
        }
      });
      return true;
    } catch (_) {
      _scheduleReconnect();
      return false;
    } finally {
      _connecting = false;
    }
  }

  void subscribeTopic(String topic) {
    final t = topic.trim();
    if (t.isEmpty) return;
    final prev = _topicRefCounts[t] ?? 0;
    _topicRefCounts[t] = prev + 1;
    if (prev == 0 && _connected) {
      _sendJson({'action': 'subscribe', 'topics': [t]});
    }
  }

  void unsubscribeTopic(String topic) {
    final t = topic.trim();
    if (t.isEmpty) return;
    final prev = _topicRefCounts[t] ?? 0;
    if (prev <= 1) {
      _topicRefCounts.remove(t);
      if (_connected) {
        _sendJson({'action': 'unsubscribe', 'topics': [t]});
      }
    } else {
      _topicRefCounts[t] = prev - 1;
    }
  }

  void _sendJson(Map<String, dynamic> payload) {
    try {
      _channel?.sink.add(jsonEncode(payload));
    } catch (_) {}
  }

  Future<void> _closeChannelOnly() async {
    _readyTimeoutTimer?.cancel();
    _readyTimeoutTimer = null;
    _pingTimer?.cancel();
    _pingTimer = null;
    try {
      await _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;
    try {
      await _channel?.sink.close();
    } catch (_) {}
    _channel = null;
    if (_connected) {
      _connected = false;
      isConnectedNotifier.value = false;
    }
  }

  void _scheduleReconnect() {
    if (_connected) {
      _connected = false;
      isConnectedNotifier.value = false;
    }
    _pingTimer?.cancel();
    _pingTimer = null;
    if (!_shouldBeConnected || !PageVisibilityService.instance.isVisible) return;
    if (_reconnectTimer != null && _reconnectTimer!.isActive) return;

    _reconnectAttempt++;
    final delaySec = min(pow(2, min(_reconnectAttempt, 5)).toInt(), 30);
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      _reconnectTimer = null;
      if (_shouldBeConnected && PageVisibilityService.instance.isVisible) {
        ensureConnected();
      }
    });
  }

  Future<void> disconnect() async {
    _shouldBeConnected = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _topicRefCounts.clear();
    await _closeChannelOnly();
  }
}
