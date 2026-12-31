// ignore_for_file: avoid_web_libraries_in_flutter, deprecated_member_use
import 'dart:async';
import 'dart:html' as html;
import 'package:flutter/widgets.dart';

class PageVisibilityService with WidgetsBindingObserver {
  PageVisibilityService._() {
    WidgetsBinding.instance.addObserver(this);
    _visible = html.document.hidden != true;
    html.document.onVisibilityChange.listen((_) {
      final next = html.document.hidden != true;
      if (next != _visible) {
        _visible = next;
        if (!_ctrl.isClosed) _ctrl.add(next);
      }
    });
  }

  static final PageVisibilityService instance = PageVisibilityService._();

  final StreamController<bool> _ctrl = StreamController<bool>.broadcast();
  bool _visible = true;

  bool get isVisible => _visible;
  Stream<bool> get onVisibilityChanged => _ctrl.stream;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed && html.document.hidden != true;
    if (next != _visible) {
      _visible = next;
      if (!_ctrl.isClosed) _ctrl.add(next);
    }
  }
}
