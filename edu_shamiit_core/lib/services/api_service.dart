import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../config/app_config.dart';
import 'cache_service.dart';
import 'tenant_domain_service.dart';

/// API service for communicating with Python FastAPI backend
class ApiService {
  static final ApiService _instance = ApiService._internal();
  factory ApiService() => _instance;
  ApiService._internal();

  /// Set to true while inside /platform/* console so shared ERP screens
  /// route automatically to isolated /api/platform/compat/* SP endpoints.
  static bool isPlatformMode = false;
  static Map<String, dynamic>? platformUser;

  static String rewriteEndpoint(String endpoint) {
    if (!isPlatformMode) return endpoint;
    if (endpoint.startsWith('/platform/') || endpoint.startsWith('http://') || endpoint.startsWith('https://')) {
      return endpoint;
    }
    const mappings = <List<String>>[
      ['/admin/institutes/infra', '/platform/compat/admin-institutes/infra'],
      ['/admin/institutes/gateway', '/platform/compat/admin-institutes/gateway'],
      ['/admin/institutes/my-profile', '/platform/compat/admin-institutes/my-profile'],
      ['/admin/institutes/plans', '/platform/compat/admin-institutes/plans'],
      ['/admin/institutes/mail-subscriptions', '/platform/compat/admin-institutes/mail-subscriptions'],
      ['/admin/institutes/roles', '/platform/compat/admin-institutes/roles'],
      ['/admin/institutes/modules/all', '/platform/compat/admin-institutes/modules/all'],
      ['/admin/institutes', '/platform/compat/admin-institutes'],
      ['/admin/audit-logs', '/platform/compat/admin-audit-logs'],
      ['/admin/system-alerts', '/platform/compat/admin-system-alerts'],
      ['/admin/vault', '/platform/compat/admin-vault'],
      ['/admin/announcements', '/platform/compat/admin-announcements'],
      ['/admin/system-config', '/platform/compat/admin-system-config'],
      ['/auth/users', '/platform/compat/auth/users'],
      ['/auth/register', '/platform/compat/auth/register'],
      ['/auth/bulk-update', '/platform/compat/auth/bulk-update'],
      ['/auth/bulk-delete', '/platform/compat/auth/bulk-delete'],
      ['/auth/user/', '/platform/compat/auth/user/'],
      ['/auth/my-institute', '/platform/compat/auth/my-institute'],
      ['/v1/work', '/platform/compat/v1-work'],
      ['/v1/lookups', '/platform/compat/v1-lookups'],
      ['/v1/departments', '/platform/compat/v1-departments'],
      ['/transport/routes', '/platform/compat/transport/routes'],
      ['/lookups', '/platform/compat/lookups'],
      ['/calendars', '/platform/compat/calendars'],
      ['/schedules', '/platform/compat/schedules'],
      ['/calendar/', '/platform/compat/calendar/'],
      ['/messages', '/platform/compat/messages'],
      ['/groups', '/platform/compat/groups'],
      ['/users/search', '/platform/compat/users/search'],
      ['/users/blocked', '/platform/compat/users/blocked'],
      ['/user/change-password', '/platform/compat/user/change-password'],
      ['/chat/', '/platform/compat/chat/'],
    ];
    for (final m in mappings) {
      if (endpoint == m[0] || endpoint.startsWith('${m[0]}/') || endpoint.startsWith('${m[0]}?') || m[0].endsWith('/') && endpoint.startsWith(m[0])) {
        return '${m[1]}${endpoint.substring(m[0].length)}';
      }
    }
    return endpoint;
  }

  final http.Client _client = InterceptorClient();

  /// Global callback for 401 Unauthorized responses
  void Function()? onUnauthorized;
  DateTime? _lastUnauthorizedAt;

  /// Auth and public endpoints whose 401 responses must never trigger session logout.
  static bool isAuthOrPublicEndpoint(String pathOrUrl) {
    final p = (Uri.tryParse(pathOrUrl)?.path ?? pathOrUrl).toLowerCase();
    return p.contains('/auth/login') ||
        p.contains('/auth/verify-mfa') ||
        p.contains('/auth/mfa-verify') ||
        p.contains('/auth/logout') ||
        p.contains('/user/logout') ||
        p.contains('/student/logout') ||
        p.contains('/auth/register') ||
        p.contains('/auth/forgot-password') ||
        p.contains('/auth/reset-password') ||
        p.contains('/auth/verify-otp') ||
        p.contains('/auth/send-otp') ||
        p.contains('/auth/refresh') ||
        p.contains('/activate') ||
        p.contains('/public/') ||
        p.endsWith('/health');
  }

  Future<String?>? _refreshInFlight;
  static final http.Client _rawRefreshClient = http.Client();

  /// Single-flight token refresh on HTTP 401 before forcing session logout.
  Future<String?> tryRefreshTokenOnce() async {
    if (_refreshInFlight != null) return _refreshInFlight;
    final future = _performTokenRefresh();
    _refreshInFlight = future;
    try {
      return await future;
    } finally {
      _refreshInFlight = null;
    }
  }

  Future<String?> _performTokenRefresh() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final refreshTok = (prefs.getString('supabase_refresh_token') ??
              prefs.getString('refresh_token') ??
              '')
          .trim();

      final uri = Uri.parse(
        isPlatformMode
            ? '${AppConfig.apiBaseUrl}/platform/auth/refresh'
            : '${AppConfig.apiBaseUrl}/auth/refresh',
      );
      final currentTok = (isPlatformMode
              ? prefs.getString('platform_auth_token')
              : prefs.getString('auth_token')) ??
          '';
      if (refreshTok.isEmpty && (!isPlatformMode || currentTok.isEmpty)) return null;
      final res = await _rawRefreshClient
          .post(
            uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept': 'application/json',
              ...TenantDomainService.instance.tenantHeaders,
              if (currentTok.isNotEmpty) 'Authorization': 'Bearer $currentTok',
            },
            body: jsonEncode({
              if (refreshTok.isNotEmpty) 'refresh_token': refreshTok,
            }),
          )
          .timeout(AppConfig.connectionTimeout);
      if (res.statusCode < 200 || res.statusCode >= 300) return null;
      final body = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      if (body is! Map) return null;
      final data = body['data'] is Map ? body['data'] as Map : body;
      final newToken = (data['token'] ?? data['access_token'])?.toString().trim();
      if (newToken == null || newToken.isEmpty) return null;

      if (isPlatformMode) {
        await prefs.setString('platform_auth_token', newToken);
      } else {
        await prefs.setString('auth_token', newToken);
      }
      final newRefresh = (data['refresh_token'] ?? data['supabase_refresh_token'])?.toString().trim();
      if (newRefresh != null && newRefresh.isNotEmpty) {
        await prefs.setString('supabase_refresh_token', newRefresh);
      }
      return newToken;
    } catch (_) {
      return null;
    }
  }

  /// Invoke [onUnauthorized] at most once within a short cooldown, and only when
  /// the 401 came from an authenticated non-auth endpoint.
  void notifyUnauthorizedForResponse(http.BaseResponse response) {
    final req = response.request;
    final path = req?.url.path ?? '';
    if (isAuthOrPublicEndpoint(path)) return;
    final hadAuthHeader = req?.headers['Authorization']?.isNotEmpty ?? false;
    if (!hadAuthHeader) return;
    final now = DateTime.now();
    if (_lastUnauthorizedAt != null &&
        now.difference(_lastUnauthorizedAt!).inMilliseconds < 2000) {
      return;
    }
    _lastUnauthorizedAt = now;
    onUnauthorized?.call();
  }

  /// Get headers with authorization and tenant context
  Future<Map<String, String>> get _headers async {
    final prefs = await SharedPreferences.getInstance();
    final platformToken = prefs.getString('platform_auth_token');
    final token = isPlatformMode
        ? (platformToken ?? prefs.getString('auth_token'))
        : (prefs.getString('auth_token') ?? platformToken);
    final supportSessionId = prefs.getString('active_support_session_id');
    final instituteId = isPlatformMode
        ? null
        : (prefs.getString('institute_id') ??
            prefs.getString('current_institute_id') ??
            prefs.getString('selected_institute_id'));
    return {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      ...TenantDomainService.instance.tenantHeaders,
      if (token != null && token.isNotEmpty) 'Authorization': 'Bearer $token',
      if (instituteId != null && instituteId.isNotEmpty) 'X-Institute-Id': instituteId,
      if (!isPlatformMode && supportSessionId != null && supportSessionId.isNotEmpty)
        'X-Support-Session-Id': supportSessionId,
    };
  }

  final Map<String, dynamic> _cache = {};
  final Map<String, Future<Map<String, dynamic>>> _inFlightGets = {};
  
  /// Clear in-memory cache
  void clearCache() {
    _cache.clear();
  }

  /// GET request
  Future<Map<String, dynamic>> get(String endpoint,
      {Map<String, dynamic>? query, bool useCache = true}) async {
    final target = rewriteEndpoint(endpoint);
    final prefs = await SharedPreferences.getInstance();
    final scope = isPlatformMode
        ? 'platform:${prefs.getString('platform_auth_token') ?? ''}'
        : '${prefs.getString('institute_id') ?? prefs.getString('current_institute_id') ?? prefs.getString('selected_institute_id') ?? ''}:${prefs.getString('auth_token') ?? ''}';
    final cacheKey = '$scope|$target${query?.toString() ?? ''}';
    
    // Return cached data immediately if available (in-memory or persisted offline cache)
    if (useCache) {
      final cached = _cache[cacheKey] ??
          CacheService().get<Map<String, dynamic>>('api:$cacheKey');
      if (cached != null) {
        _cache[cacheKey] = cached;
        // Fetch in background to update cache (stale-while-revalidate) without unhandled errors
        _fetchAndCache(target, query, cacheKey)
            .catchError((_) => <String, dynamic>{});
        return cached;
      }
    }

    // Deduplicate concurrent in-flight GET calls to the same endpoint & query
    final existing = _inFlightGets[cacheKey];
    if (existing != null) {
      return existing;
    }

    final future = _fetchAndCache(target, query, cacheKey);
    _inFlightGets[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlightGets.remove(cacheKey);
    }
  }

  Future<Map<String, dynamic>> _fetchAndCache(String endpoint, Map<String, dynamic>? query, String cacheKey) async {
    try {
      var uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      if (query != null && query.isNotEmpty) {
        final Map<String, String> mergedParams = {...uri.queryParameters};
        query.forEach((key, value) {
          if (value != null) {
            mergedParams[key] = value.toString();
          }
        });
        uri = uri.replace(queryParameters: mergedParams);
      }
      final response = await _client
          .get(uri, headers: await _headers)
          .timeout(AppConfig.apiTimeout);
      final data = _handleResponse(response);
      _cache[cacheKey] = data;
      CacheService().set('api:$cacheKey', data, ttlMinutes: 30);
      if (_cache.length > 50) {
        _cache.remove(_cache.keys.first);
      }
      return data;
    } catch (e) {
      if (e is ApiException) rethrow;
      final fallback = _cache[cacheKey] ??
          CacheService().get<Map<String, dynamic>>('api:$cacheKey');
      if (fallback != null) return fallback;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// GET raw string (e.g. for CSV/text downloads)
  Future<String> getString(String endpoint, {Map<String, dynamic>? query}) async {
    try {
      var uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      if (query != null && query.isNotEmpty) {
        final Map<String, String> mergedParams = {...uri.queryParameters};
        query.forEach((key, value) {
          if (value != null) {
            mergedParams[key] = value.toString();
          }
        });
        uri = uri.replace(queryParameters: mergedParams);
      }
      final response = await _client
          .get(uri, headers: await _headers)
          .timeout(AppConfig.apiTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return utf8.decode(response.bodyBytes, allowMalformed: true);
      } else if (response.statusCode == 401) {
        notifyUnauthorizedForResponse(response);
        throw ApiException(_extractErrorMessage(response, fallback: 'Unauthorized: Please login again'));
      } else {
        throw ApiException('Server returned error: ${response.statusCode}');
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// POST request returning raw bytes (e.g. for ZIP/PDF binary downloads)
  Future<List<int>> postBytes(String endpoint, Map<String, dynamic> data) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final response = await _client
          .post(
            uri,
            headers: await _headers,
            body: jsonEncode(data),
          )
          .timeout(AppConfig.apiTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.bodyBytes;
      } else if (response.statusCode == 401) {
        notifyUnauthorizedForResponse(response);
        throw ApiException(_extractErrorMessage(response, fallback: 'Unauthorized: Please login again'));
      } else {
        throw ApiException('Server returned error: ${response.statusCode}');
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// GET request returning raw bytes (e.g. for PDF / CSV / binary downloads)
  Future<List<int>> getBytes(String endpoint,
      {Map<String, dynamic>? query, Map<String, String>? extraHeaders}) async {
    try {
      var uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      if (query != null && query.isNotEmpty) {
        final Map<String, String> mergedParams = {...uri.queryParameters};
        query.forEach((key, value) {
          if (value != null) {
            mergedParams[key] = value.toString();
          }
        });
        uri = uri.replace(queryParameters: mergedParams);
      }
      final headers = await _headers;
      if (extraHeaders != null) {
        headers.addAll(extraHeaders);
      }
      final response = await _client
          .get(uri, headers: headers)
          .timeout(AppConfig.apiTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return response.bodyBytes;
      } else if (response.statusCode == 401) {
        notifyUnauthorizedForResponse(response);
        throw ApiException(_extractErrorMessage(response, fallback: 'Unauthorized: Please login again'));
      } else {
        throw ApiException('Server returned error: ${response.statusCode}');
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// Alias for getBytes returning raw byte list
  Future<List<int>> getRawBytes(String endpoint, {Map<String, dynamic>? query}) =>
      getBytes(endpoint, query: query);

  /// POST request
  Future<Map<String, dynamic>> post(
      String endpoint, Map<String, dynamic> data,
      {Map<String, String>? extraHeaders}) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final headers = await _headers;
      if (extraHeaders != null) {
        headers.addAll(extraHeaders);
      }
      final response = await _client
          .post(
            uri,
            headers: headers,
            body: jsonEncode(data),
          )
          .timeout(AppConfig.apiTimeout);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// POST request returning raw response body string (e.g. CSV export)
  Future<String> postRaw(String endpoint, Map<String, dynamic> data) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final response = await _client
          .post(uri, headers: await _headers, body: jsonEncode(data))
          .timeout(AppConfig.apiTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        return utf8.decode(response.bodyBytes, allowMalformed: true);
      } else if (response.statusCode == 401) {
        notifyUnauthorizedForResponse(response);
        throw ApiException(_extractErrorMessage(response, fallback: 'Unauthorized: Please login again'));
      } else {
        throw ApiException('Server returned error: ${response.statusCode}');
      }
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString());
    }
  }

  /// PUT request
  Future<Map<String, dynamic>> put(
      String endpoint, Map<String, dynamic> data,
      {Map<String, String>? extraHeaders}) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final headers = await _headers;
      if (extraHeaders != null) {
        headers.addAll(extraHeaders);
      }
      final response = await _client
          .put(
            uri,
            headers: headers,
            body: jsonEncode(data),
          )
          .timeout(AppConfig.apiTimeout);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// PATCH request
  Future<Map<String, dynamic>> patch(
      String endpoint, Map<String, dynamic> data,
      {Map<String, String>? extraHeaders}) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final headers = await _headers;
      if (extraHeaders != null) {
        headers.addAll(extraHeaders);
      }
      final response = await _client
          .patch(
            uri,
            headers: headers,
            body: jsonEncode(data),
          )
          .timeout(AppConfig.apiTimeout);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  /// DELETE request
  Future<Map<String, dynamic>> delete(String endpoint) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final response = await _client
          .delete(uri, headers: await _headers)
          .timeout(AppConfig.apiTimeout);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      if (e is ApiException) rethrow;
      throw ApiException(e.toString().replaceAll(RegExp(r'^(ApiException:|Exception:|\s*Api)+', caseSensitive: false), '').trim());
    }
  }

  static dynamic _deepNormalizeJson(dynamic value) {
    if (value is Map) {
      return value.map<String, dynamic>(
        (k, v) => MapEntry(k.toString(), _deepNormalizeJson(v)),
      );
    }
    if (value is List) {
      return value.map(_deepNormalizeJson).toList();
    }
    return value;
  }

  String _extractErrorMessage(http.Response response, {required String fallback}) {
    try {
      if (response.bodyBytes.isNotEmpty) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true));
        if (decoded is Map && decoded.containsKey('detail') && decoded['detail'] != null) {
          return decoded['detail'].toString();
        }
        if (decoded is Map && decoded.containsKey('message') && decoded['message'] != null) {
          return decoded['message'].toString();
        }
      }
    } catch (_) {}
    return fallback;
  }

  /// Handle HTTP response
  Map<String, dynamic> _handleResponse(http.Response response) {
    if (response.statusCode >= 200 && response.statusCode < 300) {
      if (response.bodyBytes.isEmpty) return {};
      final dynamic decoded = _deepNormalizeJson(
        jsonDecode(utf8.decode(response.bodyBytes, allowMalformed: true)),
      );
      if (decoded is Map<String, dynamic>) {
        return decoded;
      } else if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      } else if (decoded is List) {
        return {'data': decoded, 'items': decoded};
      }
      return {'data': decoded};
    } else if (response.statusCode == 401) {
      notifyUnauthorizedForResponse(response);
      throw ApiException(
        _extractErrorMessage(response, fallback: 'Unauthorized: Please login again'),
        statusCode: 401,
      );
    } else if (response.statusCode == 429) {
      final retryAfter = int.tryParse(response.headers['retry-after'] ?? '');
      final baseMsg = _extractErrorMessage(response, fallback: 'Too many requests.');
      final msg = retryAfter != null && retryAfter > 0
          ? '$baseMsg Please retry in ${retryAfter}s.'
          : '$baseMsg Please slow down and try again shortly.';
      throw ApiException(msg, statusCode: 429, retryAfter: retryAfter);
    } else {
      final errMsg = _extractErrorMessage(response, fallback: 'Server error: ${response.statusCode}');
      
      if (response.statusCode == 403) {
        throw ApiException(
          errMsg.startsWith('Server error:') ? 'Forbidden: Access denied' : errMsg,
          statusCode: 403,
        );
      } else if (response.statusCode == 404) {
        throw ApiException(
          errMsg.startsWith('Server error:') ? 'Resource not found' : errMsg,
          statusCode: 404,
        );
      } else {
        throw ApiException(errMsg, statusCode: response.statusCode);
      }
    }
  }

  /// Multipart POST — used for file uploads (avatar, documents)
  Future<Map<String, dynamic>> multipartPost(
      String endpoint, File file, String fieldName, {Map<String, String>? fields}) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final prefs = await SharedPreferences.getInstance();
      final token = isPlatformMode
          ? (prefs.getString('platform_auth_token') ?? prefs.getString('auth_token'))
          : (prefs.getString('auth_token') ?? prefs.getString('platform_auth_token'));

      final request = http.MultipartRequest('POST', uri);
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (fields != null) {
        request.fields.addAll(fields);
      }
      request.files.add(await http.MultipartFile.fromPath(fieldName, file.path));

      final streamedResponse =
          await request.send().timeout(AppConfig.apiTimeout);
      final response = await http.Response.fromStream(streamedResponse);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      throw ApiException('Multipart POST failed: $e');
    }
  }

  /// Multipart POST using bytes — safe for Web and cross-platform
  Future<Map<String, dynamic>> multipartPostBytes(
      String endpoint, List<int> bytes, String filename, String fieldName,
      {Map<String, String>? fields, Map<String, String>? extraHeaders, Duration? timeout}) async {
    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}${rewriteEndpoint(endpoint)}');
      final prefs = await SharedPreferences.getInstance();
      final token = isPlatformMode
          ? (prefs.getString('platform_auth_token') ?? prefs.getString('auth_token'))
          : (prefs.getString('auth_token') ?? prefs.getString('platform_auth_token'));

      final request = http.MultipartRequest('POST', uri);
      if (token != null) {
        request.headers['Authorization'] = 'Bearer $token';
      }
      if (extraHeaders != null) {
        request.headers.addAll(extraHeaders);
      }
      if (fields != null) {
        request.fields.addAll(fields);
      }
      MediaType? mediaType;
      final ext = filename.contains('.') ? filename.split('.').last.toLowerCase() : '';
      if (ext == 'jpg' || ext == 'jpeg') {
        mediaType = MediaType('image', 'jpeg');
      } else if (ext == 'png') {
        mediaType = MediaType('image', 'png');
      } else if (ext == 'webp') {
        mediaType = MediaType('image', 'webp');
      } else if (ext == 'gif') {
        mediaType = MediaType('image', 'gif');
      } else if (ext == 'pdf') {
        mediaType = MediaType('application', 'pdf');
      } else if (ext == 'ppt') {
        mediaType = MediaType('application', 'vnd.ms-powerpoint');
      } else if (ext == 'pptx') {
        mediaType = MediaType('application', 'vnd.openxmlformats-officedocument.presentationml.presentation');
      } else if (ext == 'docx') {
        mediaType = MediaType('application', 'vnd.openxmlformats-officedocument.wordprocessingml.document');
      } else if (ext == 'xlsx') {
        mediaType = MediaType('application', 'vnd.openxmlformats-officedocument.spreadsheetml.sheet');
      } else if (ext == 'csv') {
        mediaType = MediaType('text', 'csv');
      } else if (ext == 'mp4' || ext == 'm4v') {
        mediaType = MediaType('video', 'mp4');
      } else if (ext == 'webm') {
        mediaType = MediaType('video', 'webm');
      } else if (ext == 'mov') {
        mediaType = MediaType('video', 'quicktime');
      } else if (ext == 'mkv') {
        mediaType = MediaType('video', 'x-matroska');
      } else if (ext == 'avi') {
        mediaType = MediaType('video', 'x-msvideo');
      } else if (ext == 'mp3') {
        mediaType = MediaType('audio', 'mpeg');
      } else if (ext == 'm4a') {
        mediaType = MediaType('audio', 'mp4');
      }
      request.files.add(http.MultipartFile.fromBytes(
        fieldName,
        bytes,
        filename: filename,
        contentType: mediaType,
      ));

      final streamedResponse = await request.send().timeout(timeout ?? AppConfig.apiTimeout);
      final response = await http.Response.fromStream(streamedResponse);
      final res = _handleResponse(response);
      clearCache();
      return res;
    } catch (e) {
      throw ApiException('Multipart POST (bytes) failed: $e');
    }
  }

  /// Health check
  Future<bool> healthCheck() async {
    try {
      final uri = Uri.parse('${AppConfig.baseUrl}/health');
      final response =
          await _client.get(uri).timeout(AppConfig.connectionTimeout);
      return response.statusCode == 200;
    } catch (e) {
      return false;
    }
  }
}

/// API Exception
class ApiException implements Exception {
  final String message;
  final int? statusCode;
  final int? retryAfter;
  ApiException(this.message, {this.statusCode, this.retryAfter});
  @override
  String toString() => message;
}

/// A custom HTTP client that intercepts 401 Unauthorized responses, attempts single-flight token refresh, and triggers logout only if refresh fails
class InterceptorClient extends http.BaseClient {
  final http.Client _inner = http.Client();

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await _inner.send(request);
    if (response.statusCode == 401) {
      final path = request.url.path;
      final hadAuth = request.headers['Authorization']?.isNotEmpty ?? false;
      final alreadyRetried = request.headers['X-Auth-Retried'] == '1';
      if (hadAuth && !alreadyRetried && !ApiService.isAuthOrPublicEndpoint(path) && request is http.Request) {
        final newToken = await ApiService().tryRefreshTokenOnce();
        if (newToken != null && newToken.isNotEmpty) {
          final retry = http.Request(request.method, request.url)
            ..followRedirects = request.followRedirects
            ..maxRedirects = request.maxRedirects
            ..persistentConnection = request.persistentConnection
            ..headers.addAll(request.headers)
            ..headers['Authorization'] = 'Bearer $newToken'
            ..headers['X-Auth-Retried'] = '1'
            ..bodyBytes = request.bodyBytes;
          final retryResponse = await _inner.send(retry);
          if (retryResponse.statusCode == 401) {
            ApiService().notifyUnauthorizedForResponse(retryResponse);
          }
          return retryResponse;
        }
      }
      ApiService().notifyUnauthorizedForResponse(response);
    }
    return response;
  }

  @override
  void close() {
    _inner.close();
    super.close();
  }
}
