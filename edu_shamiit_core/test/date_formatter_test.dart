import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';

void main() {
  group('DateFormatter system config awareness', () {
    setUp(() {
      DateFormatter.configure(
        timezone: '(UTC+05:30) Asia/Kolkata',
        dateFormat: 'May 24, 2025 (MMM DD, YYYY)',
        timeFormat: '12 Hour (hh:mm AM/PM)',
      );
    });

    test('shifts naive UTC API timestamps into Asia/Kolkata by default', () {
      expect(
        DateFormatter.formatDateTime('2026-12-09 16:33:30', withSeconds: true),
        'Dec 09, 2026 10:03:30 PM',
      );
      expect(
        DateFormatter.formatDateTime('2026-12-09T16:33:30.123456'),
        'Dec 09, 2026 10:03 PM',
      );
    });

    test('shifts explicit +00:00 and Z UTC timestamps across midnight accurately', () {
      expect(
        DateFormatter.formatDateTime('2026-12-09T19:45:00+00:00'),
        'Dec 10, 2026 01:15 AM',
      );
      expect(
        DateFormatter.formatDate('2026-12-09T19:45:00Z'),
        'Dec 10, 2026',
      );
    });

    test('respects America/New_York negative offset with 24h & DD/MM/YYYY formats', () {
      DateFormatter.configure(
        timezone: '(UTC-05:00) America/New_York',
        dateFormat: '24/05/2025 (DD/MM/YYYY)',
        timeFormat: '24 Hour (HH:mm)',
      );
      expect(
        DateFormatter.formatDateTime('2026-12-09T03:30:00Z'),
        '08/12/2026 22:30',
      );
    });

    test('respects UTC timezone with YYYY-MM-DD & 12h formats', () {
      DateFormatter.configure(
        timezone: '(UTC+00:00) UTC',
        dateFormat: '2025-05-24 (YYYY-MM-DD)',
        timeFormat: '12 Hour (hh:mm AM/PM)',
      );
      expect(
        DateFormatter.formatDateTime('2026-12-09T01:00:40.432403+00:00'),
        '2026-12-09 01:00 AM',
      );
    });

    test('preserves pure calendar YYYY-MM-DD dates and local midnight DateTimes across negative offsets', () {
      DateFormatter.configure(
        timezone: '(UTC-05:00) America/New_York',
        dateFormat: '24/05/2025 (DD/MM/YYYY)',
        timeFormat: '24 Hour (HH:mm)',
      );
      expect(DateFormatter.formatDate('2026-12-09'), '09/12/2026');
      expect(DateFormatter.formatDate(DateTime(2026, 12, 9)), '09/12/2026');
    });

    test('updates config version notifier when settings change', () {
      final initialVersion = DateFormatter.version.value;
      DateFormatter.configure(
        timezone: '(UTC+08:00) Asia/Singapore',
        dateFormat: '2025-05-24 (YYYY-MM-DD)',
        timeFormat: '24 Hour (HH:mm)',
      );
      expect(DateFormatter.version.value, initialVersion + 1);
      expect(
        DateFormatter.formatDateTime('2026-12-09T16:33:30Z'),
        '2026-12-10 00:33',
      );
    });
  });
}
