import 'dart:async';
import 'package:flutter/widgets.dart';

class PageVisibilityService with WidgetsBindingObserver {
  PageVisibilityService._() {
    WidgetsBinding.instance.addObserver(this);
  }

  static final PageVisibilityService instance = PageVisibilityService._();

  final StreamController<bool> _ctrl = StreamController<bool>.broadcast();
  bool _visible = true;

  bool get isVisible => _visible;
  Stream<bool> get onVisibilityChanged => _ctrl.stream;

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final next = state == AppLifecycleState.resumed || state == AppLifecycleState.inactive;
    if (next != _visible) {
      _visible = next;
      if (!_ctrl.isClosed) _ctrl.add(next);
    }
  }
}
