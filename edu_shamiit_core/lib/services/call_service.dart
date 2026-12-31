// ignore_for_file: avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show WidgetsBinding;
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/app_config.dart';
import '../utils/js_helper.dart';
import 'api_service.dart';
import 'tenant_domain_service.dart';

// ============================================================================
// CALL STATE ENUMS & MODELS
// ============================================================================
enum CallState { idle, calling, ringing, connecting, active, ended }

enum CallType { audio, video }

class RemoteMediaState {
  final bool isMuted;
  final bool isCameraOff;
  final bool isScreenSharing;
  final bool hasRemoteVideoTrack;
  final CallType callType;

  const RemoteMediaState({
    this.isMuted = false,
    this.isCameraOff = true,
    this.isScreenSharing = false,
    this.hasRemoteVideoTrack = false,
    this.callType = CallType.audio,
  });

  RemoteMediaState copyWith({
    bool? isMuted,
    bool? isCameraOff,
    bool? isScreenSharing,
    bool? hasRemoteVideoTrack,
    CallType? callType,
  }) {
    return RemoteMediaState(
      isMuted: isMuted ?? this.isMuted,
      isCameraOff: isCameraOff ?? this.isCameraOff,
      isScreenSharing: isScreenSharing ?? this.isScreenSharing,
      hasRemoteVideoTrack: hasRemoteVideoTrack ?? this.hasRemoteVideoTrack,
      callType: callType ?? this.callType,
    );
  }
}

class ActiveCallInfo {
  final String sessionId;
  final String peerId;
  final String peerName;
  final String? peerAvatarUrl;
  CallType callType;
  final bool isOutgoing;
  CallState state;

  ActiveCallInfo({
    required this.sessionId,
    required this.peerId,
    required this.peerName,
    this.peerAvatarUrl,
    required this.callType,
    required this.isOutgoing,
    this.state = CallState.ringing,
  });
}

class IncomingCallInfo {
  final String sessionId;
  final String callerId;
  final String callerName;
  final String? callerAvatarUrl;
  final CallType callType;
  final String channelName;
  final RTCSessionDescription offer;
  final bool isGroup;
  final String? groupName;
  final List<String> groupMemberIds;

  const IncomingCallInfo({
    required this.sessionId,
    required this.callerId,
    required this.callerName,
    this.callerAvatarUrl,
    required this.callType,
    required this.channelName,
    required this.offer,
    this.isGroup = false,
    this.groupName,
    this.groupMemberIds = const [],
  });
}

// ============================================================================
// CALL SERVICE — Unified WhatsApp-Style WebRTC + FastAPI Signaling Hub
// ============================================================================
class CallService {
  CallService._();
  static final CallService instance = CallService._();

  // State notifiers for reactive UI binding
  final ValueNotifier<ActiveCallInfo?> activeCall = ValueNotifier(null);
  final ValueNotifier<IncomingCallInfo?> incomingCall = ValueNotifier(null);
  final ValueNotifier<RemoteMediaState> remoteMediaState =
      ValueNotifier(const RemoteMediaState());
  final ValueNotifier<String?> statusHint = ValueNotifier(null);
  final ValueNotifier<Map<String, dynamic>?> missedCallEvent = ValueNotifier(null);
  DateTime? _callConnectedAt;
  DateTime? get callConnectedAt => _callConnectedAt;
  String? _callEndReason;
  String? get callEndReason => _callEndReason;
  VoidCallback? onCallHistoryUpdated;

  // WebRTC objects
  RTCPeerConnection? _peerConnection;
  // ignore: unused_field
  RTCRtpSender? _audioSender;
  RTCRtpSender? _videoSender;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  MediaStream? _screenStream;

  MediaStream? get localStream => _localStream;
  MediaStream? get remoteStream => _remoteStream;
  MediaStream? get screenStream => _screenStream;
  MediaStream? get activeLocalPreviewStream =>
      _isScreenSharing ? (_screenStream ?? _localStream) : _localStream;
  bool get hasActiveRemoteVideo {
    final tracks = _remoteStream?.getVideoTracks() ?? const <MediaStreamTrack>[];
    return tracks.any((t) => t.enabled && t.muted != true);
  }

  void _bindRendererStream(RTCVideoRenderer? renderer, MediaStream? stream, {required bool muted}) {
    if (renderer == null) return;
    renderer.srcObject = stream;
    if (stream != null) {
      try {
        renderer.muted = muted;
      } catch (_) {}
    }
  }

  // Dedicated FastAPI WebSocket signaling socket (/api/ws/calls)
  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  bool _wsConnected = false;
  bool _wsConnecting = false;
  bool _disposed = true;
  int _wsReconnectAttempts = 0;
  Timer? _wsReconnectTimer;
  Timer? _wsHeartbeatTimer;
  Timer? _deferredInitTimer;
  Timer? _ringTimeoutTimer;
  Timer? _iceWatchdogTimer;

  // Perfect Negotiation & ICE recovery state
  bool _makingOffer = false;
  bool _isSettingRemoteAnswerPending = false;
  bool _ignoreOffer = false;
  bool _needsRenegotiate = false;
  bool _renegotiating = false;
  bool _iceRestartAttempted = false;
  final Set<String> _seenIceKeys = {};

  // Peer targets keyed by session_id so ICE/answer/renegotiate/hangup route cleanly
  final Map<String, List<String>> _sessionPeers = {};

  // ICE config returned from backend
  Map<String, dynamic> _iceConfig = {
    'iceServers': [
      {'urls': 'stun:stun.l.google.com:19302'},
      {'urls': 'stun:stun1.l.google.com:19302'},
    ]
  };

  // Pending ICE candidates (buffered while ringing or before remote SDP arrives)
  final List<RTCIceCandidate> _pendingIceCandidates = [];
  String? _activeIceSessionId;
  bool _isEndingLocally = false;

  // Remote/local video renderers (managed by CallScreen)
  RTCVideoRenderer? remoteRenderer;
  RTCVideoRenderer? localRenderer;

  // Callbacks (optional for CallScreen listeners)
  VoidCallback? onCallStateChanged;
  void Function(MediaStream)? onLocalStream;
  void Function(MediaStream)? onRemoteStream;
  void Function(bool isScreenSharing)? onScreenShareChanged;

  bool _isScreenSharing = false;
  bool get isScreenSharing => _isScreenSharing;

  bool _isMuted = false;
  bool get isMuted => _isMuted;

  bool _isCameraOff = false;
  bool get isCameraOff => _isCameraOff;

  bool _isSpeakerOn = true;
  bool get isSpeakerOn => _isSpeakerOn;

  String _fastApiBaseUrl = AppConfig.baseUrl;
  String _currentUserId = '';

  String _channelName(String sessionId) => 'call_signal_$sessionId';

  bool get _isFlutterTestBinding =>
      WidgetsBinding.instance.runtimeType.toString().contains('TestWidgetsFlutterBinding');

  // ─────────────────────────────────────────────────────────────────────────
  // INITIALIZE / DISPOSE
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> initialize(String currentUserId, String fastApiBaseUrl) async {
    if (currentUserId.isEmpty) return;
    final cleanBase = fastApiBaseUrl.isNotEmpty ? fastApiBaseUrl : AppConfig.baseUrl;
    if (!_disposed &&
        _currentUserId == currentUserId &&
        _fastApiBaseUrl == cleanBase &&
        (_wsConnected || _wsConnecting)) {
      return;
    }
    _fastApiBaseUrl = cleanBase;
    _currentUserId = currentUserId;
    _disposed = false;

    _deferredInitTimer?.cancel();
    if (_isFlutterTestBinding) {
      return;
    }
    _deferredInitTimer = Timer(const Duration(milliseconds: 80), () {
      if (!_disposed && _currentUserId == currentUserId) {
        _ensureSignalingConnected();
      }
    });
    debugPrint('[CallService] Initialized for user $currentUserId at $_fastApiBaseUrl');
  }

  void dispose() {
    _disposed = true;
    _currentUserId = '';
    _deferredInitTimer?.cancel();
    _deferredInitTimer = null;
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = null;
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _stopAllTones();
    _closeWebSocket();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // AUTH TOKEN & HEADERS RESOLUTION
  // ─────────────────────────────────────────────────────────────────────────
  Future<String> _resolveAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    final candidates = ApiService.isPlatformMode
        ? [
            prefs.getString('platform_auth_token'),
            prefs.getString('shamiit_master_token'),
            prefs.getString('auth_token'),
          ]
        : [
            prefs.getString('auth_token'),
            prefs.getString('shamiit_master_token'),
            prefs.getString('platform_auth_token'),
          ];
    for (final c in candidates) {
      if (c != null && c.trim().isNotEmpty) return c.trim();
    }
    return '';
  }

  Future<String?> _resolveInstituteId() async {
    if (ApiService.isPlatformMode) return null;
    final domInst = TenantDomainService.instance.instituteId;
    if (domInst != null && domInst.trim().isNotEmpty) return domInst.trim();
    final prefs = await SharedPreferences.getInstance();
    final candidates = [
      prefs.getString('institute_id'),
      prefs.getString('current_institute_id'),
      prefs.getString('selected_institute_id'),
    ];
    for (final c in candidates) {
      if (c != null && c.trim().isNotEmpty) return c.trim();
    }
    return null;
  }

  Future<Map<String, String>> _buildAuthHeaders() async {
    final token = await _resolveAuthToken();
    final instId = await _resolveInstituteId();
    return {
      if (token.isNotEmpty) 'Authorization': 'Bearer $token',
      'Content-Type': 'application/json',
      'X-Portal-Mode': ApiService.isPlatformMode ? 'platform' : 'institute',
      if (instId != null && instId.isNotEmpty) 'X-Institute-Id': instId,
      ...TenantDomainService.instance.tenantHeaders,
    };
  }

  // ─────────────────────────────────────────────────────────────────────────
  // FASTAPI WEBSOCKET SIGNALING CONNECTION (/api/ws/calls)
  // ─────────────────────────────────────────────────────────────────────────
  Future<bool> _ensureSignalingConnected({Duration timeout = const Duration(seconds: 4)}) async {
    if (_disposed || _currentUserId.isEmpty) return false;
    if (_wsConnected && _wsChannel != null) return true;
    if (_wsConnecting) {
      final deadline = DateTime.now().add(timeout);
      while (_wsConnecting && DateTime.now().isBefore(deadline)) {
        await Future.delayed(const Duration(milliseconds: 100));
        if (_wsConnected) return true;
      }
      return _wsConnected;
    }

    _wsConnecting = true;
    try {
      final token = await _resolveAuthToken();
      if (token.isEmpty || _disposed) {
        _wsConnecting = false;
        return false;
      }
      _closeWebSocket();

      final instId = await _resolveInstituteId();
      final wsUrl = AppConfig.callsWebSocketUrl(
        token: token,
        baseUrlOverride: _fastApiBaseUrl,
        mode: ApiService.isPlatformMode ? 'platform' : 'institute',
        instituteId: instId,
      );
      final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _wsChannel = channel;

      _wsSub = channel.stream.listen(
        _onWebSocketFrame,
        onError: (err) {
          debugPrint('[CallService] Signaling WS stream error: $err');
          _handleWebSocketClosed(shouldReconnect: !_disposed);
        },
        onDone: () {
          debugPrint('[CallService] Signaling WS closed');
          _handleWebSocketClosed(shouldReconnect: !_disposed);
        },
        cancelOnError: false,
      );

      await channel.ready.timeout(timeout);
      if (_disposed || _wsChannel != channel) {
        return false;
      }

      _wsConnected = true;
      _wsReconnectAttempts = 0;
      _startHeartbeat();
      debugPrint('[CallService] Signaling WS connected: ${wsUrl.split('?').first}');
      return true;
    } catch (e) {
      debugPrint('[CallService] Signaling WS handshake note: $e');
      _handleWebSocketClosed(shouldReconnect: !_disposed);
      return false;
    } finally {
      _wsConnecting = false;
    }
  }

  void _startHeartbeat() {
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_wsConnected && _wsChannel != null) {
        try {
          _wsChannel!.sink.add(jsonEncode({'type': 'ping'}));
        } catch (_) {
          _handleWebSocketClosed(shouldReconnect: !_disposed);
        }
      }
    });
  }

  void _handleWebSocketClosed({required bool shouldReconnect}) {
    _wsConnected = false;
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _closeWebSocket();

    if (!shouldReconnect || _disposed || _currentUserId.isEmpty) return;
    if (_wsReconnectTimer != null && _wsReconnectTimer!.isActive) return;

    _wsReconnectAttempts++;
    final delaySec = min(pow(2, min(_wsReconnectAttempts, 5)).toInt(), 30);
    _wsReconnectTimer = Timer(Duration(seconds: delaySec), () {
      _wsReconnectTimer = null;
      if (!_disposed && _currentUserId.isNotEmpty) {
        _ensureSignalingConnected();
      }
    });
  }

  void _closeWebSocket() {
    try {
      _wsSub?.cancel();
    } catch (_) {}
    _wsSub = null;
    try {
      _wsChannel?.sink.close();
    } catch (_) {}
    _wsChannel = null;
    _wsConnected = false;
  }

  void _onWebSocketFrame(dynamic raw) {
    try {
      if (raw is! String || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final payload = Map<String, dynamic>.from(decoded);
      final type = (payload['type'] ?? '').toString();

      switch (type) {
        case 'connected':
          final serverUid = (payload['user_id'] ?? '').toString().trim();
          if (serverUid.isNotEmpty) {
            _currentUserId = serverUid;
          }
          unawaited(_checkPendingIncomingCalls());
          break;
        case 'pong':
        case 'signal_ack':
          break;
        case 'call_offer':
          _onIncomingOfferSignal(payload);
          break;
        case 'call_ringing':
          _onRemoteRingingAck(payload);
          break;
        case 'call_answer':
          _onCallAnswer(payload);
          break;
        case 'call_renegotiate':
          _onRenegotiateOffer(payload);
          break;
        case 'call_renegotiate_answer':
          _onRenegotiateAnswer(payload);
          break;
        case 'call_media_state':
          _onRemoteMediaState(payload);
          break;
        case 'ice_candidate':
          _onRemoteIceCandidate(payload);
          break;
        case 'call_hangup':
          _onRemoteHangup(payload);
          break;
        case 'call_rejected':
        case 'call_busy':
          _onCallRejected(payload);
          break;
        case 'missed_call':
          missedCallEvent.value = payload;
          onCallHistoryUpdated?.call();
          if (kIsWeb) {
            final title = (payload['title'] ?? 'Missed Call').toString();
            final isVideo = (payload['call_type'] ?? '').toString() == 'video';
            showWebCallNotification(title, isVideo: isVideo);
          }
          break;
      }
    } catch (e) {
      debugPrint('[CallService] Error handling WS signaling frame: $e');
    }
  }

  Future<void> _checkPendingIncomingCalls() async {
    if (_disposed || _currentUserId.isEmpty || activeCall.value != null || incomingCall.value != null) {
      return;
    }
    try {
      final headers = await _buildAuthHeaders();
      final resp = await http
          .get(Uri.parse('$_fastApiBaseUrl/api/calls/incoming'), headers: headers)
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        final list = body['calls'];
        if (list is List && list.isNotEmpty && list.first is Map) {
          _onIncomingOfferSignal(Map<String, dynamic>.from(list.first as Map));
        }
      }
    } catch (_) {}
  }

  void _onIncomingOfferSignal(Map<String, dynamic> payload) {
    final sessionId = (payload['session_id'] ?? '').toString();
    if (activeCall.value != null) {
      if (activeCall.value!.sessionId == sessionId) return;
      final callerId = (payload['caller_id'] ?? payload['sender_id'] ?? '').toString();
      if (callerId.isNotEmpty) {
        _sendSignal({
          'type': 'call_busy',
          'session_id': sessionId,
          'callee_id': _currentUserId,
          'caller_id': callerId,
          'to': [callerId],
        });
      }
      return;
    }
    if (incomingCall.value?.sessionId == sessionId) return;
    _handleIncomingOffer(payload);
  }

  void _onRemoteRingingAck(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    final call = activeCall.value;
    if (call == null || (sid.isNotEmpty && call.sessionId != sid)) return;
    if (call.isOutgoing && (call.state == CallState.calling || call.state == CallState.ringing)) {
      call.state = CallState.ringing;
      statusHint.value = 'Ringing on ${call.peerName}...';
      _startRingbackTone();
      _notifyCallChanged();
    }
  }

  Future<void> _sendSignal(Map<String, dynamic> payload) async {
    final sessionId = (payload['session_id'] ?? '').toString();
    final enriched = Map<String, dynamic>.from(payload);
    if (!enriched.containsKey('to') && sessionId.isNotEmpty && _sessionPeers.containsKey(sessionId)) {
      enriched['to'] = _sessionPeers[sessionId];
    }

    if (_wsConnected && _wsChannel != null) {
      try {
        _wsChannel!.sink.add(jsonEncode(enriched));
        return;
      } catch (e) {
        debugPrint('[CallService] WS send failed, using HTTP relay fallback: $e');
        _handleWebSocketClosed(shouldReconnect: !_disposed);
      }
    }

    unawaited(_ensureSignalingConnected());
    try {
      final headers = await _buildAuthHeaders();
      if (!headers.containsKey('Authorization')) return;
      await http.post(
        Uri.parse('$_fastApiBaseUrl/api/calls/signal'),
        headers: headers,
        body: jsonEncode(enriched),
      );
    } catch (e) {
      debugPrint('[CallService] HTTP signal relay fallback error: $e');
    }
  }

  void _notifyCallChanged() {
    final cur = activeCall.value;
    if (cur != null) {
      activeCall.value = ActiveCallInfo(
        sessionId: cur.sessionId,
        peerId: cur.peerId,
        peerName: cur.peerName,
        peerAvatarUrl: cur.peerAvatarUrl,
        callType: cur.callType,
        isOutgoing: cur.isOutgoing,
        state: cur.state,
      );
    }
    onCallStateChanged?.call();
  }

  void _startRingTimeout(String sessionId) {
    _ringTimeoutTimer?.cancel();
    _ringTimeoutTimer = Timer(const Duration(seconds: 45), () async {
      final cur = activeCall.value;
      if (cur != null &&
          cur.sessionId == sessionId &&
          cur.isOutgoing &&
          (cur.state == CallState.calling || cur.state == CallState.ringing)) {
        statusHint.value = 'No answer from ${cur.peerName}';
        await hangUp(statusOverride: 'missed');
      }
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // OUTGOING CALL
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> initiateCall({
    required String calleeId,
    required String calleeName,
    String? calleeAvatarUrl,
    required CallType callType,
    bool isGroup = false,
    List<String> groupMemberIds = const [],
    String? groupName,
    String? groupId,
  }) async {
    if (activeCall.value != null) {
      debugPrint('[CallService] Already in a call, rejecting new call initiation');
      return;
    }

    try {
      if (kIsWeb && hasMediaDevices() == false) {
        throw Exception(
            'Camera/Microphone access is blocked because this page is not served over a secure connection (HTTPS or localhost).');
      }

      await _ensureSignalingConnected(timeout: const Duration(seconds: 3));

      // 1. Create backend session & get ICE credentials
      String sessionId;
      List<String> targetUserIds = [
        if (isGroup) ...groupMemberIds.where((id) => id.isNotEmpty && id != _currentUserId)
        else if (calleeId.isNotEmpty && calleeId != _currentUserId) calleeId,
      ];
      try {
        final sessionData = await _createCallSession(
          calleeId: calleeId,
          callType: callType,
          isGroup: isGroup,
          groupId: groupId,
          groupMemberIds: groupMemberIds,
        );
        sessionId = (sessionData['session_id'] ?? '').toString();
        if (sessionData['caller_id'] != null && sessionData['caller_id'].toString().isNotEmpty) {
          _currentUserId = sessionData['caller_id'].toString();
        }
        if (sessionData['target_user_ids'] is List) {
          final serverTargets = (sessionData['target_user_ids'] as List)
              .map((e) => e.toString())
              .where((id) => id.isNotEmpty && id != _currentUserId)
              .toList();
          if (serverTargets.isNotEmpty) {
            targetUserIds = serverTargets;
          }
        }
        if (sessionData['ice_config'] is Map<String, dynamic>) {
          _iceConfig = sessionData['ice_config'] as Map<String, dynamic>;
        }
      } catch (e) {
        final errStr = e.toString();
        if (errStr.contains('403') || errStr.contains('Cannot call') || errStr.contains('Cross-organization')) {
          rethrow;
        }
        debugPrint('[CallService] Backend initiate fallback to direct signaling: $e');
        final cleanId = _currentUserId.isNotEmpty
            ? _currentUserId.substring(0, min(8, _currentUserId.length))
            : 'anon';
        sessionId = 'call_${DateTime.now().millisecondsSinceEpoch}_$cleanId';
      }

      if (sessionId.isEmpty) {
        final cleanId = _currentUserId.isNotEmpty
            ? _currentUserId.substring(0, min(8, _currentUserId.length))
            : 'anon';
        sessionId = 'call_${DateTime.now().millisecondsSinceEpoch}_$cleanId';
      }

      _activeIceSessionId = sessionId;
      _pendingIceCandidates.clear();
      _sessionPeers[sessionId] = targetUserIds;
      _isMuted = false;
      _isCameraOff = callType != CallType.video;
      _isScreenSharing = false;
      statusHint.value = null;
      remoteMediaState.value = RemoteMediaState(
        isCameraOff: callType != CallType.video,
        callType: callType,
      );

      // 2. Create active call info immediately so CallScreen always mounts cleanly
      activeCall.value = ActiveCallInfo(
        sessionId: sessionId,
        peerId: calleeId,
        peerName: isGroup ? (groupName ?? calleeName) : calleeName,
        peerAvatarUrl: calleeAvatarUrl,
        callType: callType,
        isOutgoing: true,
        state: CallState.calling,
      );
      onCallStateChanged?.call();

      // 3. Create PeerConnection & pre-negotiate bidirectional SendRecv audio + video transceivers
      await _createPeerConnection();
      await _acquireLocalMedia(callType);
      await _attachOffererTransceivers();

      // 4. Create & send SDP offer over /api/ws/calls (+ HTTP fallback)
      _makingOffer = true;
      late RTCSessionDescription offer;
      try {
        offer = await _peerConnection!.createOffer({
          'offerToReceiveAudio': true,
          'offerToReceiveVideo': true,
        });
        await _peerConnection!.setLocalDescription(offer);
      } finally {
        _makingOffer = false;
      }

      await _sendSignal({
        'type': 'call_offer',
        'caller_id': _currentUserId,
        'caller_name': await _getCurrentUserName(),
        'caller_avatar': await _getCurrentUserAvatar(),
        'callee_id': calleeId,
        'to': targetUserIds,
        'call_type': callType.name,
        'session_id': sessionId,
        'channel': _channelName(sessionId),
        'sdp': offer.toMap(),
        'is_group': isGroup,
        'group_id': groupId,
        'group_name': groupName,
        'group_member_ids': targetUserIds,
      });

      await _broadcastLocalMediaState();
      _startRingbackTone();
      _startRingTimeout(sessionId);
      _notifyCallChanged();
      debugPrint('[CallService] Call offer sent to $calleeName (targets=$targetUserIds)');
    } catch (e) {
      debugPrint('[CallService] Error initiating call: $e');
      if (kIsWeb) {
        String errMsg = e.toString().replaceAll('Exception: ', '');
        if (errMsg.contains('navigator.mediaDevices') ||
            errMsg.contains('NotAllowedError') ||
            errMsg.contains('Permission')) {
          errMsg =
              'Microphone/Camera permission was denied or requires HTTPS.\nPlease allow permissions in browser settings and retry.';
        }
        jsAlert(errMsg);
      }
      await _endCallLocally();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // ANSWER INCOMING CALL
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> answerCall(IncomingCallInfo incoming) async {
    _stopAllTones();
    incomingCall.value = null;

    try {
      if (kIsWeb && hasMediaDevices() == false) {
        throw Exception(
            'Camera/Microphone access is blocked because this page is not served over a secure connection (HTTPS or localhost).');
      }

      await _ensureSignalingConnected(timeout: const Duration(seconds: 3));

      final iceConfig = await _fetchIceConfig();
      if (iceConfig != null) _iceConfig = iceConfig;

      if (_activeIceSessionId != incoming.sessionId) {
        _pendingIceCandidates.clear();
        _activeIceSessionId = incoming.sessionId;
      }
      final peers = <String>{
        incoming.callerId,
        ...incoming.groupMemberIds.where((id) => id.isNotEmpty && id != _currentUserId),
      }.toList();
      _sessionPeers[incoming.sessionId] = peers;
      _isMuted = false;
      _isCameraOff = incoming.callType != CallType.video;
      _isScreenSharing = false;
      statusHint.value = null;
      remoteMediaState.value = RemoteMediaState(
        isCameraOff: incoming.callType != CallType.video,
        hasRemoteVideoTrack: incoming.callType == CallType.video,
        callType: incoming.callType,
      );

      activeCall.value = ActiveCallInfo(
        sessionId: incoming.sessionId,
        peerId: incoming.callerId,
        peerName: incoming.isGroup
            ? (incoming.groupName ?? incoming.callerName)
            : incoming.callerName,
        peerAvatarUrl: incoming.callerAvatarUrl,
        callType: incoming.callType,
        isOutgoing: false,
        state: CallState.connecting,
      );
      onCallStateChanged?.call();

      await _createPeerConnection();
      await _acquireLocalMedia(incoming.callType);

      await _peerConnection!.setRemoteDescription(incoming.offer);
      await _bindCalleeTransceivers();
      await _flushPendingIceCandidates();
      unawaited(_fetchAndAddBufferedIceCandidates(incoming.sessionId));

      final answer = await _peerConnection!.createAnswer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await _peerConnection!.setLocalDescription(answer);

      await _sendSignal({
        'type': 'call_answer',
        'session_id': incoming.sessionId,
        'callee_id': _currentUserId,
        'caller_id': incoming.callerId,
        'to': peers,
        'sdp': answer.toMap(),
      });

      await _broadcastLocalMediaState();
      _startIceWatchdog(incoming.sessionId);

      if (incoming.sessionId.isNotEmpty &&
          !incoming.sessionId.startsWith('call_') &&
          !incoming.sessionId.startsWith('incoming_')) {
        unawaited(_updateCallStatus(incoming.sessionId, 'answered').catchError((_) {}));
      }

      _notifyCallChanged();
      debugPrint('[CallService] Answer sent to ${incoming.callerName}');
    } catch (e) {
      debugPrint('[CallService] Error answering call: $e');
      if (kIsWeb) {
        String errMsg = e.toString().replaceAll('Exception: ', '');
        if (errMsg.contains('navigator.mediaDevices') ||
            errMsg.contains('NotAllowedError') ||
            errMsg.contains('Permission')) {
          errMsg =
              'Microphone/Camera permission was denied or requires HTTPS.\nPlease allow permissions in browser settings and retry.';
        }
        jsAlert(errMsg);
      }
      await _endCallLocally();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // REJECT INCOMING CALL / HANG UP
  // ─────────────────────────────────────────────────────────────────────────
  void rejectIncomingCall() {
    _stopAllTones();
    final incoming = incomingCall.value;
    if (incoming == null) return;

    _sendSignal({
      'type': 'call_rejected',
      'session_id': incoming.sessionId,
      'callee_id': _currentUserId,
      'caller_id': incoming.callerId,
      'to': [incoming.callerId],
    });

    if (incoming.sessionId.isNotEmpty &&
        !incoming.sessionId.startsWith('call_') &&
        !incoming.sessionId.startsWith('incoming_')) {
      _updateCallStatus(incoming.sessionId, 'rejected').catchError((e) {
        debugPrint('[CallService] Error updating call status to rejected: $e');
      });
    }

    incomingCall.value = null;
    _endCallLocally();
  }

  Future<void> hangUp({String statusOverride = 'ended'}) async {
    final call = activeCall.value;
    if (call == null) return;

    String effectiveStatus = statusOverride;
    if (effectiveStatus == 'ended' &&
        call.isOutgoing &&
        _callConnectedAt == null &&
        call.state != CallState.active) {
      effectiveStatus = 'missed';
    }
    int? durationSeconds;
    if (_callConnectedAt != null) {
      durationSeconds = DateTime.now().difference(_callConnectedAt!).inSeconds;
      if (durationSeconds < 0) durationSeconds = 0;
    }

    final targets = _sessionPeers[call.sessionId] ??
        (call.peerId.isNotEmpty ? [call.peerId] : const <String>[]);

    await _sendSignal({
      'type': 'call_hangup',
      'session_id': call.sessionId,
      'sender_id': _currentUserId,
      'reason': effectiveStatus,
      'to': targets,
    });

    if (!call.sessionId.startsWith('call_') && !call.sessionId.startsWith('incoming_')) {
      try {
        await _updateCallStatus(
          call.sessionId,
          effectiveStatus,
          durationSeconds: durationSeconds,
        );
      } catch (e) {
        debugPrint('[CallService] Error updating call status: $e');
      }
    }

    onCallHistoryUpdated?.call();
    await _endCallLocally();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // WHATSAPP-STYLE MEDIA CONTROLS (Mute, Camera Upgrade, Screen Share)
  // ─────────────────────────────────────────────────────────────────────────
  void toggleMute() {
    _isMuted = !_isMuted;
    if (_localStream != null) {
      for (final track in _localStream!.getAudioTracks()) {
        track.enabled = !_isMuted;
      }
    }
    unawaited(_broadcastLocalMediaState());
    onCallStateChanged?.call();
  }

  void toggleSpeaker() {
    _isSpeakerOn = !_isSpeakerOn;
    if (!kIsWeb) {
      try {
        Helper.setSpeakerphoneOn(_isSpeakerOn);
      } catch (_) {}
    }
    onCallStateChanged?.call();
  }

  Future<void> toggleCamera() async {
    final call = activeCall.value;
    if (call == null) return;
    _isCameraOff = !_isCameraOff;

    if (_isCameraOff) {
      if (_localStream != null) {
        for (final track in List<MediaStreamTrack>.from(_localStream!.getVideoTracks())) {
          try {
            track.enabled = false;
            await track.stop();
          } catch (_) {}
          try {
            await _localStream!.removeTrack(track);
          } catch (_) {}
        }
      }
      if (!_isScreenSharing) {
        await _attachOrReplaceVideoTrack(null, null);
      }
      _bindRendererStream(localRenderer, activeLocalPreviewStream, muted: true);
      if (activeLocalPreviewStream != null) {
        onLocalStream?.call(activeLocalPreviewStream!);
      }
    } else {
      if (_isScreenSharing) {
        await stopScreenShare();
      }
      try {
        final newStream = await navigator.mediaDevices.getUserMedia({
          'audio': false,
          'video': {
            'facingMode': 'user',
            'width': {'ideal': 1280},
            'height': {'ideal': 720},
          },
        });
        final videoTrack = newStream.getVideoTracks().firstOrNull;
        if (videoTrack != null) {
          _localStream ??= newStream;
          if (_localStream != newStream) {
            await _localStream!.addTrack(videoTrack);
          }
          _bindRendererStream(localRenderer, _localStream, muted: true);
          onLocalStream?.call(_localStream!);
          call.callType = CallType.video;
          await _attachOrReplaceVideoTrack(videoTrack, _localStream!);
        }
      } catch (e) {
        debugPrint('[CallService] Error enabling camera: $e');
        _isCameraOff = true;
        statusHint.value = 'Camera unavailable on this device';
      }
    }

    await _broadcastLocalMediaState();
    _notifyCallChanged();
  }

  Future<void> switchCamera() async {
    if (_localStream == null) return;
    for (final track in _localStream!.getVideoTracks()) {
      await Helper.switchCamera(track);
    }
  }

  Future<void> startScreenShare() async {
    if (_isScreenSharing || activeCall.value == null) return;
    try {
      MediaStream? displayStream;
      try {
        displayStream = await navigator.mediaDevices.getDisplayMedia({
          'video': true,
          'audio': true,
        });
      } catch (_) {
        displayStream = await navigator.mediaDevices.getDisplayMedia({
          'video': true,
          'audio': false,
        });
      }
      _screenStream = displayStream;

      final videoTrack = _screenStream?.getVideoTracks().firstOrNull;
      if (videoTrack == null) {
        throw Exception('No screen video track captured');
      }

      videoTrack.onEnded = () {
        unawaited(stopScreenShare());
      };

      await _attachOrReplaceVideoTrack(videoTrack, _screenStream!);
      final screenAudio = _screenStream?.getAudioTracks().firstOrNull;
      if (screenAudio != null && _audioSender != null) {
        try {
          await _audioSender!.replaceTrack(screenAudio);
        } catch (_) {}
      }
      _bindRendererStream(localRenderer, _screenStream, muted: true);
      onLocalStream?.call(_screenStream!);

      _isScreenSharing = true;
      onScreenShareChanged?.call(true);
      await _broadcastLocalMediaState();
      _notifyCallChanged();
      debugPrint('[CallService] Screen sharing started');
    } catch (e) {
      debugPrint('[CallService] Screen share error: $e');
    }
  }

  Future<void> stopScreenShare() async {
    if (!_isScreenSharing) return;
    try {
      _screenStream?.getTracks().forEach((t) => t.stop());
      _screenStream = null;
      _isScreenSharing = false;

      final camTrack =
          !_isCameraOff ? _localStream?.getVideoTracks().firstOrNull : null;
      await _attachOrReplaceVideoTrack(camTrack, _localStream);
      final micTrack = !_isMuted ? _localStream?.getAudioTracks().firstOrNull : null;
      if (_audioSender != null && micTrack != null) {
        try {
          await _audioSender!.replaceTrack(micTrack);
        } catch (_) {}
      }
      _bindRendererStream(localRenderer, _localStream, muted: true);
      if (_localStream != null) {
        onLocalStream?.call(_localStream!);
      }

      onScreenShareChanged?.call(false);
      await _broadcastLocalMediaState();
      _notifyCallChanged();
    } catch (e) {
      _isScreenSharing = false;
      onScreenShareChanged?.call(false);
      debugPrint('[CallService] Stop screen share error: $e');
    }
  }

  Future<void> _attachOrReplaceVideoTrack(
      MediaStreamTrack? track, MediaStream? stream) async {
    if (_peerConnection == null) return;
    RTCRtpSender? targetSender = _videoSender;
    if (targetSender == null) {
      final transceivers = await _peerConnection!.getTransceivers();
      for (final t in transceivers) {
        if (t.stoped) continue;
        final kind = t.receiver.track?.kind ?? t.sender.track?.kind;
        if (kind == 'video') {
          targetSender = t.sender;
          _videoSender = targetSender;
          break;
        }
      }
    }

    if (targetSender != null) {
      await targetSender.replaceTrack(track);
      if (track != null) {
        bool alreadySendable = false;
        try {
          final transceivers = await _peerConnection!.getTransceivers();
          for (final t in transceivers) {
            if (t.sender.senderId == targetSender.senderId ||
                (t.receiver.track?.kind == 'video' && !t.stoped)) {
              final curDir = await t.getCurrentDirection();
              if (curDir == TransceiverDirection.SendRecv ||
                  curDir == TransceiverDirection.SendOnly) {
                alreadySendable = true;
              } else {
                await t.setDirection(TransceiverDirection.SendRecv);
              }
              break;
            }
          }
        } catch (_) {}
        if (!alreadySendable) {
          await _renegotiatePeer();
        }
      }
      return;
    }

    if (track != null && stream != null) {
      _videoSender = await _peerConnection!.addTrack(track, stream);
      await _renegotiatePeer();
    }
  }

  Future<void> _renegotiatePeer({bool iceRestart = false}) async {
    final call = activeCall.value;
    if (_peerConnection == null || call == null) return;
    if (_renegotiating) {
      _needsRenegotiate = true;
      return;
    }

    try {
      final sigState = await _peerConnection!.getSignalingState();
      if (sigState != RTCSignalingState.RTCSignalingStateStable) {
        _needsRenegotiate = true;
        return;
      }

      _renegotiating = true;
      _makingOffer = true;
      _needsRenegotiate = false;

      final offer = await _peerConnection!.createOffer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
        if (iceRestart) 'iceRestart': true,
      });
      if (await _peerConnection!.getSignalingState() !=
          RTCSignalingState.RTCSignalingStateStable) {
        _needsRenegotiate = true;
        return;
      }
      await _peerConnection!.setLocalDescription(offer);
      final targets = _sessionPeers[call.sessionId] ??
          (call.peerId.isNotEmpty ? [call.peerId] : const <String>[]);
      await _sendSignal({
        'type': 'call_renegotiate',
        'session_id': call.sessionId,
        'sender_id': _currentUserId,
        'to': targets,
        'sdp': offer.toMap(),
      });
    } catch (e) {
      debugPrint('[CallService] Renegotiation error: $e');
    } finally {
      _makingOffer = false;
      _renegotiating = false;
    }
  }

  Future<void> _broadcastLocalMediaState() async {
    final call = activeCall.value;
    if (call == null) return;
    final targets = _sessionPeers[call.sessionId] ??
        (call.peerId.isNotEmpty ? [call.peerId] : const <String>[]);
    await _sendSignal({
      'type': 'call_media_state',
      'session_id': call.sessionId,
      'sender_id': _currentUserId,
      'to': targets,
      'is_muted': _isMuted,
      'is_camera_off': _isCameraOff,
      'is_screen_sharing': _isScreenSharing,
      'call_type': (_isScreenSharing || !_isCameraOff || call.callType == CallType.video)
          ? 'video'
          : 'audio',
    });
  }

  // ─────────────────────────────────────────────────────────────────────────
  // INCOMING SIGNAL HANDLERS
  // ─────────────────────────────────────────────────────────────────────────
  void _handleIncomingOffer(Map<String, dynamic> payload) {
    try {
      final sdpMap = payload['sdp'] as Map<String, dynamic>?;
      if (sdpMap == null) return;
      final offer = RTCSessionDescription(
        sdpMap['sdp'] as String,
        sdpMap['type'] as String,
      );
      final callTypeStr = payload['call_type'] as String? ?? 'audio';
      final callType = callTypeStr == 'video' ? CallType.video : CallType.audio;
      final sessionId = payload['session_id'] as String? ?? '';
      final callerId = (payload['caller_id'] ?? payload['sender_id'] ?? '').toString();
      if (callerId.isEmpty) return;

      final channelName = _channelName(sessionId);
      final isGroup = payload['is_group'] == true;
      final groupName = payload['group_name'] as String?;
      final groupMembers = (payload['group_member_ids'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];

      if (_activeIceSessionId != sessionId) {
        _pendingIceCandidates.clear();
        _activeIceSessionId = sessionId;
      }
      _sessionPeers[sessionId] = [callerId];

      final callerName = (payload['caller_name'] as String? ?? 'EduSHAMIIT User').trim();
      incomingCall.value = IncomingCallInfo(
        sessionId: sessionId,
        callerId: callerId,
        callerName: callerName.isEmpty ? 'EduSHAMIIT User' : callerName,
        callerAvatarUrl: payload['caller_avatar'] as String?,
        callType: callType,
        channelName: channelName,
        offer: offer,
        isGroup: isGroup,
        groupName: groupName,
        groupMemberIds: groupMembers,
      );
      debugPrint('[CallService] Incoming call notification from $callerName');

      // Immediately notify caller that callee device is actually ringing (WhatsApp "Ringing...")
      unawaited(_sendSignal({
        'type': 'call_ringing',
        'session_id': sessionId,
        'caller_id': callerId,
        'callee_id': _currentUserId,
        'to': [callerId],
      }));

      _startRingtone(callerName, isVideo: callType == CallType.video);
    } catch (e) {
      debugPrint('[CallService] Error parsing incoming offer: $e');
    }
  }

  void _onCallAnswer(Map<String, dynamic> payload) async {
    debugPrint('[CallService] _onCallAnswer payload received');
    if (_peerConnection == null) return;
    final callInfo = activeCall.value;
    if (callInfo == null) return;

    final sdpMap = payload['sdp'] as Map<String, dynamic>?;
    if (sdpMap == null) return;

    final answer = RTCSessionDescription(
      sdpMap['sdp'] as String,
      sdpMap['type'] as String,
    );

    try {
      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = null;
      _stopRingbackTone();

      _isSettingRemoteAnswerPending = true;
      try {
        await _peerConnection!.setRemoteDescription(answer);
      } finally {
        _isSettingRemoteAnswerPending = false;
      }
      await _flushPendingIceCandidates();
      unawaited(_fetchAndAddBufferedIceCandidates(callInfo.sessionId));

      if (!callInfo.sessionId.startsWith('call_') && !callInfo.sessionId.startsWith('incoming_')) {
        unawaited(_updateCallStatus(callInfo.sessionId, 'answered').catchError((_) {}));
      }

      if (activeCall.value != null) {
        final iceNow = await _peerConnection!.getIceConnectionState();
        final connNow = await _peerConnection!.getConnectionState();
        final isActuallyConnected =
            iceNow == RTCIceConnectionState.RTCIceConnectionStateConnected ||
            iceNow == RTCIceConnectionState.RTCIceConnectionStateCompleted ||
            connNow == RTCPeerConnectionState.RTCPeerConnectionStateConnected;
        if (isActuallyConnected) {
          activeCall.value!.state = CallState.active;
          _callConnectedAt ??= DateTime.now();
          statusHint.value = null;
        } else {
          activeCall.value!.state = CallState.connecting;
          _startIceWatchdog(callInfo.sessionId);
        }
        _notifyCallChanged();
      }
      if (_needsRenegotiate) {
        _needsRenegotiate = false;
        unawaited(_renegotiatePeer());
      }
      debugPrint('[CallService] Call answer applied, awaiting/checking WebRTC media');
    } catch (e) {
      debugPrint('[CallService] Error setting remote answer: $e');
    }
  }

  Future<void> _onRenegotiateOffer(Map<String, dynamic> payload) async {
    if (_peerConnection == null || activeCall.value == null) return;
    final sid = (payload['session_id'] ?? '').toString();
    if (sid.isNotEmpty && sid != activeCall.value!.sessionId) return;
    final sdpMap = payload['sdp'] as Map<String, dynamic>?;
    if (sdpMap == null) return;

    try {
      final polite = !activeCall.value!.isOutgoing;
      final sigState = await _peerConnection!.getSignalingState();
      final readyForOffer = !_makingOffer &&
          (sigState == RTCSignalingState.RTCSignalingStateStable ||
              _isSettingRemoteAnswerPending);
      final offerCollision = !readyForOffer;
      _ignoreOffer = !polite && offerCollision;
      if (_ignoreOffer) {
        debugPrint('[CallService] Ignoring colliding renegotiation offer (impolite peer)');
        return;
      }

      if (offerCollision && polite) {
        await _peerConnection!.setLocalDescription(
          RTCSessionDescription('', 'rollback'),
        );
      }
      await _peerConnection!.setRemoteDescription(
        RTCSessionDescription(sdpMap['sdp'] as String, sdpMap['type'] as String),
      );
      await _flushPendingIceCandidates();

      await _syncSendersToTransceivers();

      final answer = await _peerConnection!.createAnswer({
        'offerToReceiveAudio': true,
        'offerToReceiveVideo': true,
      });
      await _peerConnection!.setLocalDescription(answer);
      final senderId = (payload['sender_id'] ?? '').toString();
      final targets = senderId.isNotEmpty
          ? [senderId]
          : (_sessionPeers[activeCall.value!.sessionId] ?? const <String>[]);
      await _sendSignal({
        'type': 'call_renegotiate_answer',
        'session_id': activeCall.value!.sessionId,
        'sender_id': _currentUserId,
        'to': targets,
        'sdp': answer.toMap(),
      });
    } catch (e) {
      debugPrint('[CallService] Error handling renegotiation offer: $e');
    }
  }

  Future<void> _onRenegotiateAnswer(Map<String, dynamic> payload) async {
    if (_peerConnection == null || activeCall.value == null) return;
    final sid = (payload['session_id'] ?? '').toString();
    if (sid.isNotEmpty && sid != activeCall.value!.sessionId) return;
    final sdpMap = payload['sdp'] as Map<String, dynamic>?;
    if (sdpMap == null) return;
    try {
      _isSettingRemoteAnswerPending = true;
      try {
        await _peerConnection!.setRemoteDescription(
          RTCSessionDescription(sdpMap['sdp'] as String, sdpMap['type'] as String),
        );
      } finally {
        _isSettingRemoteAnswerPending = false;
      }
      await _flushPendingIceCandidates();
      if (_needsRenegotiate) {
        _needsRenegotiate = false;
        unawaited(_renegotiatePeer());
      }
    } catch (e) {
      debugPrint('[CallService] Error handling renegotiation answer: $e');
    }
  }

  void _onRemoteMediaState(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    if (sid.isNotEmpty && activeCall.value != null && sid != activeCall.value!.sessionId) {
      return;
    }
    final isSharing = payload['is_screen_sharing'] == true;
    final isCamOff = payload['is_camera_off'] == true;
    final isMuted = payload['is_muted'] == true;
    final ct = (payload['call_type'] ?? '').toString() == 'video'
        ? CallType.video
        : CallType.audio;
    final hasVideo = (_remoteStream?.getVideoTracks().isNotEmpty ?? false) ||
        isSharing ||
        !isCamOff;
    remoteMediaState.value = remoteMediaState.value.copyWith(
      isMuted: isMuted,
      isCameraOff: isCamOff,
      isScreenSharing: isSharing,
      hasRemoteVideoTrack: hasVideo,
      callType: isSharing || !isCamOff ? CallType.video : ct,
    );
    if (isSharing || !isCamOff) {
      activeCall.value?.callType = CallType.video;
    }
    onCallStateChanged?.call();
  }

  void _onRemoteIceCandidate(Map<String, dynamic> payload) async {
    try {
      final candidateMap = payload['candidate'] as Map<String, dynamic>?;
      if (candidateMap == null) return;
      final sid = (payload['session_id'] ?? '').toString();
      if (sid.isNotEmpty && _activeIceSessionId != null && sid != _activeIceSessionId) {
        return;
      }
      final candidate = RTCIceCandidate(
        candidateMap['candidate'] as String,
        candidateMap['sdpMid'] as String?,
        candidateMap['sdpMLineIndex'] as int?,
      );

      if (_peerConnection == null) {
        _pendingIceCandidates.add(candidate);
        return;
      }

      final remoteDesc = await _peerConnection!.getRemoteDescription();
      if (remoteDesc == null) {
        _pendingIceCandidates.add(candidate);
      } else {
        await _peerConnection!.addCandidate(candidate);
      }
    } catch (e) {
      debugPrint('[CallService] Error adding remote ICE: $e');
    }
  }

  void _onRemoteHangup(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    final pendingIncoming = incomingCall.value;
    final activeSid = activeCall.value?.sessionId ?? pendingIncoming?.sessionId ?? '';
    if (sid.isNotEmpty && activeSid.isNotEmpty && sid != activeSid) return;
    debugPrint('[CallService] _onRemoteHangup received');
    if (pendingIncoming != null && activeCall.value == null) {
      final isVideo = pendingIncoming.callType == CallType.video;
      missedCallEvent.value = {
        'type': 'missed_call',
        'session_id': pendingIncoming.sessionId,
        'caller_id': pendingIncoming.callerId,
        'caller_name': pendingIncoming.callerName,
        'call_type': isVideo ? 'video' : 'audio',
        'title': 'Missed ${isVideo ? "Video" : "Voice"} Call from ${pendingIncoming.callerName}',
      };
      if (kIsWeb) {
        showWebCallNotification(
          'Missed ${isVideo ? "Video" : "Voice"} Call: ${pendingIncoming.callerName}',
          isVideo: isVideo,
        );
      }
    }
    _callEndReason = (payload['reason'] ?? 'ended').toString() == 'missed'
        ? 'No Answer'
        : 'Call Ended';
    statusHint.value = _callEndReason;
    if (activeCall.value != null) {
      activeCall.value!.state = CallState.ended;
    }
    incomingCall.value = null;
    onCallStateChanged?.call();
    onCallHistoryUpdated?.call();
    Future.delayed(const Duration(milliseconds: 1200), _endCallLocally);
  }

  void _onCallRejected(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    final activeSid = activeCall.value?.sessionId ?? incomingCall.value?.sessionId ?? '';
    if (sid.isNotEmpty && activeSid.isNotEmpty && sid != activeSid) return;
    debugPrint('[CallService] _onCallRejected received');
    _callEndReason = 'Call Declined';
    statusHint.value = 'Call Declined';
    incomingCall.value = null;
    if (activeCall.value != null) {
      activeCall.value!.state = CallState.ended;
    }
    onCallStateChanged?.call();
    Future.delayed(const Duration(milliseconds: 1400), _endCallLocally);
  }

  // ─────────────────────────────────────────────────────────────────────────
  // PEER CONNECTION & RESILIENT MEDIA ACQUISITION
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> _createPeerConnection() async {
    _peerConnection = await createPeerConnection(_iceConfig);
    _audioSender = null;
    _videoSender = null;
    _makingOffer = false;
    _isSettingRemoteAnswerPending = false;
    _ignoreOffer = false;
    _needsRenegotiate = false;
    _renegotiating = false;
    _iceRestartAttempted = false;
    _seenIceKeys.clear();

    _peerConnection!.onSignalingState = (RTCSignalingState state) {
      if (state == RTCSignalingState.RTCSignalingStateStable && _needsRenegotiate) {
        _needsRenegotiate = false;
        unawaited(_renegotiatePeer());
      }
    };

    _peerConnection!.onIceCandidate = (RTCIceCandidate candidate) {
      if (candidate.candidate == null || candidate.candidate!.isEmpty) return;
      final call = activeCall.value;
      if (call == null) return;
      final targets = _sessionPeers[call.sessionId] ??
          (call.peerId.isNotEmpty ? [call.peerId] : const <String>[]);
      _sendSignal({
        'type': 'ice_candidate',
        'session_id': call.sessionId,
        'sender_id': _currentUserId,
        'to': targets,
        'candidate': {
          'candidate': candidate.candidate,
          'sdpMid': candidate.sdpMid,
          'sdpMLineIndex': candidate.sdpMLineIndex,
        }
      });
    };

    void handleMediaConnected() {
      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = null;
      _iceWatchdogTimer?.cancel();
      _iceWatchdogTimer = null;
      _iceRestartAttempted = false;
      _stopAllTones();
      if (activeCall.value != null) {
        activeCall.value!.state = CallState.active;
        _callConnectedAt ??= DateTime.now();
        statusHint.value = null;
        _notifyCallChanged();
      }
    }

    _peerConnection!.onIceConnectionState = (RTCIceConnectionState state) {
      debugPrint('[CallService] ICE connection state: $state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        handleMediaConnected();
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateDisconnected) {
        statusHint.value = 'Reconnecting media...';
        _notifyCallChanged();
        final sid = activeCall.value?.sessionId;
        if (sid != null) {
          _scheduleIceRestart(sid);
        }
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed) {
        final sid = activeCall.value?.sessionId;
        if (!_iceRestartAttempted && sid != null && activeCall.value?.isOutgoing == true) {
          _scheduleIceRestart(sid, immediate: true);
        } else {
          _endCallLocally();
        }
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateClosed) {
        _endCallLocally();
      }
    };

    _peerConnection!.onConnectionState = (RTCPeerConnectionState state) {
      debugPrint('[CallService] PeerConnection state: $state');
      if (state == RTCPeerConnectionState.RTCPeerConnectionStateConnected) {
        handleMediaConnected();
      } else if (state == RTCPeerConnectionState.RTCPeerConnectionStateFailed) {
        final sid = activeCall.value?.sessionId;
        if (!_iceRestartAttempted && sid != null && activeCall.value?.isOutgoing == true) {
          _scheduleIceRestart(sid, immediate: true);
        }
      }
    };

    _peerConnection!.onTrack = (RTCTrackEvent event) async {
      final track = event.track;
      _remoteStream ??= event.streams.isNotEmpty
          ? event.streams[0]
          : await createLocalMediaStream(
              'remote_${activeCall.value?.sessionId ?? "call"}');

      final trackId = track.id ?? '';
      if (trackId.isEmpty || _remoteStream!.getTrackById(trackId) == null) {
        for (final existing in List<MediaStreamTrack>.from(
          track.kind == 'video'
              ? _remoteStream!.getVideoTracks()
              : _remoteStream!.getAudioTracks(),
        )) {
          if (existing.id != trackId) {
            try {
              await _remoteStream!.removeTrack(existing, removeFromNative: false);
            } catch (_) {}
          }
        }
        try {
          await _remoteStream!.addTrack(track, addToNative: true);
        } catch (_) {}
      }

      track.onUnMute = () {
        if (track.kind == 'video') {
          remoteMediaState.value = remoteMediaState.value.copyWith(
            hasRemoteVideoTrack: true,
            isCameraOff: false,
            callType: CallType.video,
          );
          activeCall.value?.callType = CallType.video;
        }
        _bindRendererStream(remoteRenderer, _remoteStream, muted: false);
        if (_remoteStream != null) {
          onRemoteStream?.call(_remoteStream!);
        }
        onCallStateChanged?.call();
      };
      track.onMute = () {
        onCallStateChanged?.call();
      };

      if (track.kind == 'video') {
        remoteMediaState.value = remoteMediaState.value.copyWith(
          hasRemoteVideoTrack: true,
          isCameraOff: track.muted == true ? remoteMediaState.value.isCameraOff : false,
          callType: CallType.video,
        );
        if (track.muted != true) {
          activeCall.value?.callType = CallType.video;
        }
      }
      _bindRendererStream(remoteRenderer, _remoteStream, muted: false);
      if (_remoteStream != null) {
        onRemoteStream?.call(_remoteStream!);
      }
      onCallStateChanged?.call();
      debugPrint('[CallService] Remote ${track.kind} track attached (muted=${track.muted})');
    };
  }

  Future<void> _acquireLocalMedia(CallType callType) async {
    try {
      _localStream = await _getUserMedia(callType);
    } catch (e) {
      if (callType == CallType.video) {
        debugPrint('[CallService] Camera unavailable, trying audio-only fallback: $e');
        try {
          _localStream = await _getUserMedia(CallType.audio);
          _isCameraOff = true;
          statusHint.value = 'Camera busy/unavailable • Audio connected';
        } catch (audioErr) {
          debugPrint('[CallService] Audio unavailable too, falling back to listen-only: $audioErr');
          _localStream = null;
          _isCameraOff = true;
          _isMuted = true;
          statusHint.value = 'Microphone unavailable • Receive-only mode';
        }
      } else {
        debugPrint('[CallService] Audio unavailable, falling back to listen-only: $e');
        _localStream = null;
        _isMuted = true;
        statusHint.value = 'Microphone unavailable • Receive-only mode';
      }
    }

    _localStream ??= await createLocalMediaStream(
      'local_${activeCall.value?.sessionId ?? DateTime.now().millisecondsSinceEpoch}',
    );
    _bindRendererStream(localRenderer, _localStream, muted: true);
    onLocalStream?.call(_localStream!);
  }

  Future<void> _attachOffererTransceivers() async {
    if (_peerConnection == null) return;
    final stream = _localStream;
    final audioTrack = stream?.getAudioTracks().firstOrNull;
    final videoTrack =
        (activeCall.value?.callType == CallType.video && !_isCameraOff)
            ? stream?.getVideoTracks().firstOrNull
            : null;

    if (audioTrack != null && stream != null) {
      _audioSender = await _peerConnection!.addTrack(audioTrack, stream);
    } else {
      final t = await _peerConnection!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeAudio,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendRecv,
          streams: stream != null ? [stream] : null,
        ),
      );
      _audioSender = t.sender;
    }

    if (videoTrack != null && stream != null) {
      _videoSender = await _peerConnection!.addTrack(videoTrack, stream);
    } else {
      final t = await _peerConnection!.addTransceiver(
        kind: RTCRtpMediaType.RTCRtpMediaTypeVideo,
        init: RTCRtpTransceiverInit(
          direction: TransceiverDirection.SendRecv,
          streams: stream != null ? [stream] : null,
        ),
      );
      _videoSender = t.sender;
    }
  }

  Future<void> _bindCalleeTransceivers() async {
    if (_peerConnection == null) return;
    final localAudio = _localStream?.getAudioTracks().firstOrNull;
    final localVideo = _isScreenSharing
        ? _screenStream?.getVideoTracks().firstOrNull
        : (!_isCameraOff ? _localStream?.getVideoTracks().firstOrNull : null);

    final transceivers = await _peerConnection!.getTransceivers();
    for (final t in transceivers) {
      if (t.stoped) continue;
      final kind = t.receiver.track?.kind ?? t.sender.track?.kind;
      if (kind == 'audio' && _audioSender == null) {
        _audioSender = t.sender;
        await t.setDirection(TransceiverDirection.SendRecv);
        if (localAudio != null) {
          await t.sender.replaceTrack(localAudio);
        }
      } else if (kind == 'video' && _videoSender == null) {
        _videoSender = t.sender;
        await t.setDirection(TransceiverDirection.SendRecv);
        if (localVideo != null) {
          await t.sender.replaceTrack(localVideo);
        }
      }
    }

    if (_audioSender == null && localAudio != null && _localStream != null) {
      _audioSender = await _peerConnection!.addTrack(localAudio, _localStream!);
    }
    if (_videoSender == null && localVideo != null && _localStream != null) {
      _videoSender = await _peerConnection!.addTrack(localVideo, _localStream!);
    }
  }

  Future<void> _syncSendersToTransceivers() async {
    if (_peerConnection == null) return;
    final localAudio = _localStream?.getAudioTracks().firstOrNull;
    final localVideo = _isScreenSharing
        ? _screenStream?.getVideoTracks().firstOrNull
        : (!_isCameraOff ? _localStream?.getVideoTracks().firstOrNull : null);
    final transceivers = await _peerConnection!.getTransceivers();
    for (final t in transceivers) {
      if (t.stoped) continue;
      final kind = t.receiver.track?.kind ?? t.sender.track?.kind;
      if (kind == 'audio' && _audioSender == null) {
        _audioSender = t.sender;
        await t.setDirection(TransceiverDirection.SendRecv);
        if (localAudio != null && t.sender.track == null) {
          await t.sender.replaceTrack(localAudio);
        }
      } else if (kind == 'video' && _videoSender == null) {
        _videoSender = t.sender;
        await t.setDirection(TransceiverDirection.SendRecv);
        if (localVideo != null && t.sender.track == null) {
          await t.sender.replaceTrack(localVideo);
        }
      }
    }
  }

  void _startIceWatchdog(String sessionId) {
    _iceWatchdogTimer?.cancel();
    _iceWatchdogTimer = Timer(const Duration(seconds: 6), () async {
      final call = activeCall.value;
      if (_disposed || call == null || call.sessionId != sessionId) return;
      if (call.state == CallState.active) return;
      await _fetchAndAddBufferedIceCandidates(sessionId);
      if (call.isOutgoing && !_iceRestartAttempted) {
        _scheduleIceRestart(sessionId, immediate: true);
      }
    });
  }

  void _scheduleIceRestart(String sessionId, {bool immediate = false}) {
    if (_iceRestartAttempted || activeCall.value?.sessionId != sessionId) return;
    Future.delayed(Duration(milliseconds: immediate ? 200 : 2500), () async {
      final call = activeCall.value;
      if (_disposed || _peerConnection == null || call == null || call.sessionId != sessionId) {
        return;
      }
      final iceState = await _peerConnection!.getIceConnectionState();
      if (iceState == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          iceState == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        return;
      }
      if (!call.isOutgoing || _iceRestartAttempted) return;
      _iceRestartAttempted = true;
      debugPrint('[CallService] Attempting WebRTC ICE restart for $sessionId');
      statusHint.value = 'Re-establishing media connection...';
      _notifyCallChanged();
      await _renegotiatePeer(iceRestart: true);
    });
  }

  Future<void> _fetchAndAddBufferedIceCandidates(String sessionId) async {
    if (_peerConnection == null || sessionId.isEmpty) return;
    try {
      final headers = await _buildAuthHeaders();
      if (!headers.containsKey('Authorization')) return;
      final resp = await http
          .get(Uri.parse('$_fastApiBaseUrl/api/calls/$sessionId/candidates'), headers: headers)
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode != 200) return;
      final body = jsonDecode(resp.body);
      final list = (body is Map) ? body['candidates'] : null;
      if (list is! List) return;
      for (final item in list) {
        if (item is! Map) continue;
        final cmap = item['candidate'];
        if (cmap is! Map) continue;
        final candStr = (cmap['candidate'] ?? '').toString();
        if (candStr.isEmpty || _seenIceKeys.contains(candStr)) continue;
        _seenIceKeys.add(candStr);
        final candidate = RTCIceCandidate(
          candStr,
          cmap['sdpMid'] as String?,
          cmap['sdpMLineIndex'] as int?,
        );
        final remoteDesc = await _peerConnection!.getRemoteDescription();
        if (remoteDesc == null) {
          _pendingIceCandidates.add(candidate);
        } else {
          try {
            await _peerConnection!.addCandidate(candidate);
          } catch (_) {}
        }
      }
    } catch (_) {}
  }

  Future<MediaStream> _getUserMedia(CallType callType) async {
    final constraints = <String, dynamic>{
      'audio': {
        'echoCancellation': true,
        'noiseSuppression': true,
        'autoGainControl': true,
      },
      'video': callType == CallType.video
          ? {
              'facingMode': 'user',
              'width': {'ideal': 1280},
              'height': {'ideal': 720},
            }
          : false,
    };
    return await navigator.mediaDevices.getUserMedia(constraints);
  }

  Future<void> _flushPendingIceCandidates() async {
    if (_peerConnection == null) return;
    for (final candidate in _pendingIceCandidates) {
      try {
        await _peerConnection!.addCandidate(candidate);
      } catch (_) {}
    }
    _pendingIceCandidates.clear();
  }

  Future<void> _endCallLocally() async {
    if (_isEndingLocally) return;
    _isEndingLocally = true;
    try {
      _ringTimeoutTimer?.cancel();
      _ringTimeoutTimer = null;
      _iceWatchdogTimer?.cancel();
      _iceWatchdogTimer = null;
      _stopAllTones();

      _makingOffer = false;
      _isSettingRemoteAnswerPending = false;
      _ignoreOffer = false;
      _needsRenegotiate = false;
      _renegotiating = false;
      _iceRestartAttempted = false;
      _seenIceKeys.clear();

      final sid = activeCall.value?.sessionId;
      if (sid != null) {
        _sessionPeers.remove(sid);
      }

      try {
        await _peerConnection?.close();
      } catch (_) {}
      _peerConnection = null;
      _audioSender = null;
      _videoSender = null;

      _localStream?.getTracks().forEach((t) => t.stop());
      _localStream = null;

      _remoteStream?.getTracks().forEach((t) => t.stop());
      _remoteStream = null;

      _screenStream?.getTracks().forEach((t) => t.stop());
      _screenStream = null;

      _pendingIceCandidates.clear();
      _activeIceSessionId = null;
      _isScreenSharing = false;
      _isMuted = false;
      _isCameraOff = false;
      _callConnectedAt = null;
      statusHint.value = null;
      remoteMediaState.value = const RemoteMediaState();

      activeCall.value = null;
      onCallStateChanged?.call();
      debugPrint('[CallService] Call ended locally, hardware media released');
    } finally {
      _isEndingLocally = false;
    }
  }

  void _startRingtone(String callerName, {bool isVideo = false}) {
    if (!kIsWeb) return;
    try {
      startWebRingtone();
      setWebCallTabTitle('Incoming Call: $callerName');
      showWebCallNotification(callerName, isVideo: isVideo);
    } catch (e) {
      debugPrint('[CallService] Error starting ringtone: $e');
    }
  }

  void _startRingbackTone() {
    if (!kIsWeb) return;
    try {
      startWebRingbackTone();
    } catch (_) {}
  }

  void _stopRingbackTone() {
    if (!kIsWeb) return;
    try {
      stopWebRingbackTone();
    } catch (_) {}
  }

  void _stopAllTones() {
    if (!kIsWeb) return;
    try {
      stopWebRingtone();
      stopWebRingbackTone();
      setWebCallTabTitle(null);
    } catch (_) {}
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BACKEND API CALLS
  // ─────────────────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> _createCallSession({
    required String calleeId,
    required CallType callType,
    bool isGroup = false,
    String? groupId,
    List<String> groupMemberIds = const [],
  }) async {
    final headers = await _buildAuthHeaders();
    final resp = await http.post(
      Uri.parse('$_fastApiBaseUrl/api/calls/initiate'),
      headers: headers,
      body: jsonEncode({
        'callee_id': calleeId,
        'call_type': callType.name,
        'is_group': isGroup,
        if (groupId != null && groupId.isNotEmpty) 'group_id': groupId,
        if (groupMemberIds.isNotEmpty) 'group_member_ids': groupMemberIds,
      }),
    );
    if (resp.statusCode == 200) {
      return jsonDecode(resp.body) as Map<String, dynamic>;
    }
    throw Exception('Failed to initiate call session (${resp.statusCode}): ${resp.body}');
  }

  Future<void> _updateCallStatus(
    String sessionId,
    String status, {
    int? durationSeconds,
  }) async {
    final headers = await _buildAuthHeaders();
    await http.put(
      Uri.parse('$_fastApiBaseUrl/api/calls/$sessionId/status'),
      headers: headers,
      body: jsonEncode({
        'status': status,
        if (durationSeconds != null) 'duration_seconds': durationSeconds,
      }),
    );
  }

  Future<Map<String, dynamic>?> _fetchIceConfig() async {
    try {
      final headers = await _buildAuthHeaders();
      final resp = await http.get(
        Uri.parse('$_fastApiBaseUrl/api/calls/ice-config'),
        headers: headers,
      );
      if (resp.statusCode == 200) {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        return body['ice_config'] as Map<String, dynamic>?;
      }
    } catch (_) {}
    return null;
  }

  Future<String> _getCurrentUserName() async {
    final prefs = await SharedPreferences.getInstance();
    final name = prefs.getString('user_name');
    if (name != null && name.isNotEmpty) return name;
    final dataStr = prefs.getString('user_data') ??
        prefs.getString('platform_user_json') ??
        prefs.getString('shamiit_master_user');
    if (dataStr != null) {
      try {
        final map = jsonDecode(dataStr);
        if (map['full_name'] != null) return map['full_name'].toString();
      } catch (_) {}
    }
    return 'EduSHAMIIT User';
  }

  Future<String?> _getCurrentUserAvatar() async {
    final prefs = await SharedPreferences.getInstance();
    final dataStr = prefs.getString('user_data') ??
        prefs.getString('platform_user_json') ??
        prefs.getString('shamiit_master_user');
    if (dataStr != null) {
      try {
        final map = jsonDecode(dataStr);
        return map['avatar_url']?.toString();
      } catch (_) {}
    }
    return null;
  }
}
