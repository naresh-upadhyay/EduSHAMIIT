import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

InstituteWebsiteBundle _sampleBundle() {
  return InstituteWebsiteBundle(
    institute: const InstituteInfo(
      id: 'inst-1',
      name: 'Greenwood Public School',
      tagline: 'Learn • Grow • Lead',
      phone: '+91 120 456 7890',
      email: 'info@greenwoodschool.edu.in',
      address: 'Sector 12, Noida, UP - 201301',
    ),
    theme: const InstituteThemeConfig(headerCtaLabel: 'Apply Now'),
    navigation: InstituteWebsiteBundle.fallbackStructuralNav,
    feeds: const {
      'hero_banners': [
        {
          'badge_text': 'Admissions Open for Session 2026-27',
          'title': 'Shaping Confident, Curious & Compassionate Learners',
          'subtitle': 'Nurturing excellence from Foundation Years to Senior Secondary.',
          'primary_cta_label': 'Apply Online',
          'primary_cta_url': '/admissions/apply',
          'secondary_cta_label': 'Book a Campus Tour',
          'secondary_cta_url': '/contact',
        },
      ],
      'programmes': [
        {'title': 'Foundational Stage', 'grades': 'Nursery – Class II', 'summary': 'Play-way & joyful discovery.', 'icon': 'child_care'},
        {'title': 'Preparatory Stage', 'grades': 'Classes III – V', 'summary': 'Numeracy, languages & inquiry.', 'icon': 'menu_book'},
        {'title': 'Middle Stage', 'grades': 'Classes VI – VIII', 'summary': 'Experiential STEM & coding.', 'icon': 'science'},
        {'title': 'Secondary & Senior', 'grades': 'Classes IX – XII', 'summary': 'Board readiness & career mentoring.', 'icon': 'workspace_premium'},
      ],
      'events': [
        {'title': 'Annual Science Expo', 'event_date': '15 Nov', 'location': 'Main Auditorium', 'category': 'Academics'},
        {'title': 'Inter-House Sports Meet', 'event_date': '22 Nov', 'location': 'Sports Arena', 'category': 'Sports'},
        {'title': 'Parents Open House', 'event_date': '05 Dec', 'location': 'Seminar Hall', 'category': 'Community'},
      ],
      'news': [
        {'title': 'Admissions Open 2026-27', 'category': 'Admissions', 'summary': 'Online portal open for Nursery to Class XI.'},
        {'title': 'National Olympiad Gold Medals', 'category': 'Awards', 'summary': 'Twelve students qualified for national finals.'},
        {'title': 'Winter Timetable Circular', 'category': 'Notice', 'summary': 'Updated morning reporting timings effective Dec 1.'},
      ],
      'gallery': [
        {'title': 'Robotics Lab', 'item_count': '12 Photos'},
        {'title': 'Library Atrium', 'item_count': '8 Photos'},
        {'title': 'Athletics Track', 'item_count': '15 Photos'},
      ],
      'testimonials': [
        {'quote': 'Teachers nurture curiosity and confidence in every child.', 'author_name': 'Priya Nair', 'author_role': 'Parent, Class VII'},
        {'quote': 'The STEM labs gave me real research experience.', 'author_name': 'Rohan Verma', 'author_role': 'Alumnus, Batch 2024'},
      ],
    },
    homepageSections: [
      for (final s in const [
        {
          'section_key': 'home_hero',
          'section_type': 'split_hero',
          'title': 'Hero',
          'content_json': {},
        },
        {
          'section_key': 'quick_strip',
          'section_type': 'quick_strip',
          'title': 'Quick Access Strip',
          'content_json': {
            'items': [
              {'title': 'Quality Education', 'subtitle': 'CBSE Curriculum', 'icon': 'school', 'route': '/academics'},
              {'title': 'Experienced Faculty', 'subtitle': 'Dedicated Mentors', 'icon': 'groups', 'route': '/academics/teaching-learning'},
              {'title': 'Modern Infrastructure', 'subtitle': 'Smart Campus', 'icon': 'apartment', 'route': '/facilities'},
              {'title': 'Holistic Development', 'subtitle': 'Sports & Arts', 'icon': 'star', 'route': '/campus-life'},
            ],
          },
        },
        {
          'section_key': 'about_band',
          'section_type': 'image_text',
          'title': 'A Legacy of Excellence in Education',
          'subtitle': 'About Our School',
          'content_json': {
            'description': 'Greenwood Public School blends academic rigour with value-based holistic growth across foundation to senior secondary years.',
            'metrics': [
              {'value': '25+', 'label': 'Years of Excellence', 'icon': 'star'},
              {'value': '3,500+', 'label': 'Students Enrolled', 'icon': 'groups'},
              {'value': '100%', 'label': 'CBSE Board Pass Rate', 'icon': 'verified'},
            ],
          },
        },
        {
          'section_key': 'programmes_band',
          'section_type': 'programme_cards',
          'title': 'Comprehensive Learning for Every Stage',
          'content_json': {
            'programmes': [
              {'title': 'Foundational Stage', 'grades': 'Nursery – Class II', 'summary': 'Play-way & joyful discovery.', 'icon': 'child_care'},
              {'title': 'Preparatory Stage', 'grades': 'Classes III – V', 'summary': 'Numeracy, languages & inquiry.', 'icon': 'menu_book'},
              {'title': 'Middle Stage', 'grades': 'Classes VI – VIII', 'summary': 'Experiential STEM & coding.', 'icon': 'science'},
              {'title': 'Secondary & Senior', 'grades': 'Classes IX – XII', 'summary': 'Board readiness & career mentoring.', 'icon': 'workspace_premium'},
            ],
          },
        },
        {
          'section_key': 'events_band',
          'section_type': 'event_cards',
          'title': 'Upcoming Events',
          'content_json': {
            'events': [
              {'title': 'Annual Science Expo', 'date_label': '15 Nov', 'venue': 'Main Auditorium'},
              {'title': 'Inter-House Sports Meet', 'date_label': '22 Nov', 'venue': 'Sports Arena'},
              {'title': 'Parents Open House', 'date_label': '05 Dec', 'venue': 'Seminar Hall'},
            ],
          },
        },
        {
          'section_key': 'news_band',
          'section_type': 'news_cards',
          'title': 'Latest News & Notices',
          'content_json': {
            'news': [
              {'title': 'Admissions Open 2026-27', 'category': 'Admissions', 'summary': 'Online portal open for Nursery to Class XI.'},
              {'title': 'National Olympiad Gold Medals', 'category': 'Awards', 'summary': 'Twelve students qualified for national finals.'},
              {'title': 'Winter Timetable Circular', 'category': 'Notice', 'summary': 'Updated morning reporting timings effective Dec 1.'},
            ],
          },
        },
        {
          'section_key': 'gallery_band',
          'section_type': 'gallery_grid',
          'title': 'Campus Gallery',
          'content_json': {
            'items': [
              {'title': 'Robotics Lab'},
              {'title': 'Library Atrium'},
              {'title': 'Athletics Track'},
              {'title': 'Music Studio'},
            ],
          },
        },
        {
          'section_key': 'testimonials_band',
          'section_type': 'testimonial_slider',
          'title': 'Voices from Our Community',
          'content_json': {
            'items': [
              {'quote': 'Teachers nurture curiosity and confidence in every child.', 'author': 'Priya Nair', 'role': 'Parent, Class VII'},
              {'quote': 'The STEM labs gave me real research experience.', 'author': 'Rohan Verma', 'role': 'Alumnus, Batch 2024'},
            ],
          },
        },
        {
          'section_key': 'cta_band',
          'section_type': 'cta_banner',
          'title': 'Begin Your Child’s Journey Today',
          'subtitle': 'Schedule a campus visit or start your online admission application.',
          'content_json': {
            'primary_label': 'Apply Now',
            'primary_url': '/admissions/apply',
            'secondary_label': 'Contact Admissions',
            'secondary_url': '/contact',
          },
        },
      ])
        WebsitePageSection.fromJson(s),
    ],
  );
}

void main() {
  test('WebsiteNavItem.buildTree creates nested dropdown menus in order and prefers target_url', () {
    final tree = WebsiteNavItem.buildTree([
      {'id': '2', 'parent_id': null, 'label': 'About Us', 'target_url': '/about', 'route_path': '/', 'sort_order': 2},
      {'id': '1', 'parent_id': null, 'label': 'Home', 'target_url': '/', 'sort_order': 1},
      {'id': '2b', 'parent_id': '2', 'label': 'Leadership', 'target_url': '/about/leadership', 'sort_order': 2},
      {'id': '2a', 'parent_id': '2', 'label': 'Principal', 'route_path': '/about/principal-message', 'sort_order': 1},
    ]);
    expect(tree.length, 2);
    expect(tree.first.label, 'Home');
    expect(tree.last.label, 'About Us');
    expect(tree.last.routePath, '/about');
    expect(tree.last.children.map((e) => e.label).toList(), ['Principal', 'Leadership']);
    expect(tree.last.children.first.routePath, '/about/principal-message');
  });

  test('parseWebsiteHexColor safely parses valid & invalid hex values', () {
    expect(parseWebsiteHexColor('#1D63DC', Colors.red), const Color(0xFF1D63DC));
    expect(parseWebsiteHexColor('invalid', Colors.red), Colors.red);
    expect(parseWebsiteHexColor(null, Colors.blue), Colors.blue);
  });

  testWidgets('WebsiteResponsiveGrid adapts column counts cleanly across mobile, tablet, and desktop', (tester) async {
    Future<void> pumpAtWidth(double width) async {
      tester.view.physicalSize = Size(width, 900);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: WebsiteResponsiveGrid(
                itemCount: 4,
                desktopCols: 3,
                tabletCols: 2,
                mobileCols: 1,
                itemBuilder: (_, idx) => Card(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Text('Item $idx with multi-line descriptive copy that wraps across lines naturally without overflowing.'),
                  ),
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    }

    await pumpAtWidth(1200);
    expect(find.byType(Row), findsNWidgets(2)); // 3-col grid with 4 items => 2 rows
    await pumpAtWidth(600);
    expect(find.byType(Row), findsNWidgets(2)); // 2-col grid with 4 items => 2 rows
    await pumpAtWidth(390);
    expect(find.byType(Row), findsNothing); // 1-col mobile renders Column stack without Row
  });

  testWidgets('Full Home Page renders all 9 dynamic sections without overflow on Desktop (1440px) and Mobile (390px)', (tester) async {
    final bundle = _sampleBundle();

    for (final size in const [Size(1440, 900), Size(768, 1024), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/',
              child: InstituteHomeScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Greenwood Public School'), findsWidgets);
      expect(find.text('Quality Education'), findsOneWidget);
      expect(find.text('Comprehensive Learning for Every Stage'), findsOneWidget);
      expect(find.text('Upcoming Events'), findsOneWidget);
      expect(find.text('Latest News & Notices'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Unexpected error at viewport $size');
    }
  });

  testWidgets('InstituteSubpageFrame renders left-aligned breadcrumbs and hero across desktop, tablet, and mobile', (tester) async {
    final bundle = _sampleBundle();
    const pageMeta = InstitutePageMeta(
      slug: 'about/policies',
      title: 'Our Policies',
      subtitle: 'Key policies and guidelines that govern the functioning of our school.',
    );

    for (final size in const [Size(1440, 900), Size(768, 1024), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('about/policies').overrideWith((ref) async => pageMeta),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/about/policies',
              child: InstituteSubpageFrame(
                slug: 'about/policies',
                fallbackTitle: 'Our Policies',
                fallbackSubtitle: 'Subpage subtitle',
                breadcrumbs: [
                  WebsiteBreadcrumbItem('Home', '/'),
                  WebsiteBreadcrumbItem('About Us', '/about'),
                  WebsiteBreadcrumbItem('Policies'),
                ],
                sidebarGroupLabel: 'About Us',
                child: SizedBox(height: 120, child: Text('Main Policy Content')),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final crumbFinder = find.text('Policies');
      expect(crumbFinder, findsWidgets);
      final homeCrumbBox = tester.getTopLeft(find.text('Home').last);
      expect(homeCrumbBox.dx, lessThan(size.width * 0.35), reason: 'Breadcrumbs should be left-aligned at $size');
      expect(tester.takeException(), isNull, reason: 'Overflow or assertion error on subpage frame at $size');
    }
  });

  testWidgets('InstituteAccreditationsScreen and InstitutePoliciesScreen render without overflow and without duplicate Policy Directory headers', (tester) async {
    final bundle = _sampleBundle();
    final accItems = [
      {
        'category': 'affiliation',
        'title': 'Central Board of Secondary Education (CBSE)',
        'subtitle': 'Affiliation No.: 2134567 • Affiliated up to: Class XII',
        'summary': 'Affiliated to the CBSE, New Delhi, for Secondary and Senior Secondary education.',
        'metadata': {'badge': 'CBSE Affiliated School'},
      },
      {
        'category': 'recognition',
        'title': 'ISO 9001:2015 Certified',
        'summary': 'For a robust and quality-driven school management system with continuous external audits.',
      },
      {
        'category': 'recognition',
        'title': 'Fit India School Recognition',
        'summary': 'For promoting a healthy, active and fit lifestyle across physical education programmes.',
      },
      {
        'category': 'recognition',
        'title': 'Swachh Bharat School Recognition',
        'summary': 'For maintaining a clean, green and hygienic campus environment.',
      },
    ];
    final policyItems = [
      {
        'title': 'Academic Policies',
        'summary': 'Core academic governance.',
        'metadata': {'group': 'Administration & Operations', 'sub_items': ['Admission Policy', 'Fee & Refund Policy', 'Transport Policy']},
      },
      {
        'title': 'Academic Policies',
        'summary': 'Curriculum and promotion.',
        'metadata': {'group': 'Academic Policies', 'sub_items': ['Academic Policy', 'Assessment & Examination Policy']},
      },
      {
        'title': 'Academic Policies',
        'summary': 'Student welfare.',
        'metadata': {'group': 'Student Welfare & Safety', 'sub_items': ['Child Protection Policy', 'Anti-Bullying Policy']},
      },
      {
        'title': 'Academic Policies',
        'summary': 'Standalone PDF without group key',
        'metadata': <String, dynamic>{},
      },
    ];

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('about/accreditations').overrideWith((ref) async => null),
            instituteContentProvider('accreditation').overrideWith((ref) async => accItems),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/about/accreditations',
              child: InstituteAccreditationsScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Fit India School Recognition'), findsOneWidget);
      expect(find.text('Swachh Bharat School Recognition'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Accreditations overflow at $size');

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('about/policies').overrideWith((ref) async => null),
            instituteContentProvider('policy').overrideWith((ref) async => policyItems),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/about/policies',
              child: InstitutePoliciesScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Directory'));
      await tester.pumpAndSettle();

      expect(find.text('Administration & Operations'), findsOneWidget);
      expect(find.text('Student Welfare & Safety'), findsOneWidget);
      expect(find.text('Academic Policies'), findsOneWidget); // Not duplicated across all cards!
      expect(tester.takeException(), isNull, reason: 'Policies error at $size');
    }
  });

  testWidgets('InstituteFacilitiesScreen renders dynamic right-rail metadata and subpages without overflow', (tester) async {
    final bundle = _sampleBundle();
    final facilities = [
      {
        'slug': 'classrooms',
        'title': 'Smart Classrooms',
        'subtitle': 'Digital Learning Spaces',
        'description': 'Ergonomic ventilated classrooms equipped with interactive 4K panels and acoustic treatment.',
        'highlights': ['Interactive 4K Flat Panels', 'Natural Cross Ventilation', 'Ergonomic Seating'],
        'metadata': {
          'glance': [
            {'value': '60+', 'label': 'Smart Rooms'},
            {'value': '1:28', 'label': 'Teacher Ratio'},
          ],
          'allergy_note': 'HEPA classroom air filtration inspected weekly.',
        },
      },
    ];

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('facilities/classrooms').overrideWith((ref) async => null),
            instituteFacilitiesProvider(null).overrideWith((ref) async => facilities),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/facilities/classrooms',
              child: InstituteFacilitiesScreen(category: 'classrooms'),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Key Benefits & Highlights'), findsOneWidget);
      expect(find.text('Allergy & Dietary Support'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Facilities subpage error at $size');
    }
  });

  testWidgets('InstituteAdmissionWizardScreen and InstituteAdmissionPayScreen render responsively on Mobile (390px) and Desktop (1440px)', (tester) async {
    final bundle = _sampleBundle();

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('admissions/apply').overrideWith((ref) async => null),
            instituteAdmissionsProvider.overrideWith((ref) async => const {'document_requirements': []}),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/admissions/apply',
              child: InstituteAdmissionWizardScreen(),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Save Draft'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Admission Wizard overflow at $size');

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('admissions/pay').overrideWith((ref) async => null),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(
              currentPath: '/admissions/pay',
              child: InstituteAdmissionPayScreen(
                appNumber: 'GWS2026-000348',
                trackingToken: 'tok-1',
                amount: '75000',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Credit / Debit Card'), findsOneWidget);
      expect(find.text('UPI'), findsOneWidget);
      expect(find.text('Payment Summary'), findsOneWidget);
      expect(find.text('Payment Security'), findsOneWidget);
      expect(tester.takeException(), isNull, reason: 'Admission Pay overflow at $size');
    }
  });

  testWidgets('WebsiteDynamicRightRail renders all DB payload shapes cleanly without overflow', (tester) async {
    final bundle = _sampleBundle();
    const cards = <Map<String, dynamic>>[
      {
        'type': 'donut_chart',
        'title': 'Assessment Components',
        'center_label': 'Overall\nEvaluation',
        'items': [
          {'pct': 60, 'color': '#2563EB', 'label': 'Term-end Assessment – 60%'},
          {'pct': 40, 'color': '#10B981', 'label': 'Formative – 40%'},
        ],
      },
      {
        'type': 'streams_box',
        'title': 'Subject Offerings',
        'subtitle': 'Senior Secondary streams.',
        'streams': [
          {'icon': 'science', 'name': 'Science Stream', 'tint': '#EFF6FF', 'color': '#2563EB', 'subjects': 'Physics, Chemistry, Mathematics'},
        ],
      },
      {
        'type': 'subject_matrix',
        'title': 'Grade-wise Subjects',
        'rows': [
          {'subject': 'English', 'primary': true, 'middle': true, 'secondary': true, 'senior': true},
          {'subject': 'Sanskrit', 'primary': true, 'middle': true, 'secondary': true, 'senior': 'Optional'},
        ],
      },
      {
        'type': 'payment_schedule_box',
        'title': 'Payment Schedule',
        'rows': [
          {'quarter': 'Q1', 'period': 'Apr – Jun', 'due': 'By 10 Apr 2025'},
        ],
      },
      {
        'type': 'legend_box',
        'title': 'Calendar Legend',
        'items': [
          {'color': '#1D63DC', 'label': 'Examination'},
        ],
      },
      {
        'type': 'mini_calendar',
        'month': 'March 2026',
        'title': 'Calendar View',
      },
      {
        'type': 'note_box',
        'tone': 'amber',
        'title': 'Please Note',
        'items': ['Sample bullet item one', 'Sample bullet item two'],
      },
      {
        'type': 'achievements_box',
        'title': 'Achievements & Recognitions',
      },
      {
        'type': 'student_voices',
      },
    ];

    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: WebsiteDynamicRightRail(cards: cards, bundle: bundle),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Science Stream'), findsOneWidget);
    expect(find.text('By 10 Apr 2025'), findsOneWidget);
    expect(find.text('Examination'), findsOneWidget);
    expect(find.text('Sample bullet item one'), findsOneWidget);
    expect(find.text('Optional'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Academics highlights map parsing, Sports pastel tiles, Cafeteria menu, and Contact vector map render cleanly', (tester) async {
    final bundle = _sampleBundle();
    const acadMeta = InstitutePageMeta(
      slug: 'academics',
      title: 'Academics',
      metadata: {
        'intro_title': 'Academic Overview',
        'intro_body': 'A structured learning ecosystem.',
        'highlights': [
          {'icon': 'emoji_events', 'color': '#D97706', 'title': 'Consistent\nAcademic Excellence'},
          {'icon': 'computer', 'color': '#2563EB', 'title': 'Modern &\nInnovative Teaching'},
        ],
      },
    );
    const cafeList = [
      {
        'slug': 'cafeteria',
        'title': 'Healthy & Nutritious Dining',
        'subtitle': 'Cafeteria',
        'summary': 'Balanced meals daily.',
        'metadata': {
          'weekly_menu': [
            {'day': 'Mon', 'dish': 'Mixed Veg, Roti, Rice'},
            {'day': 'Tue', 'dish': 'Veg Pulao, Raita'},
          ],
        },
      },
    ];
    const sportsList = [
      {
        'section_type': 'sports',
        'title': 'Football',
        'image_url': '/api/v1/public/media-asset/sports_action_football.png',
        'metadata': {
          'icon': 'sports_soccer',
          'tags': ['Outdoor Sports', 'Team Sports'],
          'tint': '#EFF6FF',
          'color': '#1D63DC',
        },
      },
      {
        'section_type': 'sports',
        'title': 'Athletics',
        'image_url': '',
        'metadata': {
          'icon': 'directions_run',
          'tags': ['Outdoor Sports', 'Individual Sports'],
          'tint': '#ECFDF5',
          'color': '#16A34A',
        },
      },
    ];

    for (final size in const [Size(1440, 900), Size(390, 844)]) {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('academics').overrideWith((ref) async => acadMeta),
            instituteAcademicsProvider.overrideWith((ref) async => const {'grades': [], 'programmes': []}),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(currentPath: '/academics', child: InstituteAcademicsScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('{icon:'), findsNothing);
      expect(find.text('Consistent\nAcademic Excellence'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('facilities/cafeteria').overrideWith((ref) async => null),
            instituteFacilitiesProvider(null).overrideWith((ref) async => cafeList),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(currentPath: '/facilities/cafeteria', child: InstituteFacilitiesScreen(category: 'cafeteria')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mixed Veg, Roti, Rice'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('campus-life/sports').overrideWith((ref) async => null),
            instituteCampusLifeProvider(null).overrideWith((ref) async => sportsList),
            instituteGalleriesProvider.overrideWith((ref) async => const []),
            instituteEventsProvider.overrideWith((ref) async => const []),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(currentPath: '/campus-life/sports', child: InstituteCampusLifeScreen(sectionType: 'sports')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Outdoor'));
      await tester.pumpAndSettle();
      expect(find.text('Athletics'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            instituteWebsiteProvider.overrideWith((ref) async => bundle),
            institutePageDetailProvider('contact').overrideWith((ref) async => null),
            instituteContactProvider.overrideWith((ref) async => const {
              'institute_name': 'Greenwood Public School',
              'phone': '+91 120 456 7890',
              'email': 'info@greenwoodschool.edu.in',
              'address': 'Sector 12, Noida, UP',
            }),
          ],
          child: const MaterialApp(
            home: InstituteWebsiteShell(currentPath: '/contact', child: InstituteContactScreen()),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Find Us on Map'), findsOneWidget);
      expect(find.text('View on Google Maps'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });
}
