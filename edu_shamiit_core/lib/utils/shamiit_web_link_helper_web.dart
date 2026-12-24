// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:html' as html;

bool _trackerInstalled = false;
bool _lastDomNewTabModifier = false;
bool _lastDomTargetedAnchor = false;
DateTime? _lastDomEventAt;

html.AnchorElement? _findAnchorInEvent(html.Event raw) {
  final t = raw.target;
  if (t is html.AnchorElement) return t;
  if (t is html.Element) {
    final c = t.closest('a[href]');
    if (c is html.AnchorElement) return c;
  }
  try {
    final path = raw.composedPath();
    for (final node in path) {
      if (node is html.AnchorElement &&
          (node.getAttribute('href') ?? '').trim().isNotEmpty) {
        return node;
      }
    }
  } catch (_) {}
  return null;
}

void initShamiitWebLinkTracker({
  required bool Function() wasNewTabJustTriggered,
  required void Function() markNewTabTriggered,
  required void Function(String url) openNewTabUrl,
}) {
  if (_trackerInstalled) return;
  _trackerInstalled = true;

  void onPointer(html.Event raw) {
    if (raw is! html.MouseEvent) return;
    _lastDomNewTabModifier = raw.ctrlKey || raw.metaKey || raw.shiftKey;
    _lastDomTargetedAnchor = _findAnchorInEvent(raw) != null;
    _lastDomEventAt = DateTime.now();
  }

  void onClickCapture(html.Event raw) {
    if (raw is! html.MouseEvent) return;
    final hasMod = raw.ctrlKey || raw.metaKey || raw.shiftKey;
    final anchor = _findAnchorInEvent(raw);
    _lastDomNewTabModifier = hasMod;
    _lastDomTargetedAnchor = anchor != null;
    _lastDomEventAt = DateTime.now();

    if (!hasMod || anchor == null) return;
    final href = (anchor.getAttribute('href') ?? '').trim();
    if (href.isEmpty || href.toLowerCase().startsWith('javascript:')) return;

    raw.preventDefault();
    raw.stopPropagation();
    if (!wasNewTabJustTriggered()) {
      markNewTabTriggered();
      openNewTabUrl(href);
    }
  }

  void onAuxClickCapture(html.Event raw) {
    if (raw is! html.MouseEvent) return;
    if (raw.button != 1) return;
    final anchor = _findAnchorInEvent(raw);
    _lastDomTargetedAnchor = anchor != null;
    _lastDomEventAt = DateTime.now();
    if (anchor != null) {
      markNewTabTriggered();
    }
  }

  html.window.addEventListener('pointerdown', onPointer, true);
  html.window.addEventListener('pointerup', onPointer, true);
  html.window.addEventListener('click', onClickCapture, true);
  html.window.addEventListener('auxclick', onAuxClickCapture, true);
}

bool shamiitWebHasRecentNewTabModifier() {
  final ts = _lastDomEventAt;
  if (!_lastDomNewTabModifier || ts == null) return false;
  return DateTime.now().difference(ts).inMilliseconds <= 500;
}

bool shamiitWebLastPointerTargetedAnchor() {
  final ts = _lastDomEventAt;
  if (!_lastDomTargetedAnchor || ts == null) return false;
  return DateTime.now().difference(ts).inMilliseconds <= 500;
}
