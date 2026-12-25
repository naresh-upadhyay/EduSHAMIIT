import 'package:flutter_test/flutter_test.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';

void main() {
  group('SystemLookupService helpers', () {
    test('SystemLookupOption.fromJson parses canonical and legacy fields', () {
      final a = SystemLookupOption.fromJson({
        'id': '1',
        'code': 'COLLEGE',
        'label': 'College',
        'sort_order': 30,
      });
      expect(a.code, 'COLLEGE');
      expect(a.label, 'College');
      expect(a.sortOrder, 30);

      final b = SystemLookupOption.fromJson({
        'value_code': 'INSTITUTE',
        'value_name': 'Institute',
      });
      expect(b.code, 'INSTITUTE');
      expect(b.label, 'Institute');
      expect(b.sortOrder, 10);
    });

    test('deduplicateLookupOptions removes duplicate codes and labels case-insensitively', () {
      final dedup = deduplicateLookupOptions([
        const SystemLookupOption(code: 'INSTITUTE', label: 'Institute'),
        const SystemLookupOption(code: 'institute', label: 'Institute '),
        const SystemLookupOption(code: 'INST_ALT', label: 'INSTITUTE'),
        const SystemLookupOption(code: 'COLLEGE', label: 'College'),
        const SystemLookupOption(code: '', label: ''),
      ]);
      expect(dedup.map((e) => e.label).toList(), ['Institute', 'College']);
    });
  });
}
