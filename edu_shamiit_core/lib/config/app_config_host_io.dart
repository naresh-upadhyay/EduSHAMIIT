import 'dart:io' show Platform;
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

const MethodChannel _deviceInfoChannel =
    MethodChannel('com.shamiit.edu/device_info');

String getWebHostname() => '127.0.0.1';

bool get isAndroidNative => Platform.isAndroid;

Future<bool> isAndroidEmulatorPlatform() async {
  if (!Platform.isAndroid) return false;
  try {
    final res = await _deviceInfoChannel.invokeMethod<bool>('isEmulator');
    return res ?? false;
  } catch (_) {
    return false;
  }
}

Future<bool> probeLocalServer(
  String baseUrl, {
  Duration timeout = const Duration(milliseconds: 650),
}) async {
  try {
    final uri = Uri.parse('$baseUrl/health');
    final resp = await http.get(uri).timeout(timeout);
    return resp.statusCode >= 200 && resp.statusCode < 500;
  } catch (_) {
    return false;
  }
}
