import 'dart:io' show Platform;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_webrtc/flutter_webrtc.dart' as webrtc;

/// Cross-platform guard for WebRTC / LiveKit screen sharing.
///
/// On Android 10–15+, MediaProjection requires BOTH:
/// 1. User capture consent via [webrtc.Helper.requestCapturePermission] BEFORE
///    starting a `mediaProjection` foreground service (enforced on Android 14+).
/// 2. An active foreground service with `foregroundServiceType="mediaProjection"`
///    running before `MediaProjectionManager.getMediaProjection()` is invoked.
class ScreenShareService {
  static const MethodChannel _channel =
      MethodChannel('com.shamiit.edu/screen_share');
  static bool _isRunning = false;

  /// Requests MediaProjection permission on Android and starts the native
  /// foreground service so subsequent `createScreenShareTrack` / `getDisplayMedia`
  /// calls succeed without SecurityException crashes.
  static Future<bool> prepareForScreenShare() async {
    if (kIsWeb) return true;
    try {
      if (Platform.isAndroid) {
        final granted = await webrtc.Helper.requestCapturePermission();
        if (!granted) return false;
        return await startService();
      }
      return true;
    } catch (e) {
      debugPrint('[ScreenShareService] prepareForScreenShare error: $e');
      return false;
    }
  }

  static Future<bool> startService() async {
    if (kIsWeb || !Platform.isAndroid) return true;
    if (_isRunning) return true;
    try {
      final started = await _channel.invokeMethod<bool>('startService');
      _isRunning = started ?? true;
      return _isRunning;
    } catch (e) {
      debugPrint('[ScreenShareService] startService error: $e');
      return false;
    }
  }

  static Future<void> stopService() async {
    if (kIsWeb || !Platform.isAndroid) return;
    if (!_isRunning) return;
    try {
      await _channel.invokeMethod('stopService');
    } catch (e) {
      debugPrint('[ScreenShareService] stopService error: $e');
    } finally {
      _isRunning = false;
    }
  }
}
