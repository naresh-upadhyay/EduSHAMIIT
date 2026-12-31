import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/institute_website/cms/cms_page_editor_builder_screen.dart';
import 'package:edu_shamiit_core/institute_website/cms/cms_repository.dart';
import 'package:edu_shamiit_core/institute_website/institute_website_models.dart';
import 'package:edu_shamiit_core/institute_website/institute_website_provider.dart';

class _FakeCmsRepo extends WebsiteCmsRepository {
  List<Map<String, dynamic>>? savedSections;
  String? transitionedStatus;

  @override
  Future<void> ensureLookupsLoaded({bool force = false}) async {}

  @override
  Future<List<Map<String, dynamic>>> fetchCampuses() async => const [];

  @override
  Future<List<Map<String, dynamic>>> listPages({
    String? search,
    String? category,
    String? status,
    String? campusId,
    String? pageType,
  }) async =>
      [
        {
          'id': 'page-home',
          'title': 'Home',
          'slug': 'home',
          'is_homepage': true,
          'workflow_status': 'published',
          'page_group': 'general',
          'page_type': 'standard',
        },
      ];

  @override
  Future<List<Map<String, dynamic>>> listSectionTemplates() async => [
        {
          'section_type': 'split_hero',
          'display_name': 'Split Hero Banner',
          'category': 'hero',
          'default_config': {'title': 'Hero Banner'},
        },
        {
          'section_type': 'testimonial_slider',
          'display_name': 'Testimonials',
          'category': 'content',
          'default_config': {'title': 'Voices'},
        },
      ];

  @override
  Future<Map<String, dynamic>> getPageDetail(String pageId) async => {
        'page': {
          'id': 'page-home',
          'title': 'Home',
          'slug': 'home',
          'workflow_status': 'published',
        },
        'sections': [
          {
            'id': 's-hero',
            'section_type': 'split_hero',
            'title': 'Hero Banner',
            'sort_order': 1,
            'is_visible': true,
            'config': {
              'slides': [
                {
                  'eyebrow': 'CBSE Affiliated School',
                  'headline': 'Shaping Future Leaders',
                  'subtitle': 'Holistic education since 1999',
                  'primary_cta_label': 'Apply Now',
                  'primary_cta_route': '/admissions/apply',
                  'secondary_cta_label': 'Explore Campus',
                  'secondary_cta_route': '/about',
                  'image_url': '/api/v1/public/media-asset/home_hero_students.png',
                },
              ],
              'highlights': [
                {'icon': 'menu_book', 'title': 'Quality Education'},
                {'icon': 'groups', 'title': 'Experienced Faculty'},
              ],
            },
            'style_config': <String, dynamic>{},
          },
          {
            'id': 's-about',
            'section_type': 'image_text',
            'title': 'About Our School',
            'sort_order': 2,
            'is_visible': true,
            'config': {
              'eyebrow': 'About Our School',
              'title': 'A Legacy of Excellence',
              'body': 'Dedicated to academic excellence.',
              'bullets': ['CBSE Affiliated', 'Value-Based Education'],
              'stats': [
                {'icon': 'domain', 'label': 'Years of Excellence', 'value': '25+'},
              ],
              'cta_label': 'Know More About Us',
              'cta_route': '/about',
              'image_url': '/api/v1/public/media-asset/home_about_campus.png',
            },
            'style_config': <String, dynamic>{},
          },
          {
            'id': 's-testi',
            'section_type': 'testimonial_slider',
            'title': 'Student & Parent Voices',
            'sort_order': 3,
            'is_visible': true,
            'config': {
              // Deliberately omits eyebrow and items, matching production DB where
              // Community Voices & testimonial cards come from live feed.
              'title': 'Voices of Achievers Home Public School',
              'subtitle': 'Reflections from our students, parents and educators.',
            },
            'style_config': <String, dynamic>{},
          },
          {
            'id': 's-cta',
            'section_type': 'cta_banner',
            'title': 'Admissions CTA',
            'sort_order': 4,
            'is_visible': true,
            'config': {
              'title': 'Admissions Open for Academic Session 2026–27',
              'subtitle': 'Apply online in 7 guided steps.',
              'primary_label': 'Apply Online Now',
              'primary_route': '/admissions/apply',
            },
            'style_config': <String, dynamic>{},
          },
        ],
      };

  @override
  Future<List<Map<String, dynamic>>> listPageVersions(String pageId) async => const [];

  @override
  Future<List<Map<String, dynamic>>> bulkSaveSections(
    String pageId,
    List<Map<String, dynamic>> sections, {
    String? changeNote,
  }) async {
    savedSections = sections.map((e) => Map<String, dynamic>.from(e)).toList();
    return savedSections!;
  }

  @override
  Future<void> transitionPageWorkflow(String pageId, String status) async {
    transitionedStatus = status;
  }
}

void main() {
  testWidgets(
      'WebsiteCmsPageBuilderScreen hydrates all section elements, feeds, eyebrows & expanded left/right options',
      (tester) async {
    tester.view.physicalSize = const Size(1650, 1080);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    final repo = _FakeCmsRepo();
    const bundle = InstituteWebsiteBundle(
      institute: InstituteInfo(id: 'inst-1', name: 'Achievers Home Public School', code: 'AHPS'),
      theme: InstituteThemeConfig(brandName: 'Achievers Home Public School'),
      feeds: {
        'testimonials': [
          {
            'author_name': 'Ananya Sharma',
            'subtitle': 'Class 10 – Student Council Member',
            'summary': 'Great learning environment.',
            'rating': 5,
            'image_url': '/api/v1/public/media-asset/student_ananya_avatar.png',
          },
          {
            'author_name': 'Rohan Sharma',
            'subtitle': 'Parent of Class 5 Student',
            'summary': 'Attentive teachers and sports.',
            'rating': 5,
            'image_url': '/api/v1/public/media-asset/parent_rohan_avatar.png',
          },
          {
            'author_name': 'Meera Sethi',
            'subtitle': 'Alumna & Mentor',
            'summary': 'Built strong confidence for life.',
            'rating': 5,
            'image_url': '/api/v1/public/media-asset/alumna_meera_avatar.png',
          },
        ],
      },
    );

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          websiteCmsRepositoryProvider.overrideWithValue(repo),
          instituteWebsiteProvider.overrideWith((ref) async => bundle),
        ],
        child: const MaterialApp(
          home: Scaffold(
            body: WebsiteCmsPageBuilderScreen(pageId: 'page-home'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // 1) Left Panel: upgraded library chips, insert-after toggle, built-in blocks, & Page Sections outline
    expect(find.text('Add Section'), findsOneWidget);
    expect(find.text('Page Sections (4)'), findsOneWidget);
    expect(find.text('Highlight Quote Block'), findsOneWidget);
    expect(find.text('Theme'), findsOneWidget);
    expect(find.text('Menus'), findsOneWidget);

    // Hero Banner selected initially -> highlights & slide fields visible on Right Panel
    expect(find.text('Banner Slides (1)'), findsOneWidget);
    Finder inspectorContentScrollable() => find.descendant(
          of: find.byKey(const ValueKey('cms_inspector_content_scroll')),
          matching: find.byType(Scrollable),
        ).first;
    Finder inspectorAdvancedScrollable() => find.descendant(
          of: find.byKey(const ValueKey('cms_inspector_advanced_scroll')),
          matching: find.byType(Scrollable),
        ).first;

    await tester.scrollUntilVisible(find.text('Hero Highlights (2)'), 300, scrollable: inspectorContentScrollable());
    expect(find.text('Hero Highlights (2)'), findsOneWidget);
    expect(find.text('Quality Education'), findsWidgets);

    // 2) Select About Our School (image_text) -> shows Bullets, Stats, Photo & CTA options
    await tester.tap(find.text('2. About Our School'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Bullet Highlights (2)'), 300, scrollable: inspectorContentScrollable());
    expect(find.text('Bullet Highlights (2)'), findsOneWidget);
    expect(find.text('CBSE Affiliated'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Items / Cards (1)'), 300, scrollable: inspectorContentScrollable());
    expect(find.text('Items / Cards (1)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'Know More About Us'),
      300,
      scrollable: inspectorContentScrollable(),
    );
    expect(find.widgetWithText(TextField, 'Know More About Us'), findsOneWidget);

    // 3) Select Student & Parent Voices (testimonial_slider) -> MUST show 'Community Voices' + 'Items / Cards (3)'!
    await tester.tap(find.text('3. Student & Parent Voices'));
    await tester.pumpAndSettle();

    expect(find.text('Section Settings'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Community Voices'), findsOneWidget);
    // Edit eyebrow badge on right panel -> updates Canvas and Save Draft payload
    await tester.enterText(find.widgetWithText(TextField, 'Community Voices'), 'Student Voices Live');
    await tester.pumpAndSettle();
    expect(find.text('Student Voices Live'), findsWidgets);
    await tester.scrollUntilVisible(find.text('Items / Cards (3)'), 300, scrollable: inspectorContentScrollable());
    expect(find.text('Items / Cards (3)'), findsOneWidget);
    expect(find.text('Synced from testimonials feed — edit any card to customize'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Ananya Sharma'),
      300,
      scrollable: inspectorContentScrollable(),
    );
    expect(find.widgetWithText(TextFormField, 'Ananya Sharma'), findsOneWidget);

    // Edit testimonial reviewer name on right panel -> updates Canvas and Save Draft payload
    await tester.enterText(find.widgetWithText(TextFormField, 'Ananya Sharma'), 'Ananya Verified');
    await tester.pumpAndSettle();
    expect(find.text('Ananya Verified'), findsWidgets);

    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Rohan Sharma'),
      300,
      scrollable: inspectorContentScrollable(),
    );
    expect(find.widgetWithText(TextFormField, 'Rohan Sharma'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.widgetWithText(TextFormField, 'Meera Sethi'),
      300,
      scrollable: inspectorContentScrollable(),
    );
    expect(find.widgetWithText(TextFormField, 'Meera Sethi'), findsOneWidget);

    // 4) Switch Right Panel tabs -> verify extra Design, Layout, & Advanced controls
    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('Design')));
    await tester.pumpAndSettle();
    expect(find.text('Gradient Start Hex', findRichText: true), findsOneWidget);
    expect(find.text('Border Hex Color', findRichText: true), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('Layout')));
    await tester.pumpAndSettle();
    expect(find.textContaining('Horizontal Padding:'), findsOneWidget);
    expect(find.textContaining('Vertical Margin:'), findsOneWidget);

    await tester.tap(find.descendant(of: find.byType(TabBar), matching: find.text('Advanced')));
    await tester.pumpAndSettle();
    expect(find.text('Raw Section Config JSON'), findsOneWidget);
    expect(find.text('Admin Note (Internal Only)', findRichText: true), findsOneWidget);
    await tester.scrollUntilVisible(find.text('Apply JSON'), 300, scrollable: inspectorAdvancedScrollable());
    expect(find.text('Apply JSON'), findsOneWidget);

    // 5) Select Admissions CTA -> Secondary CTA default ('Contact Admissions') hydrated on right!
    final contentTab = find.descendant(of: find.byType(TabBar), matching: find.text('Content'));
    await tester.ensureVisible(contentTab);
    await tester.pumpAndSettle();
    await tester.tap(contentTab);
    await tester.pumpAndSettle();
    await tester.tap(find.text('4. Admissions CTA'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.widgetWithText(TextField, 'Contact Admissions'),
      300,
      scrollable: inspectorContentScrollable(),
    );
    expect(find.widgetWithText(TextField, 'Contact Admissions'), findsOneWidget);
    expect(find.widgetWithText(TextField, 'Apply Online Now'), findsOneWidget);

    // 6) Add a built-in block from Left Panel -> increments Page Sections to 5 and saves cleanly
    await tester.tap(find.byIcon(Icons.add_circle_outline_rounded).first);
    await tester.pumpAndSettle();
    expect(find.text('Page Sections (5)'), findsOneWidget);
    await tester.tap(find.text('Save Draft'));
    await tester.pumpAndSettle();
    expect(repo.savedSections?.length, 5);
    final savedTesti = repo.savedSections!.firstWhere((s) => s['section_type'] == 'testimonial_slider');
    expect((savedTesti['config'] as Map)['eyebrow'], 'Student Voices Live');
    expect(((savedTesti['config'] as Map)['items'] as List).first['author_name'], 'Ananya Verified');
  });
}
