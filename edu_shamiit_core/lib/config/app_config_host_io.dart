import 'dart:async';
import 'dart:io';

Future<bool> isAndroidEmulatorPlatform() async {
  if (!Platform.isAndroid) return false;
  try {
    final result = await Process.run('getprop', ['ro.kernel.qemu']);
    if (result.stdout.toString().trim() == '1') return true;
    final fingerprint = await Process.run('getprop', ['ro.build.fingerprint']);
    final fp = fingerprint.stdout.toString().toLowerCase();
    if (fp.contains('generic') ||
        fp.contains('emulator') ||
        fp.contains('sdk_gphone') ||
        fp.contains('vbox')) {
      return true;
    }
    final hardware = await Process.run('getprop', ['ro.hardware']);
    final hw = hardware.stdout.toString().toLowerCase();
    return hw.contains('ranchu') || hw.contains('goldfish');
  } catch (_) {
    return false;
  }
}

String getWebHostname() => '';

bool get isAndroidNative => Platform.isAndroid;

String getWebOrigin() => '';

Future<bool> probeLocalServer(
  String baseUrl, {
  Duration timeout = const Duration(milliseconds: 1200),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    final request = await client.getUrl(Uri.parse('$baseUrl/health')).timeout(timeout);
    final response = await request.close().timeout(timeout);
    await response.drain<void>();
    return response.statusCode >= 200 && response.statusCode < 500;
  } catch (_) {
    return false;
  } finally {
    client.close(force: true);
  }
}

Future<bool> probeEduShamiitGateway(
  String baseOrigin, {
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  return false;
}
