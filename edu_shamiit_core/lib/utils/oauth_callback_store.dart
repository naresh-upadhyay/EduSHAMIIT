import 'oauth_callback_store_stub.dart'
    if (dart.library.html) 'oauth_callback_store_web.dart' as impl;

/// Captures and consumes the initial OAuth callback URI before Flutter Web's
/// `usePathUrlStrategy()`, `Supabase.initialize()`, or `GoRouter` can mutate
/// or strip `#oauth_ticket=...` / `?oauth_error=...` from `window.location`.
class OAuthCallbackStore {
  OAuthCallbackStore._();

  static Uri? _captured;

  static bool containsOAuthParams(Uri uri) {
    if (uri.queryParameters.containsKey('oauth_ticket') ||
        uri.queryParameters.containsKey('oauth_error') ||
        uri.queryParameters.containsKey('access_token')) {
      return true;
    }
    final frag = uri.fragment;
    if (frag.isEmpty) return false;
    return frag.contains('oauth_ticket=') ||
        frag.contains('oauth_error=') ||
        frag.contains('access_token=');
  }

  static void captureInitialOAuthUri() {
    if (_captured != null) return;
    final fromWeb = impl.takePreBootstrapOAuthHref();
    if (fromWeb != null && fromWeb.isNotEmpty) {
      final parsed = Uri.tryParse(fromWeb);
      if (parsed != null && containsOAuthParams(parsed)) {
        _captured = parsed;
        return;
      }
    }
    final base = Uri.base;
    if (containsOAuthParams(base)) {
      _captured = base;
    }
  }

  static Uri? takeInitialOAuthUri() {
    final uri = _captured;
    _captured = null;
    return uri;
  }

  static void clearOAuthUrlFromBar({String cleanPath = '/login'}) {
    impl.replaceUrlWithoutOAuth(cleanPath);
  }
}
