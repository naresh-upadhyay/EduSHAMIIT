class LookupOptionItem {
  final String id;
  final String code;
  final String label;
  final String description;

  const LookupOptionItem({
    required this.id,
    required this.code,
    required this.label,
    this.description = '',
  });

  factory LookupOptionItem.fromJson(Map<String, dynamic> json) {
    return LookupOptionItem(
      id: json['id']?.toString() ?? '',
      code: json['code']?.toString() ?? json['value_code']?.toString() ?? '',
      label: json['label']?.toString() ?? json['value_name']?.toString() ?? '',
      description: json['description']?.toString() ?? '',
    );
  }
}

class XpFilterOptions {
  final Map<String, List<LookupOptionItem>> lookups;
  final List<Map<String, dynamic>> institutions;
  final List<Map<String, dynamic>> campuses;
  final List<Map<String, dynamic>> classes;
  final List<Map<String, dynamic>> sections;
  final List<Map<String, dynamic>> levels;
  final List<Map<String, dynamic>> competitions;
  final List<Map<String, dynamic>> roles;
  final Map<String, dynamic> settings;

  const XpFilterOptions({
    this.lookups = const {},
    this.institutions = const [],
    this.campuses = const [],
    this.classes = const [],
    this.sections = const [],
    this.levels = const [],
    this.competitions = const [],
    this.roles = const [],
    this.settings = const {},
  });

  List<LookupOptionItem> lookup(String key) => lookups[key.toUpperCase()] ?? const [];

  String labelFor(String key, String? code, {String fallback = ''}) {
    if (code == null || code.isEmpty) return fallback;
    final items = lookup(key);
    for (final item in items) {
      if (item.code.toUpperCase() == code.toUpperCase() || item.id == code) {
        return item.label;
      }
    }
    return fallback.isNotEmpty
        ? fallback
        : code.replaceAll('_', ' ').split(' ').map((w) => w.isEmpty ? '' : '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}').join(' ');
  }

  factory XpFilterOptions.fromJson(Map<String, dynamic> json) {
    final rawLookups = (json['lookups'] as Map?) ?? {};
    final parsedLookups = <String, List<LookupOptionItem>>{};
    rawLookups.forEach((k, v) {
      if (v is List) {
        final keyUpper = k.toString().toUpperCase();
        parsedLookups[keyUpper] = v
            .map((e) => LookupOptionItem.fromJson(Map<String, dynamic>.from(e as Map)))
            .where((item) => !(keyUpper == 'RECIPIENT_TYPE' && item.code.toUpperCase() == 'INSTITUTION'))
            .toList();
      }
    });

    List<Map<String, dynamic>> toList(dynamic raw) => raw is List
        ? raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList()
        : const [];

    List<Map<String, dynamic>> parseRoles(dynamic raw) {
      if (raw is! List) return const [];
      return raw.map<Map<String, dynamic>>((e) {
        if (e is Map) {
          final m = Map<String, dynamic>.from(e);
          final name = (m['name'] ?? '').toString();
          return {
            'name': name,
            'display_name': (m['display_name'] ?? name).toString(),
          };
        }
        final code = e.toString().trim();
        final label = code
            .replaceAll('_', ' ')
            .split(' ')
            .where((w) => w.isNotEmpty)
            .map((w) => '${w[0].toUpperCase()}${w.substring(1).toLowerCase()}')
            .join(' ');
        return {'name': code, 'display_name': label};
      }).where((m) => (m['name'] as String).isNotEmpty).toList();
    }

    return XpFilterOptions(
      lookups: parsedLookups,
      institutions: const [],
      campuses: const [],
      classes: toList(json['classes']),
      sections: toList(json['sections']),
      levels: toList(json['levels'])
          .where((l) => (l['recipient_type_code'] ?? '').toString().toUpperCase() != 'INSTITUTION')
          .toList(),
      competitions: toList(json['competitions']),
      roles: parseRoles(json['roles']),
      settings: json['settings'] is Map ? Map<String, dynamic>.from(json['settings'] as Map) : const {},
    );
  }
}
