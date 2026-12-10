import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:web/web.dart' as web;

Future<bool> isAndroidEmulatorPlatform() async => false;

bool get isAndroidNative => false;

String getWebHostname() => web.window.location.hostname;

String getWebOrigin() => web.window.location.origin;

Future<bool> probeLocalServer(
  String baseUrl, {
  Duration timeout = const Duration(milliseconds: 1200),
}) async {
  try {
    final uri = Uri.parse('$baseUrl/health');
    final res = await http.get(uri).timeout(timeout);
    return res.statusCode >= 200 && res.statusCode < 500;
  } catch (_) {
    return false;
  }
}

/// Probes `$baseOrigin/api/health` and confirms it returns a JSON EduSHAMIIT
/// backend health payload (not an SPA `index.html` fallback from GitHub Pages).
Future<bool> probeEduShamiitGateway(
  String baseOrigin, {
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  try {
    final clean = baseOrigin.replaceAll(RegExp(r'/+$'), '');
    if (clean.isEmpty) return false;
    final uri = Uri.parse('$clean/api/health');
    final res = await http
        .get(uri, headers: {'Accept': 'application/json'})
        .timeout(timeout);
    if (res.statusCode != 200) return false;
    final ctype = (res.headers['content-type'] ?? '').toLowerCase();
    if (!ctype.contains('application/json')) return false;
    final body = jsonDecode(res.body);
    return body is Map &&
        body['status']?.toString().toLowerCase() == 'healthy' &&
        res.body.toLowerCase().contains('edushamiit');
  } catch (_) {
    return false;
  }
}
