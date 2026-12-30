// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;

StreamSubscription? listenAdminTabChangedImpl(void Function() onChanged) {
  return html.window.on['tab_changed'].listen((_) => onChanged());
}

String getAdminWindowHrefImpl(String fallback) {
  try {
    return html.window.location.href;
  } catch (_) {
    return fallback;
  }
}

void syncAdminTabUrlImpl(String path, int tabIndex) {
  try {
    final cleanPath = path.split('?').first.split('#').first;
    html.window.history.replaceState(
      html.window.history.state,
      '',
      '$cleanPath?tab=$tabIndex',
    );
    html.window.dispatchEvent(html.CustomEvent('tab_changed'));
  } catch (_) {}
}

void dispatchAdminTabChangedImpl() {
  try {
    html.window.dispatchEvent(html.CustomEvent('tab_changed'));
  } catch (_) {}
}

StreamSubscription? interceptAdminCtrlKImpl() {
  return html.window.onKeyDown.listen((html.KeyboardEvent event) {
    if ((event.ctrlKey || event.metaKey) && event.key == 'k') {
      event.preventDefault();
    }
  });
}

void openHtmlPreviewTabImpl(String htmlContent) {
  final bytes = utf8.encode(htmlContent);
  final blob = html.Blob([bytes], 'text/html');
  final url = html.Url.createObjectUrlFromBlob(blob);
  html.window.open(url, '_blank');
  Future.delayed(const Duration(seconds: 5), () {
    html.Url.revokeObjectUrl(url);
  });
}
