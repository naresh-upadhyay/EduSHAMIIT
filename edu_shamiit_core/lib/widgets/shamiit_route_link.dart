import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting;
import 'package:flutter/gestures.dart' show kMiddleMouseButton, kPrimaryMouseButton;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show HardwareKeyboard;
import 'package:go_router/go_router.dart';
import 'package:url_launcher/link.dart';
import 'package:url_launcher/url_launcher.dart';

import '../utils/shamiit_web_link_helper.dart';

void _ensureWebTracker() {
  if (!kIsWeb) return;
  initShamiitWebLinkTracker(
    wasNewTabJustTriggered: () => shamiitWasNewTabJustTriggered(windowMs: 450),
    markNewTabTriggered: shamiitMarkNewTabTriggered,
    openNewTabUrl: shamiitOpenInNewTab,
  );
}

/// Returns true if Ctrl, Cmd (Meta), or Shift is currently held down for new-tab click.
bool shamiitIsNewTabModifierPressed() {
  final kb = HardwareKeyboard.instance;
  return kb.isControlPressed ||
      kb.isMetaPressed ||
      kb.isShiftPressed ||
      shamiitWebHasRecentNewTabModifier();
}

DateTime? _shamiitLastNewTabAt;

/// Records that a new-tab open was just triggered so delayed gesture callbacks
/// (e.g. inside SelectionArea or nested InkWell) do not navigate the current tab.
void shamiitMarkNewTabTriggered() {
  _shamiitLastNewTabAt = DateTime.now();
}

@visibleForTesting
void shamiitResetNewTabState() {
  _shamiitLastNewTabAt = null;
}

/// Returns true if a new-tab action was triggered within the last [windowMs] ms.
bool shamiitWasNewTabJustTriggered({int windowMs = 350}) {
  final ts = _shamiitLastNewTabAt;
  if (ts == null) return false;
  return DateTime.now().difference(ts).inMilliseconds <= windowMs;
}

/// Returns false when Ctrl/Cmd/Shift is pressed or a new-tab click just occurred.
bool shamiitShouldHandleNormalTap() {
  if (shamiitIsNewTabModifierPressed() || shamiitWasNewTabJustTriggered()) {
    return false;
  }
  return true;
}

/// Opens an internal app route or external URL in a fresh browser tab/window.
Future<void> shamiitOpenInNewTab(String route) async {
  final r = route.trim();
  if (r.isEmpty) return;
  final isExt = r.startsWith('http://') ||
      r.startsWith('https://') ||
      r.startsWith('mailto:') ||
      r.startsWith('tel:');
  final parsed = Uri.tryParse(isExt ? r : (r.startsWith('/') ? r : '/$r')) ??
      Uri(path: '/');
  final target = isExt
      ? parsed
      : (kIsWeb ? Uri.base.resolveUri(parsed) : parsed);
  await launchUrl(
    target,
    mode: LaunchMode.platformDefault,
    webOnlyWindowName: '_blank',
  );
}

/// Navigates via [context.go] on normal clicks, or opens a new tab on Ctrl/Cmd/Shift+Click.
void shamiitSmartNavigate(BuildContext context, String route) {
  if (shamiitWasNewTabJustTriggered()) return;
  if (shamiitIsNewTabModifierPressed()) {
    shamiitMarkNewTabTriggered();
    shamiitOpenInNewTab(route);
    return;
  }
  final r = route.trim();
  if (r.startsWith('http://') || r.startsWith('https://')) {
    shamiitOpenInNewTab(r);
    return;
  }
  context.go(r.startsWith('/') ? r : '/$r');
}

/// Semantic anchor link wrapper enabling Ctrl+click, Cmd+click, middle-click,
/// Shift+click, hover URL preview, and "Open link in new tab" across Flutter Web
/// while routing normal taps in-app.
class ShamiitRouteLink extends StatefulWidget {
  final String route;
  final Widget child;
  final VoidCallback? onTapOverride;

  const ShamiitRouteLink({
    super.key,
    required this.route,
    required this.child,
    this.onTapOverride,
  });

  @override
  State<ShamiitRouteLink> createState() => _ShamiitRouteLinkState();
}

class _ShamiitRouteLinkState extends State<ShamiitRouteLink> {
  Offset? _downPos;
  int _downButtons = 0;
  int? _activePointer;
  DateTime? _suppressTapUntil;

  bool get _isExternal {
    final r = widget.route.trim();
    return r.startsWith('http://') ||
        r.startsWith('https://') ||
        r.startsWith('mailto:') ||
        r.startsWith('tel:');
  }

  Uri get _resolvedUri {
    final r = widget.route.trim();
    if (r.isEmpty) return Uri(path: '/');
    if (_isExternal) return Uri.tryParse(r) ?? Uri(path: '/');
    final normalized = r.startsWith('/') ? r : '/$r';
    return Uri.tryParse(normalized) ?? Uri(path: '/');
  }

  bool _isSuppressed() {
    final until = _suppressTapUntil;
    if (until != null && DateTime.now().isBefore(until)) {
      return true;
    }
    return !shamiitShouldHandleNormalTap();
  }

  void _resetPointer() {
    _activePointer = null;
    _downPos = null;
    _downButtons = 0;
  }

  @override
  void initState() {
    super.initState();
    _ensureWebTracker();
  }

  @override
  Widget build(BuildContext context) {
    _ensureWebTracker();
    final uri = _resolvedUri;
    return Link(
      uri: uri,
      target: _isExternal ? LinkTarget.blank : LinkTarget.self,
      builder: (context, followLink) {
        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _activePointer = event.pointer;
            _downPos = event.position;
            _downButtons = event.buttons;
          },
          onPointerCancel: (_) => _resetPointer(),
          onPointerUp: (event) {
            final samePointer = _activePointer == event.pointer;
            final downPos = _downPos;
            final downButtons = _downButtons;
            _resetPointer();
            if (!samePointer || downPos == null) return;
            if ((event.position - downPos).distance > 14.0) return;

            final isMiddleClick = (downButtons & kMiddleMouseButton) != 0;
            final isPrimaryClick = (downButtons & kPrimaryMouseButton) != 0 ||
                downButtons == 0;
            final hasNewTabModifier = shamiitIsNewTabModifierPressed();

            if (isMiddleClick) {
              _suppressTapUntil =
                  DateTime.now().add(const Duration(milliseconds: 450));
              shamiitMarkNewTabTriggered();
              if (!(kIsWeb && shamiitWebLastPointerTargetedAnchor())) {
                shamiitOpenInNewTab(widget.route);
              }
              return;
            }

            if (isPrimaryClick && hasNewTabModifier) {
              _suppressTapUntil =
                  DateTime.now().add(const Duration(milliseconds: 450));
              if (!shamiitWasNewTabJustTriggered()) {
                shamiitMarkNewTabTriggered();
                shamiitOpenInNewTab(widget.route);
              }
            }
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () {
                if (_isSuppressed()) {
                  if (shamiitIsNewTabModifierPressed() &&
                      !shamiitWasNewTabJustTriggered()) {
                    _suppressTapUntil =
                        DateTime.now().add(const Duration(milliseconds: 450));
                    shamiitMarkNewTabTriggered();
                    shamiitOpenInNewTab(widget.route);
                  }
                  return;
                }
                if (widget.onTapOverride != null) {
                  widget.onTapOverride!.call();
                } else if (_isExternal) {
                  followLink?.call();
                } else {
                  context.go(_resolvedUri.toString());
                }
              },
              child: widget.child,
            ),
          ),
        );
      },
    );
  }
}
