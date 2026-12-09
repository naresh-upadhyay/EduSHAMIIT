import 'package:flutter/foundation.dart';
import 'package:intl/intl.dart';
import 'package:edu_shamiit_core/config/app_config.dart';

/// Centralized config-driven Date & Time parser/formatter.
/// Respects System Configuration's `default_timezone`, `date_format`, and `time_format`
/// across all screens and modules without relying on inconsistent device local timezones.
class DateFormatter {
  DateFormatter._();

  static String _timezone = AppConfig.defaultTimezone;
  static String _dateFormat = AppConfig.dateFormat;
  static String _timeFormat = AppConfig.timeFormat;
  static Duration _timezoneOffset = const Duration(hours: 5, minutes: 30);

  /// Notifies listeners whenever date/time settings change so non-Riverpod widgets can rebuild.
  static final ValueNotifier<int> version = ValueNotifier<int>(0);

  static String get currentTimezone => _timezone;
  static String get currentDateFormat => _dateFormat;
  static String get currentTimeFormat => _timeFormat;
  static Duration get timezoneOffset => _timezoneOffset;
  static bool get is24Hour =>
      _timeFormat.contains('24') || _timeFormat.contains('HH:mm');

  /// Updates active formatting preferences and notifies listeners if changed.
  static void configure({
    String? timezone,
    String? dateFormat,
    String? timeFormat,
  }) {
    final nextTz = (timezone != null && timezone.trim().isNotEmpty)
        ? timezone.trim()
        : _timezone;
    final nextDate = (dateFormat != null && dateFormat.trim().isNotEmpty)
        ? dateFormat.trim()
        : _dateFormat;
    final nextTime = (timeFormat != null && timeFormat.trim().isNotEmpty)
        ? timeFormat.trim()
        : _timeFormat;

    final changed =
        nextTz != _timezone || nextDate != _dateFormat || nextTime != _timeFormat;

    _timezone = nextTz;
    _dateFormat = nextDate;
    _timeFormat = nextTime;
    _timezoneOffset = parseTimezoneOffset(nextTz);

    AppConfig.defaultTimezone = nextTz;
    AppConfig.dateFormat = nextDate;
    AppConfig.timeFormat = nextTime;

    if (changed) {
      version.value = version.value + 1;
    }
  }

  /// Parses timezone labels such as `(UTC+05:30) Asia/Kolkata`, `(UTC-05:00) America/New_York`,
  /// `(UTC+00:00) UTC`, or standard IANA identifiers into a UTC offset [Duration].
  static Duration parseTimezoneOffset(String? tz) {
    final s = (tz ?? '').trim();
    if (s.isEmpty) return const Duration(hours: 5, minutes: 30);

    final m = RegExp(r'UTC\s*([+-])\s*(\d{1,2})(?::?(\d{2}))?',
            caseSensitive: false)
        .firstMatch(s);
    if (m != null) {
      final sign = m.group(1) == '-' ? -1 : 1;
      final hours = int.tryParse(m.group(2) ?? '0') ?? 0;
      final mins = int.tryParse(m.group(3) ?? '0') ?? 0;
      return Duration(hours: sign * hours, minutes: sign * mins);
    }

    final lower = s.toLowerCase();
    if (lower.contains('kolkata') || lower.contains('ist') || lower.contains('india')) {
      return const Duration(hours: 5, minutes: 30);
    }
    if (lower.contains('singapore') || lower.contains('beijing') || lower.contains('shanghai')) {
      return const Duration(hours: 8);
    }
    if (lower.contains('new_york') || lower.contains('est') || lower.contains('edt')) {
      return const Duration(hours: -5);
    }
    if (lower.contains('dubai')) {
      return const Duration(hours: 4);
    }
    if (lower.contains('tokyo') || lower.contains('jst')) {
      return const Duration(hours: 9);
    }
    if (lower == 'utc' || lower.contains('london') || lower.contains('gmt')) {
      return Duration.zero;
    }
    return const Duration(hours: 5, minutes: 30);
  }

  static String get datePattern {
    if (_dateFormat.contains('DD/MM/YYYY') || _dateFormat.contains('24/05/2025')) {
      return 'dd/MM/yyyy';
    }
    if (_dateFormat.contains('MM/DD/YYYY') || _dateFormat.contains('05/24/2025')) {
      return 'MM/dd/yyyy';
    }
    if (_dateFormat.contains('YYYY-MM-DD') || _dateFormat.contains('2025-05-24')) {
      return 'yyyy-MM-dd';
    }
    return 'MMM dd, yyyy';
  }

  static String get shortDatePattern {
    if (_dateFormat.contains('DD/MM/YYYY') || _dateFormat.contains('24/05/2025')) {
      return 'dd/MM';
    }
    if (_dateFormat.contains('MM/DD/YYYY') || _dateFormat.contains('05/24/2025')) {
      return 'MM/dd';
    }
    if (_dateFormat.contains('YYYY-MM-DD') || _dateFormat.contains('2025-05-24')) {
      return 'MM-dd';
    }
    return 'MMM dd';
  }

  static String get fullDatePattern {
    if (_dateFormat.contains('DD/MM/YYYY') || _dateFormat.contains('24/05/2025')) {
      return 'dd/MM/yyyy';
    }
    if (_dateFormat.contains('MM/DD/YYYY') || _dateFormat.contains('05/24/2025')) {
      return 'MM/dd/yyyy';
    }
    if (_dateFormat.contains('YYYY-MM-DD') || _dateFormat.contains('2025-05-24')) {
      return 'yyyy-MM-dd';
    }
    return 'MMMM dd, yyyy';
  }

  static String timePattern({bool withSeconds = false}) {
    if (is24Hour) {
      return withSeconds ? 'HH:mm:ss' : 'HH:mm';
    }
    return withSeconds ? 'hh:mm:ss a' : 'hh:mm a';
  }

  /// Current instant converted to configured timezone wall-clock DateTime.
  static DateTime nowInConfig() {
    final shifted = DateTime.now().toUtc().add(_timezoneOffset);
    return DateTime.utc(
      shifted.year,
      shifted.month,
      shifted.day,
      shifted.hour,
      shifted.minute,
      shifted.second,
      shifted.millisecond,
      shifted.microsecond,
    );
  }

  /// Parses an ISO timestamp string, pure calendar date (`yyyy-MM-dd`), or [DateTime],
  /// shifting full timestamps from UTC into the active configured timezone.
  /// Pure calendar dates (`yyyy-MM-dd` or non-UTC midnight DateTimes) preserve exact day boundaries.
  static DateTime? parse(
    dynamic input, {
    bool assumeNaiveAsUtc = true,
    bool preserveMidnightDate = false,
  }) {
    if (input == null) return null;

    if (input is DateTime) {
      if (!input.isUtc &&
          (preserveMidnightDate ||
              (input.hour == 0 &&
                  input.minute == 0 &&
                  input.second == 0 &&
                  input.millisecond == 0 &&
                  input.microsecond == 0))) {
        return DateTime.utc(input.year, input.month, input.day, input.hour,
            input.minute, input.second);
      }
      final utc = input.isUtc ? input : input.toUtc();
      if (preserveMidnightDate &&
          utc.hour == 0 &&
          utc.minute == 0 &&
          utc.second == 0) {
        return DateTime.utc(utc.year, utc.month, utc.day);
      }
      final shifted = utc.add(_timezoneOffset);
      return DateTime.utc(
        shifted.year,
        shifted.month,
        shifted.day,
        shifted.hour,
        shifted.minute,
        shifted.second,
        shifted.millisecond,
        shifted.microsecond,
      );
    }

    final raw = input.toString().trim();
    if (raw.isEmpty ||
        raw == '--' ||
        raw == 'N/A' ||
        raw.toLowerCase() == 'null') {
      return null;
    }

    // Pure YYYY-MM-DD calendar date: never shift across days
    final pureDate = RegExp(r'^(\d{4})-(\d{2})-(\d{2})$').firstMatch(raw);
    if (pureDate != null) {
      return DateTime.utc(
        int.parse(pureDate.group(1)!),
        int.parse(pureDate.group(2)!),
        int.parse(pureDate.group(3)!),
      );
    }

    // Pure HH:mm or HH:mm:ss time-of-day string
    final pureTime =
        RegExp(r'^(\d{1,2}):(\d{2})(?::(\d{2}))?$').firstMatch(raw);
    if (pureTime != null) {
      final now = nowInConfig();
      return DateTime.utc(
        now.year,
        now.month,
        now.day,
        int.parse(pureTime.group(1)!),
        int.parse(pureTime.group(2)!),
        int.tryParse(pureTime.group(3) ?? '0') ?? 0,
      );
    }

    // Normalize space separator & 2-digit offsets (e.g. "+00" -> "+00:00")
    String norm = raw.contains(' ') && !raw.contains('T')
        ? raw.replaceFirst(' ', 'T')
        : raw;
    norm = norm.replaceFirst(RegExp(r'([+-]\d{2})$'), r'$1:00');

    final tIdx = norm.indexOf('T');
    final hasExplicitTz = tIdx != -1 &&
        (norm.endsWith('Z') ||
            norm.endsWith('z') ||
            RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(norm.substring(tIdx)));

    if (!hasExplicitTz && assumeNaiveAsUtc && tIdx != -1) {
      norm = '${norm}Z';
    }

    final parsed = DateTime.tryParse(norm);
    if (parsed == null) return null;

    if (preserveMidnightDate &&
        parsed.isUtc &&
        parsed.hour == 0 &&
        parsed.minute == 0 &&
        parsed.second == 0) {
      return DateTime.utc(parsed.year, parsed.month, parsed.day);
    }

    final utc = parsed.isUtc ? parsed : parsed.toUtc();
    final shifted = utc.add(_timezoneOffset);
    return DateTime.utc(
      shifted.year,
      shifted.month,
      shifted.day,
      shifted.hour,
      shifted.minute,
      shifted.second,
      shifted.millisecond,
      shifted.microsecond,
    );
  }

  /// Parses an API timestamp into standard UTC [DateTime] for model storage/comparisons.
  static DateTime? parseUtc(dynamic input) {
    if (input == null) return null;
    if (input is DateTime) return input.isUtc ? input : input.toUtc();
    final raw = input.toString().trim();
    if (raw.isEmpty || raw.toLowerCase() == 'null') return null;
    String norm = raw.contains(' ') && !raw.contains('T')
        ? raw.replaceFirst(' ', 'T')
        : raw;
    norm = norm.replaceFirst(RegExp(r'([+-]\d{2})$'), r'$1:00');
    final tIdx = norm.indexOf('T');
    final hasExplicitTz = tIdx != -1 &&
        (norm.endsWith('Z') ||
            norm.endsWith('z') ||
            RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(norm.substring(tIdx)));
    if (!hasExplicitTz && tIdx != -1) {
      norm = '${norm}Z';
    }
    return DateTime.tryParse(norm)?.toUtc();
  }

  static String formatDate(dynamic input, {String fallback = '--'}) {
    final d = parse(input, preserveMidnightDate: true);
    if (d == null) return fallback;
    return DateFormat(datePattern).format(d);
  }

  static String formatShortDate(dynamic input, {String fallback = '--'}) {
    final d = parse(input, preserveMidnightDate: true);
    if (d == null) return fallback;
    return DateFormat(shortDatePattern).format(d);
  }

  static String formatFullDate(dynamic input, {String fallback = '--'}) {
    final d = parse(input, preserveMidnightDate: true);
    if (d == null) return fallback;
    return DateFormat(fullDatePattern).format(d);
  }

  static String formatTime(
    dynamic input, {
    bool withSeconds = false,
    String fallback = '--',
  }) {
    final d = parse(input);
    if (d == null) return fallback;
    return DateFormat(timePattern(withSeconds: withSeconds)).format(d);
  }

  static String formatDateTime(
    dynamic input, {
    bool withSeconds = false,
    String separator = ' ',
    String fallback = '--',
  }) {
    final d = parse(input);
    if (d == null) return fallback;
    return '${DateFormat(datePattern).format(d)}$separator${DateFormat(timePattern(withSeconds: withSeconds)).format(d)}';
  }

  static String formatShortDateTime(
    dynamic input, {
    String separator = ', ',
    String fallback = '--',
  }) {
    final d = parse(input);
    if (d == null) return fallback;
    return '${DateFormat(shortDatePattern).format(d)}$separator${DateFormat(timePattern()).format(d)}';
  }

  static String formatFullDateTime(
    dynamic input, {
    bool withSeconds = false,
    String separator = ' ',
    String fallback = '--',
  }) {
    final d = parse(input);
    if (d == null) return fallback;
    return '${DateFormat(fullDatePattern).format(d)}$separator${DateFormat(timePattern(withSeconds: withSeconds)).format(d)}';
  }

  static String formatDateWithWeekday(
    dynamic input, {
    bool shortWeekday = true,
    bool preserveMidnightDate = true,
    String fallback = '--',
  }) {
    final d = parse(input, preserveMidnightDate: preserveMidnightDate);
    if (d == null) return fallback;
    final wk = DateFormat(shortWeekday ? 'EEE' : 'EEEE').format(d);
    return '${DateFormat(datePattern).format(d)}, $wk';
  }

  static String formatCustom(
    dynamic input,
    String pattern, {
    bool preserveMidnightDate = false,
    String fallback = '--',
  }) {
    final d = parse(input, preserveMidnightDate: preserveMidnightDate);
    if (d == null) return fallback;
    return DateFormat(pattern).format(d);
  }

  /// Canonical ISO `yyyy-MM-dd` formatter strictly for API query/payload serialization.
  static String formatIsoDate(DateTime d) =>
      DateFormat('yyyy-MM-dd').format(d);
}
