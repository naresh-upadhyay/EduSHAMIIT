import 'alert_sound_helper_stub.dart'
    if (dart.library.js_interop) 'alert_sound_helper_web.dart';

/// Plays a subtle in-app notification chime when enabled.
void playAlertChime() => playAlertChimeImpl();
