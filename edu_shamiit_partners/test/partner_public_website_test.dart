import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  GoogleFonts.config.allowRuntimeFetching = false;

  testWidgets('Shared public pages render personalized DB PublicWebsiteConfig & respect sectionVisibility', (tester) async {
    final customCfg = PublicWebsiteConfig.fromJson({
      'scope_type': 'partner',
      'scope_id': 'p-123',
      'has_custom_override': true,
      'brand_name': 'Orion Learning Partner',
      'brand_tagline': 'Empowered Campus Ecosystem',
      'primary_color': '#059669',
      'secondary_color': '#0D9488',
      'section_visibility': {
        'hero': true,
        'trusted': false,
        'stats': true,
        'modules': true,
        'benefits': true,
        'testimonials': true,
        'cta': true,
      },
      'hero_config': {
        'badge': 'ORION PARTNER CLOUD',
        'headline_line1': 'Transform Learning With',
        'headline_highlight': 'Orion Partner Cloud',
        'subtitle': 'Unified academic operations for every campus in our network.',
      },
      'trusted_config': {
        'title': 'SHOULD BE HIDDEN WHEN TRUSTED FALSE',
        'logos': ['HIDDEN SCHOOL A'],
      },
      'faq_config': {
        'title': 'Orion Partner FAQ',
        'subtitle': 'Everything partners ask.',
        'items': [
          {
            'category': 'Getting Started',
            'question': 'How quickly does an Orion portal launch?',
            'answer': 'Within 5 minutes of partner domain approval.',
          }
        ],
      },
      'contact_config': {
        'email': 'help@orion.edu',
        'phone': '+91-90000-11111',
      },
      'footer_config': {
        'description': 'Custom Orion cloud footer copy.',
        'copyright': '© 2026 Orion Learning Partner.',
      },
    });

    await tester.binding.setSurfaceSize(const Size(1280, 900));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        home: SharedHomeScreen(
          systemName: customCfg.brandName,
          websiteConfig: customCfg,
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Orion Learning Partner'), findsWidgets);
    expect(find.text('ORION PARTNER CLOUD'), findsOneWidget);
    expect(find.textContaining('Orion Partner Cloud', findRichText: true), findsWidgets);
    expect(find.text('© 2026 Orion Learning Partner.'), findsOneWidget);
    expect(find.text('SHOULD BE HIDDEN WHEN TRUSTED FALSE'), findsNothing);
    expect(tester.takeException(), isNull);

    // Verify FAQ renders custom DB items cleanly
    await tester.pumpWidget(
      MaterialApp(
        home: SharedFaqScreen(
          systemName: customCfg.brandName,
          websiteConfig: customCfg,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Orion Partner FAQ'), findsOneWidget);
    expect(find.text('How quickly does an Orion portal launch?'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
