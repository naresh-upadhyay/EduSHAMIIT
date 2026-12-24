import 'package:edu_shamiit_core/providers/user_appearance_provider.dart';
import 'package:edu_shamiit_core/screens/auth/auth_controls.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets('AuthLanguageDropdownButton opens menu and persists choice',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: AuthLanguageDropdownButton(),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('English'), findsOneWidget);

    await tester.tap(find.text('English'));
    await tester.pumpAndSettle();

    expect(find.text('Español'), findsOneWidget);
    await tester.tap(find.text('Español'));
    await tester.pumpAndSettle();

    expect(find.text('Español'), findsOneWidget);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('auth_ui_locale'), 'Español');
  });

  testWidgets('AuthThemeToggleButton toggles Light and Dark themeMode',
      (tester) async {
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: Consumer(
          builder: (_, ref, __) {
            final mode = ref.watch(userAppearanceProvider).themeMode;
            final isDark = normalizeVisualMode(mode) == 'Dark';
            return MaterialApp(
              theme: ThemeData.light(),
              darkTheme: ThemeData.dark(),
              themeMode: isDark ? ThemeMode.dark : ThemeMode.light,
              home: const Scaffold(
                body: Center(child: AuthThemeToggleButton()),
              ),
            );
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.byIcon(Icons.wb_sunny_outlined), findsOneWidget);
    expect(
      normalizeVisualMode(container.read(userAppearanceProvider).themeMode),
      'Light',
    );

    await tester.tap(find.byType(AuthThemeToggleButton));
    await tester.pumpAndSettle();

    expect(
      normalizeVisualMode(container.read(userAppearanceProvider).themeMode),
      'Dark',
    );
    expect(find.byIcon(Icons.dark_mode_outlined), findsOneWidget);

    await tester.tap(find.byType(AuthThemeToggleButton));
    await tester.pumpAndSettle();

    expect(
      normalizeVisualMode(container.read(userAppearanceProvider).themeMode),
      'Light',
    );
  });

  testWidgets('ContactAdministratorLink opens interactive contact dialog',
      (tester) async {
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: ContactAdministratorLink(contactRoute: '/contact'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // Tap the embedded TapGestureRecognizer for "Contact your administrator".
    final richText = tester.widget<Text>(find.byType(Text).first);
    final rootSpan = richText.textSpan as TextSpan;
    final linkSpan = rootSpan.children!
        .whereType<TextSpan>()
        .firstWhere((s) => s.text == 'Contact your administrator');
    (linkSpan.recognizer as TapGestureRecognizer).onTap!();
    await tester.pumpAndSettle();

    expect(find.text('Contact Administrator'), findsOneWidget);
    expect(find.text('support@shamiit.com'), findsOneWidget);
    expect(find.text('Open Support Form'), findsOneWidget);
    expect(find.byTooltip('Copy email'), findsOneWidget);

    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Contact Administrator'), findsNothing);
  });
}
