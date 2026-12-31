import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:livekit_client/livekit_client.dart';
import 'package:uuid/uuid.dart';
import 'package:web_socket_channel/web_socket_channel.dart';
import '../../../config/app_config.dart';
import '../../../services/api_service.dart';
import '../../../services/screen_share_service.dart';
import '../../../utils/js_helper.dart';
import '../../../utils/date_formatter.dart';
import '../../../utils/page_visibility_service.dart';

/// Class representing a chat message in the live meeting room
class LiveRoomChatMessage {
  final String id;
  final String senderId;
  final String senderName;
  final String senderRole;
  final String text;
  final DateTime time;

  LiveRoomChatMessage({
    required this.id,
    required this.senderId,
    required this.senderName,
    required this.senderRole,
    required this.text,
    required this.time,
  });

  factory LiveRoomChatMessage.fromJson(Map<String, dynamic> json) {
    final rawTime = json['time'] ?? json['created_at'];
    DateTime parsedTime = DateTime.now().toUtc();
    if (rawTime != null) {
      parsedTime = DateFormatter.parseUtc(rawTime) ?? DateTime.now().toUtc();
    }
    return LiveRoomChatMessage(
      id: (json['id'] ?? '').toString(),
      senderId: (json['sender_id'] ?? '').toString(),
      senderName: (json['sender_name'] ?? 'User').toString(),
      senderRole: (json['sender_role'] ?? 'student').toString(),
      text: (json['text'] ?? json['message'] ?? '').toString(),
      time: parsedTime,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'id': id,
      'sender_id': senderId,
      'sender_name': senderName,
      'sender_role': senderRole,
      'text': text,
      'time': time.toIso8601String(),
    };
  }
}

/// Participant track wrapper for video grid rendering
class LiveKitParticipantTrack {
  final String userId;
  final String name;
  final String role;
  final VideoTrack? videoTrack;
  final bool isLocal;
  final bool isMicMuted;
  final bool isCamOff;
  final bool isHandRaised;
  final bool isScreenShare;
  final bool isSpeaking;

  LiveKitParticipantTrack({
    required this.userId,
    required this.name,
    required this.role,
    this.videoTrack,
    required this.isLocal,
    required this.isMicMuted,
    required this.isCamOff,
    required this.isHandRaised,
    this.isScreenShare = false,
    this.isSpeaking = false,
  });
}

/// Service to manage LiveKit room lifecycle, media controls, and real-time signaling
class InAppLiveRoomService extends ChangeNotifier {
  String liveClassId;
  String currentUserId;
  String currentUserName;
  String currentUserRole; // 'student', 'teacher', 'admin'

  Room? _room;
  bool get isConnected => _room != null;
  bool get isSfuConnected => _room != null && _room!.connectionState == ConnectionState.connected;
  Future<void> broadcastData(Map<String, dynamic> data) async => _broadcastData(data);
  bool _isScreenSharing = false;
  bool _isMicMuted = true;
  bool _isCamOff = true;
  bool _isRecording = false;
  bool _isHost = false;
  bool _isCoHost = false;
  bool _canRecord = false;
  String _recordingStartedBy = '';
  bool _isInitializing = false;
  Completer<void>? _connectCompleter;
  String _initializedRoomKey = '';
  String? _prefetchedToken;
  String? _prefetchedSfuUrl;
  List<dynamic> _iceServers = [];
  Timer? _wsReconnectTimer;
  bool _micToggleBusy = false;
  bool _isWhiteboardShared = false;
  bool get isWhiteboardShared => _isWhiteboardShared;
  bool get isHost => _isHost;
  bool get isCoHost => _isCoHost;
  bool get canRecord =>
      _canRecord ||
      _isHost ||
      _isCoHost ||
      const {'host', 'co_host', 'co-host', 'cohost'}.contains(currentUserRole.toLowerCase());
  String get recordingStartedBy => _recordingStartedBy;
  bool get isInitializing => _isInitializing;

  int? _measuredRttMs;
  double? _measuredPacketLossPct;
  final Map<String, EventsListener<TrackEvent>> _trackStatsListeners = {};
  String? _activeBreakoutRoomId;
  String? get activeBreakoutRoomId => _activeBreakoutRoomId;
  String? _selectedAudioInputId;
  String? _selectedVideoInputId;
  String? _selectedAudioOutputId;

  void _attachTrackStatsListener(Track? track, String key) {
    if (track == null || _trackStatsListeners.containsKey(key)) return;
    final l = track.createListener();
    l.on<AudioSenderStatsEvent>((e) {
      final rttSec = e.stats.roundTripTime;
      if (rttSec != null && rttSec >= 0) {
        _measuredRttMs = (rttSec * 1000).round().clamp(1, 5000);
      }
      final sent = e.stats.packetsSent ?? 0;
      final lost = e.stats.packetsLost ?? 0;
      if (sent > 0) {
        _measuredPacketLossPct = ((lost / sent) * 100.0).clamp(0.0, 100.0);
      }
    });
    l.on<VideoSenderStatsEvent>((e) {
      for (final s in e.stats.values) {
        final rttSec = s.roundTripTime;
        if (rttSec != null && rttSec >= 0) {
          _measuredRttMs = (rttSec * 1000).round().clamp(1, 5000);
        }
        final sent = s.packetsSent ?? 0;
        final lost = s.packetsLost ?? 0;
        if (sent > 0) {
          _measuredPacketLossPct = ((lost / sent) * 100.0).clamp(0.0, 100.0);
        }
        break;
      }
    });
    l.on<AudioReceiverStatsEvent>((e) {
      final recvd = e.stats.packetsReceived ?? 0;
      final lost = e.stats.packetsLost ?? 0;
      if (recvd + lost > 0) {
        _measuredPacketLossPct = ((lost / (recvd + lost)) * 100.0).clamp(0.0, 100.0);
      }
    });
    _trackStatsListeners[key] = l;
  }

  void _disposeTrackStatsListeners() {
    for (final l in _trackStatsListeners.values) {
      try {
        l.dispose();
      } catch (_) {}
    }
    _trackStatsListeners.clear();
    _measuredRttMs = null;
    _measuredPacketLossPct = null;
  }

  Future<bool> switchHardwareDevices({
    String? audioInputId,
    String? videoInputId,
    String? audioOutputId,
  }) async {
    _selectedAudioInputId = audioInputId ?? _selectedAudioInputId;
    _selectedVideoInputId = videoInputId ?? _selectedVideoInputId;
    _selectedAudioOutputId = audioOutputId ?? _selectedAudioOutputId;
    if (_room == null || _room!.connectionState != ConnectionState.connected) {
      return true;
    }
    try {
      final devices = await Hardware.instance.enumerateDevices();
      if (audioInputId != null) {
        final dev = devices.where((d) => d.kind == 'audioinput' && d.deviceId == audioInputId).firstOrNull;
        if (dev != null) await _room!.setAudioInputDevice(dev);
      }
      if (videoInputId != null) {
        final dev = devices.where((d) => d.kind == 'videoinput' && d.deviceId == videoInputId).firstOrNull;
        if (dev != null) await _room!.setVideoInputDevice(dev);
      }
      if (audioOutputId != null) {
        final dev = devices.where((d) => d.kind == 'audiooutput' && d.deviceId == audioOutputId).firstOrNull;
        if (dev != null) await _room!.setAudioOutputDevice(dev);
      }
      return true;
    } catch (e) {
      debugPrint('[LiveRoomService] switchHardwareDevices error: $e');
      return false;
    }
  }

  Future<bool> switchToBreakoutRoom(String breakoutRoomId) async {
    if (liveClassId.isEmpty) return false;
    try {
      final res = await ApiService().post(
        '/live-classes/sessions/$liveClassId/breakout/$breakoutRoomId/token',
        {},
      );
      if (res['success'] != true || (res['token']?.toString() ?? '').isEmpty) {
        return false;
      }
      final token = res['token'].toString();
      final sfuUrl = (res['livekit_url']?.toString().isNotEmpty == true)
          ? res['livekit_url'].toString()
          : (_prefetchedSfuUrl ?? '');
      _disposeTrackStatsListeners();
      await _room?.disconnect();
      _room = Room(
        roomOptions: const RoomOptions(
          adaptiveStream: true,
          dynacast: true,
          defaultAudioPublishOptions: AudioPublishOptions(dtx: true, name: 'microphone'),
          defaultVideoPublishOptions: VideoPublishOptions(simulcast: true, videoCodec: 'VP8'),
        ),
      );
      _room!.createListener().on<RoomEvent>(_handleRoomEvent);
      final iceServers = _buildIceServers(_iceServers);
      await _room!.connect(
        sfuUrl,
        token,
        connectOptions: ConnectOptions(
          autoSubscribe: true,
          rtcConfiguration: iceServers.isNotEmpty
              ? RTCConfiguration(iceServers: iceServers, iceCandidatePoolSize: 2)
              : const RTCConfiguration(),
        ),
      );
      _activeBreakoutRoomId = breakoutRoomId;
      if (!_isMicMuted) await _room!.localParticipant?.setMicrophoneEnabled(true);
      if (!_isCamOff) await _room!.localParticipant?.setCameraEnabled(true);
      _addSystemMessage('Joined breakout room');
      _safeNotify();
      _safeRoomUpdate();
      return true;
    } catch (e) {
      debugPrint('[LiveRoomService] switchToBreakoutRoom error: $e');
      return false;
    }
  }

  Future<void> returnToMainRoom() async {
    if (_activeBreakoutRoomId == null) return;
    _activeBreakoutRoomId = null;
    _initializedRoomKey = '';
    _disposeTrackStatsListeners();
    await _room?.disconnect();
    _room = null;
    await initializeRoom();
    _addSystemMessage('Returned to main meeting room');
    _safeNotify();
    _safeRoomUpdate();
  }

  Future<void> setWhiteboardShared(bool shared) async {
    _isWhiteboardShared = shared;
    final payload = {
      'type': 'whiteboard_share_changed',
      'isShared': shared,
      'userId': currentUserId,
      'userName': currentUserName,
    };
    await _broadcastData(payload);
    try {
      _wsChannel?.sink.add(json.encode(payload));
    } catch (_) {}
    _pollStreamController.add(payload);
    _safeNotify();
    _safeRoomUpdate();
  }

  void _syncLocalTrackStatesFromRoom() {
    final lp = _room?.localParticipant;
    if (lp == null) return;
    final hasActiveMic = lp.audioTrackPublications.any(
      (p) => p.source == TrackSource.microphone && p.track != null && !p.muted,
    );
    final hasActiveCam = lp.videoTrackPublications.any(
      (p) => p.source == TrackSource.camera && p.track != null && !p.muted,
    );
    final hasActiveScreen = lp.videoTrackPublications.any(
      (p) => p.source == TrackSource.screenShareVideo && p.track != null && !p.muted,
    );
    if (hasActiveMic) _isMicMuted = false;
    if (hasActiveCam) _isCamOff = false;
    if (hasActiveScreen) _isScreenSharing = true;
  }

  LocalAudioTrack? _localAudioTrack;
  LocalVideoTrack? _localCameraTrack;
  LocalVideoTrack? _localScreenShareTrack;

  LocalAudioTrack? get localAudioTrack => _localAudioTrack;
  LocalVideoTrack? get localCameraTrack => _localCameraTrack;
  LocalVideoTrack? get localScreenShareTrack => _localScreenShareTrack;

  bool _allowStudentMic = true;
  bool _allowStudentCam = true;
  bool _allowStudentShare = false;
  bool _allowChat = true;
  bool _allowReactions = true;

  bool get allowStudentMic => _allowStudentMic;
  bool get allowStudentCam => _allowStudentCam;
  bool get allowStudentShare => _allowStudentShare;
  bool get allowChat => _allowChat;
  bool get allowReactions => _allowReactions;

  final StreamController<Map<String, dynamic>> _pollStreamController = StreamController<Map<String, dynamic>>.broadcast();
  Stream<Map<String, dynamic>> get pollStream => _pollStreamController.stream;

  void updatePermissions({
    bool? allowStudentMic,
    bool? allowStudentCam,
    bool? allowStudentShare,
    bool? allowChat,
    bool? allowReactions,
  }) {
    if (allowStudentMic != null) _allowStudentMic = allowStudentMic;
    if (allowStudentCam != null) _allowStudentCam = allowStudentCam;
    if (allowStudentShare != null) _allowStudentShare = allowStudentShare;
    if (allowChat != null) _allowChat = allowChat;
    if (allowReactions != null) _allowReactions = allowReactions;

    final roleLower = currentUserRole.toLowerCase();
    final isStudent = roleLower != 'teacher' &&
        roleLower != 'host' &&
        roleLower != 'co-host' &&
        roleLower != 'co_host' &&
        roleLower != 'cohost' &&
        roleLower != 'super_admin' &&
        roleLower != 'admin' &&
        !_isHost &&
        !_isCoHost;

    if (isStudent) {
      if (!_allowStudentMic && !_isMicMuted) {
        _isMicMuted = true;
        try {
          _room?.localParticipant?.setMicrophoneEnabled(false);
        } catch (_) {}
        _addSystemMessage("Host has disabled microphone for students.");
      }
      if (!_allowStudentCam && !_isCamOff) {
        _isCamOff = true;
        try {
          _room?.localParticipant?.setCameraEnabled(false);
        } catch (_) {}
        _addSystemMessage("Host has disabled camera video for students.");
      }
      if (!_allowStudentShare && _isScreenSharing) {
        _isScreenSharing = false;
        try {
          _room?.localParticipant?.setScreenShareEnabled(false);
        } catch (_) {}
        _addSystemMessage("Screen sharing is restricted to host only.");
      }
    }
    _safeNotify();
    _safeRoomUpdate();
  }

  ConnectionQuality? _lastConnectionQuality;
  DateTime? _lastCongestionAlertTime;

  final List<LiveRoomChatMessage> _chatMessages = [];
  final Set<String> _raisedHands = {};
  final Map<String, String> _customRoles = {};
  Map<String, String> get customRoles => _customRoles;

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSub;
  String? _wsSessionId;

  bool get isBackendWsConnected => _wsChannel != null && _wsSessionId == liveClassId;

  Future<void> _applyParticipantControl(Map<String, dynamic> decoded) async {
    if (_isDisposed) return;
    final action = decoded['action'] as String?;
    final targetUserId = decoded['targetUserId'] as String?;
    final isMe = targetUserId == currentUserId || targetUserId == null || targetUserId == 'all';
    if (!isMe) return;

    if (action == 'camera_off' && !_isCamOff) {
      await setCameraOff(true);
      _addSystemMessage("The host has turned off camera video.");
      if (!_controlStreamController.isClosed) {
        _controlStreamController.add({'action': 'camera_disabled_by_host', 'message': 'The host has turned off your camera video.'});
      }
    } else if (action == 'camera_on') {
      if (!_controlStreamController.isClosed) {
        _controlStreamController.add({'action': 'camera_requested', 'message': 'The host requested you to turn on your camera.'});
      }
      _addSystemMessage("The host requested you to turn on your camera.");
    } else if (action == 'mute' && !_isMicMuted) {
      await setMicrophoneMuted(true);
      _addSystemMessage("The host has muted your microphone.");
      if (!_controlStreamController.isClosed) {
        _controlStreamController.add({'action': 'muted_by_host', 'message': 'The host has muted your microphone.'});
      }
    } else if (action == 'unmute') {
      if (!_controlStreamController.isClosed) {
        _controlStreamController.add({'action': 'unmute_requested', 'message': 'The host requested you to unmute your microphone.'});
      }
      _addSystemMessage("The host requested you to unmute your microphone.");
    }
    _safeNotify();
    _safeRoomUpdate();
  }

  Future<void> _connectBackendWs() async {
    if (_isDisposed || liveClassId.isEmpty) return;
    if (_wsSessionId == liveClassId && _wsChannel != null) return;
    await _closeBackendWs();
    _disposeTrackStatsListeners();
    _activeBreakoutRoomId = null;
    _wsReconnectTimer?.cancel();
    try {
      final base = AppConfig.apiBaseUrl;
      final wsBase = base.startsWith('https://')
          ? base.replaceFirst('https://', 'wss://')
          : base.replaceFirst('http://', 'ws://');
      final wsUri = Uri.parse('$wsBase/live-classes/$liveClassId/ws');
      _wsChannel = WebSocketChannel.connect(wsUri);
      _wsSessionId = liveClassId;
      _wsSub = _wsChannel!.stream.listen(
        (raw) {
          if (_isDisposed) return;
          try {
            final data = json.decode(raw.toString()) as Map<String, dynamic>;
            final type = data['type']?.toString();
            if (type == 'pong') {
              return;
            } else if (type == 'chat' && data['message'] is Map) {
              final msg = LiveRoomChatMessage.fromJson(
                Map<String, dynamic>.from(data['message'] as Map),
              );
              if (!_chatMessages.any((m) => m.id == msg.id)) {
                _chatMessages.add(msg);
                _safeNotify();
                _safeRoomUpdate();
              }
            } else if (type == 'participant_joined' || type == 'participant_left') {
              _pollStreamController.add(data);
              _safeNotify();
              _safeRoomUpdate();
            } else if (type == 'question.created' ||
                type == 'question.answered' ||
                type == 'question.upvoted' ||
                type == 'poll_launched' ||
                type == 'poll.launched' ||
                type == 'poll.updated' ||
                type == 'poll_vote' ||
                type == 'poll.vote' ||
                type == 'whiteboard.updated') {
              _pollStreamController.add(data);
              _safeNotify();
              _safeRoomUpdate();
            } else if (type == 'recording.status_changed') {
              final recStatus = (data['recording_status'] ?? '').toString().toUpperCase();
              final active = data['is_recording'] == true || recStatus == 'RECORDING' || recStatus == 'ACTIVE';
              final startedBy = (data['started_by'] ?? 'Host').toString();
              setIsRecording(
                active,
                startedBy: startedBy,
                startedById: data['started_by_id']?.toString(),
                emitEvent: true,
              );
            } else if (type == 'session_ended' ||
                type == 'class_ended' ||
                type == 'meeting.ended') {
              _dispatchSessionEnded(data['reason']?.toString() ?? 'ended_by_host');
            } else if (type == 'media_state_changed' || type == 'role_assigned' || type == 'session.host_reassigned') {
              final rUid = (data['userId'] ?? data['target_user_id'])?.toString();
              final rRole = (data['newRole'] ?? data['role'])?.toString();
              if (rUid != null && rRole != null) {
                _customRoles[rUid] = rRole;
                if (rUid == currentUserId) {
                  final rl = rRole.toLowerCase();
                  _isHost = rl == 'host';
                  _isCoHost = rl == 'co_host' || rl == 'co-host' || rl == 'cohost';
                  _canRecord = _isHost || _isCoHost;
                  currentUserRole = rl;
                }
              }
              _pollStreamController.add(data);
              _safeNotify();
              _safeRoomUpdate();
            } else if (type == 'participant_control') {
              unawaited(_applyParticipantControl(data));
            } else if (type == 'whiteboard_share_changed' || type == 'screen_share_changed') {
              if (type == 'whiteboard_share_changed') {
                _isWhiteboardShared = data['isShared'] == true;
              }
              _pollStreamController.add(data);
              _safeNotify();
              _safeRoomUpdate();
            } else if (type == 'reaction') {
              _reactionStreamController.add({
                'userId': data['userId'] ?? '',
                'emoji': data['emoji'] ?? '👍',
              });
            }
          } catch (_) {}
        },
        onError: (_) {
          _wsChannel = null;
          _wsSessionId = null;
          _scheduleWsReconnect();
        },
        onDone: () {
          _wsChannel = null;
          _wsSessionId = null;
          _scheduleWsReconnect();
        },
      );
    } catch (e) {
      debugPrint('[LiveRoomService] Backend WS connect notice: $e');
      _wsChannel = null;
      _wsSessionId = null;
      _scheduleWsReconnect();
    }
  }

  void _scheduleWsReconnect() {
    if (_isDisposed || _sessionEndDispatched || liveClassId.isEmpty) return;
    _wsReconnectTimer?.cancel();
    final delay = PageVisibilityService.instance.isVisible
        ? const Duration(seconds: 3)
        : const Duration(seconds: 15);
    _wsReconnectTimer = Timer(delay, () {
      if (!_isDisposed && !_sessionEndDispatched && liveClassId.isNotEmpty) {
        unawaited(_connectBackendWs());
      }
    });
  }

  Future<void> _closeBackendWs() async {
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    await _wsSub?.cancel();
    _wsSub = null;
    try {
      await _wsChannel?.sink.close();
    } catch (_) {}
    _wsChannel = null;
    _wsSessionId = null;
  }

  Future<void> _syncMediaStateToBackend({
    String? targetUserId,
    bool? isMicMuted,
    bool? isCamOff,
    String? action,
  }) async {
    if (_isDisposed || liveClassId.isEmpty) return;
    try {
      await ApiService().post('/live-classes/$liveClassId/media-state', {
        if (targetUserId != null) 'target_user_id': targetUserId,
        if (isMicMuted != null) 'is_mic_muted': isMicMuted,
        if (isCamOff != null) 'is_cam_off': isCamOff,
        if (action != null) 'action': action,
      });
    } catch (e) {
      debugPrint('[LiveRoomService] Media state sync notice: $e');
    }
  }

  bool _sessionEndDispatched = false;

  void _dispatchSessionEnded(String reason) {
    if (_isDisposed || _sessionEndDispatched) return;
    _sessionEndDispatched = true;
    _heartbeatTimer?.cancel();
    _addSystemMessage("Meeting ended by host");
    if (!_pollStreamController.isClosed) {
      _pollStreamController.add({
        'type': 'session_ended',
        'session_id': liveClassId,
        'reason': reason,
      });
    }
    _safeNotify();
    _safeRoomUpdate();
  }

  Future<void> _sendParticipantHeartbeat() async {
    if (_isDisposed || _sessionEndDispatched || liveClassId.isEmpty) return;
    try {
      final res = await ApiService().post('/live-classes/$liveClassId/heartbeat', {});
      if (res['session_ended'] == true) {
        _dispatchSessionEnded(res['status']?.toString() ?? 'ended_by_host');
      }
    } catch (e) {
      final msg = e.toString().toLowerCase();
      if (msg.contains('404') || msg.contains('410') || msg.contains('not found')) {
        _heartbeatTimer?.cancel();
      }
    }
  }

  Future<void> refreshChatHistory() async {
    if (_isDisposed || liveClassId.isEmpty) return;
    try {
      final chatResponse = await ApiService().get(
        '/live-classes/$liveClassId/chat',
        useCache: false,
      );
      final List chats = chatResponse['data']?['chats'] ?? [];
      final fetched = chats
          .whereType<Map>()
          .map((c) => LiveRoomChatMessage.fromJson(Map<String, dynamic>.from(c)))
          .toList();
      if (fetched.length != _chatMessages.length ||
          (fetched.isNotEmpty && _chatMessages.isNotEmpty && fetched.last.id != _chatMessages.last.id)) {
        _chatMessages
          ..clear()
          ..addAll(fetched);
        _safeNotify();
        _safeRoomUpdate();
      }
    } catch (_) {}
  }

  String? _spotlightUserId;
  String? get spotlightUserId => _spotlightUserId;

  Future<void> muteRemoteParticipant(String targetUserId, {bool isMuted = true}) async {
    final payload = {
      'type': 'participant_control',
      'action': isMuted ? 'mute' : 'unmute',
      'targetUserId': targetUserId,
    };
    await _broadcastData(payload);
    await _syncMediaStateToBackend(
      targetUserId: targetUserId,
      isMicMuted: isMuted,
      action: isMuted ? 'mute' : 'unmute',
    );
    // If local user is target
    final isLocal = targetUserId == currentUserId || targetUserId == 'all' || targetUserId.isEmpty;
    if (isLocal) {
      if (isMuted != _isMicMuted) {
        await toggleMic();
      }
    }
  }

  Future<void> cameraRemoteParticipant(String targetUserId, {bool turnOff = true}) async {
    final payload = {
      'type': 'participant_control',
      'action': turnOff ? 'camera_off' : 'camera_on',
      'targetUserId': targetUserId,
    };
    await _broadcastData(payload);
    await _syncMediaStateToBackend(
      targetUserId: targetUserId,
      isCamOff: turnOff,
      action: turnOff ? 'camera_off' : 'camera_on',
    );
    // If local user is target
    final isLocal = targetUserId == currentUserId || targetUserId == 'all' || targetUserId.isEmpty;
    if (isLocal) {
      if (turnOff != _isCamOff) {
        await toggleCamera();
      }
    }
  }

  Future<void> setSpotlight(String? targetUserId) async {
    _spotlightUserId = (_spotlightUserId == targetUserId) ? null : targetUserId;
    await _broadcastData({
      'type': 'participant_control',
      'action': 'spotlight',
      'targetUserId': _spotlightUserId,
    });
    _addSystemMessage(_spotlightUserId != null ? "Spotlight set on participant" : "Spotlight removed");
    _safeNotify();
    _safeRoomUpdate();
  }

  Future<void> removeRemoteParticipant(String targetUserId) async {
    await _broadcastData({
      'type': 'participant_control',
      'action': 'remove_participant',
      'targetUserId': targetUserId,
    });
  }

  Future<void> assignRole(String userId, String newRole) async {
    _customRoles[userId] = newRole;
    await _broadcastData({
      'type': 'role_assigned',
      'userId': userId,
      'newRole': newRole,
    });
    _safeNotify();
    _safeRoomUpdate();
  }

  final _reactionStreamController = StreamController<Map<String, dynamic>>.broadcast();
  final _controlStreamController = StreamController<Map<String, dynamic>>.broadcast();
  final _roomUpdateController = StreamController<void>.broadcast();

  Timer? _heartbeatTimer;

  bool get isScreenSharing => _isScreenSharing;
  bool get isMicMuted => _isMicMuted;
  bool get isCamOff => _isCamOff;
  bool get isRecording => _isRecording;
  void setIsRecording(
    bool val, {
    String? startedBy,
    String? startedById,
    bool emitEvent = false,
  }) {
    final changed = _isRecording != val ||
        (startedBy != null && startedBy.isNotEmpty && startedBy != _recordingStartedBy);
    _isRecording = val;
    if (startedBy != null && startedBy.isNotEmpty) {
      _recordingStartedBy = startedBy;
    } else if (!val) {
      _recordingStartedBy = '';
    }
    if (emitEvent && !_pollStreamController.isClosed) {
      _pollStreamController.add({
        'type': 'recording.status_changed',
        'recording_status': val ? 'RECORDING' : 'COMPLETED',
        'is_recording': val,
        if (_recordingStartedBy.isNotEmpty) 'started_by': _recordingStartedBy,
        if (startedById != null) 'started_by_id': startedById,
      });
    }
    if (changed) {
      _safeNotify();
      _safeRoomUpdate();
    }
  }
  List<LiveRoomChatMessage> get chatMessages => _chatMessages;
  Stream<Map<String, dynamic>> get onReactionReceived => _reactionStreamController.stream;
  Stream<Map<String, dynamic>> get onControlReceived => _controlStreamController.stream;
  Stream<void> get onRoomUpdate => _roomUpdateController.stream;
  Room? get room => _room;
  ConnectionQuality? get lastConnectionQuality => _lastConnectionQuality;
  DateTime? get lastCongestionAlertTime => _lastCongestionAlertTime;

  int get currentRttMs {
    if (!isSfuConnected) return 0;
    if (_measuredRttMs != null && _measuredRttMs! > 0) return _measuredRttMs!;
    final q = _lastConnectionQuality ?? _room?.localParticipant?.connectionQuality;
    if (q == ConnectionQuality.excellent) return 25;
    if (q == ConnectionQuality.good) return 80;
    if (q == ConnectionQuality.poor) return 220;
    return 0;
  }

  double get currentPacketLoss {
    if (!isSfuConnected) return 0.0;
    if (_measuredPacketLossPct != null) return _measuredPacketLossPct!;
    return 0.0;
  }

  String get connectionStatusLabel {
    if (_isInitializing) return 'Connecting';
    if (!isSfuConnected) return 'Signaling';
    final q = _lastConnectionQuality ?? _room?.localParticipant?.connectionQuality;
    if (q == ConnectionQuality.poor) return 'Poor';
    if (q == ConnectionQuality.good) return 'Good';
    return 'Excellent';
  }

  static InAppLiveRoomService? _lastInstance;
  static InAppLiveRoomService get instance => _lastInstance ??= InAppLiveRoomService();

  InAppLiveRoomService({
    this.liveClassId = '',
    this.currentUserId = '',
    this.currentUserName = 'User',
    this.currentUserRole = 'teacher',
  }) {
    _lastInstance = this;
    setupMediaStreamInterception();
  }

  void initRoomConfig({
    required String liveClassId,
    required String currentUserId,
    required String currentUserName,
    required String currentUserRole,
    String? prefetchedToken,
    String? prefetchedSfuUrl,
    List<dynamic>? iceServers,
    bool? isHost,
    bool? isCoHost,
    bool? canRecord,
    bool? isRecording,
    String? recordingStartedBy,
  }) {
    setupMediaStreamInterception();

    if (isHost != null) _isHost = isHost;
    if (isCoHost != null) _isCoHost = isCoHost;
    if (canRecord != null) _canRecord = canRecord;
    if (prefetchedToken != null && prefetchedToken.isNotEmpty) {
      _prefetchedToken = prefetchedToken;
    }
    if (prefetchedSfuUrl != null && prefetchedSfuUrl.isNotEmpty) {
      _prefetchedSfuUrl = prefetchedSfuUrl;
    }
    if (iceServers != null && iceServers.isNotEmpty) {
      _iceServers = iceServers;
    }
    if (isRecording != null) {
      _isRecording = isRecording;
    }
    if (recordingStartedBy != null && recordingStartedBy.isNotEmpty) {
      _recordingStartedBy = recordingStartedBy;
    }

    // If already initialized or connecting for this exact live class and user, preserve active media states & tracks!
    final isSameSession = this.liveClassId == liveClassId && this.currentUserId == currentUserId;
    if (isSameSession &&
        (_isInitializing ||
            _initializedRoomKey == liveClassId ||
            _room != null ||
            _localAudioTrack != null ||
            _localCameraTrack != null ||
            !_isMicMuted ||
            !_isCamOff)) {
      debugPrint('[InAppLiveRoomService] Already active for liveClassId: $liveClassId. Preserving microphone ($_isMicMuted) and camera ($_isCamOff).');
      this.currentUserName = currentUserName;
      this.currentUserRole = currentUserRole;
      _safeNotify();
      return;
    }

    this.liveClassId = liveClassId;
    this.currentUserId = currentUserId;
    this.currentUserName = currentUserName;
    this.currentUserRole = currentUserRole;
    _initializedRoomKey = '';
    _isMicMuted = true;
    _isCamOff = true;
    _isScreenSharing = false;
    _localAudioTrack?.mediaStreamTrack.stop();
    _localAudioTrack?.stop();
    _localAudioTrack?.dispose();
    _localAudioTrack = null;
    _localCameraTrack?.mediaStreamTrack.stop();
    _localCameraTrack?.stop();
    _localCameraTrack?.dispose();
    _localCameraTrack = null;
    _localScreenShareTrack?.mediaStreamTrack.stop();
    _localScreenShareTrack?.stop();
    _localScreenShareTrack?.dispose();
    _localScreenShareTrack = null;
    releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: true);
    _safeNotify();
  }

  List<LiveKitParticipantTrack> get participantTracks {
    final tracks = <LiveKitParticipantTrack>[];

    // 1. Add Local Participant
    final localPart = _room?.localParticipant;
    VideoTrack? localVideo;
    if (localPart != null) {
      final camPub = localPart.videoTrackPublications
          .where((p) => p.source == TrackSource.camera)
          .firstOrNull;
      localVideo = camPub?.track as VideoTrack?;
    }
    localVideo ??= _localCameraTrack;

    tracks.add(LiveKitParticipantTrack(
      userId: currentUserId,
      name: currentUserName,
      role: currentUserRole,
      videoTrack: !_isCamOff ? localVideo : null,
      isLocal: true,
      isMicMuted: _isMicMuted,
      isCamOff: _isCamOff,
      isHandRaised: _raisedHands.contains(currentUserId),
      isScreenShare: false,
      isSpeaking: !_isMicMuted,
    ));

    // Screen Share Track
    VideoTrack? screenVideo;
    if (localPart != null) {
      final screenPub = localPart.videoTrackPublications
          .where((p) => p.source == TrackSource.screenShareVideo)
          .firstOrNull;
      screenVideo = screenPub?.track as VideoTrack?;
    }
    screenVideo ??= _localScreenShareTrack;

    if (_isScreenSharing && screenVideo != null) {
      tracks.add(LiveKitParticipantTrack(
        userId: '${currentUserId}_screen',
        name: '$currentUserName\'s Screen',
        role: currentUserRole,
        videoTrack: screenVideo,
        isLocal: true,
        isMicMuted: true,
        isCamOff: false,
        isHandRaised: false,
        isScreenShare: true,
      ));
    }

    // 2. Add Remote Participants
    if (_room != null) {
      _room?.remoteParticipants.forEach((peerId, remotePart) {
        final assignedRole = _customRoles[peerId];
        final role = assignedRole ?? (remotePart.metadata?.trim().isNotEmpty == true ? remotePart.metadata!.trim() : 'Student');
        final name = remotePart.name.trim().isNotEmpty
            ? remotePart.name.trim()
            : (remotePart.identity.trim().isNotEmpty ? remotePart.identity.trim() : 'Participant');

        final camPub = remotePart.videoTrackPublications
            .where((p) => p.source == TrackSource.camera)
            .firstOrNull;
        final screenPub = remotePart.videoTrackPublications
            .where((p) => p.source == TrackSource.screenShareVideo)
            .firstOrNull;

        final video = camPub?.track as VideoTrack? ??
            remotePart.videoTrackPublications
                .where((p) => p.source != TrackSource.screenShareVideo)
                .firstOrNull
                ?.track as VideoTrack?;

        final micMuted = !(remotePart.audioTrackPublications.firstOrNull?.subscribed ?? false) ||
            (remotePart.audioTrackPublications.firstOrNull?.muted ?? true);
        final camOff = camPub == null || !camPub.subscribed || camPub.muted;

        tracks.add(LiveKitParticipantTrack(
          userId: peerId,
          name: name,
          role: role,
          videoTrack: video,
          isLocal: false,
          isMicMuted: micMuted,
          isCamOff: camOff,
          isHandRaised: _raisedHands.contains(peerId),
          isScreenShare: false,
          isSpeaking: remotePart.isSpeaking,
        ));

        if (screenPub != null && !screenPub.muted && screenPub.track is VideoTrack) {
          tracks.add(LiveKitParticipantTrack(
            userId: '${peerId}_screen',
            name: '$name\'s Screen',
            role: role,
            videoTrack: screenPub.track as VideoTrack?,
            isLocal: false,
            isMicMuted: true,
            isCamOff: false,
            isHandRaised: false,
            isScreenShare: true,
          ));
        }
      });
    }

    if (_spotlightUserId != null) {
      tracks.sort((a, b) {
        if (a.userId == _spotlightUserId) return -1;
        if (b.userId == _spotlightUserId) return 1;
        return 0;
      });
    }

    return tracks;
  }

  List<RTCIceServer> _buildIceServers(List<dynamic>? raw) {
    final out = <RTCIceServer>[];
    if (raw == null) return out;
    for (final item in raw) {
      if (item is! Map) continue;
      final urlsRaw = item['urls'];
      final urls = urlsRaw is List
          ? urlsRaw.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
          : (urlsRaw != null && urlsRaw.toString().isNotEmpty
              ? <String>[urlsRaw.toString()]
              : <String>[]);
      if (urls.isEmpty) continue;
      out.add(RTCIceServer(
        urls: urls,
        username: item['username']?.toString(),
        credential: item['credential']?.toString(),
      ));
    }
    return out;
  }

  Future<void> initializeRoom() async {
    if (liveClassId.isEmpty) return;
    if (_isInitializing && _connectCompleter != null) {
      return _connectCompleter!.future;
    }
    if (isSfuConnected && _initializedRoomKey == liveClassId) {
      return;
    }

    _isInitializing = true;
    final completer = Completer<void>();
    _connectCompleter = completer;
    final sessionIdSnapshot = liveClassId;
    _initializedRoomKey = sessionIdSnapshot;

    try {
      final apiService = ApiService();

      // Fetch Token from Backend only if not already provided by authorize-join
      String token = _prefetchedToken ?? '';
      String? rawSfuUrl = _prefetchedSfuUrl;
      if (token.isEmpty) {
        Map<String, dynamic> tokenResponse;
        if (currentUserRole == 'guest') {
          try {
            tokenResponse = await apiService.get(
              '/livekit/guest-token?request_id=${Uri.encodeComponent(sessionIdSnapshot)}'
            );
          } catch (_) {
            tokenResponse = await apiService.get(
              '/livekit/token?room=$sessionIdSnapshot&identity=$currentUserId&name=${Uri.encodeComponent(currentUserName)}'
            );
          }
        } else {
          tokenResponse = await apiService.get(
            '/livekit/token?room=$sessionIdSnapshot&identity=$currentUserId&name=${Uri.encodeComponent(currentUserName)}'
          );
        }
        token = tokenResponse['token']?.toString() ?? '';
        rawSfuUrl ??= tokenResponse['livekit_url']?.toString();
        if (tokenResponse['is_host'] == true) _isHost = true;
        if (tokenResponse['is_co_host'] == true) _isCoHost = true;
        if (tokenResponse['can_record'] == true) _canRecord = true;
        if (tokenResponse['ice_servers'] is List && _iceServers.isEmpty) {
          _iceServers = List<dynamic>.from(tokenResponse['ice_servers'] as List);
        }
        if (!_isRecording && tokenResponse['is_recording'] == true) {
          setIsRecording(true, emitEvent: true);
        }
      }
      if (_isDisposed) return;
      // Connect Backend WebSocket & Heartbeat immediately after session authorization
      unawaited(_connectBackendWs());
      unawaited(_sendParticipantHeartbeat());
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_isDisposed || _sessionEndDispatched || liveClassId.isEmpty) {
          _heartbeatTimer?.cancel();
          return;
        }
        if (isBackendWsConnected) {
          try {
            _wsChannel?.sink.add(json.encode({'type': 'ping'}));
          } catch (_) {
            _wsChannel = null;
            _wsSessionId = null;
            _scheduleWsReconnect();
          }
          return;
        }
        if (PageVisibilityService.instance.isVisible) {
          unawaited(_sendParticipantHeartbeat());
        }
      });
      final String sfuUrl = AppConfig.resolveSfuUrl(rawSfuUrl);
      final iceServers = _buildIceServers(_iceServers);

      debugPrint('[LiveKitService] Connecting to SFU: $sfuUrl for room: $sessionIdSnapshot');

      _sessionEndDispatched = false;
      _room?.disconnect().catchError((_) {});
      _room = Room(
        roomOptions: RoomOptions(
          defaultCameraCaptureOptions: const CameraCaptureOptions(
            cameraPosition: CameraPosition.front,
            params: VideoParametersPresets.h720_169,
          ),
          defaultVideoPublishOptions: VideoPublishOptions(
            videoCodec: 'vp8',
            degradationPreference: DegradationPreference.maintainResolution,
            videoEncoding: VideoEncoding(
              maxBitrate: (_isHost || _isCoHost || currentUserRole == 'teacher')
                  ? 3000 * 1000
                  : 1500 * 1000,
              maxFramerate: 30,
            ),
            simulcast: true,
          ),
          defaultAudioPublishOptions: const AudioPublishOptions(
            dtx: true,
          ),
          defaultAudioCaptureOptions: const AudioCaptureOptions(
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true,
          ),
          defaultScreenShareCaptureOptions: const ScreenShareCaptureOptions(
            params: VideoParametersPresets.screenShareH1080FPS30,
          ),
          adaptiveStream: true,
          dynacast: true,
        ),
      );

      final listener = _room!.createListener();
      listener.on<RoomEvent>((event) {
        _handleRoomEvent(event);
      });

      try {
        await _room!
            .connect(
              sfuUrl,
              token,
              connectOptions: ConnectOptions(
                autoSubscribe: true,
                rtcConfiguration: iceServers.isNotEmpty
                    ? RTCConfiguration(iceServers: iceServers, iceCandidatePoolSize: 2)
                    : const RTCConfiguration(),
              ),
            )
            .timeout(const Duration(seconds: 15));
        try {
          await _room?.startAudio();
        } catch (_) {}
      } catch (e) {
        debugPrint('[LiveKitService] WebRTC SFU Connect notice (interactive stage fallback): $e');
        _room = null;
      }

      // Preserve user's mic/cam/screen choices if toggled while connecting; publish onto connected SFU
      if (_room != null && _room!.connectionState == ConnectionState.connected) {
        if (!_isMicMuted) {
          try {
            if (_localAudioTrack != null) {
              await _localAudioTrack!.stop();
              await _localAudioTrack!.dispose();
              _localAudioTrack = null;
            }
            await _room!.localParticipant?.setMicrophoneEnabled(true);
          } catch (_) {}
        }
        if (!_isCamOff) {
          try {
            if (_localCameraTrack != null) {
              await _localCameraTrack!.stop();
              await _localCameraTrack!.dispose();
              _localCameraTrack = null;
            }
            await _room!.localParticipant?.setCameraEnabled(
              true,
              cameraCaptureOptions: const CameraCaptureOptions(
                cameraPosition: CameraPosition.front,
                params: VideoParametersPresets.h720_169,
              ),
            );
          } catch (_) {}
        }
        if (_isScreenSharing) {
          try {
            if (_localScreenShareTrack != null) {
              await _localScreenShareTrack!.stop();
              await _localScreenShareTrack!.dispose();
              _localScreenShareTrack = null;
            }
            await _room!.localParticipant?.setScreenShareEnabled(true);
          } catch (_) {}
        }
      }

      await refreshChatHistory();

      if (_isRecording) {
        _addSystemMessage("Recording in progress");
      }

      _safeNotify();
      _safeRoomUpdate();
    } catch (e) {
      debugPrint('[LiveKitService] Error connecting: $e');
      _room = null;
      _safeNotify();
      _safeRoomUpdate();
    } finally {
      _isInitializing = false;
      if (!completer.isCompleted) {
        completer.complete();
      }
      if (identical(_connectCompleter, completer)) {
        _connectCompleter = null;
      }
    }
  }

  Future<bool> toggleMic() async {
    if (_micToggleBusy) {
      return !_isMicMuted;
    }
    _micToggleBusy = true;
    final enable = _isMicMuted;
    try {
      if (enable) {
        bool sfuStarted = false;
        if (_room != null && _room!.connectionState == ConnectionState.connected) {
          try {
            if (_localAudioTrack != null) {
              await _localAudioTrack!.stop();
              await _localAudioTrack!.dispose();
              _localAudioTrack = null;
            }
            await _room!.localParticipant?.setMicrophoneEnabled(true);
            sfuStarted = _room!.localParticipant?.audioTrackPublications.any(
                  (p) => p.source == TrackSource.microphone && p.track != null && !p.muted,
                ) ==
                true;
          } catch (e) {
            debugPrint('[LiveKitService] SFU setMicrophoneEnabled(true) fallback notice: $e');
          }
        }
        if (!sfuStarted) {
          if (_localAudioTrack != null) {
            await _localAudioTrack!.stop();
            await _localAudioTrack!.dispose();
            _localAudioTrack = null;
          }
          _localAudioTrack = await LocalAudioTrack.create(
            const AudioCaptureOptions(
              echoCancellation: true,
              noiseSuppression: true,
              autoGainControl: true,
            ),
          );
          await _localAudioTrack!.start();
        }
        _isMicMuted = false;
      } else {
        try {
          if (_room != null && _room!.connectionState == ConnectionState.connected) {
            await _room?.localParticipant?.setMicrophoneEnabled(
              false,
              audioCaptureOptions: const AudioCaptureOptions(stopAudioCaptureOnMute: true),
            );
          }
        } catch (_) {}

        final localParticipant = _room?.localParticipant;
        if (localParticipant != null) {
          for (final pub in List.from(localParticipant.audioTrackPublications)) {
            if (pub.source == TrackSource.microphone) {
              try {
                await localParticipant.removePublishedTrack(pub.sid, notify: true);
              } catch (_) {}
              try {
                await pub.track?.mediaStreamTrack.stop();
                await pub.track?.stop();
                await pub.track?.dispose();
              } catch (_) {}
            }
          }
        }

        if (_localAudioTrack != null) {
          try {
            await _localAudioTrack!.mediaStreamTrack.stop();
            await _localAudioTrack!.stop();
            await _localAudioTrack!.dispose();
          } catch (_) {}
          _localAudioTrack = null;
        }
        releaseHardwareMediaTracks(releaseVideo: false, releaseAudio: true);
        _isMicMuted = true;
      }
      _safeNotify();
      _safeRoomUpdate();
      unawaited(_syncMediaStateToBackend(isMicMuted: _isMicMuted));
      return !_isMicMuted;
    } catch (e) {
      debugPrint('[LiveKitService] toggleMic error: $e');
      _isMicMuted = true;
      if (_localAudioTrack != null) {
        try {
          await _localAudioTrack!.mediaStreamTrack.stop();
          await _localAudioTrack!.stop();
          await _localAudioTrack!.dispose();
        } catch (_) {}
        _localAudioTrack = null;
      }
      releaseHardwareMediaTracks(releaseVideo: false, releaseAudio: true);
      _safeNotify();
      _safeRoomUpdate();
      rethrow;
    } finally {
      _micToggleBusy = false;
    }
  }

  Future<void> setMicrophoneMuted(bool muted) async {
    if (_isMicMuted == muted) return;
    await toggleMic();
  }

  Future<void> setCameraOff(bool off) async {
    if (_isCamOff == off) return;
    await toggleCamera();
  }

  Future<bool> toggleCamera() async {
    final enable = _isCamOff;
    try {
      if (enable) {
        // Turning ON Camera -> Access camera hardware
        bool sfuStarted = false;
        if (_room != null && _room!.connectionState == ConnectionState.connected) {
          try {
            await _room?.localParticipant?.setCameraEnabled(
              true,
              cameraCaptureOptions: const CameraCaptureOptions(
                cameraPosition: CameraPosition.front,
                params: VideoParametersPresets.h720_169,
              ),
            );
            sfuStarted = true;
          } catch (_) {}
        }
        if (!sfuStarted) {
          if (_localCameraTrack != null) {
            await _localCameraTrack!.mediaStreamTrack.stop();
            await _localCameraTrack!.stop();
            await _localCameraTrack!.dispose();
            _localCameraTrack = null;
          }
          _localCameraTrack = await LocalVideoTrack.createCameraTrack(
            const CameraCaptureOptions(
              cameraPosition: CameraPosition.front,
              params: VideoParametersPresets.h720_169,
            ),
          );
          await _localCameraTrack!.start();
        }
        _isCamOff = false;
      } else {
        // Turning OFF Camera -> Completely release camera sensor and webcam LED
        try {
          if (_room != null && _room!.connectionState == ConnectionState.connected) {
            await _room?.localParticipant?.setCameraEnabled(
              false,
              cameraCaptureOptions: const CameraCaptureOptions(stopCameraCaptureOnMute: true),
            );
          }
        } catch (_) {}

        final localParticipant = _room?.localParticipant;
        if (localParticipant != null) {
          for (final pub in List.from(localParticipant.videoTrackPublications)) {
            if (pub.source == TrackSource.camera) {
              try {
                await localParticipant.removePublishedTrack(pub.sid, notify: true);
              } catch (_) {}
              try {
                await pub.track?.mediaStreamTrack.stop();
                await pub.track?.stop();
                await pub.track?.dispose();
              } catch (_) {}
            }
          }
        }

        if (_localCameraTrack != null) {
          try {
            await _localCameraTrack!.mediaStreamTrack.stop();
            await _localCameraTrack!.stop();
            await _localCameraTrack!.dispose();
          } catch (_) {}
          _localCameraTrack = null;
        }
        releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: false);
        _isCamOff = true;
      }
      notifyListeners();
      _roomUpdateController.add(null);
      unawaited(_syncMediaStateToBackend(isCamOff: _isCamOff));
      return !_isCamOff;
    } catch (e) {
      debugPrint('[LiveKitService] toggleCamera error: $e');
      _isCamOff = true;
      if (_localCameraTrack != null) {
        try {
          await _localCameraTrack!.mediaStreamTrack.stop();
          await _localCameraTrack!.stop();
          await _localCameraTrack!.dispose();
        } catch (_) {}
        _localCameraTrack = null;
      }
      releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: false);
      notifyListeners();
      _roomUpdateController.add(null);
      rethrow;
    }

  }

  Future<bool> toggleScreenShare() async {
    final enable = !_isScreenSharing;
    try {
      if (enable) {
        final ready = await ScreenShareService.prepareForScreenShare();
        if (!ready) {
          _isScreenSharing = false;
          notifyListeners();
          _roomUpdateController.add(null);
          return false;
        }
        // Starting screen sharing -> access real display stream
        bool sfuStarted = false;
        if (_room != null && _room!.connectionState == ConnectionState.connected) {
          try {
            await _room?.localParticipant?.setScreenShareEnabled(true);
            sfuStarted = true;
          } catch (_) {}
        }
        if (!sfuStarted) {
          if (_localScreenShareTrack != null) {
            await _localScreenShareTrack!.stop();
            await _localScreenShareTrack!.dispose();
            _localScreenShareTrack = null;
          }
          _localScreenShareTrack = await LocalVideoTrack.createScreenShareTrack(
            const ScreenShareCaptureOptions(),
          );
          await _localScreenShareTrack!.start();
        }

        _localScreenShareTrack?.mediaStreamTrack.onEnded = () {
          _isScreenSharing = false;
          _localScreenShareTrack?.stop();
          _localScreenShareTrack?.dispose();
          _localScreenShareTrack = null;
          ScreenShareService.stopService();
          notifyListeners();
          _roomUpdateController.add(null);
        };
        _isScreenSharing = true;
        final sharePayload = {
          'type': 'screen_share_changed',
          'isSharing': true,
          'userId': currentUserId,
          'userName': currentUserName,
        };
        unawaited(_broadcastData(sharePayload));
        try {
          _wsChannel?.sink.add(json.encode(sharePayload));
        } catch (_) {}
      } else {
        // Stopping screen sharing -> cleanly unpublish and stop hardware capture
        _isScreenSharing = false;
        try {
          if (_room != null && _room!.connectionState == ConnectionState.connected) {
            await _room?.localParticipant
                ?.setScreenShareEnabled(false)
                .timeout(const Duration(seconds: 2));
          }
        } catch (_) {}

        final localParticipant = _room?.localParticipant;
        if (localParticipant != null) {
          for (final pub in List.from(localParticipant.videoTrackPublications)) {
            if (pub.source == TrackSource.screenShareVideo ||
                pub.source == TrackSource.screenShareAudio) {
              try {
                await localParticipant
                    .removePublishedTrack(pub.sid, notify: true)
                    .timeout(const Duration(seconds: 2));
              } catch (_) {}
              try {
                await pub.track?.mediaStreamTrack.stop();
                await pub.track?.stop().timeout(const Duration(seconds: 2));
                await pub.track?.dispose().timeout(const Duration(seconds: 2));
              } catch (_) {}
            }
          }
        }

        if (_localScreenShareTrack != null) {
          try {
            await _localScreenShareTrack!.mediaStreamTrack.stop();
            await _localScreenShareTrack!.stop().timeout(const Duration(seconds: 2));
            await _localScreenShareTrack!.dispose().timeout(const Duration(seconds: 2));
          } catch (_) {}
          _localScreenShareTrack = null;
        }
        try {
          await ScreenShareService.stopService().timeout(const Duration(seconds: 2));
        } catch (_) {}
        final stopPayload = {
          'type': 'screen_share_changed',
          'isSharing': false,
          'userId': currentUserId,
          'userName': currentUserName,
        };
        unawaited(_broadcastData(stopPayload));
        try {
          _wsChannel?.sink.add(json.encode(stopPayload));
        } catch (_) {}
      }
      notifyListeners();
      _roomUpdateController.add(null);
      return _isScreenSharing;
    } catch (e) {
      debugPrint('[LiveKitService] toggleScreenShare error: $e');
      await ScreenShareService.stopService();
      _isScreenSharing = false;
      if (_localScreenShareTrack != null) {
        try {
          await _localScreenShareTrack!.stop();
          await _localScreenShareTrack!.dispose();
        } catch (_) {}
        _localScreenShareTrack = null;
      }
      notifyListeners();
      _roomUpdateController.add(null);
      rethrow;
    }
  }

  Future<void> toggleHandRaise() async {
    final isRaised = !_raisedHands.contains(currentUserId);
    if (isRaised) {
      _raisedHands.add(currentUserId);
      playWebHandRaiseChime();
    } else {
      _raisedHands.remove(currentUserId);
    }
    if (_room != null) {
      await _broadcastData({'type': 'hand_raise', 'userId': currentUserId, 'isRaised': isRaised});
    }
    notifyListeners();
    _roomUpdateController.add(null);
  }

  Future<void> sendReaction(String emoji) async {
    if (_room != null) {
      await _broadcastData({'type': 'reaction', 'userId': currentUserId, 'emoji': emoji});
    }
    try {
      _wsChannel?.sink.add(json.encode({'type': 'reaction', 'userId': currentUserId, 'emoji': emoji}));
    } catch (_) {}
    _reactionStreamController.add({'userId': currentUserId, 'emoji': emoji});
  }

  Future<void> sendChatMessage(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty || liveClassId.isEmpty) return;

    LiveRoomChatMessage? saved;
    try {
      final apiService = ApiService();
      final res = await apiService.post('/live-classes/$liveClassId/chat', {'message': trimmed});
      if (res['data'] is Map) {
        saved = LiveRoomChatMessage.fromJson(Map<String, dynamic>.from(res['data'] as Map));
      }
    } catch (e) {
      debugPrint('[LiveRoomService] Chat POST error: $e');
    }

    final msg = saved ??
        LiveRoomChatMessage(
          id: const Uuid().v4(),
          senderId: currentUserId,
          senderName: currentUserName,
          senderRole: currentUserRole,
          text: trimmed,
          time: DateTime.now(),
        );

    final hasRoom = _room != null;
    if (hasRoom) {
      await _broadcastData({'type': 'chat', 'message': msg.toJson()});
    } else if (saved == null) {
      try {
        _wsChannel?.sink.add(json.encode({'type': 'chat', 'message': msg.toJson()}));
      } catch (_) {}
    }
    if (!_chatMessages.any((m) => m.id == msg.id)) {
      _chatMessages.add(msg);
      _safeNotify();
      _safeRoomUpdate();
    }
  }

  Future<void> _broadcastData(Map<String, dynamic> data) async {
    if (_room != null && _room!.connectionState == ConnectionState.connected) {
      try {
        final bytes = utf8.encode(json.encode(data));
        await _room?.localParticipant?.publishData(
          Uint8List.fromList(bytes),
          reliable: true,
        );
      } catch (e) {
        debugPrint('[LiveKitService] Error broadcasting data: $e');
      }
    }
  }

  void _handleRoomEvent(RoomEvent event) async {
    if (_isDisposed) return;
    if (event is TrackSubscribedEvent ||
        event is TrackUnsubscribedEvent ||
        event is TrackPublishedEvent ||
        event is TrackUnpublishedEvent ||
        event is LocalTrackPublishedEvent ||
        event is LocalTrackUnpublishedEvent ||
        event is TrackMutedEvent ||
        event is TrackUnmutedEvent ||
        event is TrackStreamStateUpdatedEvent ||
        event is ActiveSpeakersChangedEvent ||
        event is ParticipantConnectedEvent ||
        event is ParticipantDisconnectedEvent) {
      if (event is TrackSubscribedEvent && event.track is AudioTrack) {
        try {
          await _room?.startAudio();
          await (event.track as AudioTrack).start();
        } catch (_) {}
      }
      if (event is TrackSubscribedEvent) {
        _attachTrackStatsListener(event.track, 'sub_${event.publication.sid}');
      }
      if (event is LocalTrackPublishedEvent) {
        _attachTrackStatsListener(event.publication.track, 'pub_${event.publication.sid}');
      }
      if (event is LocalTrackUnpublishedEvent &&
          event.publication.source == TrackSource.screenShareVideo) {
        _isScreenSharing = false;
        unawaited(ScreenShareService.stopService());
      }
      if (event is LocalTrackPublishedEvent ||
          event is LocalTrackUnpublishedEvent ||
          event is TrackMutedEvent ||
          event is TrackUnmutedEvent) {
        _syncLocalTrackStatesFromRoom();
      }
      if (event is ParticipantConnectedEvent) {
        _addSystemMessage("${event.participant.name} Joined");
        playWebParticipantChime();
      } else if (event is ParticipantDisconnectedEvent) {
        _addSystemMessage("${event.participant.name} Left");
      }
      _safeNotify();
      _safeRoomUpdate();
    } else if (event is RoomDisconnectedEvent) {
      _addSystemMessage("Meeting connection ended");
      if (event.reason == DisconnectReason.roomDeleted ||
          event.reason == DisconnectReason.participantRemoved) {
        _dispatchSessionEnded(
          event.reason == DisconnectReason.participantRemoved
              ? 'removed_from_session'
              : 'room_deleted',
        );
        return;
      }
      _safeNotify();
      _safeRoomUpdate();
    } else if (event is RoomReconnectedEvent) {
      _addSystemMessage("Reconnected to live session");
      _safeNotify();
      _safeRoomUpdate();
    } else if (event is DataReceivedEvent) {
      try {
        final decoded = json.decode(utf8.decode(event.data));
        final type = decoded['type'] as String?;
        final senderMeta = (event.participant?.metadata ?? '').toLowerCase();
        final senderIsAdmin = const {'host', 'co_host', 'co-host', 'cohost', 'teacher', 'admin', 'super_admin', 'director'}
            .contains(senderMeta);
        if (type == 'session_ended' || type == 'class_ended' || type == 'meeting.ended') {
          if (event.participant != null && !senderIsAdmin) return;
          _dispatchSessionEnded(decoded['reason']?.toString() ?? 'ended_by_host');
          return;
        } else if (type == 'recording.status_changed') {
          if (event.participant != null && !senderIsAdmin) return;
          final recStatus = (decoded['recording_status'] ?? '').toString().toUpperCase();
          final active = decoded['is_recording'] == true || recStatus == 'RECORDING' || recStatus == 'ACTIVE';
          setIsRecording(
            active,
            startedBy: decoded['started_by']?.toString(),
            startedById: decoded['started_by_id']?.toString(),
            emitEvent: true,
          );
          return;
        } else if (type == 'breakout.closed' && decoded['return_to_main'] == true) {
          unawaited(returnToMainRoom());
          return;
        } else if (type == 'screen_share_changed') {
          _pollStreamController.add(Map<String, dynamic>.from(decoded));
          _safeNotify();
          _safeRoomUpdate();
        } else if (type == 'whiteboard_share_changed') {
          _isWhiteboardShared = decoded['isShared'] == true;
          _pollStreamController.add(Map<String, dynamic>.from(decoded));
          _safeNotify();
          _safeRoomUpdate();
        } else if (type == 'chat') {
          final msg = LiveRoomChatMessage.fromJson(decoded['message']);
          if (!_chatMessages.any((m) => m.id == msg.id)) {
            _chatMessages.add(msg);
            if (msg.senderId != currentUserId) {
              playWebChatMessageChime();
            }
            _safeNotify();
            _safeRoomUpdate();
          }
        } else if (type == 'hand_raise') {
          final uId = decoded['userId'] as String;
          final isRaised = decoded['isRaised'] as bool;
          if (isRaised) {
            _raisedHands.add(uId);
            playWebHandRaiseChime();
          } else {
            _raisedHands.remove(uId);
          }
          _safeNotify();
          _safeRoomUpdate();
        } else if (type == 'reaction') {
          if (!_reactionStreamController.isClosed) {
            _reactionStreamController.add({'userId': decoded['userId'], 'emoji': decoded['emoji']});
          }
        } else if (type == 'role_assigned') {
          final uId = decoded['userId'] as String?;
          final newRole = decoded['newRole'] as String?;
          if (uId != null && newRole != null) {
            _customRoles[uId] = newRole;
            if (uId == currentUserId) {
              final rl = newRole.toLowerCase();
              _isHost = rl == 'host';
              _isCoHost = rl == 'co_host' || rl == 'co-host' || rl == 'cohost';
              _canRecord = _isHost || _isCoHost;
              currentUserRole = rl;
            }
            _addSystemMessage("Participant role updated: $newRole");
            _safeNotify();
            _safeRoomUpdate();
          }
        } else if (type == 'session.settings_updated') {
          final settings = decoded['settings'];
          if (settings is Map) {
            updatePermissions(
              allowStudentMic: settings['allow_student_mic'] as bool?,
              allowStudentCam: settings['allow_student_cam'] as bool?,
              allowStudentShare: settings['allow_student_share'] as bool?,
              allowChat: settings['allow_chat'] as bool?,
              allowReactions: settings['allow_reactions'] as bool?,
            );
          }
        } else if (type == 'poll_launched' ||
            type == 'poll.launched' ||
            type == 'poll.updated' ||
            type == 'poll_vote' ||
            type == 'poll.vote' ||
            type == 'question.created' ||
            type == 'question.answered' ||
            type == 'question.upvoted' ||
            type == 'whiteboard.updated') {
          if (!_pollStreamController.isClosed) {
            _pollStreamController.add(Map<String, dynamic>.from(decoded));
          }
          _safeNotify();
        } else if (type == 'participant_control') {
          final action = decoded['action'] as String?;
          final targetUserId = decoded['targetUserId'] as String?;
          if (action == 'camera_off') {
            if (targetUserId == currentUserId || targetUserId == 'all') {
              if (!_isCamOff) {
                _isCamOff = true;
                try {
                  await _room?.localParticipant?.setCameraEnabled(false);
                } catch (_) {}
                _addSystemMessage("The host has turned off camera video.");
                if (!_controlStreamController.isClosed) {
                  _controlStreamController.add({
                    'action': 'camera_disabled_by_host',
                    'message': 'The host has turned off your camera video.'
                  });
                }
                _safeNotify();
                _safeRoomUpdate();
              }
            }
          } else if (action == 'camera_on') {
            if (targetUserId == currentUserId || targetUserId == 'all') {
              if (!_controlStreamController.isClosed) {
                _controlStreamController.add({
                  'action': 'camera_requested',
                  'message': 'The host requested you to turn on your camera.'
                });
              }
              _addSystemMessage("The host requested you to turn on your camera.");
              _safeNotify();
            }
          } else if (action == 'mute') {
            if (targetUserId == currentUserId || targetUserId == null || targetUserId == 'all') {
              if (!_isMicMuted) {
                _isMicMuted = true;
                try {
                  await _room?.localParticipant?.setMicrophoneEnabled(false);
                } catch (_) {}
                _addSystemMessage("The host has muted your microphone.");
                if (!_controlStreamController.isClosed) {
                  _controlStreamController.add({
                    'action': 'muted_by_host',
                    'message': 'The host has muted your microphone.'
                  });
                }
                _safeNotify();
                _safeRoomUpdate();
              }
            }
          } else if (action == 'unmute') {
            if (targetUserId == currentUserId) {
              if (!_controlStreamController.isClosed) {
                _controlStreamController.add({
                  'action': 'unmute_requested',
                  'message': 'The host asked you to unmute your microphone.'
                });
              }
              _addSystemMessage("The host requested you to unmute your microphone.");
              _safeNotify();
            }
          } else if (action == 'spotlight') {
            _spotlightUserId = targetUserId;
            _addSystemMessage(targetUserId != null ? "Spotlight updated" : "Spotlight cleared");
            _safeNotify();
            _safeRoomUpdate();
          } else if (action == 'remove_participant') {
            if (targetUserId == currentUserId) {
              if (!_controlStreamController.isClosed) {
                _controlStreamController.add({
                  'action': 'removed_from_class',
                  'message': 'You have been removed from the live session by the host.'
                });
              }
              _addSystemMessage("You have been removed from the session by the host.");
              leaveRoom();
            }
          }
        }
      } catch (_) {}
    }
  }

  bool _isDisposed = false;
  void _addSystemMessage(String text) {
    if (_isDisposed) return;
    _chatMessages.add(LiveRoomChatMessage(
      id: const Uuid().v4(),
      senderId: 'system',
      senderName: 'System',
      senderRole: 'system',
      text: text,
      time: DateTime.now(),
    ));
  }

  void _safeNotify() {
    if (!_isDisposed) notifyListeners();
  }

  void _safeRoomUpdate() {
    if (!_isDisposed && !_roomUpdateController.isClosed) {
      _roomUpdateController.add(null);
    }
  }

  Future<void> leaveRoom() async {
    _heartbeatTimer?.cancel();
    final activeLeaveId = liveClassId;
    if (activeLeaveId.isNotEmpty) {
      liveClassId = '';
      try {
        await ApiService()
            .post('/live-classes/$activeLeaveId/leave', {})
            .timeout(const Duration(seconds: 3));
      } catch (_) {}
    }
    await _closeBackendWs();
    _disposeTrackStatsListeners();
    _activeBreakoutRoomId = null;
    // Disconnect WebRTC media & room cleanly without force-ending the session
    // (End vs Leave API calls are orchestrated explicitly by LiveClassNotifier).

    // Explicitly release all media stream hardware before disconnecting
    if (_localAudioTrack != null) {
      try {
        await _localAudioTrack!.mediaStreamTrack.stop();
        await _localAudioTrack!.stop();
        await _localAudioTrack!.dispose();
      } catch (_) {}
      _localAudioTrack = null;
    }
    if (_localCameraTrack != null) {
      try {
        await _localCameraTrack!.mediaStreamTrack.stop();
        await _localCameraTrack!.stop();
        await _localCameraTrack!.dispose();
      } catch (_) {}
      _localCameraTrack = null;
    }
    if (_localScreenShareTrack != null) {
      try {
        await _localScreenShareTrack!.mediaStreamTrack.stop();
        await _localScreenShareTrack!.stop();
        await _localScreenShareTrack!.dispose();
      } catch (_) {}
      _localScreenShareTrack = null;
    }
    final localParticipant = _room?.localParticipant;
    if (localParticipant != null) {
      for (final pub in localParticipant.videoTrackPublications) {
        try {
          await pub.track?.mediaStreamTrack.stop();
          await pub.track?.stop();
          await pub.track?.dispose();
        } catch (_) {}
      }
      for (final pub in localParticipant.audioTrackPublications) {
        try {
          await pub.track?.mediaStreamTrack.stop();
          await pub.track?.stop();
          await pub.track?.dispose();
        } catch (_) {}
      }
    }
    releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: true);

    if (_room != null) {
      await _room!.disconnect();
      _room = null;
    }
    _initializedRoomKey = '';
    _prefetchedToken = null;
    _prefetchedSfuUrl = null;
    _isHost = false;
    _isCoHost = false;
    _canRecord = false;
    await ScreenShareService.stopService();
    _safeNotify();
    _safeRoomUpdate();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _wsReconnectTimer?.cancel();
    ScreenShareService.stopService();
    _heartbeatTimer?.cancel();
    if (_localAudioTrack != null) {
      try {
        _localAudioTrack?.mediaStreamTrack.stop();
        _localAudioTrack?.stop();
        _localAudioTrack?.dispose();
      } catch (_) {}
      _localAudioTrack = null;
    }
    if (_localCameraTrack != null) {
      try {
        _localCameraTrack?.mediaStreamTrack.stop();
        _localCameraTrack?.stop();
        _localCameraTrack?.dispose();
      } catch (_) {}
      _localCameraTrack = null;
    }
    if (_localScreenShareTrack != null) {
      try {
        _localScreenShareTrack?.mediaStreamTrack.stop();
        _localScreenShareTrack?.stop();
        _localScreenShareTrack?.dispose();
      } catch (_) {}
      _localScreenShareTrack = null;
    }
    final localParticipant = _room?.localParticipant;
    if (localParticipant != null) {
      for (final pub in localParticipant.videoTrackPublications) {
        try {
          pub.track?.mediaStreamTrack.stop();
          pub.track?.stop();
          pub.track?.dispose();
        } catch (_) {}
      }
      for (final pub in localParticipant.audioTrackPublications) {
        try {
          pub.track?.mediaStreamTrack.stop();
          pub.track?.stop();
          pub.track?.dispose();
        } catch (_) {}
      }
    }
    releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: true);
    _room?.disconnect().catchError((_) {});
    _room = null;

    if (!_reactionStreamController.isClosed) _reactionStreamController.close();
    if (!_controlStreamController.isClosed) _controlStreamController.close();
    if (!_roomUpdateController.isClosed) _roomUpdateController.close();
    if (!_pollStreamController.isClosed) _pollStreamController.close();
    super.dispose();
  }
}

final liveRoomServiceProvider = ChangeNotifierProvider<InAppLiveRoomService>((ref) {
  return InAppLiveRoomService();
});
