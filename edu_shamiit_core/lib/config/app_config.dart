import 'package:flutter/foundation.dart'
    show debugPrint, kIsWeb, kReleaseMode, visibleForTesting;
import 'app_config_host.dart';

/// Application configuration constants
class AppConfig {
  static String contactEmail = '';
  static String contactPhone = '';
  static String contactAddress = '';
  static String liveChatInfo = 'Available in the application';
  static String supportHours = 'Mon - Sat: 9:00 AM - 6:00 PM';
  static String primaryAccentHex = '#4F46E5';
  static String defaultTimezone = '(UTC+05:30) Asia/Kolkata';
  static String dateFormat = 'May 24, 2025 (MMM DD, YYYY)';
  static String timeFormat = '12 Hour (hh:mm AM/PM)';
  static String footerDesc = 'An all-in-one institute management system designed to simplify administration, improve communication and enhance overall efficiency.';
  static String footerCopyright = '© 2026 EduSHAMIIT. All rights reserved.';
  static List<FooterLink> footerQuickLinks = [
    FooterLink(label: 'Home', url: '/'),
    FooterLink(label: 'Features', url: '/#features'),
    FooterLink(label: 'Modules', url: '/modules'),
    FooterLink(label: 'Pricing', url: '/#pricing'),
    FooterLink(label: 'About Us', url: '/#about'),
    FooterLink(label: 'Careers', url: '/careers'),
    FooterLink(label: 'Contact Us', url: '/contact'),
    FooterLink(label: 'FAQ', url: '/faq'),
    FooterLink(label: 'Help Center', url: '/help-center'),
  ];
  static List<FooterLink> footerModules = [
    FooterLink(label: 'Student Management', url: '/modules'),
    FooterLink(label: 'Attendance Management', url: '/modules'),
    FooterLink(label: 'Examination Management', url: '/modules'),
    FooterLink(label: 'Fee Management', url: '/modules'),
    FooterLink(label: 'Transport Management', url: '/modules'),
    FooterLink(label: 'Library Management', url: '/modules'),
  ];
  static List<FooterLink> footerSupport = [
    FooterLink(label: 'Help Center', url: '/help-center'),
    FooterLink(label: 'User Guides', url: '/user-guides'),
    FooterLink(label: 'FAQ\'s', url: '/faq'),
    FooterLink(label: 'Privacy Policy', url: '/privacy-policy'),
    FooterLink(label: 'Terms & Conditions', url: '/terms-conditions'),
  ];
  static List<FooterSocialLink> footerSocialLinks = [
    FooterSocialLink(platform: 'facebook', url: 'https://facebook.com'),
    FooterSocialLink(platform: 'instagram', url: 'https://instagram.com'),
    FooterSocialLink(platform: 'email', url: 'mailto:support@shamiit.com'),
    FooterSocialLink(platform: 'youtube', url: 'https://youtube.com'),
  ];

  // ─── Compile-time overrides (--dart-define) ──────────────────────────────
  static const String _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const String _envCentralAuthUrl = String.fromEnvironment('CENTRAL_AUTH_URL');
  static const bool _forceLiveApi = bool.fromEnvironment('USE_LIVE_API');
  static const bool _forceLocalApi = bool.fromEnvironment('USE_LOCAL_API');

  // ─── Production Cloud URLs ───────────────────────────────────────────────
  static const String _productionApiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://eduapi.shamiit.com',
  );
  static const String _productionCentralAuthUrl = String.fromEnvironment(
    'CENTRAL_AUTH_URL',
    defaultValue: 'https://shamiit.com',
  );
  static const String _productionSupabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://eduapi.shamiit.com',
  );

  // ─── Runtime environment state ───────────────────────────────────────────
  static bool _initialized = false;
  static bool _isEmulator = false;
  // Safe default before initialize(): native builds default to live cloud API
  // so physical phones never accidentally target 127.0.0.1.
  static bool _useLiveRuntime = !kIsWeb;
  static String? _runtimeLocalSupabaseUrl;
  static String? _runtimeWebSameOrigin;
  static String? _runtimeCentralAuthUrl;

  static bool get isEmulator => _isEmulator;
  static bool get isUsingLiveApi => _isProduction;
  static bool get isUsingSameOriginGateway =>
      kIsWeb && _runtimeWebSameOrigin != null && _runtimeWebSameOrigin!.isNotEmpty;

  /// Resolves the backend URL dynamically at app startup:
  /// - Explicit `--dart-define=API_BASE_URL` / `USE_LIVE_API` / `USE_LOCAL_API` always win.
  /// - Web on a live domain probes same-origin `/api/health` first so custom domains work automatically.
  /// - Web on localhost / LAN (`localhost`, `127.0.0.1`, private IPs, `*.local`) uses the local gateway (`http://<host>:8082`).
  /// - Physical Android phones default to the configured `API_BASE_URL`.
  /// - Android emulators and local desktop dev builds use the local gateway (`http://10.0.2.2:8082` / `http://127.0.0.1:8082`).
  /// - Native release builds (`kReleaseMode`) use the configured live API unless `USE_LOCAL_API=true` is passed.
  static Future<void> initialize({bool forceRefresh = false}) async {
    if (_initialized && !forceRefresh) return;

    if (_envApiBaseUrl.isNotEmpty || _forceLiveApi) {
      _useLiveRuntime = true;
      _initialized = true;
      debugPrint('[AppConfig] Forced live/custom API: $baseUrl');
      return;
    }

    if (!kIsWeb) {
      _isEmulator = await isAndroidEmulatorPlatform();

      if (_forceLocalApi) {
        _useLiveRuntime = false;
        await _resolveLocalSupabaseUrl();
        _initialized = true;
        debugPrint('[AppConfig] Forced local API: $baseUrl (emulator=$_isEmulator)');
        return;
      }

      // Physical Android phones cannot reach host loopback 127.0.0.1 over Wi-Fi/mobile data,
      // so route straight to live cloud API just like edu_shamiit_payment_bridge.
      if (isAndroidNative && !_isEmulator) {
        _useLiveRuntime = true;
        _initialized = true;
        debugPrint('[AppConfig] Physical Android device detected -> using live API: $baseUrl');
        return;
      }

      if (kReleaseMode) {
        _useLiveRuntime = true;
        _initialized = true;
        debugPrint('[AppConfig] Release build detected -> using live API: $baseUrl');
        return;
      }

      // Android emulator and local desktop dev builds always target local backend.
      _useLiveRuntime = false;
      await _resolveLocalSupabaseUrl();
      _initialized = true;
      debugPrint(
        '[AppConfig] Native initialized (emulator=$_isEmulator, live=$_useLiveRuntime) -> $baseUrl (supabase=$supabaseUrl)',
      );
      return;
    }

    // Flutter Web: route by browser host dynamically.
    final host = getWebHostname();
    final webOrigin = getWebOrigin().replaceAll(RegExp(r'/+$'), '');
    final isLocal = isWebLocalHost(host);
    // When served by our own Nginx/Caddy gateway (custom domains, self-hosted UI,
    // or local docker nginx ports like :8082 / :8085), `/api/health` returns JSON
    // from the same origin, avoiding CORS and CSP cross-port issues.
    if (webOrigin.isNotEmpty && await probeEduShamiitGateway(webOrigin)) {
      _runtimeWebSameOrigin = webOrigin;
      _runtimeLocalSupabaseUrl = webOrigin;
      _useLiveRuntime = !isLocal;
      _initialized = true;
      debugPrint(
        '[AppConfig] Same-origin gateway detected (host=$host, local=$isLocal, sameOrigin=$_runtimeWebSameOrigin) -> $baseUrl',
      );
      return;
    }

    _runtimeWebSameOrigin = null;
    if (!isLocal) {
      _useLiveRuntime = true;
      _initialized = true;
      debugPrint(
        '[AppConfig] Live web host detected (host=$host) -> $baseUrl',
      );
      return;
    }

    _useLiveRuntime = false;
    await _resolveLocalSupabaseUrl(hostOverride: host);
    _initialized = true;
    debugPrint(
      '[AppConfig] Local web initialized (host=$host, live=$_useLiveRuntime) -> $baseUrl (supabase=$supabaseUrl)',
    );
  }

  static Future<void> _resolveLocalSupabaseUrl({String? hostOverride}) async {
    final targetHost = hostOverride ?? _host;
    final gatewayUrl = 'http://$targetHost:8082';
    // Prefer probing the healthy local Nginx gateway first so Chrome DevTools
    // doesn't log a noisy 401 Unauthorized from direct Kong `:8000/health`.
    if (await probeEduShamiitGateway(gatewayUrl, timeout: const Duration(milliseconds: 1200)) ||
        await probeLocalServer(gatewayUrl, timeout: const Duration(milliseconds: 1200))) {
      _runtimeLocalSupabaseUrl = gatewayUrl;
      return;
    }
    final kongUrl = 'http://$targetHost:8000';
    final kongReachable = await probeLocalServer(kongUrl, timeout: const Duration(milliseconds: 1200));
    _runtimeLocalSupabaseUrl = kongReachable ? kongUrl : gatewayUrl;
  }

  @visibleForTesting
  static void configureForTesting({
    required bool useLiveApi,
    bool isEmulator = false,
    String? supabaseUrl,
    String? webSameOrigin,
  }) {
    _useLiveRuntime = useLiveApi;
    _isEmulator = isEmulator;
    _runtimeLocalSupabaseUrl = supabaseUrl;
    _runtimeWebSameOrigin = webSameOrigin?.replaceAll(RegExp(r'/+$'), '');
    _initialized = true;
  }

  @visibleForTesting
  static void resetForTesting() {
    _initialized = false;
    _isEmulator = false;
    _useLiveRuntime = !kIsWeb;
    _runtimeLocalSupabaseUrl = null;
    _runtimeWebSameOrigin = null;
  }

  static bool isWebLocalHost(String host) {
    final h = host.trim().toLowerCase();
    if (h == 'localhost' ||
        h == '127.0.0.1' ||
        h == '0.0.0.0' ||
        h == '::1' ||
        h == '[::1]' ||
        h.startsWith('192.168.') ||
        h.startsWith('10.') ||
        h.endsWith('.local')) {
      return true;
    }
    if (h.startsWith('172.')) {
      final parts = h.split('.');
      if (parts.length == 4) {
        final secondOctet = int.tryParse(parts[1]);
        if (secondOctet != null && secondOctet >= 16 && secondOctet <= 31) {
          return true;
        }
      }
    }
    return false;
  }

  // ─── Dynamic host detection ───────────────────────────────────────────────
  static String get _host {
    if (kIsWeb) {
      return getWebHostname();
    }
    if (isAndroidNative && _isEmulator) {
      return '10.0.2.2';
    }
    return '127.0.0.1';
  }

  /// Returns true when using cloud/production API, false when using local dev gateway
  static bool get _isProduction {
    if (_envApiBaseUrl.isNotEmpty || _forceLiveApi) return true;
    if (_forceLocalApi) return false;
    if (_initialized) return _useLiveRuntime;
    if (!kIsWeb) return true;
    return !isWebLocalHost(_host);
  }

  // ─── API Configuration ───────────────────────────────────────────────────
  /// Base URL for the backend API
  static String get baseUrl {
    if (_envApiBaseUrl.isNotEmpty) {
      return _envApiBaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    if (kIsWeb &&
        _runtimeWebSameOrigin != null &&
        _runtimeWebSameOrigin!.isNotEmpty) {
      return _runtimeWebSameOrigin!;
    }
    if (_isProduction) {
      return _productionApiUrl.replaceAll(RegExp(r'/+$'), '');
    }
    return 'http://$_host:8082';
  }

  /// API base URL with /api prefix
  static String get apiBaseUrl => '$baseUrl/api';

  /// Sets runtime-discovered centralized auth origin (from `/api/public/tenant-by-host`).
  static void setCentralAuthBaseUrl(String? url) {
    final clean = (url ?? '').trim().replaceAll(RegExp(r'/+$'), '');
    _runtimeCentralAuthUrl =
        clean.startsWith('http://') || clean.startsWith('https://')
            ? clean
            : null;
  }

  /// Single canonical centralized auth origin (`https://shamiit.com` in production,
  /// `http://<local-host>:9080` in local dev) so dynamic custom partner/institute
  /// domains share one central GCP OAuth callback without per-domain redirect URIs.
  static String get centralAuthBaseUrl {
    if (_envCentralAuthUrl.isNotEmpty) {
      return _envCentralAuthUrl.replaceAll(RegExp(r'/+$'), '');
    }
    if (_runtimeCentralAuthUrl != null && _runtimeCentralAuthUrl!.isNotEmpty) {
      return _runtimeCentralAuthUrl!;
    }
    if (kIsWeb && isWebLocalHost(_host)) {
      return 'http://$_host:9080';
    }
    if (_isProduction) {
      return _productionCentralAuthUrl.replaceAll(RegExp(r'/+$'), '');
    }
    return 'http://$_host:9080';
  }

  /// Active portal origin without trailing slash.
  /// On Web, uses the browser's current origin so every custom domain generates its own links.
  /// On native builds, falls back to [baseUrl].
  static String get portalOrigin {
    if (kIsWeb) {
      final webOrigin = getWebOrigin().trim().replaceAll(RegExp(r'/+$'), '');
      if (webOrigin.startsWith('http://') || webOrigin.startsWith('https://')) {
        return webOrigin;
      }
      if (Uri.base.hasAuthority) {
        final origin = Uri.base.origin.replaceAll(RegExp(r'/+$'), '');
        if (origin.startsWith('http://') || origin.startsWith('https://')) {
          return origin;
        }
      }
    }
    if (_runtimeWebSameOrigin != null && _runtimeWebSameOrigin!.isNotEmpty) {
      return _runtimeWebSameOrigin!;
    }
    return baseUrl.replaceAll(RegExp(r'/+$'), '');
  }

  /// Resolves a portal-relative path (e.g. `/notices/123`) against [portalOrigin].
  static String buildPortalUrl(String path) {
    final normalized = path.startsWith('/') ? path : '/$path';
    final origin = portalOrigin;
    return origin.isNotEmpty ? '$origin$normalized' : normalized;
  }

  /// Returns true if [rawUrl] is an HTTP(S) URL matching [portalOrigin].
  static bool isSameOriginUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!trimmed.startsWith('http://') && !trimmed.startsWith('https://')) {
      return false;
    }
    final origin = portalOrigin;
    if (origin.isEmpty) return false;
    try {
      final u = Uri.parse(trimmed);
      final o = Uri.parse(origin);
      final uPort = u.hasPort ? u.port : (u.scheme == 'https' ? 443 : 80);
      final oPort = o.hasPort ? o.port : (o.scheme == 'https' ? 443 : 80);
      return u.scheme.toLowerCase() == o.scheme.toLowerCase() &&
          u.host.toLowerCase() == o.host.toLowerCase() &&
          uPort == oPort;
    } catch (_) {
      return false;
    }
  }

  /// Strips [portalOrigin] from an absolute URL so in-app navigation stays relative.
  static String toRelativeIfSameOrigin(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (!isSameOriginUrl(trimmed)) return trimmed;
    try {
      final u = Uri.parse(trimmed);
      final buf = StringBuffer(u.path.isEmpty ? '/' : u.path);
      if (u.hasQuery) buf.write('?${u.query}');
      if (u.hasFragment) buf.write('#${u.fragment}');
      return buf.toString();
    } catch (_) {
      return trimmed;
    }
  }

  /// Supabase URL — uses same-origin gateway or cloud Supabase in production, local Kong/Nginx in dev
  static String get supabaseUrl {
    if (_envSupabaseUrl.isNotEmpty) {
      return _envSupabaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    if (kIsWeb &&
        _runtimeWebSameOrigin != null &&
        _runtimeWebSameOrigin!.isNotEmpty) {
      return _runtimeWebSameOrigin!;
    }
    if (_isProduction) {
      return _productionSupabaseUrl.replaceAll(RegExp(r'/+$'), '');
    }
    return _runtimeLocalSupabaseUrl ?? 'http://$_host:8000';
  }

  /// Resolves LiveKit SFU WebSocket URL dynamically for live classes and proctoring.
  static String resolveSfuUrl(String? rawSfuUrl) {
    String sfuUrl = (rawSfuUrl ?? '').trim();
    if (sfuUrl.contains('//livekit:')) {
      sfuUrl = sfuUrl.replaceAll('//livekit:', '//localhost:');
    }

    if (_isProduction) {
      final prodUri = Uri.parse(_productionApiUrl);
      final wsScheme = prodUri.scheme == 'http' ? 'ws' : 'wss';
      if (sfuUrl.isEmpty) {
        return _replaceWithProdHost(Uri(), prodUri, wsScheme);
      }
      try {
        final uri = Uri.parse(sfuUrl);
        final internalHosts = [
          'livekit',
          'localhost',
          '127.0.0.1',
          '10.0.2.2',
        ];
        if (internalHosts.contains(uri.host)) {
          return _replaceWithProdHost(uri, prodUri, wsScheme);
        }
      } catch (_) {}
    } else {
      if (sfuUrl.isEmpty) {
        return 'ws://$_host:8082';
      }
      try {
        final uri = Uri.parse(sfuUrl);
        final localTargets = [
          'livekit',
          'localhost',
          '127.0.0.1',
          '10.0.2.2',
        ];
        if (localTargets.contains(uri.host) || uri.port == 7880) {
          return uri
              .replace(
                scheme: 'ws',
                host: _host,
                port: 8082,
              )
              .toString();
        }
      } catch (_) {}
    }

    if (sfuUrl.startsWith('http://')) {
      sfuUrl = sfuUrl.replaceFirst('http://', 'ws://');
    } else if (sfuUrl.startsWith('https://')) {
      sfuUrl = sfuUrl.replaceFirst('https://', 'wss://');
    }
    return sfuUrl;
  }

  /// Resolves media/document/image URLs dynamically depending on whether running in production or dev.
  static String resolveUrl(String? rawUrl) {
    if (rawUrl == null || rawUrl.trim().isEmpty) return '';
    final trimmed = rawUrl.trim();
    String result;
    if (trimmed.startsWith('/')) {
      result = '$baseUrl$trimmed';
    } else {
      try {
        final uri = Uri.parse(trimmed);
        if (!uri.hasScheme) {
          result = '$baseUrl/$trimmed';
        } else if (_isProduction) {
          final internalHosts = [
            'kong',
            'supabase-kong',
            '127.0.0.1',
            'localhost',
            '10.0.2.2',
            'eduapi.shamiit.com'
          ];
          if (internalHosts.contains(uri.host)) {
            final prodBase = (kIsWeb &&
                    _runtimeWebSameOrigin != null &&
                    _runtimeWebSameOrigin!.isNotEmpty)
                ? _runtimeWebSameOrigin!
                : _productionApiUrl;
            final prodUri = Uri.parse(prodBase);
            result = _replaceWithProdHost(uri, prodUri, prodUri.scheme);
          } else {
            result = trimmed;
          }
        } else {
          final internalHosts = [
            'kong',
            'supabase-kong',
            '127.0.0.1',
            'localhost',
            '10.0.2.2'
          ];
          if (internalHosts.contains(uri.host)) {
            int targetPort = 8082; // Default to local Nginx gateway
            if (uri.path.contains('/storage/v1/')) {
              targetPort = 8082; // Route storage requests through Nginx to prevent CORS issues
            } else if (uri.port != 0 && uri.port != 80 && uri.port != 443) {
              targetPort = uri.port;
            }
            result = uri.replace(
              scheme: 'http',
              host: _host,
              port: targetPort,
            ).toString();
          } else {
            result = trimmed;
          }
        }
      } catch (e) {
        result = trimmed;
      }
    }
    return Uri.encodeFull(result);
  }

  static String _replaceWithProdHost(Uri uri, Uri prodUri, String scheme) {
    final hasCustomPort =
        prodUri.hasPort && prodUri.port != 80 && prodUri.port != 443;
    return Uri(
      scheme: scheme,
      userInfo: uri.userInfo.isNotEmpty ? uri.userInfo : null,
      host: prodUri.host,
      port: hasCustomPort ? prodUri.port : null,
      path: uri.path.isNotEmpty ? uri.path : null,
      query: uri.hasQuery ? uri.query : null,
      fragment: uri.hasFragment ? uri.fragment : null,
    ).toString();
  }

  /// Builds the unified FastAPI WebRTC signaling WebSocket URI (`/api/ws/calls`).
  static String callsWebSocketUrl({
    required String token,
    String? baseUrlOverride,
    String? mode,
    String? instituteId,
  }) {
    final cleanBase = (baseUrlOverride != null && baseUrlOverride.trim().isNotEmpty
            ? baseUrlOverride
            : baseUrl)
        .trim()
        .replaceAll(RegExp(r'/+$'), '');
    final baseUri = Uri.parse(cleanBase);
    final wsScheme = baseUri.scheme.toLowerCase() == 'https' ? 'wss' : 'ws';
    final normalizedPath = baseUri.path.endsWith('/api')
        ? '${baseUri.path}/ws/calls'
        : '${baseUri.path.replaceAll(RegExp(r'/+$'), '')}/api/ws/calls';
    final qp = <String, String>{
      'token': token,
      if (mode != null && mode.trim().isNotEmpty) 'mode': mode.trim(),
      if (instituteId != null && instituteId.trim().isNotEmpty)
        'institute_id': instituteId.trim(),
    };
    return Uri(
      scheme: wsScheme,
      userInfo: baseUri.userInfo.isNotEmpty ? baseUri.userInfo : null,
      host: baseUri.host,
      port: baseUri.hasPort ? baseUri.port : null,
      path: normalizedPath,
      queryParameters: qp,
    ).toString();
  }

  /// Supabase Anon Key — uses compile-time override or self-hosted Kong anon key in production/local
  static const String _productionSupabaseAnonKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue:
        'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNjAwMDAwMDAwLCJleHAiOjIwMDAwMDAwMDB9.V-Nq7_uazFUYvZFXyq_whGnFkWy4W_3o4k6m04sGc5Q',
  );
  static const String _localSupabaseAnonKey =
      'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJyb2xlIjoiYW5vbiIsImlzcyI6InN1cGFiYXNlIiwiaWF0IjoxNjAwMDAwMDAwLCJleHAiOjIwMDAwMDAwMDB9.V-Nq7_uazFUYvZFXyq_whGnFkWy4W_3o4k6m04sGc5Q';

  static String get supabaseAnonKey {
    if (_isProduction) return _productionSupabaseAnonKey;
    return _localSupabaseAnonKey;
  }

  // ─── Global Constants ────────────────────────────────────────────────────
  static const String appName = 'EduSHAMIIT AI';
  static const String appVersion = '1.0.0';
  static const String aiAssistantName = 'Shami';

  // Timeouts
  static const Duration apiTimeout = Duration(seconds: 30);
  static const Duration connectionTimeout = Duration(seconds: 10);

  // Storage Keys
  static const String tokenStorageKey = 'auth_token';
  static const String userStorageKey = 'user_data';
  static const String roleStorageKey = 'user_role';

  // Routes
  static const String splashRoute = '/splash';
  static const String loginRoute = '/login';
  static const String studentDashboardRoute = '/student/dashboard';
  static const String teacherDashboardRoute = '/teacher/dashboard';
  static const String settingsRoute = '/settings';
  static const String aiChatRoute = '/ai-chat';

  // Feature Flags
  static const bool enableAnalytics = true;
  static const bool enableCrashReporting = true;
  static const bool enableOfflineMode = true;
}

class FooterLink {
  final String label;
  final String url;
  FooterLink({required this.label, required this.url});

  Map<String, dynamic> toJson() => {'label': label, 'url': url};
  factory FooterLink.fromJson(Map<String, dynamic> json) {
    return FooterLink(
      label: json['label'] ?? '',
      url: json['url'] ?? '',
    );
  }
}

class FooterSocialLink {
  final String platform;
  final String url;
  FooterSocialLink({required this.platform, required this.url});

  Map<String, dynamic> toJson() => {'platform': platform, 'url': url};
  factory FooterSocialLink.fromJson(Map<String, dynamic> json) {
    return FooterSocialLink(
      platform: json['platform'] ?? '',
      url: json['url'] ?? '',
    );
  }
}