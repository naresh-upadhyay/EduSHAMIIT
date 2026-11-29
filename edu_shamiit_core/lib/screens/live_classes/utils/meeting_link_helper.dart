import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb;
import '../../../config/app_config.dart';

/// Shared helper for generating, parsing, and normalizing unique in-app
/// meeting URLs (`/meet/<code_or_id>`) and external conference links.
class MeetingLinkHelper {
  static final Random _secureRandom = Random.secure();
  static const String _codeChars = 'abcdefghjkmnpqrstuvwxyz23456789';
  static const String _alphaChars = 'abcdefghjkmnpqrstuvwxyz';
  static const String _hexChars = '0123456789abcdef';

  static String _randomFrom(String alphabet, int length) {
    return List.generate(
      length,
      (_) => alphabet[_secureRandom.nextInt(alphabet.length)],
    ).join();
  }

  /// Generates a Google-Meet-style unique room code such as `edu-k8m2-p4q9`.
  static String generateUniqueMeetCode() {
    return 'edu-${_randomFrom(_codeChars, 4)}-${_randomFrom(_codeChars, 4)}';
  }

  /// Resolves the live browser origin on Web (e.g. `http://localhost:59553`)
  /// or `AppConfig.baseUrl` on native targets.
  static String getWebOrigin() {
    if (kIsWeb) {
      final origin = Uri.base.origin;
      if (origin.isNotEmpty && origin != 'null' && !origin.startsWith('file:')) {
        return origin.replaceAll(RegExp(r'/$'), '');
      }
    }
    return AppConfig.baseUrl.replaceAll(RegExp(r'/$'), '');
  }

  /// Builds a real, clickable unique meeting URL on the active app origin.
  static String buildUniqueMeetingUrl({String? code}) {
    final cleanCode = (code != null && code.trim().isNotEmpty)
        ? code.trim()
        : generateUniqueMeetCode();
    return '${getWebOrigin()}/meet/$cleanCode';
  }

  /// Generates a properly formatted unique meeting URL for the chosen provider.
  static String buildProviderAutoLink(String provider) {
    switch (provider.trim().toLowerCase()) {
      case 'google_meet':
        return 'https://meet.google.com/${_randomFrom(_alphaChars, 3)}-${_randomFrom(_alphaChars, 4)}-${_randomFrom(_alphaChars, 3)}';
      case 'zoom':
        final meetingNum = '${1 + _secureRandom.nextInt(9)}${_randomFrom('0123456789', 9)}';
        final pwd = _randomFrom('${_alphaChars}ABCDEFGHJKLMNPQRSTUVWXYZ23456789', 16);
        return 'https://zoom.us/j/$meetingNum?pwd=$pwd';
      case 'teams':
        final threadHex = _randomFrom(_hexChars, 24);
        return 'https://teams.microsoft.com/l/meetup-join/19%3ameeting_$threadHex%40thread.v2/0';
      case 'edushamiit':
      case 'livekit':
      case 'custom':
      default:
        return buildUniqueMeetingUrl();
    }
  }

  /// True when [rawUrlOrCode] points to an EduSHAMIIT in-app meeting room
  /// (either new `/meet/...` URLs, legacy `meet.edushamiit.com` URLs, or room codes).
  static bool isInternalMeetingUrl(String? rawUrlOrCode) {
    if (rawUrlOrCode == null) return false;
    final val = rawUrlOrCode.trim();
    if (val.isEmpty) return false;
    final lower = val.toLowerCase();

    if (lower.startsWith('/meet/') ||
        lower.contains('/meet/') ||
        lower.contains('edushamiit.com') ||
        lower.contains('shamiit.com/meet')) {
      return true;
    }

    // Raw room code / UUID without scheme
    if (!lower.startsWith('http://') && !lower.startsWith('https://')) {
      return true;
    }

    // Same-origin URL with /meet/ or /cls/ or /c/
    try {
      final uri = Uri.parse(val);
      final webOrigin = getWebOrigin().toLowerCase();
      if (val.toLowerCase().startsWith(webOrigin) &&
          (uri.path.contains('/meet/') ||
              uri.path.contains('/cls/') ||
              uri.path.contains('/c/') ||
              uri.queryParameters.containsKey('code'))) {
        return true;
      }
    } catch (_) {}

    return false;
  }

  /// Extracts the meeting reference (room code or live_class UUID) from a URL or code.
  static String? extractMeetingRef(String? rawUrlOrCode) {
    if (rawUrlOrCode == null) return null;
    final trimmed = rawUrlOrCode.trim();
    if (trimmed.isEmpty) return null;

    try {
      final uri = Uri.parse(trimmed);
      final qCode = uri.queryParameters['code'] ?? uri.queryParameters['room'];
      if (qCode != null && qCode.trim().isNotEmpty) {
        return qCode.trim();
      }
      final segs = uri.pathSegments.where((s) => s.trim().isNotEmpty).toList();
      if (segs.isNotEmpty) {
        return segs.last.trim();
      }
    } catch (_) {}

    final noQuery = trimmed.split('?').first.replaceAll(RegExp(r'/+$'), '');
    if (noQuery.contains('/')) {
      final last = noQuery.split('/').last.trim();
      return last.isNotEmpty ? last : null;
    }
    return noQuery;
  }

  /// Normalizes stored/legacy meeting URLs (like `meet.edushamiit.com/cls/123` or `/meet/abc`)
  /// into a real clickable URL on the active app origin.
  static String normalizeDisplayUrl(String? rawUrl, {String? fallbackCode}) {
    if (rawUrl == null || rawUrl.trim().isEmpty) {
      return buildUniqueMeetingUrl(code: fallbackCode);
    }
    if (isInternalMeetingUrl(rawUrl)) {
      final ref = extractMeetingRef(rawUrl) ?? fallbackCode;
      return buildUniqueMeetingUrl(code: ref);
    }
    return rawUrl.trim();
  }

  /// Builds the GoRouter route path `/meet/<ref>` with optional token credentials.
  static String buildMeetingRoutePath(
    String meetingRef, {
    String? token,
    bool startIfHost = false,
  }) {
    final encodedRef = Uri.encodeComponent(meetingRef.trim());
    final query = <String, String>{};
    if (token != null && token.trim().isNotEmpty) {
      query['token'] = token.trim();
    }
    if (startIfHost) {
      query['start'] = '1';
    }
    return Uri(path: '/meet/$encodedRef', queryParameters: query.isEmpty ? null : query).toString();
  }
}
