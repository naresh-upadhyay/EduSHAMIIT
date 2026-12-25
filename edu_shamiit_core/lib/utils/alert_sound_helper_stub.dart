import 'package:flutter/services.dart';

void playAlertChimeImpl() {
  try {
    SystemSound.play(SystemSoundType.alert);
  } catch (_) {}
}
