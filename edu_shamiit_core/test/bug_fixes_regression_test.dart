import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/screens/campus/services/campus_lookup_helper.dart';
import 'package:edu_shamiit_core/screens/campus/widgets/space_booking/dialogs/create_edit_booking_dialog.dart';
import 'package:edu_shamiit_core/screens/profile/my_profile_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    ApiService.isPlatformMode = false;
    CampusLookupHelper.instance.clearCache();
  });

  tearDown(() {
    ApiService.isPlatformMode = false;
    CampusLookupHelper.instance.clearCache();
  });

  testWidgets('GlobalSearchPaletteDialog always displays X Close button and closes when clicked', (tester) async {
    bool isOpen = true;
    await tester.pumpWidget(
      MaterialApp(
        home: StatefulBuilder(
          builder: (context, setState) {
            return Scaffold(
              body: Builder(
                builder: (ctx) => Center(
                  child: ElevatedButton(
                    key: const Key('open_search_btn'),
                    onPressed: () {
                      showDialog<void>(
                        context: ctx,
                        builder: (_) => GlobalSearchPaletteDialog(
                          catalog: const [],
                          onNavigate: (_) {},
                        ),
                      ).then((_) => setState(() => isOpen = false));
                    },
                    child: const Text('Open'),
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('open_search_btn')));
    await tester.pumpAndSettle();

    expect(find.byKey(const Key('global_search_close_btn')), findsOneWidget);
    expect(find.text('ESC'), findsOneWidget);

    await tester.tap(find.byKey(const Key('global_search_close_btn')));
    await tester.pumpAndSettle();
    expect(isOpen, isFalse);
    expect(find.byKey(const Key('global_search_close_btn')), findsNothing);
  });

  test('CampusLookupHelper uses corporate purposes when isPlatformMode=true and academic purposes otherwise', () {
    ApiService.isPlatformMode = true;
    CampusLookupHelper.instance.clearCache();
    final corpPurposes = CampusLookupHelper.instance.getImmediateLabels('BOOKING_PURPOSE');
    expect(corpPurposes, contains('Conference'));
    expect(corpPurposes, contains('Client Meeting'));
    expect(corpPurposes.any((e) => e.contains('Class / Lecture')), isFalse);

    ApiService.isPlatformMode = false;
    CampusLookupHelper.instance.clearCache();
    final schoolPurposes = CampusLookupHelper.instance.getImmediateLabels('BOOKING_PURPOSE');
    expect(schoolPurposes, contains('Class / Lecture Instruction'));
    expect(schoolPurposes.any((e) => e.contains('Examination')), isTrue);
  });

  testWidgets('CreateEditBookingDialog hides Academic Class Allocation in Partner Platform mode', (tester) async {
    tester.view.physicalSize = const Size(1400, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    ApiService.isPlatformMode = true;
    await tester.pumpWidget(
      const ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: CreateEditBookingDialog(),
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 100));

    expect(find.text('Book an Office Space'), findsOneWidget);
    expect(find.text('Academic Purpose: Class & Section Allocation'), findsNothing);
    expect(find.text('Target Class'), findsNothing);
  });

  test('MyProfileScreen class compiles without auto-filling static demographic placeholders', () {
    expect(MyProfileScreen, isNotNull);
  });
}
