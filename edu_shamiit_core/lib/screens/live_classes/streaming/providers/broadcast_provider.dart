import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:livekit_client/livekit_client.dart' as lk;
import '../../../../config/app_config.dart';
import '../../../../services/screen_share_service.dart';
import '../../../../utils/js_helper.dart';
import '../models/broadcast_models.dart';
import '../services/broadcast_api_service.dart';
import '../utils/whiteboard_stream_bridge.dart';

class BroadcastProvider extends ChangeNotifier {
  final BroadcastApiService _api = BroadcastApiService();

  int _selectedTabIndex = 0;
  int get selectedTabIndex => _selectedTabIndex;

  bool _isLoading = false;
  bool get isLoading => _isLoading;

  bool _isSavingSetup = false;
  bool get isSavingSetup => _isSavingSetup;

  bool _isActionBusy = false;
  bool get isActionBusy => _isActionBusy;

  String? _errorMessage;
  String? get errorMessage => _errorMessage;

  bool _isConnectingOAuth = false;
  bool get isConnectingOAuth => _isConnectingOAuth;

  bool _oauthConfigured = true;
  bool get oauthConfigured => _oauthConfigured;

  String? _oauthFeedbackMessage;
  String? get oauthFeedbackMessage => _oauthFeedbackMessage;

  void clearOAuthFeedback() {
    _oauthFeedbackMessage = null;
    _safeNotifyListeners();
  }

  BroadcastOverviewData? _overview;
  BroadcastOverviewData? get overview => _overview;

  List<ConnectedStreamingAccountItem> _connectedAccounts = [];
  List<ConnectedStreamingAccountItem> get connectedAccounts =>
      _connectedAccounts.isNotEmpty
          ? _connectedAccounts
          : (_overview?.connectedAccounts ?? const []);

  List<ScheduledBroadcastItem> _scheduledList = [];
  List<ScheduledBroadcastItem> get scheduledList => _scheduledList;

  List<PastStreamItem> _pastStreams = [];
  List<PastStreamItem> get pastStreams => _pastStreams;

  StreamAnalyticsData? _analytics;
  StreamAnalyticsData? get analytics => _analytics;

  BroadcastSettingsData? _settings;
  BroadcastSettingsData? get settings => _settings;

  // Stream setup controllers
  final TextEditingController titleController = TextEditingController();
  final TextEditingController descriptionController = TextEditingController();
  String selectedCategory = 'Education';
  String selectedPrivacy = 'Public';
  String selectedQuality = '1080p (Full HD)';
  String selectedBitrate = 'Auto (Recommended)';
  String? selectedSessionId;
  String selectedMeetingMode = 'online'; // 'online' or 'offline'
  String selectedSourceMode = 'camera'; // 'camera', 'screen', 'whiteboard', 'camera_whiteboard', 'screen_camera'
  bool _hasEditedFormLocally = false;

  // Real LiveKit WebRTC & Local Capture Media State
  lk.Room? _studioRoom;
  lk.EventsListener<lk.RoomEvent>? _roomListener;
  lk.LocalVideoTrack? _cameraTrack;
  lk.LocalVideoTrack? _screenTrack;
  lk.LocalVideoTrack? _whiteboardTrack;
  lk.LocalAudioTrack? _audioTrack;
  StudioWhiteboardStroke? _activePreviewStroke;
  bool _isMicOn = false;
  bool _isCamOn = false;
  bool _isScreenSharing = false;
  bool _isSfuConnected = false;
  bool _isConnectingSfu = false;
  String? _sfuError;
  String? _connectedRoomName;

  // Studio Whiteboard State (shared across inline player & fullscreen studio & LiveKit data channel)
  final List<StudioWhiteboardStroke> whiteboardStrokes = [];
  String whiteboardBoardTheme = 'chalkboard'; // 'chalkboard', 'light', 'grid'

  bool get isMicOn => _isMicOn;
  bool get isCamOn => _isCamOn;
  bool get isScreenSharing => _isScreenSharing;
  bool get isSfuConnected => _isSfuConnected;
  bool get isConnectingSfu => _isConnectingSfu;
  String? get sfuError => _sfuError;
  String? get connectedRoomName => _connectedRoomName;
  bool get isWhiteboardVisible =>
      selectedSourceMode == 'whiteboard' ||
      selectedSourceMode == 'camera_whiteboard';

  lk.VideoTrack? get activeCameraTrack {
    final local = _studioRoom?.localParticipant;
    if (local != null) {
      final pub = local.videoTrackPublications
          .where((p) => p.source == lk.TrackSource.camera && p.track != null)
          .firstOrNull;
      if (pub?.track is lk.VideoTrack && _isCamOn) {
        return pub!.track as lk.VideoTrack;
      }
    }
    if (_isCamOn && _cameraTrack != null) return _cameraTrack;
    // When linked to an external ongoing online class hosted by another instructor,
    // display their remote camera feed if local studio cam is off.
    if (_studioRoom != null) {
      for (final remote in _studioRoom!.remoteParticipants.values) {
        final pub = remote.videoTrackPublications
            .where((p) => p.source == lk.TrackSource.camera && p.subscribed && !p.muted && p.track != null)
            .firstOrNull;
        if (pub?.track is lk.VideoTrack) return pub!.track as lk.VideoTrack;
      }
    }
    return null;
  }

  lk.VideoTrack? get activeScreenTrack {
    final local = _studioRoom?.localParticipant;
    if (local != null) {
      final pub = local.videoTrackPublications
          .where((p) => p.source == lk.TrackSource.screenShareVideo && p.track != null)
          .firstOrNull;
      if (pub?.track is lk.VideoTrack && _isScreenSharing) {
        return pub!.track as lk.VideoTrack;
      }
    }
    if (_isScreenSharing && _screenTrack != null) return _screenTrack;
    if (_studioRoom != null) {
      for (final remote in _studioRoom!.remoteParticipants.values) {
        final pub = remote.videoTrackPublications
            .where((p) => p.source == lk.TrackSource.screenShareVideo && p.subscribed && !p.muted && p.track != null)
            .firstOrNull;
        if (pub?.track is lk.VideoTrack) return pub!.track as lk.VideoTrack;
      }
    }
    return null;
  }

  int get liveSfuParticipantCount {
    if (_studioRoom == null) return _isCamOn || _isMicOn || _isScreenSharing ? 1 : 0;
    return 1 + _studioRoom!.remoteParticipants.length;
  }

  Timer? _tickerTimer;
  int _liveSeconds = 0;
  int _ticksSinceHeartbeat = 0;

  int get liveSeconds => _liveSeconds;

  String get formattedLiveDuration {
    final m = (_liveSeconds ~/ 60).toString().padLeft(2, '0');
    final s = (_liveSeconds % 60).toString().padLeft(2, '0');
    return '$m:$s';
  }

  String get formattedLiveUptime {
    final h = (_liveSeconds ~/ 3600).toString().padLeft(2, '0');
    final m = ((_liveSeconds % 3600) ~/ 60).toString().padLeft(2, '0');
    final s = (_liveSeconds % 60).toString().padLeft(2, '0');
    return '$h:$m:$s';
  }

  bool _isDisposed = false;

  void _safeNotifyListeners() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  void markFormEdited() {
    _hasEditedFormLocally = true;
  }

  void setCategory(String value) {
    selectedCategory = value;
    _hasEditedFormLocally = true;
    _safeNotifyListeners();
  }

  void setPrivacy(String value) {
    selectedPrivacy = value;
    _hasEditedFormLocally = true;
    _safeNotifyListeners();
  }

  void setQuality(String value) {
    selectedQuality = value;
    _hasEditedFormLocally = true;
    _safeNotifyListeners();
  }

  void setBitrate(String value) {
    selectedBitrate = value;
    _hasEditedFormLocally = true;
    _safeNotifyListeners();
  }

  void selectLiveSession(String? sessionId) {
    selectedSessionId = sessionId;
    selectedMeetingMode = (sessionId != null && sessionId.isNotEmpty) ? 'online' : 'offline';
    _hasEditedFormLocally = true;
    if (sessionId != null && _overview != null) {
      final match =
          _overview!.liveSessions.where((s) => s.id == sessionId).firstOrNull;
      if (match != null) {
        if (titleController.text.trim().isEmpty ||
            !_hasEditedFormLocally ||
            _overview?.activeBroadcast == null) {
          titleController.text = match.className.isNotEmpty
              ? '${match.className} - ${match.title}'
              : match.title;
        }
        if (descriptionController.text.trim().isEmpty) {
          descriptionController.text =
              'Live broadcast for ${match.title}${match.subject.isNotEmpty ? ' (${match.subject})' : ''} hosted by ${match.hostName}.';
        }
      }
    }
    _safeNotifyListeners();
  }

  Future<void> setMeetingMode(String mode) async {
    final normalized = mode == 'offline' ? 'offline' : 'online';
    if (selectedMeetingMode == normalized) return;
    selectedMeetingMode = normalized;
    _hasEditedFormLocally = true;
    if (normalized == 'offline') {
      selectedSessionId = null;
      if (titleController.text.trim().isEmpty) {
        titleController.text = 'Offline Classroom Live Broadcast';
      }
    } else if (_overview != null && _overview!.liveSessions.isNotEmpty && selectedSessionId == null) {
      selectedSessionId = _overview!.liveSessions.first.id;
    }
    _safeNotifyListeners();
    final active = _overview?.activeBroadcast;
    if (active != null) {
      unawaited(_api.updateMediaState(active.id, meetingMode: normalized));
    }
  }

  Future<void> setSourceMode(String mode) async {
    const allowed = ['camera', 'screen', 'whiteboard', 'camera_whiteboard', 'screen_camera'];
    final nextMode = allowed.contains(mode) ? mode : 'camera';
    selectedSourceMode = nextMode;
    _safeNotifyListeners();

    if (nextMode == 'screen' || nextMode == 'screen_camera') {
      await _disposeWhiteboardTrack();
      if (!_isScreenSharing) {
        await toggleScreenShare(forceOn: true);
      }
      if (nextMode == 'screen_camera' && !_isCamOn) {
        unawaited(toggleCamera(forceOn: true));
      }
    } else if (nextMode == 'camera') {
      await _disposeWhiteboardTrack();
      if (!_isCamOn) {
        await toggleCamera(forceOn: true);
      }
    } else if (nextMode == 'whiteboard') {
      if (_isScreenSharing) {
        await toggleScreenShare(forceOn: false);
      }
      unawaited(_syncWhiteboardVideoTrack());
    } else if (nextMode == 'camera_whiteboard') {
      if (_isScreenSharing) {
        await toggleScreenShare(forceOn: false);
      }
      if (!_isCamOn) {
        unawaited(toggleCamera(forceOn: true));
      }
      unawaited(_syncWhiteboardVideoTrack());
    }

    await _syncStudioMediaStateToBackend();
    await _publishStudioData({
      'type': 'studio_source_changed',
      'sourceMode': selectedSourceMode,
    });
  }

  Future<bool> toggleCamera({bool? forceOn}) async {
    final enable = forceOn ?? !_isCamOn;
    if (enable == _isCamOn) return _isCamOn;
    _sfuError = null;
    try {
      if (enable) {
        bool startedInRoom = false;
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setCameraEnabled(
              true,
              cameraCaptureOptions: const lk.CameraCaptureOptions(
                cameraPosition: lk.CameraPosition.front,
                params: lk.VideoParametersPresets.h720_169,
              ),
            );
            startedInRoom = true;
          } catch (_) {}
        }
        if (!startedInRoom) {
          await _disposeLocalCameraTrack();
          _cameraTrack = await lk.LocalVideoTrack.createCameraTrack(
            const lk.CameraCaptureOptions(
              cameraPosition: lk.CameraPosition.front,
              params: lk.VideoParametersPresets.h720_169,
            ),
          );
          await _cameraTrack!.start();
        }
        _isCamOn = true;
      } else {
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setCameraEnabled(
              false,
              cameraCaptureOptions: const lk.CameraCaptureOptions(stopCameraCaptureOnMute: true),
            );
          } catch (_) {}
        }
        await _disposeLocalCameraTrack();
        releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: false);
        _isCamOn = false;
      }
    } catch (e) {
      _sfuError = 'Camera unavailable or permission denied: $e';
      _isCamOn = false;
      await _disposeLocalCameraTrack();
    }
    _safeNotifyListeners();
    unawaited(_syncStudioMediaStateToBackend());
    return _isCamOn;
  }

  Future<bool> toggleMicrophone({bool? forceOn}) async {
    final enable = forceOn ?? !_isMicOn;
    if (enable == _isMicOn) return _isMicOn;
    _sfuError = null;
    try {
      if (enable) {
        bool startedInRoom = false;
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setMicrophoneEnabled(true);
            startedInRoom = true;
          } catch (_) {}
        }
        if (!startedInRoom) {
          await _disposeLocalAudioTrack();
          _audioTrack = await lk.LocalAudioTrack.create(
            const lk.AudioCaptureOptions(
              echoCancellation: true,
              noiseSuppression: true,
              autoGainControl: true,
            ),
          );
          await _audioTrack!.start();
        }
        _isMicOn = true;
      } else {
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setMicrophoneEnabled(
              false,
              audioCaptureOptions: const lk.AudioCaptureOptions(stopAudioCaptureOnMute: true),
            );
          } catch (_) {}
        }
        await _disposeLocalAudioTrack();
        releaseHardwareMediaTracks(releaseVideo: false, releaseAudio: true);
        _isMicOn = false;
      }
    } catch (e) {
      _sfuError = 'Microphone unavailable or permission denied: $e';
      _isMicOn = false;
      await _disposeLocalAudioTrack();
    }
    _safeNotifyListeners();
    unawaited(_syncStudioMediaStateToBackend());
    return _isMicOn;
  }

  Future<bool> toggleScreenShare({bool? forceOn}) async {
    final enable = forceOn ?? !_isScreenSharing;
    if (enable == _isScreenSharing) return _isScreenSharing;
    _sfuError = null;
    try {
      if (enable) {
        final ready = await ScreenShareService.prepareForScreenShare();
        if (!ready) {
          _isScreenSharing = false;
          _safeNotifyListeners();
          return false;
        }
        bool startedInRoom = false;
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setScreenShareEnabled(true);
            startedInRoom = true;
          } catch (_) {}
        }
        if (!startedInRoom) {
          await _disposeLocalScreenTrack();
          _screenTrack = await lk.LocalVideoTrack.createScreenShareTrack(
            const lk.ScreenShareCaptureOptions(
              params: lk.VideoParametersPresets.screenShareH1080FPS30,
            ),
          );
          await _screenTrack!.start();
        }
        _screenTrack?.mediaStreamTrack.onEnded = () {
          unawaited(toggleScreenShare(forceOn: false));
        };
        _isScreenSharing = true;
        if (selectedSourceMode == 'camera' || selectedSourceMode == 'whiteboard') {
          selectedSourceMode = _isCamOn ? 'screen_camera' : 'screen';
        }
      } else {
        if (_studioRoom != null && _studioRoom!.connectionState == lk.ConnectionState.connected) {
          try {
            await _studioRoom!.localParticipant?.setScreenShareEnabled(false);
          } catch (_) {}
        }
        await _disposeLocalScreenTrack();
        await ScreenShareService.stopService();
        _isScreenSharing = false;
        if (selectedSourceMode == 'screen' || selectedSourceMode == 'screen_camera') {
          selectedSourceMode = _isCamOn ? 'camera' : 'whiteboard';
        }
      }
    } catch (e) {
      _sfuError = 'Screen share cancelled or blocked by browser: $e';
      _isScreenSharing = false;
      await _disposeLocalScreenTrack();
      await ScreenShareService.stopService();
    }
    _safeNotifyListeners();
    unawaited(_syncStudioMediaStateToBackend());
    return _isScreenSharing;
  }

  void previewWhiteboardStroke(StudioWhiteboardStroke? stroke) {
    _activePreviewStroke = stroke;
    WhiteboardStreamBridge.renderFrame(
      boardTheme: whiteboardBoardTheme,
      strokes: whiteboardStrokes,
      activeStroke: _activePreviewStroke,
    );
  }

  void addWhiteboardStroke(StudioWhiteboardStroke stroke) {
    _activePreviewStroke = null;
    whiteboardStrokes.add(stroke);
    WhiteboardStreamBridge.renderFrame(
      boardTheme: whiteboardBoardTheme,
      strokes: whiteboardStrokes,
    );
    _safeNotifyListeners();
    unawaited(_publishStudioData({
      'type': 'whiteboard_stroke',
      'stroke': stroke.toJson(),
    }));
  }

  void undoWhiteboardStroke() {
    if (whiteboardStrokes.isEmpty) return;
    whiteboardStrokes.removeLast();
    WhiteboardStreamBridge.renderFrame(
      boardTheme: whiteboardBoardTheme,
      strokes: whiteboardStrokes,
    );
    _safeNotifyListeners();
    unawaited(_publishStudioData({'type': 'whiteboard_undo'}));
  }

  void clearWhiteboardStrokes() {
    _activePreviewStroke = null;
    whiteboardStrokes.clear();
    WhiteboardStreamBridge.renderFrame(
      boardTheme: whiteboardBoardTheme,
      strokes: whiteboardStrokes,
    );
    _safeNotifyListeners();
    unawaited(_publishStudioData({'type': 'whiteboard_clear'}));
  }

  void setWhiteboardTheme(String boardTheme) {
    whiteboardBoardTheme = boardTheme;
    WhiteboardStreamBridge.renderFrame(
      boardTheme: whiteboardBoardTheme,
      strokes: whiteboardStrokes,
    );
    _safeNotifyListeners();
    unawaited(_publishStudioData({
      'type': 'whiteboard_theme',
      'boardTheme': boardTheme,
    }));
  }

  Future<void> _syncWhiteboardVideoTrack() async {
    if (!isWhiteboardVisible || _isScreenSharing) {
      await _disposeWhiteboardTrack();
      return;
    }
    try {
      if (_whiteboardTrack == null) {
        final track = await WhiteboardStreamBridge.createVideoTrack(
          boardTheme: whiteboardBoardTheme,
          strokes: whiteboardStrokes,
          activeStroke: _activePreviewStroke,
          badgeLabel: 'EDUSHAMIIT LIVE WHITEBOARD',
        );
        if (track == null) return;
        _whiteboardTrack = track;
        await _whiteboardTrack!.start();
      } else {
        WhiteboardStreamBridge.renderFrame(
          boardTheme: whiteboardBoardTheme,
          strokes: whiteboardStrokes,
          activeStroke: _activePreviewStroke,
          badgeLabel: 'EDUSHAMIIT LIVE WHITEBOARD',
        );
      }

      final local = _studioRoom?.localParticipant;
      if (local != null &&
          _studioRoom?.connectionState == lk.ConnectionState.connected) {
        final alreadyPublished = local.videoTrackPublications.any(
          (p) => p.track?.mediaStreamTrack.id == _whiteboardTrack!.mediaStreamTrack.id,
        );
        if (!alreadyPublished) {
          await local.publishVideoTrack(_whiteboardTrack!);
        }
      }
    } catch (e) {
      debugPrint('[BroadcastProvider] Whiteboard track publish notice: $e');
    }
  }

  Future<void> _disposeWhiteboardTrack() async {
    if (_whiteboardTrack != null) {
      try {
        final local = _studioRoom?.localParticipant;
        if (local != null) {
          for (final pub in local.videoTrackPublications.toList()) {
            if (pub.track?.mediaStreamTrack.id ==
                _whiteboardTrack!.mediaStreamTrack.id) {
              await local.removePublishedTrack(pub.sid);
            }
          }
        }
      } catch (_) {}
      try {
        await _whiteboardTrack!.stop();
        await _whiteboardTrack!.dispose();
      } catch (_) {}
      _whiteboardTrack = null;
    }
    await WhiteboardStreamBridge.stopCapture();
  }

  Future<void> _publishStudioData(Map<String, dynamic> payload) async {
    try {
      final local = _studioRoom?.localParticipant;
      if (local != null && _studioRoom?.connectionState == lk.ConnectionState.connected) {
        await local.publishData(utf8.encode(jsonEncode(payload)), reliable: true);
      }
    } catch (_) {}
  }

  Future<void> _syncStudioMediaStateToBackend() async {
    final active = _overview?.activeBroadcast;
    if (active == null) return;
    await _api.updateMediaState(
      active.id,
      meetingMode: selectedMeetingMode,
      sourceMode: selectedSourceMode,
      isMicActive: _isMicOn,
      isCamActive: _isCamOn,
      isScreenActive: _isScreenSharing,
      isWhiteboardActive: isWhiteboardVisible,
    );
  }

  Future<void> connectStudioToLiveKit(int broadcastId) async {
    if (_isConnectingSfu) return;
    _isConnectingSfu = true;
    _sfuError = null;
    _safeNotifyListeners();

    try {
      final tok = await _api.fetchStudioLiveKitToken(broadcastId);
      if (tok == null || tok['success'] != true || (tok['token']?.toString() ?? '').isEmpty) {
        _isConnectingSfu = false;
        _isSfuConnected = false;
        _safeNotifyListeners();
        return;
      }

      final token = tok['token'].toString();
      final roomName = tok['room_name']?.toString() ?? 'studio-bc-$broadcastId';
      final sfuUrl = AppConfig.resolveSfuUrl(tok['livekit_url']?.toString());

      if (_studioRoom != null &&
          _connectedRoomName == roomName &&
          _studioRoom!.connectionState == lk.ConnectionState.connected) {
        _isConnectingSfu = false;
        _isSfuConnected = true;
        _safeNotifyListeners();
        return;
      }

      await disconnectStudioLiveKit(releaseMedia: false);

      _studioRoom = lk.Room(
        roomOptions: const lk.RoomOptions(
          defaultCameraCaptureOptions: lk.CameraCaptureOptions(
            cameraPosition: lk.CameraPosition.front,
            params: lk.VideoParametersPresets.h720_169,
          ),
          defaultVideoPublishOptions: lk.VideoPublishOptions(
            videoCodec: 'h264',
            simulcast: true,
          ),
          defaultAudioPublishOptions: lk.AudioPublishOptions(dtx: true),
          defaultAudioCaptureOptions: lk.AudioCaptureOptions(
            echoCancellation: true,
            noiseSuppression: true,
            autoGainControl: true,
          ),
          defaultScreenShareCaptureOptions: lk.ScreenShareCaptureOptions(
            params: lk.VideoParametersPresets.screenShareH1080FPS30,
          ),
          adaptiveStream: true,
          dynacast: true,
        ),
      );

      _roomListener = _studioRoom!.createListener();
      _roomListener!.on<lk.RoomEvent>((event) {
        if (event is lk.DataReceivedEvent) {
          _handleRemoteDataEvent(event.data);
        } else if (event is lk.RoomDisconnectedEvent) {
          _isSfuConnected = false;
          _safeNotifyListeners();
        } else if (event is lk.TrackSubscribedEvent ||
            event is lk.TrackUnsubscribedEvent ||
            event is lk.ParticipantConnectedEvent ||
            event is lk.ParticipantDisconnectedEvent) {
          _safeNotifyListeners();
        }
      });

      await _studioRoom!.connect(sfuUrl, token).timeout(const Duration(seconds: 6));
      _connectedRoomName = roomName;
      _isSfuConnected = _studioRoom!.connectionState == lk.ConnectionState.connected;

      // Publish any pre-flight local media tracks into the room seamlessly
      if (_isMicOn) {
        try {
          await _studioRoom!.localParticipant?.setMicrophoneEnabled(true);
        } catch (_) {}
      }
      if (_isCamOn) {
        try {
          await _studioRoom!.localParticipant?.setCameraEnabled(
            true,
            cameraCaptureOptions: const lk.CameraCaptureOptions(
              cameraPosition: lk.CameraPosition.front,
              params: lk.VideoParametersPresets.h720_169,
            ),
          );
        } catch (_) {}
      }
      if (_isScreenSharing) {
        try {
          await _studioRoom!.localParticipant?.setScreenShareEnabled(true);
        } catch (_) {}
      } else if (isWhiteboardVisible) {
        await _syncWhiteboardVideoTrack();
      }
    } catch (e) {
      debugPrint('[BroadcastProvider] LiveKit studio connect notice: $e');
      _sfuError = e.toString();
      _isSfuConnected = false;
    } finally {
      _isConnectingSfu = false;
      _safeNotifyListeners();
    }
  }

  void _handleRemoteDataEvent(List<int> rawBytes) {
    try {
      final data = jsonDecode(utf8.decode(rawBytes));
      if (data is! Map<String, dynamic>) return;
      final type = data['type']?.toString();
      if (type == 'whiteboard_stroke' && data['stroke'] is Map) {
        final s = StudioWhiteboardStroke.fromJson(
          Map<String, dynamic>.from(data['stroke'] as Map),
        );
        if (!whiteboardStrokes.any((e) => e.id == s.id)) {
          whiteboardStrokes.add(s);
          _safeNotifyListeners();
        }
      } else if (type == 'whiteboard_undo' && whiteboardStrokes.isNotEmpty) {
        whiteboardStrokes.removeLast();
        _safeNotifyListeners();
      } else if (type == 'whiteboard_clear') {
        whiteboardStrokes.clear();
        _safeNotifyListeners();
      } else if (type == 'whiteboard_theme' && data['boardTheme'] != null) {
        whiteboardBoardTheme = data['boardTheme'].toString();
        _safeNotifyListeners();
      }
    } catch (_) {}
  }

  Future<void> disconnectStudioLiveKit({bool releaseMedia = true}) async {
    await _roomListener?.dispose();
    _roomListener = null;
    try {
      await _studioRoom?.disconnect();
    } catch (_) {}
    try {
      await _studioRoom?.dispose();
    } catch (_) {}
    _studioRoom = null;
    _connectedRoomName = null;
    _isSfuConnected = false;

    if (releaseMedia) {
      await _disposeLocalCameraTrack();
      await _disposeLocalAudioTrack();
      await _disposeLocalScreenTrack();
      await _disposeWhiteboardTrack();
      await ScreenShareService.stopService();
      releaseHardwareMediaTracks(releaseVideo: true, releaseAudio: true);
      _isCamOn = false;
      _isMicOn = false;
      _isScreenSharing = false;
    }
    _safeNotifyListeners();
  }

  Future<void> _disposeLocalCameraTrack() async {
    if (_cameraTrack != null) {
      try {
        await _cameraTrack!.mediaStreamTrack.stop();
        await _cameraTrack!.stop();
        await _cameraTrack!.dispose();
      } catch (_) {}
      _cameraTrack = null;
    }
  }

  Future<void> _disposeLocalAudioTrack() async {
    if (_audioTrack != null) {
      try {
        await _audioTrack!.mediaStreamTrack.stop();
        await _audioTrack!.stop();
        await _audioTrack!.dispose();
      } catch (_) {}
      _audioTrack = null;
    }
  }

  Future<void> _disposeLocalScreenTrack() async {
    if (_screenTrack != null) {
      try {
        await _screenTrack!.mediaStreamTrack.stop();
        await _screenTrack!.stop();
        await _screenTrack!.dispose();
      } catch (_) {}
      _screenTrack = null;
    }
  }

  void setTabIndex(int index) {
    if (_selectedTabIndex == index) return;
    _selectedTabIndex = index;
    _safeNotifyListeners();

    if (index == 0) {
      loadOverview(preserveEditedForm: true);
    } else if (index == 1) {
      loadScheduledBroadcasts();
    } else if (index == 2) {
      loadPastStreams();
    } else if (index == 3) {
      loadAnalytics();
    } else if (index == 4) {
      loadSettings();
    }
  }

  void _startTicker() {
    _tickerTimer?.cancel();
    _ticksSinceHeartbeat = 0;
    _tickerTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      final active = _overview?.activeBroadcast;
      if (active != null && active.isLive) {
        _liveSeconds++;
        _ticksSinceHeartbeat++;
        if (_ticksSinceHeartbeat >= 15) {
          _ticksSinceHeartbeat = 0;
          _syncHeartbeatQuietly(active.id);
        }
        _safeNotifyListeners();
      }
    });
  }

  Future<void> _syncHeartbeatQuietly(int broadcastId) async {
    final res = await _api.sendHeartbeat(broadcastId);
    if (res != null && res['success'] == true && _overview != null) {
      final curr = _overview!.activeBroadcast;
      if (curr != null && curr.id == broadcastId) {
        final serverLikes = (res['likesCount'] as num?)?.toInt();
        final serverViewers = (res['currentViewers'] as num?)?.toInt();
        final rawPts = res['analyticsPoints'] as List<dynamic>?;
        final nextPoints = rawPts != null
            ? rawPts
                .whereType<Map<String, dynamic>>()
                .map(AnalyticsPoint.fromJson)
                .toList()
            : _overview!.analyticsPoints;

        final rawDests = res['destinations'] as List<dynamic>?;
        final nextDests = rawDests != null
            ? rawDests
                .whereType<Map<String, dynamic>>()
                .map(BroadcastDestinationItem.fromJson)
                .toList()
            : _overview!.destinations;

        _overview = BroadcastOverviewData(
          activeBroadcast: curr.copyWith(
            likesCount: serverLikes ?? curr.likesCount,
            currentViewers: serverViewers ?? curr.currentViewers,
          ),
          destinations: nextDests,
          connectedAccounts: _overview!.connectedAccounts,
          analyticsPoints: nextPoints,
          scheduledBroadcasts: _overview!.scheduledBroadcasts,
          liveSessions: _overview!.liveSessions,
        );
        _safeNotifyListeners();
      }
    }
  }

  Future<void> _refreshAccountsReadinessQuietly() async {
    final res = await _api.fetchConnectedAccounts();
    _oauthConfigured = res['oauthConfigured'] == true;
    final list = res['accounts'];
    if (list is List<ConnectedStreamingAccountItem>) {
      _connectedAccounts = list;
    }
    _safeNotifyListeners();
  }

  Future<void> loadOverview({bool preserveEditedForm = false}) async {
    _isLoading = true;
    _errorMessage = null;
    _safeNotifyListeners();

    final ytStatus = Uri.base.queryParameters['yt_oauth'];
    if (ytStatus == 'connected') {
      final email = Uri.base.queryParameters['yt_email'] ?? '';
      _oauthFeedbackMessage = email.isNotEmpty
          ? 'Google / YouTube connected ($email)!'
          : 'Google / YouTube channel connected!';
    } else if (ytStatus == 'error') {
      final msg = Uri.base.queryParameters['yt_msg'] ?? 'Authorization did not complete';
      _oauthFeedbackMessage = 'YouTube OAuth notice: $msg';
    }

    final data = await _api.fetchOverview();
    if (data != null) {
      _overview = data;
      _connectedAccounts = data.connectedAccounts;
      unawaited(_refreshAccountsReadinessQuietly());
      final active = data.activeBroadcast;
      if (active != null) {
        if (!preserveEditedForm || !_hasEditedFormLocally) {
          titleController.text = active.title;
          descriptionController.text = active.description;
          selectedCategory = _validOption(
            active.category,
            const ['Education', 'Science', 'Mathematics', 'Exam Prep', 'Workshop'],
            'Education',
          );
          selectedPrivacy = _validOption(
            active.privacy,
            const ['Public', 'Unlisted', 'Private'],
            'Public',
          );
          selectedQuality = _validOption(
            active.streamQuality,
            const [
              '1080p (Full HD)',
              '720p (HD)',
              '480p (SD)',
              '4K (Ultra HD)'
            ],
            '1080p (Full HD)',
          );
          selectedBitrate = _validOption(
            active.bitrateMode,
            const [
              'Auto (Recommended)',
              'High (6000 Kbps)',
              'Medium (3500 Kbps)',
              'Low (1500 Kbps)'
            ],
            'Auto (Recommended)',
          );
          selectedSessionId = active.sessionId;
          selectedMeetingMode = active.meetingMode;
          selectedSourceMode = active.sourceMode;
          _hasEditedFormLocally = false;
        }
        _liveSeconds = active.uptimeSeconds;
        if (active.isLive && !_isSfuConnected && !_isConnectingSfu) {
          unawaited(connectStudioToLiveKit(active.id));
        }
      } else {
        _liveSeconds = 0;
        if (!preserveEditedForm &&
            titleController.text.trim().isEmpty &&
            data.liveSessions.isNotEmpty) {
          final firstSess = data.liveSessions.first;
          selectedSessionId = firstSess.id;
          titleController.text = firstSess.className.isNotEmpty
              ? '${firstSess.className} - ${firstSess.title}'
              : firstSess.title;
          descriptionController.text =
              'Live broadcast for ${firstSess.title} (${firstSess.subject}).';
        }
      }
      _startTicker();
    } else {
      _errorMessage = 'Failed to load broadcast overview';
    }

    _isLoading = false;
    _safeNotifyListeners();
  }

  String _validOption(String val, List<String> allowed, String fallback) {
    if (allowed.contains(val)) return val;
    return fallback;
  }

  Future<bool> saveOrCreateBroadcastSetup() async {
    final title = titleController.text.trim();
    if (title.isEmpty) {
      _errorMessage = 'Stream title cannot be empty.';
      _safeNotifyListeners();
      return false;
    }

    _isSavingSetup = true;
    _safeNotifyListeners();

    bool success = false;
    try {
      final active = _overview?.activeBroadcast;
      if (active == null) {
        final created = await _api.createBroadcast(
          title: title,
          description: descriptionController.text.trim(),
          category: selectedCategory,
          privacy: selectedPrivacy,
          streamQuality: selectedQuality,
          bitrateMode: selectedBitrate,
          sessionId: selectedMeetingMode == 'online' ? selectedSessionId : null,
          meetingMode: selectedMeetingMode,
          sourceMode: selectedSourceMode,
        );
        success = created['success'] == true;
      } else {
        success = await _api.updateBroadcast(
          active.id,
          title: title,
          description: descriptionController.text.trim(),
          category: selectedCategory,
          privacy: selectedPrivacy,
          streamQuality: selectedQuality,
          bitrateMode: selectedBitrate,
          sessionId: selectedMeetingMode == 'online' ? selectedSessionId : null,
          meetingMode: selectedMeetingMode,
          sourceMode: selectedSourceMode,
          clearSession: selectedMeetingMode == 'offline',
        );
      }

      if (success) {
        _hasEditedFormLocally = false;
        await loadOverview();
      }
    } finally {
      _isSavingSetup = false;
      _safeNotifyListeners();
    }
    return success;
  }

  Future<bool> startBroadcast() async {
    _isActionBusy = true;
    _safeNotifyListeners();
    try {
      var active = _overview?.activeBroadcast;
      if (active == null || _hasEditedFormLocally) {
        final saved = await saveOrCreateBroadcastSetup();
        if (!saved) return false;
        active = _overview?.activeBroadcast;
      }
      if (active == null) return false;
      await connectStudioToLiveKit(active.id);
      await _syncStudioMediaStateToBackend();
      final success = await _api.startBroadcast(active.id);
      if (success) {
        await loadOverview();
      }
      return success;
    } finally {
      _isActionBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> pauseBroadcast() async {
    if (_overview?.activeBroadcast == null) return false;
    _isActionBusy = true;
    _safeNotifyListeners();
    try {
      final success = await _api.pauseBroadcast(_overview!.activeBroadcast!.id);
      if (success) await loadOverview();
      return success;
    } finally {
      _isActionBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> resumeBroadcast() async {
    if (_overview?.activeBroadcast == null) return false;
    _isActionBusy = true;
    _safeNotifyListeners();
    try {
      final success =
          await _api.resumeBroadcast(_overview!.activeBroadcast!.id);
      if (success) await loadOverview();
      return success;
    } finally {
      _isActionBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> stopBroadcast() async {
    if (_overview?.activeBroadcast == null) return false;
    _isActionBusy = true;
    _safeNotifyListeners();
    try {
      final success = await _api.stopBroadcast(_overview!.activeBroadcast!.id);
      if (success) {
        _hasEditedFormLocally = false;
        await disconnectStudioLiveKit(releaseMedia: true);
        await loadOverview();
      }
      return success;
    } finally {
      _isActionBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<Map<String, dynamic>> endAndSaveBroadcast() async {
    if (_overview?.activeBroadcast == null) {
      return {'success': false, 'message': 'No active broadcast to save'};
    }
    _isActionBusy = true;
    _safeNotifyListeners();
    try {
      final res =
          await _api.endAndSaveBroadcast(_overview!.activeBroadcast!.id);
      if (res['success'] == true) {
        _hasEditedFormLocally = false;
        await disconnectStudioLiveKit(releaseMedia: true);
        await loadOverview();
        await loadPastStreams();
      }
      return res;
    } finally {
      _isActionBusy = false;
      _safeNotifyListeners();
    }
  }

  Future<bool> sendReactionLike() async {
    final active = _overview?.activeBroadcast;
    if (active == null) return false;
    final res = await _api.sendHeartbeat(active.id, likeDelta: 1);
    if (res != null && res['success'] == true && _overview != null) {
      final newLikes = (res['likesCount'] as num?)?.toInt() ??
          (active.likesCount + 1);
      _overview = BroadcastOverviewData(
        activeBroadcast: active.copyWith(likesCount: newLikes),
        destinations: _overview!.destinations,
        connectedAccounts: _overview!.connectedAccounts,
        analyticsPoints: _overview!.analyticsPoints,
        scheduledBroadcasts: _overview!.scheduledBroadcasts,
        liveSessions: _overview!.liveSessions,
      );
      _safeNotifyListeners();
      return true;
    }
    return false;
  }

  Future<bool> toggleDestination(int destinationId, bool isActive) async {
    final success = await _api.toggleDestination(destinationId, isActive);
    if (success && _overview != null) {
      final updatedList = _overview!.destinations.map((d) {
        if (d.id == destinationId) {
          return d.copyWith(
            isActive: isActive,
            isConnected: isActive,
            syncStatus: isActive
                ? (_overview!.activeBroadcast?.isLive == true
                    ? 'streaming'
                    : 'ready')
                : 'standby',
          );
        }
        return d;
      }).toList();

      _overview = BroadcastOverviewData(
        activeBroadcast: _overview!.activeBroadcast,
        destinations: updatedList,
        connectedAccounts: _overview!.connectedAccounts,
        analyticsPoints: _overview!.analyticsPoints,
        scheduledBroadcasts: _overview!.scheduledBroadcasts,
        liveSessions: _overview!.liveSessions,
      );
      _safeNotifyListeners();
    }
    return success;
  }

  Future<Map<String, dynamic>> connectYouTubeWithGoogle({String? redirectPath}) async {
    _isConnectingOAuth = true;
    _oauthFeedbackMessage = null;
    _safeNotifyListeners();
    try {
      final origin = getCurrentOriginWeb();
      final targetPath = redirectPath ?? Uri.base.path;
      final redirectTo = origin.isNotEmpty
          ? '$origin$targetPath'
          : Uri.base.removeFragment().toString();
      final startRes = await _api.startYouTubeOAuth(
        redirectTo: redirectTo,
        popup: true,
      );
      final authUrl = startRes['authorizeUrl']?.toString() ?? '';
      if (startRes['success'] != true || authUrl.isEmpty) {
        final err = startRes['detail']?.toString() ??
            startRes['message']?.toString() ??
            'Google / YouTube OAuth is not configured on this server.';
        _oauthFeedbackMessage = err;
        _safeNotifyListeners();
        return {'success': false, 'message': err};
      }

      final popRes = await launchOAuthPopupWeb(authUrl);
      if (popRes['blocked'] == true) {
        final fallbackRes = await _api.startYouTubeOAuth(
          redirectTo: redirectTo,
          popup: false,
        );
        final nextUrl = fallbackRes['authorizeUrl']?.toString() ?? authUrl;
        navigateSameTabWeb(nextUrl);
        return {'success': true, 'redirecting': true, 'message': 'Redirecting to Google...'};
      }

      await loadOverview(preserveEditedForm: true);
      if (popRes['success'] == true) {
        final msg = popRes['message']?.toString() ?? 'YouTube channel connected!';
        _oauthFeedbackMessage = msg;
        _safeNotifyListeners();
        return {'success': true, 'message': msg};
      }
      if (popRes['closed'] == true) {
        return {'success': false, 'message': 'Google authorization window closed.'};
      }
      final msg = popRes['message']?.toString() ?? 'YouTube authorization did not complete.';
      _oauthFeedbackMessage = msg;
      _safeNotifyListeners();
      return {'success': false, 'message': msg};
    } finally {
      _isConnectingOAuth = false;
      _safeNotifyListeners();
    }
  }

  Future<Map<String, dynamic>> connectManualPlatformAccount({
    required String platformKey,
    required String channelName,
    String? accountEmail,
    String? serverUrl,
    String? streamKey,
    String? channelUrl,
  }) async {
    final res = await _api.connectManualAccount(
      platformKey: platformKey,
      channelName: channelName,
      accountEmail: accountEmail,
      serverUrl: serverUrl,
      streamKey: streamKey,
      channelUrl: channelUrl,
    );
    if (res['success'] == true) {
      await loadOverview(preserveEditedForm: true);
    }
    return res;
  }

  Future<bool> disconnectPlatformAccount(int accountId) async {
    final ok = await _api.deleteConnectedAccount(accountId);
    if (ok) {
      await loadOverview(preserveEditedForm: true);
    }
    return ok;
  }

  Future<Map<String, dynamic>> attachAccountToBroadcast(int accountId) async {
    var active = _overview?.activeBroadcast;
    if (active == null) {
      if (titleController.text.trim().isEmpty) {
        titleController.text = 'Live Simulcast Broadcast';
      }
      final created = await saveOrCreateBroadcastSetup();
      if (!created) {
        return {'success': false, 'message': 'Could not initialize broadcast setup.'};
      }
      active = _overview?.activeBroadcast;
    }
    if (active == null) {
      return {'success': false, 'message': 'No active broadcast session.'};
    }
    final res = await _api.attachAccountDestination(
      broadcastId: active.id,
      accountId: accountId,
      title: titleController.text.trim().isNotEmpty ? titleController.text.trim() : active.title,
      description: descriptionController.text.trim(),
      privacy: selectedPrivacy,
      streamQuality: selectedQuality,
    );
    if (res['success'] == true) {
      await loadOverview(preserveEditedForm: true);
    }
    return res;
  }

  Future<Map<String, dynamic>> attachAllConnectedAccountsToBroadcast() async {
    var active = _overview?.activeBroadcast;
    if (active == null) {
      if (titleController.text.trim().isEmpty) {
        titleController.text = 'Live Simulcast Broadcast';
      }
      final created = await saveOrCreateBroadcastSetup();
      if (!created) {
        return {'success': false, 'message': 'Could not initialize broadcast setup.'};
      }
      active = _overview?.activeBroadcast;
    }
    if (active == null) {
      return {'success': false, 'message': 'No active broadcast session.'};
    }
    final res = await _api.attachAllAccounts(active.id);
    if (res['success'] == true || (res['attached'] as num? ?? 0) > 0) {
      await loadOverview(preserveEditedForm: true);
    }
    return res;
  }

  Future<bool> addDestination({
    required String platformKey,
    required String name,
    required String rtmpUrl,
    required String streamKey,
  }) async {
    var active = _overview?.activeBroadcast;
    if (active == null) {
      if (titleController.text.trim().isEmpty) {
        titleController.text = 'Class Live Broadcast';
      }
      final created = await saveOrCreateBroadcastSetup();
      if (!created) return false;
      active = _overview?.activeBroadcast;
    }
    if (active == null) return false;
    final success = await _api.addDestination(
      broadcastId: active.id,
      platformKey: platformKey,
      name: name,
      rtmpUrl: rtmpUrl,
      streamKey: streamKey,
    );
    if (success) {
      await loadOverview(preserveEditedForm: true);
    }
    return success;
  }

  Future<bool> updateDestination({
    required int destinationId,
    required String name,
    required String rtmpUrl,
    required String streamKey,
  }) async {
    final success = await _api.updateDestination(
      destinationId: destinationId,
      name: name,
      rtmpUrl: rtmpUrl,
      streamKey: streamKey,
    );
    if (success) {
      await loadOverview(preserveEditedForm: true);
    }
    return success;
  }

  Future<Map<String, dynamic>> testDestination(int destinationId) async {
    final res = await _api.testDestination(destinationId);
    if (res['success'] == true) {
      await loadOverview(preserveEditedForm: true);
    }
    return res;
  }

  Future<bool> deleteDestination(int destinationId) async {
    final success = await _api.deleteDestination(destinationId);
    if (success) {
      await loadOverview(preserveEditedForm: true);
    }
    return success;
  }

  Future<void> loadScheduledBroadcasts() async {
    _isLoading = true;
    _safeNotifyListeners();
    _scheduledList = await _api.fetchScheduledBroadcasts();
    _isLoading = false;
    _safeNotifyListeners();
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
    final success = await _api.scheduleBroadcast(
      title: title,
      description: description,
      classSubject: classSubject,
      scheduledTime: scheduledTime,
      platform: platform,
      privacy: privacy,
      quality: quality,
      sessionId: sessionId,
    );
    if (success) {
      await loadScheduledBroadcasts();
      await loadOverview(preserveEditedForm: true);
    }
    return success;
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
    final success = await _api.updateScheduledBroadcast(
      broadcastId,
      title: title,
      description: description,
      classSubject: classSubject,
      scheduledTime: scheduledTime,
      platform: platform,
      privacy: privacy,
      quality: quality,
    );
    if (success) {
      await loadScheduledBroadcasts();
      await loadOverview(preserveEditedForm: true);
    }
    return success;
  }

  Future<bool> goLiveScheduledBroadcast(int broadcastId) async {
    final success = await _api.goLiveScheduledBroadcast(broadcastId);
    if (success) {
      _hasEditedFormLocally = false;
      _selectedTabIndex = 0;
      await loadScheduledBroadcasts();
      await loadOverview();
    }
    return success;
  }

  Future<bool> deleteScheduledBroadcast(int broadcastId) async {
    final success = await _api.deleteScheduledBroadcast(broadcastId);
    if (success) {
      await loadScheduledBroadcasts();
      await loadOverview(preserveEditedForm: true);
    }
    return success;
  }

  Future<void> loadPastStreams() async {
    _isLoading = true;
    _safeNotifyListeners();
    _pastStreams = await _api.fetchPastStreams();
    _isLoading = false;
    _safeNotifyListeners();
  }

  Future<bool> deletePastStream(int broadcastId) async {
    final success = await _api.deletePastStream(broadcastId);
    if (success) {
      await loadPastStreams();
      await loadAnalytics();
    }
    return success;
  }

  Future<void> loadAnalytics() async {
    _isLoading = true;
    _safeNotifyListeners();
    _analytics = await _api.fetchAnalytics();
    _isLoading = false;
    _safeNotifyListeners();
  }

  Future<void> loadSettings() async {
    _isLoading = true;
    _safeNotifyListeners();
    _settings = await _api.fetchSettings();
    _isLoading = false;
    _safeNotifyListeners();
  }

  Future<bool> updateSettings(BroadcastSettingsData settings) async {
    final success = await _api.updateSettings(settings);
    if (success) {
      _settings = settings;
      _safeNotifyListeners();
    }
    return success;
  }

  @override
  void dispose() {
    _isDisposed = true;
    _tickerTimer?.cancel();
    unawaited(disconnectStudioLiveKit(releaseMedia: true));
    titleController.dispose();
    descriptionController.dispose();
    super.dispose();
  }
}
