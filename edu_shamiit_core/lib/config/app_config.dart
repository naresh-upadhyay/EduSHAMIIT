import 'package:flutter/foundation.dart'
    show debugPrint, kIsWeb, kReleaseMode, visibleForTesting;
import 'app_config_host.dart';

/// Application configuration constants
class AppConfig {
  static String contactEmail = '';
  static String contactPhone = '';
  static String contactAddress = '';
  static String liveChatInfo = 'Available in the application';
  static String footerDesc = 'An all-in-one school management system designed to simplify administration, improve communication and enhance overall efficiency.';
  static String footerCopyright = '© 2026 EduSHAMIIT. All rights reserved.';
  static List<FooterLink> footerQuickLinks = [
    FooterLink(label: 'Home', url: '/'),
    FooterLink(label: 'Features', url: '/#features'),
    FooterLink(label: 'Modules', url: '/#modules'),
    FooterLink(label: 'Pricing', url: '/#pricing'),
    FooterLink(label: 'About Us', url: '/#about'),
    FooterLink(label: 'Careers', url: '/careers'),
    FooterLink(label: 'Contact Us', url: '/contact'),
    FooterLink(label: 'FAQ', url: '/faq'),
    FooterLink(label: 'Help Center', url: '/help-center'),
  ];
  static List<FooterLink> footerModules = [
    FooterLink(label: 'Student Management', url: '/'),
    FooterLink(label: 'Attendance Management', url: '/'),
    FooterLink(label: 'Examination Management', url: '/'),
    FooterLink(label: 'Fee Management', url: '/'),
    FooterLink(label: 'Transport Management', url: '/'),
    FooterLink(label: 'Library Management', url: '/'),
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
    FooterSocialLink(platform: 'email', url: 'mailto:support@schoolerp.com'),
    FooterSocialLink(platform: 'youtube', url: 'https://youtube.com'),
  ];

  // ─── Compile-time overrides (--dart-define) ──────────────────────────────
  static const String _envApiBaseUrl = String.fromEnvironment('API_BASE_URL');
  static const String _envSupabaseUrl = String.fromEnvironment('SUPABASE_URL');
  static const bool _forceLiveApi = bool.fromEnvironment('USE_LIVE_API');
  static const bool _forceLocalApi = bool.fromEnvironment('USE_LOCAL_API');

  // ─── Production Cloud URLs ───────────────────────────────────────────────
  static const String _productionApiUrl = String.fromEnvironment(
    'API_BASE_URL',
    defaultValue: 'https://eduapi.shamiit.com',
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

  static bool get isEmulator => _isEmulator;
  static bool get isUsingLiveApi => _isProduction;

  /// Resolves the best reachable backend URL automatically at app startup:
  /// - Explicit `--dart-define=API_BASE_URL` / `USE_LIVE_API` / `USE_LOCAL_API` always win.
  /// - Release builds on native target the live cloud API (`https://eduapi.shamiit.com`).
  /// - Physical Android phones in debug mode target the live cloud API (matching payment bridge).
  /// - Android emulators, desktop apps, and local web builds probe local (`10.0.2.2:8082` /
  ///   `127.0.0.1:8082` / LAN host) and automatically fall back to live cloud API if local
  ///   Docker/Nginx is not running.
  static Future<void> initialize({bool forceRefresh = false}) async {
    if (_initialized && !forceRefresh) return;

    if (_envApiBaseUrl.isNotEmpty || _forceLiveApi) {
      _useLiveRuntime = true;
      _initialized = true;
      debugPrint('[AppConfig] Forced live/custom API: $baseUrl');
      return;
    }

    if (!kIsWeb) {
      if (kReleaseMode && !_forceLocalApi) {
        _useLiveRuntime = true;
        _initialized = true;
        return;
      }

      _isEmulator = await isAndroidEmulatorPlatform();

      if (_forceLocalApi) {
        _useLiveRuntime = false;
        _runtimeLocalSupabaseUrl = 'http://$_host:8000';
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

      // Android emulator / iOS / desktop debug: use local backend if running, else live.
      final localGateway = 'http://$_host:8082';
      final localReachable = await probeLocalServer(localGateway);
      if (localReachable) {
        _useLiveRuntime = false;
        final kongReachable = await probeLocalServer(
          'http://$_host:8000',
          timeout: const Duration(milliseconds: 350),
        );
        _runtimeLocalSupabaseUrl =
            kongReachable ? 'http://$_host:8000' : localGateway;
      } else {
        _useLiveRuntime = true;
      }
      _initialized = true;
      debugPrint(
        '[AppConfig] Native initialized (emulator=$_isEmulator, live=$_useLiveRuntime) -> $baseUrl',
      );
      return;
    }

    // Flutter Web
    final host = getWebHostname();
    if (!_isWebLocalHost(host)) {
      _useLiveRuntime = true;
      _initialized = true;
      return;
    }

    if (_forceLocalApi) {
      _useLiveRuntime = false;
      _runtimeLocalSupabaseUrl = 'http://$host:8000';
      _initialized = true;
      return;
    }

    final localGateway = 'http://$host:8082';
    final localReachable = await probeLocalServer(localGateway);
    if (localReachable) {
      _useLiveRuntime = false;
      final kongReachable = await probeLocalServer(
        'http://$host:8000',
        timeout: const Duration(milliseconds: 350),
      );
      _runtimeLocalSupabaseUrl =
          kongReachable ? 'http://$host:8000' : localGateway;
    } else {
      _useLiveRuntime = true;
    }
    _initialized = true;
    debugPrint('[AppConfig] Web initialized (host=$host, live=$_useLiveRuntime) -> $baseUrl');
  }

  @visibleForTesting
  static void configureForTesting({
    required bool useLiveApi,
    bool isEmulator = false,
    String? supabaseUrl,
  }) {
    _useLiveRuntime = useLiveApi;
    _isEmulator = isEmulator;
    _runtimeLocalSupabaseUrl = supabaseUrl;
    _initialized = true;
  }

  @visibleForTesting
  static void resetForTesting() {
    _initialized = false;
    _isEmulator = false;
    _useLiveRuntime = !kIsWeb;
    _runtimeLocalSupabaseUrl = null;
  }

  static bool _isWebLocalHost(String host) {
    return host == 'localhost' ||
        host == '127.0.0.1' ||
        host.startsWith('192.168.') ||
        host.startsWith('10.') ||
        host.endsWith('.local');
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
    return !_isWebLocalHost(_host);
  }

  // ─── API Configuration ───────────────────────────────────────────────────
  /// Base URL for the backend API
  static String get baseUrl {
    if (_isProduction) {
      return _productionApiUrl.replaceAll(RegExp(r'/+$'), '');
    }
    return 'http://$_host:8082';
  }

  /// API base URL with /api prefix
  static String get apiBaseUrl => '$baseUrl/api';

  /// Supabase URL — uses cloud Supabase in production, local Kong/Nginx in dev
  static String get supabaseUrl {
    if (_envSupabaseUrl.isNotEmpty) {
      return _envSupabaseUrl.replaceAll(RegExp(r'/+$'), '');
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
          'eduapi.shamiit.com',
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
          'eduapi.shamiit.com',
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
            final prodUri = Uri.parse(_productionApiUrl);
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

  /// Supabase Anon Key — uses cloud key in production, local key in dev
  static const String _productionSupabaseAnonKey =
      'sb_publishable_OPkfyiUb-oJJ-Y56ZOY2XA_jn1OymYc';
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