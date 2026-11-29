import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/screens/live_classes/utils/meeting_link_helper.dart';

void main() {
  group('MeetingLinkHelper', () {
    test('generateUniqueMeetCode produces Google-Meet-style unique codes', () {
      final codes = List.generate(50, (_) => MeetingLinkHelper.generateUniqueMeetCode());
      for (final code in codes) {
        expect(code, matches(RegExp(r'^edu-[a-z2-9]{4}-[a-z2-9]{4}$')));
      }
      expect(codes.toSet().length, codes.length);
    });

    test('buildProviderAutoLink formats unique links per provider', () {
      final eduLink = MeetingLinkHelper.buildProviderAutoLink('edushamiit');
      expect(eduLink, contains('/meet/edu-'));
      expect(MeetingLinkHelper.isInternalMeetingUrl(eduLink), isTrue);

      final gmeet = MeetingLinkHelper.buildProviderAutoLink('google_meet');
      expect(gmeet, matches(RegExp(r'^https://meet\.google\.com/[a-z]{3}-[a-z]{4}-[a-z]{3}$')));
      expect(MeetingLinkHelper.isInternalMeetingUrl(gmeet), isFalse);

      final zoom = MeetingLinkHelper.buildProviderAutoLink('zoom');
      expect(zoom, matches(RegExp(r'^https://zoom\.us/j/\d{10}\?pwd=[A-Za-z0-9]+$')));
      expect(MeetingLinkHelper.isInternalMeetingUrl(zoom), isFalse);

      final teams = MeetingLinkHelper.buildProviderAutoLink('teams');
      expect(teams, startsWith('https://teams.microsoft.com/l/meetup-join/19%3ameeting_'));
      expect(MeetingLinkHelper.isInternalMeetingUrl(teams), isFalse);
    });

    test('extractMeetingRef and normalizeDisplayUrl handle new and legacy URLs', () {
      expect(
        MeetingLinkHelper.extractMeetingRef('http://localhost:59553/meet/edu-k8m2-p4q9'),
        'edu-k8m2-p4q9',
      );
      expect(
        MeetingLinkHelper.extractMeetingRef('https://meet.edushamiit.com/cls/754684'),
        '754684',
      );
      expect(
        MeetingLinkHelper.extractMeetingRef('10A-MATH'),
        '10A-MATH',
      );

      final normalized = MeetingLinkHelper.normalizeDisplayUrl('https://meet.edushamiit.com/cls/754684');
      expect(normalized, endsWith('/meet/754684'));
      expect(normalized, isNot(contains('meet.edushamiit.com')));
    });

    test('buildMeetingRoutePath encodes token and start flag cleanly', () {
      final path = MeetingLinkHelper.buildMeetingRoutePath(
        'edu-k8m2-p4q9',
        token: 'jwt.abc.xyz',
        startIfHost: true,
      );
      expect(path, '/meet/edu-k8m2-p4q9?token=jwt.abc.xyz&start=1');
    });
  });
}
