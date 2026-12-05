import 'package:http/http.dart' as http;

/// Returns the browser's hostname (e.g. "192.168.1.10" or "localhost").
/// Uses Uri.base (works without dart:html imports).
String getWebHostname() {
  final host = Uri.base.host.trim();
  if (host.isEmpty || host == '::1' || host == '[::1]') {
    return '127.0.0.1';
  }
  return host;
}

bool get isAndroidNative => false;

Future<bool> isAndroidEmulatorPlatform() async => false;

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
