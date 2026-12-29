// ignore_for_file: avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../config/app_config.dart';
import '../utils/js_helper.dart';

// ============================================================================
// CALL STATE ENUMS
// ============================================================================
enum CallState { idle, ringing, connecting, active, ended }

enum CallType { audio, video }

// ============================================================================
// ACTIVE CALL INFO
// ============================================================================
class ActiveCallInfo {
  final String sessionId;
  final String peerId;
  final String peerName;
  final String? peerAvatarUrl;
  final CallType callType;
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

// ============================================================================
// INCOMING CALL INFO
// ============================================================================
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
// CALL SERVICE — Unified WebRTC + FastAPI Multi-Worker WebSocket Signaling
// Works across Admin App, Partner App, and Master App without Supabase Realtime.
// ============================================================================
class CallService {
  CallService._();
  static final CallService instance = CallService._();

  // State notifiers for UI binding
  final ValueNotifier<ActiveCallInfo?> activeCall = ValueNotifier(null);
  final ValueNotifier<IncomingCallInfo?> incomingCall = ValueNotifier(null);

  // WebRTC objects
  RTCPeerConnection? _peerConnection;
  MediaStream? _localStream;
  MediaStream? _remoteStream;
  MediaStream? _screenStream;

  MediaStream? get localStream => _localStream;
  MediaStream? get remoteStream => _remoteStream;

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

  // Peer targets keyed by session_id so ICE/answer/hangup always route cleanly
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

  // Remote/local video renderers (managed externally by CallScreen)
  RTCVideoRenderer? remoteRenderer;
  RTCVideoRenderer? localRenderer;

  // Callbacks (set by CallScreen widget)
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

  final bool _isSpeakerOn = true;
  bool get isSpeakerOn => _isSpeakerOn;

  String _fastApiBaseUrl = AppConfig.baseUrl;
  String _currentUserId = '';

  String _channelName(String sessionId) => 'call_signal_$sessionId';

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
    _deferredInitTimer = Timer(const Duration(milliseconds: 250), () {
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
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _closeWebSocket();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // FASTAPI WEBSOCKET SIGNALING CONNECTION (/api/ws/calls)
  // ─────────────────────────────────────────────────────────────────────────
  Future<String> _resolveAuthToken() async {
    final prefs = await SharedPreferences.getInstance();
    return (prefs.getString('platform_auth_token') ??
            prefs.getString('shamiit_master_token') ??
            prefs.getString('auth_token')) ??
        '';
  }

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

      final wsUrl = AppConfig.callsWebSocketUrl(
        token: token,
        baseUrlOverride: _fastApiBaseUrl,
      );
      final channel = WebSocketChannel.connect(Uri.parse(wsUrl));
      _wsChannel = channel;

      // Attach stream listener synchronously BEFORE awaiting channel.ready so
      // browser WebSocket handshake errors are never uncaught Zone exceptions.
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
          break;
        case 'pong':
        case 'signal_ack':
          break;
        case 'call_offer':
          _onIncomingOfferSignal(payload);
          break;
        case 'call_answer':
          _onCallAnswer(payload);
          break;
        case 'ice_candidate':
          _onRemoteIceCandidate(payload);
          break;
        case 'call_hangup':
          _onRemoteHangup(payload);
          break;
        case 'call_rejected':
          _onCallRejected(payload);
          break;
      }
    } catch (e) {
      debugPrint('[CallService] Error handling WS signaling frame: $e');
    }
  }

  void _onIncomingOfferSignal(Map<String, dynamic> payload) {
    if (activeCall.value != null) {
      final callerId = (payload['caller_id'] ?? payload['sender_id'] ?? '').toString();
      final sessionId = (payload['session_id'] ?? '').toString();
      if (callerId.isNotEmpty) {
        _sendSignal({
          'type': 'call_rejected',
          'session_id': sessionId,
          'callee_id': _currentUserId,
          'caller_id': callerId,
          'to': [callerId],
        });
      }
      return;
    }
    _handleIncomingOffer(payload);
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

    // Best-effort WS reconnect + immediate HTTP POST relay fallback
    unawaited(_ensureSignalingConnected());
    try {
      final token = await _resolveAuthToken();
      if (token.isEmpty) return;
      await http.post(
        Uri.parse('$_fastApiBaseUrl/api/calls/signal'),
        headers: {
          'Authorization': 'Bearer $token',
          'Content-Type': 'application/json',
        },
        body: jsonEncode(enriched),
      );
    } catch (e) {
      debugPrint('[CallService] HTTP signal relay fallback error: $e');
    }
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
            'Camera/Microphone access is blocked because this page is not served over a secure connection (HTTPS or localhost).\n\nTo allow calls on this device:\n1. Open chrome://flags/#unsafely-treat-insecure-origin-as-secure in Chrome.\n2. Enable the flag and add the current website URL to the list.\n3. Relaunch your browser.');
      }

      // Ensure our signaling socket is ready before placing offer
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

      // 2. Create active call info
      activeCall.value = ActiveCallInfo(
        sessionId: sessionId,
        peerId: calleeId,
        peerName: isGroup ? (groupName ?? calleeName) : calleeName,
        peerAvatarUrl: calleeAvatarUrl,
        callType: callType,
        isOutgoing: true,
        state: CallState.ringing,
      );

      // 3. Capture local media (Camera & Mic or Mic only)
      _localStream = await _getUserMedia(callType);
      onLocalStream?.call(_localStream!);

      // 4. Create PeerConnection
      await _createPeerConnection();

      // 5. Add local tracks
      for (final track in _localStream!.getTracks()) {
        await _peerConnection!.addTrack(track, _localStream!);
      }

      // 6. Create and transmit SDP offer over /api/ws/calls (+ HTTP fallback)
      final offer = await _peerConnection!.createOffer();
      await _peerConnection!.setLocalDescription(offer);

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

      onCallStateChanged?.call();
      debugPrint('[CallService] Call offer sent to $calleeName (targets=$targetUserIds)');
    } catch (e) {
      debugPrint('[CallService] Error initiating call: $e');
      if (kIsWeb) {
        String errMsg = e.toString().replaceAll('Exception: ', '');
        if (errMsg.contains('navigator.mediaDevices') ||
            errMsg.contains('NotAllowedError') ||
            errMsg.contains('Permission')) {
          errMsg =
              'Camera/Microphone permission is required or blocked on insecure HTTP.\nUse HTTPS/localhost or grant browser Camera & Mic permissions.';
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
    _stopRingtone();
    incomingCall.value = null;

    try {
      if (kIsWeb && hasMediaDevices() == false) {
        throw Exception(
            'Camera/Microphone access is blocked because this page is not served over a secure connection (HTTPS or localhost).');
      }

      await _ensureSignalingConnected(timeout: const Duration(seconds: 3));

      // 1. Fetch fresh ICE config if available
      final iceConfig = await _fetchIceConfig();
      if (iceConfig != null) _iceConfig = iceConfig;

      // 2. Store target peers & set active call
      if (_activeIceSessionId != incoming.sessionId) {
        _pendingIceCandidates.clear();
        _activeIceSessionId = incoming.sessionId;
      }
      _sessionPeers[incoming.sessionId] = [incoming.callerId];
      activeCall.value = ActiveCallInfo(
        sessionId: incoming.sessionId,
        peerId: incoming.callerId,
        peerName: incoming.callerName,
        peerAvatarUrl: incoming.callerAvatarUrl,
        callType: incoming.callType,
        isOutgoing: false,
        state: CallState.connecting,
      );

      // 3. Capture local media
      _localStream = await _getUserMedia(incoming.callType);
      onLocalStream?.call(_localStream!);

      // 4. Create PeerConnection
      await _createPeerConnection();

      // 5. Add local tracks
      for (final track in _localStream!.getTracks()) {
        await _peerConnection!.addTrack(track, _localStream!);
      }

      // 6. Set remote description & flush buffered ICE candidates
      await _peerConnection!.setRemoteDescription(incoming.offer);
      await _flushPendingIceCandidates();

      // 7. Create and transmit SDP answer
      final answer = await _peerConnection!.createAnswer();
      await _peerConnection!.setLocalDescription(answer);

      await _sendSignal({
        'type': 'call_answer',
        'session_id': incoming.sessionId,
        'callee_id': _currentUserId,
        'caller_id': incoming.callerId,
        'to': [incoming.callerId],
        'sdp': answer.toMap(),
      });

      if (incoming.sessionId.isNotEmpty &&
          !incoming.sessionId.startsWith('call_') &&
          !incoming.sessionId.startsWith('incoming_')) {
        unawaited(_updateCallStatus(incoming.sessionId, 'answered').catchError((_) {}));
      }

      onCallStateChanged?.call();
      debugPrint('[CallService] Answer sent to ${incoming.callerName}');
    } catch (e) {
      debugPrint('[CallService] Error answering call: $e');
      if (kIsWeb) {
        String errMsg = e.toString().replaceAll('Exception: ', '');
        if (errMsg.contains('navigator.mediaDevices') ||
            errMsg.contains('NotAllowedError') ||
            errMsg.contains('Permission')) {
          errMsg =
              'Camera/Microphone permission is required or blocked on insecure HTTP.\nUse HTTPS/localhost or grant browser Camera & Mic permissions.';
        }
        jsAlert(errMsg);
      }
      await _endCallLocally();
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // REJECT INCOMING CALL
  // ─────────────────────────────────────────────────────────────────────────
  void rejectIncomingCall() {
    _stopRingtone();
    final incoming = incomingCall.value;
    if (incoming == null) return;

    _sendSignal({
      'type': 'call_rejected',
      'session_id': incoming.sessionId,
      'callee_id': _currentUserId,
      'caller_id': incoming.callerId,
      'to': [incoming.callerId],
    });

    if (incoming.sessionId.isNotEmpty) {
      _updateCallStatus(incoming.sessionId, 'rejected').catchError((e) {
        debugPrint('[CallService] Error updating call status to rejected: $e');
      });
    }

    incomingCall.value = null;
    _endCallLocally();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // HANG UP
  // ─────────────────────────────────────────────────────────────────────────
  Future<void> hangUp() async {
    final call = activeCall.value;
    if (call == null) return;

    final targets = _sessionPeers[call.sessionId] ??
        (call.peerId.isNotEmpty ? [call.peerId] : const <String>[]);

    await _sendSignal({
      'type': 'call_hangup',
      'session_id': call.sessionId,
      'sender_id': _currentUserId,
      'to': targets,
    });

    if (!call.sessionId.startsWith('call_') && !call.sessionId.startsWith('incoming_')) {
      try {
        await _updateCallStatus(call.sessionId, 'ended');
      } catch (e) {
        debugPrint('[CallService] Error updating call status: $e');
      }
    }

    await _endCallLocally();
  }

  // ─────────────────────────────────────────────────────────────────────────
  // MEDIA CONTROLS
  // ─────────────────────────────────────────────────────────────────────────
  void toggleMute() {
    if (_localStream == null) return;
    _isMuted = !_isMuted;
    for (final track in _localStream!.getAudioTracks()) {
      track.enabled = !_isMuted;
    }
    onCallStateChanged?.call();
  }

  Future<void> toggleCamera() async {
    if (_localStream == null) return;
    _isCameraOff = !_isCameraOff;

    if (_isCameraOff) {
      for (final track in _localStream!.getVideoTracks()) {
        try {
          track.enabled = false;
          await track.stop();
        } catch (e) {
          debugPrint('[CallService] Error stopping camera track: $e');
        }
        _localStream!.removeTrack(track);
      }
    } else {
      if (_isScreenSharing) {
        await stopScreenShare();
      }

      try {
        final constraints = <String, dynamic>{
          'audio': false,
          'video': {
            'facingMode': 'user',
            'width': {'ideal': 1280},
            'height': {'ideal': 720},
          },
        };
        final newStream = await navigator.mediaDevices.getUserMedia(constraints);
        final videoTrack = newStream.getVideoTracks().firstOrNull;

        if (videoTrack != null) {
          await _localStream!.addTrack(videoTrack);

          if (_peerConnection != null) {
            final senders = await _peerConnection!.getSenders();
            for (final sender in senders) {
              if (sender.track?.kind == 'video') {
                await sender.replaceTrack(videoTrack);
              }
            }
          }
        }
      } catch (e) {
        debugPrint('[CallService] Error re-enabling camera: $e');
        _isCameraOff = true;
      }
    }

    onCallStateChanged?.call();
  }

  Future<void> switchCamera() async {
    if (_localStream == null) return;
    for (final track in _localStream!.getVideoTracks()) {
      await Helper.switchCamera(track);
    }
  }

  Future<void> startScreenShare() async {
    if (_isScreenSharing) return;
    try {
      _screenStream = await navigator.mediaDevices.getDisplayMedia({
        'video': true,
        'audio': false,
      });

      if (_peerConnection != null && _screenStream != null) {
        final videoTrack = _screenStream!.getVideoTracks().first;
        final senders = await _peerConnection!.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            await sender.replaceTrack(videoTrack);
            break;
          }
        }
      }

      _isScreenSharing = true;
      onScreenShareChanged?.call(true);
      onCallStateChanged?.call();
      debugPrint('[CallService] Screen sharing started');
    } catch (e) {
      debugPrint('[CallService] Screen share error: $e');
    }
  }

  Future<void> stopScreenShare() async {
    if (!_isScreenSharing || _localStream == null) return;
    try {
      _screenStream?.getTracks().forEach((t) => t.stop());
      _screenStream = null;

      final videoTrack = _localStream!.getVideoTracks().firstOrNull;
      if (videoTrack != null && _peerConnection != null) {
        final senders = await _peerConnection!.getSenders();
        for (final sender in senders) {
          if (sender.track?.kind == 'video') {
            await sender.replaceTrack(videoTrack);
            break;
          }
        }
      }
      _isScreenSharing = false;
      onScreenShareChanged?.call(false);
      onCallStateChanged?.call();
    } catch (e) {
      debugPrint('[CallService] Stop screen share error: $e');
    }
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

      incomingCall.value = IncomingCallInfo(
        sessionId: sessionId,
        callerId: callerId,
        callerName: payload['caller_name'] as String? ?? 'EduSHAMIIT User',
        callerAvatarUrl: payload['caller_avatar'] as String?,
        callType: callType,
        channelName: channelName,
        offer: offer,
        isGroup: isGroup,
        groupName: groupName,
        groupMemberIds: groupMembers,
      );
      debugPrint('[CallService] Incoming call notification from ${payload['caller_name']}');

      _startRingtone();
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
      await _peerConnection!.setRemoteDescription(answer);
      await _flushPendingIceCandidates();

      if (!callInfo.sessionId.startsWith('call_') && !callInfo.sessionId.startsWith('incoming_')) {
        unawaited(_updateCallStatus(callInfo.sessionId, 'answered').catchError((_) {}));
      }

      if (activeCall.value != null) {
        activeCall.value!.state = CallState.active;
        onCallStateChanged?.call();
      }
      debugPrint('[CallService] Call answered successfully. WebRTC connected!');
    } catch (e) {
      debugPrint('[CallService] Error setting remote answer: $e');
    }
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
    final activeSid = activeCall.value?.sessionId ?? incomingCall.value?.sessionId ?? '';
    if (sid.isNotEmpty && activeSid.isNotEmpty && sid != activeSid) return;
    debugPrint('[CallService] _onRemoteHangup received');
    incomingCall.value = null;
    _endCallLocally();
  }

  void _onCallRejected(Map<String, dynamic> payload) {
    final sid = (payload['session_id'] ?? '').toString();
    final activeSid = activeCall.value?.sessionId ?? incomingCall.value?.sessionId ?? '';
    if (sid.isNotEmpty && activeSid.isNotEmpty && sid != activeSid) return;
    debugPrint('[CallService] _onCallRejected received');
    incomingCall.value = null;
    activeCall.value?.state = CallState.ended;
    onCallStateChanged?.call();
    _endCallLocally();
  }

  Future<void> _createPeerConnection() async {
    _peerConnection = await createPeerConnection(_iceConfig);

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

    _peerConnection!.onIceConnectionState = (RTCIceConnectionState state) {
      debugPrint('[CallService] ICE connection state: $state');
      if (state == RTCIceConnectionState.RTCIceConnectionStateConnected ||
          state == RTCIceConnectionState.RTCIceConnectionStateCompleted) {
        if (activeCall.value != null) {
          activeCall.value!.state = CallState.active;
          onCallStateChanged?.call();
        }
      } else if (state == RTCIceConnectionState.RTCIceConnectionStateFailed ||
          state == RTCIceConnectionState.RTCIceConnectionStateClosed) {
        _endCallLocally();
      }
    };

    _peerConnection!.onTrack = (RTCTrackEvent event) {
      if (event.streams.isNotEmpty) {
        _remoteStream = event.streams[0];
        onRemoteStream?.call(_remoteStream!);
        debugPrint('[CallService] Remote audio/video stream received');
      }
    };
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
      _stopRingtone();
      final sid = activeCall.value?.sessionId;
      if (sid != null) {
        _sessionPeers.remove(sid);
      }

      try {
        await _peerConnection?.close();
      } catch (_) {}
      _peerConnection = null;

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

      activeCall.value = null;
      onCallStateChanged?.call();
      debugPrint('[CallService] Call ended locally, hardware media released');
    } finally {
      _isEndingLocally = false;
    }
  }

  void _startRingtone() {
    if (!kIsWeb) return;
    try {
      startWebRingtone();
    } catch (e) {
      debugPrint('[CallService] Error playing synthesized ringtone: $e');
    }
  }

  void _stopRingtone() {
    if (!kIsWeb) return;
    try {
      stopWebRingtone();
    } catch (e) {
      debugPrint('[CallService] Error stopping synthesized ringtone: $e');
    }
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
    final token = await _resolveAuthToken();
    final resp = await http.post(
      Uri.parse('$_fastApiBaseUrl/api/calls/initiate'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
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

  Future<void> _updateCallStatus(String sessionId, String status) async {
    final token = await _resolveAuthToken();
    await http.put(
      Uri.parse('$_fastApiBaseUrl/api/calls/$sessionId/status'),
      headers: {
        'Authorization': 'Bearer $token',
        'Content-Type': 'application/json',
      },
      body: jsonEncode({'status': status}),
    );
  }

  Future<Map<String, dynamic>?> _fetchIceConfig() async {
    try {
      final token = await _resolveAuthToken();
      final resp = await http.get(
        Uri.parse('$_fastApiBaseUrl/api/calls/ice-config'),
        headers: {'Authorization': 'Bearer $token'},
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
    final dataStr = prefs.getString('user_data') ?? prefs.getString('platform_user_json');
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
    final dataStr = prefs.getString('user_data') ?? prefs.getString('platform_user_json');
    if (dataStr != null) {
      try {
        final map = jsonDecode(dataStr);
        return map['avatar_url']?.toString();
      } catch (_) {}
    }
    return null;
  }
}
