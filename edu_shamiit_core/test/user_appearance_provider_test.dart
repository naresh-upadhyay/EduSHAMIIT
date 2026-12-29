import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_core/providers/user_appearance_provider.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('changing theme, color, or scrollbar never alters desktopZoomScale', () async {
    final notifier = UserAppearanceNotifier();
    await notifier.syncFromProfile({
      'id': 'user-a',
      'preferred_theme': 'Light',
      'preferred_primary_color': '#10B981',
      'preferred_zoom_scale': 0.75,
      'preferred_hide_horizontal_scrollbar': false,
    });
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.setThemeMode('Dark');
    expect(notifier.state.themeMode, 'Dark');
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.setPrimaryColor('#2563EB');
    expect(notifier.state.primaryColorHex, '#2563EB');
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.setHideHorizontalScrollbar(true);
    expect(notifier.state.hideHorizontalScrollbar, isTrue);
    expect(notifier.state.desktopZoomScale, 0.75);

    // Partial/null/empty profile patches must never reset zoom
    await notifier.syncFromProfile({'preferred_theme': 'System Mode'});
    expect(notifier.state.themeMode, 'System Mode');
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.syncFromProfile({
      'id': 'user-a',
      'preferred_theme': 'Light',
      'preferred_zoom_scale': null,
    });
    expect(notifier.state.themeMode, 'Light');
    expect(notifier.state.desktopZoomScale, 0.75);

    await notifier.syncFromProfile({
      'id': 'user-a',
      'preferred_zoom_scale': '',
      'preferred_hide_horizontal_scrollbar': '',
    });
    expect(notifier.state.desktopZoomScale, 0.75);
    expect(notifier.state.hideHorizontalScrollbar, isTrue);
  });

  test('preferences are strictly isolated per user id', () async {
    final notifier = UserAppearanceNotifier();
    await notifier.syncFromProfile({
      'id': 'user-a',
      'preferred_theme': 'Dark',
      'preferred_primary_color': '#2563EB',
      'preferred_zoom_scale': 0.80,
      'preferred_hide_horizontal_scrollbar': true,
    });
    expect(notifier.state.desktopZoomScale, 0.80);
    expect(notifier.state.themeMode, 'Dark');

    await notifier.resetSessionPreferences();
    expect(notifier.state.desktopZoomScale, 1.0);
    expect(notifier.state.themeMode, 'Light');
    expect(notifier.state.hideHorizontalScrollbar, isTrue);

    // User B without scrollbar preference must get default true (hidden), never User A's value
    await notifier.syncFromProfile({
      'id': 'user-b',
      'preferred_theme': 'Light',
    });
    expect(notifier.state.desktopZoomScale, 1.0);
    expect(notifier.state.themeMode, 'Light');
    expect(notifier.state.hideHorizontalScrollbar, isTrue);

    // Switching straight to User A with saved zoom restores 0.80 strictly
    await notifier.syncFromProfile({
      'id': 'user-a',
      'preferred_theme': 'Dark',
      'preferred_primary_color': '#2563EB',
      'preferred_zoom_scale': 0.80,
      'preferred_hide_horizontal_scrollbar': true,
    });
    expect(notifier.state.desktopZoomScale, 0.80);
    expect(notifier.state.themeMode, 'Dark');
    expect(notifier.state.primaryColorHex, '#2563EB');
    expect(notifier.state.hideHorizontalScrollbar, isTrue);
  });

  test('legacy unscoped SharedPreferences zoom does not leak into cold start', () async {
    SharedPreferences.setMockInitialValues({
      'user_preferred_zoom_scale': 0.70,
      'user_preferred_theme': 'Dark',
    });
    final notifier = UserAppearanceNotifier();
    await notifier.initialize();
    expect(notifier.state.desktopZoomScale, 1.0);
    expect(notifier.state.themeMode, 'Light');
  });
}
