import 'package:livekit_client/livekit_client.dart' as lk;
import '../models/broadcast_models.dart';

class WhiteboardStreamBridge {
  static Future<lk.LocalVideoTrack?> createVideoTrack({
    required String boardTheme,
    required List<StudioWhiteboardStroke> strokes,
    StudioWhiteboardStroke? activeStroke,
    String? badgeLabel,
  }) async {
    return null;
  }

  static void renderFrame({
    required String boardTheme,
    required List<StudioWhiteboardStroke> strokes,
    StudioWhiteboardStroke? activeStroke,
    String? badgeLabel,
  }) {}

  static Future<void> stopCapture() async {}
}
