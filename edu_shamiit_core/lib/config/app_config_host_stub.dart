import 'dart:async';

Future<bool> isAndroidEmulatorPlatform() async => false;

bool get isAndroidNative => false;

String getWebHostname() => '';

String getWebOrigin() => '';

Future<bool> probeLocalServer(
  String baseUrl, {
  Duration timeout = const Duration(milliseconds: 1200),
}) async => false;

Future<bool> probeEduShamiitGateway(
  String baseOrigin, {
  Duration timeout = const Duration(milliseconds: 1500),
}) async => false;
