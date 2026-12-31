import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('PageVisibilityService tracks app lifecycle state and notifies listeners', () async {
    final vis = PageVisibilityService.instance;
    final emitted = <bool>[];
    final sub = vis.onVisibilityChanged.listen(emitted.add);

    vis.didChangeAppLifecycleState(AppLifecycleState.resumed);
    expect(vis.isVisible, isTrue);

    vis.didChangeAppLifecycleState(AppLifecycleState.paused);
    await pumpEventQueue();
    expect(vis.isVisible, isFalse);

    vis.didChangeAppLifecycleState(AppLifecycleState.resumed);
    await pumpEventQueue();
    expect(vis.isVisible, isTrue);
    expect(emitted, containsAllInOrder([false, true]));

    await sub.cancel();
  });

  test('RealtimeEventService handles disconnected token check and ref-counted topics safely', () async {
    final rt = RealtimeEventService.instance;
    await rt.disconnect();

    expect(rt.isConnected, isFalse);
    final ok = await rt.ensureConnected();
    expect(ok, isFalse);

    rt.subscribeTopic('infra:stats');
    rt.subscribeTopic('infra:stats');
    rt.unsubscribeTopic('infra:stats');
    rt.unsubscribeTopic('infra:stats');
    rt.unsubscribeTopic('infra:stats');

    final sub = rt.onPrefix('notification.').listen((_) {});
    await rt.disconnect();
    await sub.cancel();
  });
}
