/// Fallback stub for environments without dart:io or dart:html.
String getWebHostname() => '127.0.0.1';

bool get isAndroidNative => false;

Future<bool> isAndroidEmulatorPlatform() async => false;

Future<bool> probeLocalServer(
  String baseUrl, {
  Duration timeout = const Duration(milliseconds: 650),
}) async =>
    false;
