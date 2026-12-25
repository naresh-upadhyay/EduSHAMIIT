// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

const String _kOAuthHrefAttr = 'data-shamiit-oauth-href';

String? takePreBootstrapOAuthHref() {
  try {
    final el = html.document.documentElement;
    if (el == null) return null;
    final raw = el.getAttribute(_kOAuthHrefAttr);
    if (raw != null) {
      el.removeAttribute(_kOAuthHrefAttr);
    }
    final str = raw?.trim();
    return (str != null && str.isNotEmpty) ? str : null;
  } catch (_) {
    return null;
  }
}

void replaceUrlWithoutOAuth(String cleanPath) {
  try {
    final target = cleanPath.startsWith('/') ? cleanPath : '/$cleanPath';
    html.window.history.replaceState(html.window.history.state, '', target);
  } catch (_) {}
}
