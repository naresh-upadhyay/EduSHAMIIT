import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

InstituteWebsiteBundle _testBundle() {
  return InstituteWebsiteBundle(
    institute: const InstituteInfo(
      id: '11111111-1111-1111-1111-111111111111',
      name: 'Sunrise Global Academy',
      tagline: 'Innovate • Inspire • Excel',
      phone: '+91 98765 00000',
      email: 'info@sunriseglobal.edu.in',
      address: 'Knowledge Park, New Delhi',
    ),
    theme: const InstituteThemeConfig(headerCtaLabel: 'Apply Now'),
    navigation: InstituteWebsiteBundle.fallbackStructuralNav,
  );
}

List<Override> _publicOverrides() {
  return [
    instituteWebsiteProvider.overrideWith((ref) async => _testBundle()),
    institutePageDetailProvider.overrideWith((ref, slug) async => null),
    institutePublicBirthdaysProvider.overrideWith((ref, q) async => {
          'today_date': '2026-12-28',
          'today_label': '28 Dec 2026',
          'month_label': 'December 2026',
          'future_birthdays_hidden': true,
          'today_birthdays': [
            {'id': 's1', 'full_name': 'Aanya Sharma', 'class_section': 'Class V - A', 'photo_url': '', 'birthday_label': '28 Dec'},
            {'id': 's2', 'full_name': 'Arjun Mehta', 'class_section': 'Class VII - B', 'photo_url': '', 'birthday_label': '28 Dec'},
          ],
          'month_past_birthdays': [
            {'id': 's3', 'full_name': 'Kabir Malhotra', 'class_section': 'Class VI - A', 'birthday_label': '15 Dec', 'is_today': false},
          ],
          'calendar_days': [
            for (int d = 1; d <= 31; d++)
              {'day': d, 'is_today': d == 28, 'is_future': d > 28, 'birthday_count': d == 28 ? 2 : (d == 15 ? 1 : 0)},
          ],
          'wishes': [
            {'id': 'w1', 'sender_name': 'Mrs. Verma', 'sender_role': 'Parent', 'message': 'Happy Birthday!', 'wish_date': '28 Dec 2026'},
          ],
          'gallery': const [],
          'settings': {'enable_wishes': true, 'auto_popup_today': true, 'hide_future_birthdays': true},
        }),
    institutePublicAnnouncementsProvider.overrideWith((ref, f) async => {
          'categories': [
            {'name': 'Circulars', 'slug': 'circulars', 'count': 2},
            {'name': 'Notices', 'slug': 'notices', 'count': 1},
            {'name': 'Examinations', 'slug': 'examinations', 'count': 1},
          ],
          'items': [
            {
              'id': 'a1',
              'slug': 'annual-examination-date-sheet-released',
              'title': 'Annual Examination Date Sheet Released',
              'category': 'Examinations',
              'short_description': 'Final exam timetable for Grades VI to XII is released.',
              'published_date': '28 Dec 2026',
              'is_new': true,
            },
          ],
          'important_notices': [
            {'id': 'a1', 'slug': 'annual-examination-date-sheet-released', 'title': 'Annual Examination Date Sheet Released', 'category': 'Examinations', 'priority': 'urgent', 'published_date': '28 Dec 2026'},
          ],
          'academic_sessions': ['2026-27'],
          'pagination': {'page': 1, 'page_size': 5, 'total': 1, 'total_pages': 1},
        }),
    institutePublicAnnouncementDetailProvider.overrideWith((ref, slug) async => {
          'found': true,
          'item': {
            'id': 'a1',
            'slug': slug,
            'title': 'Annual Examination Date Sheet Released',
            'category': 'Examinations',
            'published_date': '28 Dec 2026',
            'updated_date': '28 Dec 2026',
            'views_count': 142,
            'is_new': true,
            'body_md': 'Exam timetable is now published.',
            'instructions_html': '<ul><li>Arrive 30 mins early.</li></ul>',
            'posted_by_department': 'Examination Cell',
          },
          'key_information': [
            {'label': 'Applicable Classes', 'value': 'Grades VI to XII'},
          ],
          'attachments': [
            {'file_name': 'Date_Sheet.pdf', 'file_type': 'PDF', 'file_size_bytes': 491520, 'file_url': '/api/v1/public/documents/Date_Sheet.pdf'},
          ],
          'related_announcements': const [],
          'important_dates': const [],
        }),
    institutePublicAchievementsProvider.overrideWith((ref, f) async => {
          'categories': [
            {'name': 'Academic', 'slug': 'academic', 'count': 3},
            {'name': 'Sports', 'slug': 'sports', 'count': 2},
          ],
          'levels': [
            {'name': 'National Level', 'slug': 'national-level'},
            {'name': 'International Level', 'slug': 'international-level'},
          ],
          'featured': {
            'id': 'ch1',
            'slug': 'national-science-olympiad-gold-medallists',
            'title': 'National Science Olympiad Triumph',
            'category': 'Academic',
            'achievement_level': 'National Level',
            'achievement_date': '20 Dec 2026',
            'short_description': 'Top national gold medals.',
          },
          'items': [
            {
              'id': 'ch1',
              'slug': 'national-science-olympiad-gold-medallists',
              'title': 'National Science Olympiad Triumph',
              'category': 'Academic',
              'achievement_level': 'National Level',
              'class_grade': 'Classes VIII-X',
              'achievement_date': '20 Dec 2026',
              'short_description': 'Top national gold medals.',
            },
          ],
          'statistics': {'total': 5, 'academic': 3, 'sports': 2, 'arts_culture': 0},
          'academic_statistics': {'total': 3, 'national': 2, 'international': 1, 'state': 0},
          'filters_meta': {'sessions': ['2026-27'], 'classes': ['Classes VIII-X'], 'years': [2026]},
          'pagination': {'page': 1, 'page_size': 9, 'total': 1, 'total_pages': 1},
        }),
    institutePublicAchievementDetailProvider.overrideWith((ref, slug) async => {
          'found': true,
          'item': {
            'id': 'ch1',
            'slug': slug,
            'title': 'National Science Olympiad Triumph',
            'category': 'Academic',
            'achievement_level': 'National Level',
            'class_grade': 'Classes VIII-X',
            'achievement_date': '20 Dec 2026',
            'views_count': 89,
            'body_md': 'Outstanding scientific reasoning.',
            'highlights': ['Awarded National Gold Medal of Excellence'],
            'principal_message_enabled': true,
            'principal_name': 'Dr. Principal',
            'principal_designation': 'Principal',
            'principal_message': 'Proud of our scholars.',
            'academic_session': '2026-27',
          },
          'winning_students': [
            {'student_name': 'Aarav Patel', 'class_name': 'Class X', 'section_name': 'A', 'award_received': 'Gold Medal'},
          ],
          'gallery': const [],
          'documents': [
            {'file_name': 'Results_Certificate.pdf', 'file_url': '/api/v1/public/documents/Results.pdf'},
          ],
          'related_achievements': const [],
        }),
  ];
}

void main() {
  Future<void> pumpResponsive(WidgetTester tester, Widget child, Size size) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(
      ProviderScope(
        overrides: _publicOverrides(),
        child: MaterialApp(home: Scaffold(body: InstituteWebsiteShell(currentPath: '/', child: child))),
      ),
    );
    await tester.pumpAndSettle();
  }

  for (final vp in [
    ('Desktop', const Size(1440, 900)),
    ('Tablet', const Size(820, 1080)),
    ('Mobile', const Size(390, 844)),
  ]) {
    testWidgets('1. Public Birthday screen renders on ${vp.$1} without future birthdays', (tester) async {
      await pumpResponsive(tester, const InstituteBirthdayScreen(), vp.$2);
      expect(find.text("Today's Birthdays (2)"), findsOneWidget);
      expect(find.text('Aanya Sharma'), findsOneWidget);
      expect(find.text('Sunrise Global Academy'), findsWidgets);
      expect(find.text('Upcoming Birthdays'), findsNothing); // Strictly hidden!
    });

    testWidgets('2. Public Announcements screen renders on ${vp.$1}', (tester) async {
      await pumpResponsive(tester, const InstituteAnnouncementsPublicScreen(), vp.$2);
      expect(find.text('Annual Examination Date Sheet Released'), findsWidgets);
      expect(find.text('Important Notices'), findsOneWidget);
    });

    testWidgets('3. Public Announcement Detail screen renders on ${vp.$1}', (tester) async {
      await pumpResponsive(
        tester,
        const InstituteAnnouncementDetailScreen(slug: 'annual-examination-date-sheet-released'),
        vp.$2,
      );
      expect(find.text('Key Information'), findsOneWidget);
      expect(find.text('Important Instructions'), findsOneWidget);
      expect(find.text('Date_Sheet.pdf'), findsOneWidget);
    });

    testWidgets('4. Public Achievements screen renders on ${vp.$1}', (tester) async {
      await pumpResponsive(tester, const InstituteAchievementsPublicScreen(), vp.$2);
      expect(find.text('Featured Achievement'), findsOneWidget);
      expect(find.text('Achievement Highlights'), findsOneWidget);
    });

    testWidgets('5. Public Academic Achievements screen renders on ${vp.$1}', (tester) async {
      await pumpResponsive(tester, const InstituteAchievementsPublicScreen(academicMode: true), vp.$2);
      expect(find.text('Academic Highlights'), findsOneWidget);
      expect(find.text('National Science Olympiad Triumph'), findsOneWidget);
    });

    testWidgets('6. Public Achievement Detail screen renders on ${vp.$1}', (tester) async {
      await pumpResponsive(
        tester,
        const InstituteAchievementDetailScreen(slug: 'national-science-olympiad-gold-medallists'),
        vp.$2,
      );
      expect(find.text('Our Winning Students'), findsOneWidget);
      expect(find.text('Aarav Patel'), findsOneWidget);
      expect(find.text('From the Principal'), findsOneWidget);
    });
  }

  testWidgets('7. CMS News & Events Announcements & Achievements screens mount cleanly', (tester) async {
    tester.view.physicalSize = const Size(1440, 900);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(() => tester.view.resetPhysicalSize());
    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: WebsiteCmsNewsEventsAnnouncementsScreen())));
    await tester.pump();
    expect(find.byType(WebsiteCmsNewsEventsAnnouncementsScreen), findsOneWidget);

    await tester.pumpWidget(const ProviderScope(child: MaterialApp(home: WebsiteCmsNewsEventsAchievementsScreen())));
    await tester.pump();
    expect(find.byType(WebsiteCmsNewsEventsAchievementsScreen), findsOneWidget);
  });
}
