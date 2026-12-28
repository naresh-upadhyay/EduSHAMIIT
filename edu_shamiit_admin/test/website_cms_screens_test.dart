import 'dart:convert';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  setUp(() {
    TestWidgetsFlutterBinding.ensureInitialized();
  });

  group('Website CMS Shared Design System Widgets', () {
    testWidgets('CMSPageHeader, CMSStatCard, CMSResponsivePreview and CMSStatusBadge render cleanly', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const CMSBreadcrumb(items: [('Website CMS', null), ('Pages', null)]),
                  CMSPageHeader(
                    icon: Icons.web_outlined,
                    title: 'Website CMS',
                    subtitle: 'Manage your public website.',
                    actions: [
                      ElevatedButton(onPressed: () {}, child: const Text('Create Page')),
                    ],
                  ),
                  const Wrap(
                    children: [
                      CMSStatCard(label: 'Total Pages', value: '12', icon: Icons.article_outlined),
                      CMSStatCard(label: 'Published', value: '10', icon: Icons.check_circle_outline),
                    ],
                  ),
                  const CMSStatusBadge(status: 'published'),
                  const SizedBox(
                    height: 220,
                    child: CMSResponsivePreview(
                      mode: 'tablet',
                      child: Padding(padding: EdgeInsets.all(16), child: Text('Preview Canvas')),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Website CMS'), findsAtLeastNWidgets(1));
      expect(find.text('Create Page'), findsOneWidget);
      expect(find.text('Total Pages'), findsOneWidget);
      expect(find.text('Published'), findsNWidgets(2));
      expect(find.text('Preview Canvas'), findsOneWidget);
    });
  });

  group('Website CMS All 10 Admin Screens Render Smoke Tests', () {
    Future<void> pumpScreen(WidgetTester tester, Widget child, {Size size = const Size(1440, 900)}) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(home: Scaffold(body: child)),
        ),
      );
      await tester.pump();
    }

    testWidgets('1. Dashboard Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsDashboardScreen());
      expect(find.byType(WebsiteCmsDashboardScreen), findsOneWidget);
    });

    testWidgets('2. Pages Screen mounts cleanly on Desktop & Mobile', (tester) async {
      await pumpScreen(tester, const WebsiteCmsPagesScreen());
      expect(find.byType(WebsiteCmsPagesScreen), findsOneWidget);
      await pumpScreen(tester, const WebsiteCmsPagesScreen(), size: const Size(390, 844));
      expect(find.byType(WebsiteCmsPagesScreen), findsOneWidget);
    });

    testWidgets('3. Page Builder Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsPageBuilderScreen());
      expect(find.byType(WebsiteCmsPageBuilderScreen), findsOneWidget);
    });

    testWidgets('4. Content Management Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsContentScreen());
      expect(find.byType(WebsiteCmsContentScreen), findsOneWidget);
    });

    testWidgets('5. Media Library Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsMediaLibraryScreen());
      expect(find.byType(WebsiteCmsMediaLibraryScreen), findsOneWidget);
    });

    testWidgets('6. Navigation & Menus Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsNavigationScreen());
      expect(find.byType(WebsiteCmsNavigationScreen), findsOneWidget);
    });

    testWidgets('7. Theme & Branding Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsThemeScreen());
      expect(find.byType(WebsiteCmsThemeScreen), findsOneWidget);
    });

    testWidgets('8. Forms & Enquiries Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsFormsScreen());
      expect(find.byType(WebsiteCmsFormsScreen), findsOneWidget);
    });

    testWidgets('9. SEO & Analytics Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsSeoAnalyticsScreen());
      expect(find.byType(WebsiteCmsSeoAnalyticsScreen), findsOneWidget);
    });

    testWidgets('10. Settings Screen mounts cleanly', (tester) async {
      await pumpScreen(tester, const WebsiteCmsSettingsScreen());
      expect(find.byType(WebsiteCmsSettingsScreen), findsOneWidget);
    });
  });

  group('Dynamic Public Renderer CMS Section Contract', () {
    testWidgets('InstituteSectionRenderer dynamically renders CMS sections without hardcoded school copy', (tester) async {
      tester.view.physicalSize = const Size(1280, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const bundle = InstituteWebsiteBundle(
        institute: InstituteInfo(id: 'inst-1', name: 'Sunrise Horizon School', code: 'SHS'),
        theme: InstituteThemeConfig(primaryColor: '#1D63DC', primaryDarkColor: '#0B3A82'),
      );
      const sections = [
        WebsitePageSection(
          id: 's1',
          sectionKey: 'h1',
          sectionType: 'heading_block',
          title: 'Welcome to Sunrise Horizon',
          subtitle: 'Dynamic CMS Heading Block',
          config: {'eyebrow': 'DISCOVER', 'align': 'center'},
        ),
        WebsitePageSection(
          id: 's2',
          sectionKey: 'st1',
          sectionType: 'stats_counter',
          config: {
            'items': [
              {'value': '99%', 'label': 'Board Success'},
              {'value': '45+', 'label': 'Smart Classrooms'},
            ],
          },
        ),
        WebsitePageSection(
          id: 's3',
          sectionKey: 'q1',
          sectionType: 'quote_block',
          config: {'quote': 'Education builds character.', 'author': 'Principal Desk'},
        ),
      ];

      await tester.pumpWidget(
        const ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: InstituteSectionRenderer(bundle: bundle, sections: sections),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Welcome to Sunrise Horizon'), findsOneWidget);
      expect(find.text('99%'), findsOneWidget);
      expect(find.text('Board Success'), findsOneWidget);
      expect(find.textContaining('Education builds character.'), findsOneWidget);
    });

    testWidgets('CmsTheme adapts CMS widgets dynamically to ERP Dark Mode & Emerald Accent', (tester) async {
      late CmsTheme captured;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(primary: Color(0xFF10B981)),
          ),
          home: Scaffold(
            body: Builder(
              builder: (ctx) {
                captured = CmsTheme.of(ctx);
                return const CMSPageHeader(
                  icon: Icons.web_outlined,
                  title: 'Dark Mode Header',
                  subtitle: 'Adapts cleanly',
                );
              },
            ),
          ),
        ),
      );
      await tester.pump();
      expect(captured.isDark, isTrue);
      expect(captured.primary, const Color(0xFF10B981));
      expect(captured.heading, Colors.white);
      expect(find.text('Dark Mode Header'), findsOneWidget);
    });

    testWidgets('InstituteCalendarScreen reflects live CMS-customized sections & added blocks', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const bundle = InstituteWebsiteBundle(
        institute: InstituteInfo(id: 'inst-1', name: 'Sunrise Horizon School', code: 'SHS'),
        theme: InstituteThemeConfig(primaryColor: '#10B981', primaryDarkColor: '#064E3B'),
      );
      const customCalPage = InstitutePageMeta(
        slug: 'academics/calendar',
        title: 'Custom Academic Schedule',
        subtitle: 'Synced from Visual Page Builder',
        sections: [
          WebsitePageSection(
            id: 'c1',
            sectionKey: 'academics_calendar_primary',
            sectionType: 'academic_calendar',
            title: 'Custom Session Calendar',
            subtitle: 'CMS-edited description line',
            config: {
              'years': ['2027 – 2028'],
              'default_year': '2027 – 2028',
              'download_label': 'Download 2027 Schedule',
              'download_url': '/api/v1/public/documents/cal-2027.pdf',
              'key_events_heading': 'Highlights in',
              'description': 'Every term date customized via Website CMS.',
            },
          ),
          WebsitePageSection(
            id: 'c2',
            sectionKey: 'extra_cta',
            sectionType: 'heading_block',
            title: 'Extra CMS Added Section',
            subtitle: 'Added via Visual Page Builder',
            config: {'eyebrow': 'DYNAMIC', 'align': 'center'},
          ),
        ],
      );

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instituteWebsiteProvider.overrideWith((_) async => bundle),
            institutePageDetailProvider('academics/calendar').overrideWith((_) async => customCalPage),
            instituteEventsProvider.overrideWith((_) async => const [
                  {'title': 'CMS Open House', 'event_date': '2027-03-15', 'description': 'Live event'},
                ]),
          ],
          child: const MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(child: InstituteCalendarScreen()),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Custom Session Calendar (2027 – 2028)'), findsOneWidget);
      expect(find.text('Every term date customized via Website CMS.'), findsOneWidget);
      expect(find.text('Download 2027 Schedule'), findsOneWidget);
      expect(find.text('Highlights in March 2026'), findsOneWidget);
      expect(find.text('Extra CMS Added Section'), findsOneWidget);
    });

    testWidgets('InstituteWebsiteShell forces light public theme under dark ERP parent & maps dynamic branding', (tester) async {
      tester.view.physicalSize = const Size(1280, 960);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      const bundle = InstituteWebsiteBundle(
        institute: InstituteInfo(
          id: '11111111-1111-1111-1111-111111111111',
          name: 'EduSHAMIIT International Institute',
          code: 'EDUSHAM',
          address: 'Knowledge Park III, Greater Noida',
          phone: '+91 98765 43210',
          email: 'support@instituteerp.com',
        ),
        theme: InstituteThemeConfig(primaryColor: '#1E5BB8', primaryDarkColor: '#0B3A82'),
      );

      late Brightness innerBrightness;
      late Color? chipBg;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instituteWebsiteProvider.overrideWith((_) async => bundle),
          ],
          child: MaterialApp(
            theme: ThemeData.dark().copyWith(
              colorScheme: const ColorScheme.dark(primary: Color(0xFF10B981)),
            ),
            home: InstituteWebsiteShell(
              currentPath: '/campus-life/gallery',
              overrideBundle: bundle,
              child: Builder(
                builder: (ctx) {
                  innerBrightness = Theme.of(ctx).brightness;
                  chipBg = Theme.of(ctx).chipTheme.backgroundColor;
                  return const Padding(
                    padding: EdgeInsets.all(16),
                    child: ChoiceChip(label: Text('Events & Celebrations'), selected: false),
                  );
                },
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(innerBrightness, Brightness.light);
      expect(chipBg, Colors.white);
      expect(find.text('EduSHAMIIT International Institute'), findsWidgets);
      expect(find.text('Events & Celebrations'), findsOneWidget);
      expect(find.text('Login'), findsOneWidget);
      expect(find.text('Parent Login'), findsNothing);
      expect(find.text('Student Login'), findsNothing);
      expect(find.text('Staff Login'), findsNothing);
    });

    testWidgets('CMSInlineImageField renders selector button and displays initial asset name', (tester) async {
      var latestVal = '';
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: CMSInlineImageField(
                label: 'Card Image',
                initialValue: '/api/v1/public/media-asset/campus_front_banner.png',
                onChanged: (v) => latestVal = v,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Card Image'), findsOneWidget);
      expect(find.text('campus_front_banner.png'), findsOneWidget);
      expect(find.text('Select Image'), findsOneWidget);
      expect(latestVal, isEmpty);
    });

    testWidgets('CMSDocumentUploader exposes local file upload and Media Library controls', (tester) async {
      final ctrl = TextEditingController(text: '/api/v1/public/documents/admission-policy.pdf');
      await tester.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: CMSDocumentUploader(
                label: 'Document / PDF Attachment',
                controller: ctrl,
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Document / PDF Attachment'), findsOneWidget);
      expect(find.text('admission-policy.pdf'), findsOneWidget);
      expect(find.text('Upload from Computer'), findsOneWidget);
      expect(find.text('Choose from Media Library'), findsOneWidget);
      ctrl.dispose();
    });

    testWidgets('AppSearchableDropdown with bounded width opens cleanly inside AlertDialog without layout exceptions', (tester) async {
      String selected = 'f1';
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (ctx) => ElevatedButton(
                onPressed: () {
                  showDialog<void>(
                    context: ctx,
                    builder: (_) => AlertDialog(
                      title: const Text('Move 1 File(s) to Folder'),
                      content: SizedBox(
                        width: 380,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            AppSearchableDropdown<String>(
                              value: selected,
                              items: const ['f1', 'f2'],
                              itemLabel: (id) => id == 'f1' ? 'Facilities' : 'General',
                              width: 380,
                              dropdownWidth: 380,
                              onChanged: (v) => selected = v ?? selected,
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                },
                child: const Text('Move (1)'),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Move (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Move 1 File(s) to Folder'), findsOneWidget);
      expect(find.text('Facilities'), findsOneWidget);
      await tester.tap(find.text('Facilities'));
      await tester.pumpAndSettle();
      expect(find.text('General'), findsOneWidget);
      await tester.tap(find.text('General'));
      await tester.pumpAndSettle();
      expect(selected, 'f2');
    });

    testWidgets('CMSPillTabBar & full-width CMSDataTable render 35 rows in Dark Mode without overflow', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      int selectedTab = 1;
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(primary: Color(0xFF10B981)),
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setSt) => ListView(
                padding: const EdgeInsets.all(20),
                children: [
                  CMSPillTabBar(
                    selectedIndex: selectedTab,
                    onSelected: (i) => setSt(() => selectedTab = i),
                    tabs: const [
                      ('Overview & Traffic', Icons.show_chart_rounded, null),
                      ('Page SEO', Icons.article_outlined, '35'),
                      ('Health Checks', Icons.fact_check_outlined, '0'),
                    ],
                  ),
                  const SizedBox(height: 14),
                  CMSDataTable(
                    columns: const ['Page', 'Slug', 'SEO Score', 'Action'],
                    totalCount: 35,
                    page: 1,
                    pageSize: 10,
                    onPageChanged: (_) {},
                    rows: [
                      for (int i = 0; i < 10; i++)
                        [
                          Text('Page Title $i'),
                          Text('/page-$i'),
                          const CMSStatusBadge(status: 'needs_review'),
                          const OutlinedButton(onPressed: null, child: Text('Edit SEO')),
                        ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Page SEO'), findsOneWidget);
      expect(find.text('Page Title 0'), findsOneWidget);
      expect(find.text('Showing 1 – 10 of 35 items'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  group('Page SEO Studio & SERP Readiness Engine', () {
    test('evaluatePageSeo scores 100/100 when all 8 checks pass and flags missing metadata', () {
      final poor = evaluatePageSeo(
        title: 'Admissions',
        slug: 'admissions',
        seoTitle: '',
        seoDescription: '',
        focusKeyword: '',
        canonicalUrl: '',
        ogImageUrl: '',
        indexingEnabled: true,
        jsonLdText: '{}',
      );
      expect(poor.score, lessThan(60));
      expect(poor.checks.length, 8);

      final optimized = evaluatePageSeo(
        title: 'Admissions 2026-27',
        slug: 'admissions',
        seoTitle: 'Admissions 2026-27 | Sunrise Academy CBSE School',
        seoDescription:
            'Apply online for Admissions 2026-27 at Sunrise Academy. Explore eligibility, fee structure, important dates and campus tour options.',
        focusKeyword: 'Admissions',
        canonicalUrl: 'https://sunrise.edu.in/admissions',
        ogImageUrl: 'https://cdn.sunrise.edu.in/og-admissions.jpg',
        indexingEnabled: true,
        jsonLdText: jsonEncode({
          '@context': 'https://schema.org',
          '@type': 'WebPage',
          'name': 'Admissions 2026-27',
        }),
      );
      expect(optimized.passedCount, 8);
      expect(optimized.score, 100);
    });

    test('PageSeoController.generateSmartSeo produces optimal metadata and valid JSON-LD payload', () {
      final ctrl = PageSeoController(page: {
        'id': 'pg-1',
        'title': 'Admissions Process',
        'slug': 'admissions/process',
        'page_group': 'admissions',
        'subtitle': 'Step-by-step admissions timeline for Nursery to Class XII.',
      });
      addTearDown(ctrl.dispose);

      ctrl.generateSmartSeo(
        pageTitle: 'Admissions Process',
        pageSubtitle: 'Step-by-step admissions timeline for Nursery to Class XII.',
        pageGroup: 'admissions',
        slug: 'admissions/process',
        heroImgUrl: '/assets/images/hero_campus.jpg',
        instituteName: 'Sunrise Public School',
      );

      expect(ctrl.seoTitleCtrl.text, contains('Admissions Process'));
      expect(ctrl.seoTitleCtrl.text, contains('Sunrise Public School'));
      expect(ctrl.seoDescCtrl.text.length, greaterThanOrEqualTo(70));
      expect(ctrl.focusKwCtrl.text.trim().isNotEmpty, isTrue);
      expect(ctrl.ogImgCtrl.text, '/assets/images/hero_campus.jpg');

      final payload = ctrl.toPayload();
      expect(payload['seo_title'], ctrl.seoTitleCtrl.text);
      expect(payload['og_title'], ctrl.ogTitleCtrl.text);
      expect(payload['json_ld'], isA<Map<String, dynamic>>());
      expect((payload['json_ld'] as Map)['@context'], 'https://schema.org');
    });

    testWidgets('PageSeoStudioEditorColumn & PageSeoStudioPreviewColumn render cleanly in Dark Mode', (tester) async {
      tester.view.physicalSize = const Size(1440, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() => tester.view.resetPhysicalSize());

      final ctrl = PageSeoController(page: {
        'id': 'pg-seo',
        'title': 'Academic Programmes',
        'slug': 'academics/programmes',
        'page_group': 'academics',
        'subtitle': 'CBSE K-12 holistic curriculum with STEM and arts.',
        'hero_image_url': '',
      });
      ctrl.generateSmartSeo(
        pageTitle: 'Academic Programmes',
        pageSubtitle: 'CBSE K-12 holistic curriculum with STEM and arts.',
        pageGroup: 'academics',
        slug: 'academics/programmes',
        heroImgUrl: '',
        instituteName: 'Greenwood Academy',
      );
      addTearDown(ctrl.dispose);

      int editorTab = 0;
      bool serpMobile = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark().copyWith(
            colorScheme: const ColorScheme.dark(primary: Color(0xFF10B981)),
          ),
          home: Scaffold(
            body: StatefulBuilder(
              builder: (_, setSt) {
                final eval = evaluatePageSeo(
                  title: 'Academic Programmes',
                  slug: 'academics/programmes',
                  seoTitle: ctrl.seoTitleCtrl.text,
                  seoDescription: ctrl.seoDescCtrl.text,
                  focusKeyword: ctrl.focusKwCtrl.text,
                  canonicalUrl: ctrl.canonicalCtrl.text,
                  ogImageUrl: ctrl.ogImgCtrl.text,
                  indexingEnabled: ctrl.indexingEnabled,
                  jsonLdText: ctrl.jsonLdCtrl.text,
                );
                return SingleChildScrollView(
                  padding: const EdgeInsets.all(20),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        flex: 6,
                        child: PageSeoStudioEditorColumn(
                          ctrl: ctrl,
                          editorTab: editorTab,
                          onTabChanged: (t) => setSt(() => editorTab = t),
                          onChanged: () => setSt(() {}),
                          pageTitle: 'Academic Programmes',
                          instituteName: 'Greenwood Academy',
                        ),
                      ),
                      const SizedBox(width: 16),
                      Expanded(
                        flex: 5,
                        child: PageSeoStudioPreviewColumn(
                          ctrl: ctrl,
                          eval: eval,
                          pageTitle: 'Academic Programmes',
                          pageSubtitle: 'CBSE K-12 holistic curriculum with STEM and arts.',
                          pageSlug: 'academics/programmes',
                          instituteName: 'Greenwood Academy',
                          logoUrl: '',
                          serpMobile: serpMobile,
                          onToggleSerpDevice: (m) => setSt(() => serpMobile = m),
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Live Google SERP Preview'), findsOneWidget);
      expect(find.text('Social Share / Open Graph Card'), findsOneWidget);
      expect(find.textContaining('Real-Time SEO Readiness'), findsOneWidget);

      await tester.tap(find.text('Schema JSON-LD'));
      await tester.pumpAndSettle();
      expect(find.text('Schema.org Structured Data (JSON-LD)'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });
}
