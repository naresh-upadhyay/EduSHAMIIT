import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_website_models.dart';

/// Selected campus filter for multi-campus institute websites.
final instituteCampusIdProvider = StateProvider<String?>((ref) => null);

String? _activeHostParam() {
  final host = TenantDomainService.instance.activeHost;
  if (host.isNotEmpty) {
    return host;
  }
  return null;
}

Map<String, String> _baseQuery([String? campusId]) {
  final q = <String, String>{};
  final host = _activeHostParam();
  if (host != null && host.isNotEmpty) q['host'] = host;
  if (campusId != null && campusId.isNotEmpty) q['campus_id'] = campusId;
  return q;
}

/// Primary dynamic bundle provider (theme + nav + pages_meta + homepage sections + live feeds).
final instituteWebsiteProvider = FutureProvider<InstituteWebsiteBundle>((ref) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId);

  try {
    final res = await api.get('/v1/public/website', query: query, useCache: false);
    if (res['success'] == true && res['data'] is Map) {
      return InstituteWebsiteBundle.fromJson(Map<String, dynamic>.from(res['data'] as Map));
    }
  } catch (_) {
    // Fall back to empty structural bundle on transient network loss.
  }

  return InstituteWebsiteBundle(
    institute: const InstituteInfo(id: '', name: '', code: ''),
    theme: const InstituteThemeConfig(),
    navigation: InstituteWebsiteBundle.fallbackStructuralNav,
  );
});

/// Fetches a page's full metadata, right_rail_config, sidebar_config, and sections dynamically by slug.
final institutePageDetailProvider = FutureProvider.family<InstitutePageMeta?, String>((ref, slug) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
  final clean = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
  if (clean.isEmpty) return null;

  try {
    final res = await api.get('/v1/public/pages/$clean', query: _baseQuery(campusId), useCache: false);
    if (res['success'] == true && res['data'] is Map) {
      var data = Map<String, dynamic>.from(res['data'] as Map);
      if (bundle != null) {
        data = (InstituteWebsiteBundle.localizeDynamicJson(data, bundle.localizationContext) as Map?)?.cast<String, dynamic>() ?? data;
      }
      final pageMap = data['page'] is Map ? Map<String, dynamic>.from(data['page'] as Map) : <String, dynamic>{'slug': clean};
      final rawSections = data['sections'] as List?;
      return InstitutePageMeta.fromJson(pageMap, rawSections);
    }
  } catch (_) {}
  return null;
});

/// Fetches dynamic public content list by `content_type` (principal_message, leadership, timeline, accreditation, policy, faq, news, announcement, achievement, testimonial, teaching_item, support_service, important_date, download).
final instituteContentProvider = FutureProvider.family<List<Map<String, dynamic>>, String>((ref, contentType) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
  final query = _baseQuery(campusId)..['limit'] = '200';
  try {
    final res = await api.get('/v1/public/content/$contentType', query: query, useCache: false);
    if (res['data'] is Map) {
      var items = (res['data']['items'] as List? ?? const []);
      if (bundle != null) {
        items = (InstituteWebsiteBundle.localizeDynamicJson(items, bundle.localizationContext) as List?) ?? items;
      }
      return items.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    }
  } catch (_) {}
  return const [];
});

/// Dynamic academics payload (`programmes`, `grades`, `classes`, `teaching_items`, `support_services`).
final instituteAcademicsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  try {
    final res = await api.get('/v1/public/academics', query: _baseQuery(campusId));
    if (res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
  } catch (_) {}
  return const {};
});

/// Dynamic admissions payload (`programmes`, `classes`, `campuses`, `fee_structure`, `document_requirements`, `important_dates`, `downloads`, `faqs`).
final instituteAdmissionsProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  try {
    final res = await api.get('/v1/public/admissions', query: _baseQuery(campusId));
    if (res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
  } catch (_) {}
  return const {};
});

/// Dynamic facilities list filtered optionally by category slug.
final instituteFacilitiesProvider = FutureProvider.family<List<Map<String, dynamic>>, String?>((ref, category) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId);
  if (category != null && category.isNotEmpty) query['category'] = category;
  try {
    final res = await api.get('/v1/public/facilities', query: query);
    if (res['data'] is Map) {
      return (res['data']['facilities'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
  } catch (_) {}
  return const [];
});

/// Dynamic campus-life list filtered optionally by sectionType.
final instituteCampusLifeProvider = FutureProvider.family<List<Map<String, dynamic>>, String?>((ref, sectionType) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId);
  if (sectionType != null && sectionType.isNotEmpty) query['section_type'] = sectionType;
  try {
    final res = await api.get('/v1/public/campus-life', query: query);
    if (res['data'] is Map) {
      return (res['data']['items'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
  } catch (_) {}
  return const [];
});

/// Dynamic gallery albums with embedded media items.
final instituteGalleriesProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  try {
    final res = await api.get('/v1/public/galleries', query: _baseQuery(campusId));
    if (res['data'] is Map) {
      return (res['data']['albums'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
  } catch (_) {}
  return const [];
});

/// Dynamic events list.
final instituteEventsProvider = FutureProvider<List<Map<String, dynamic>>>((ref) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId)..['limit'] = '200';
  try {
    final res = await api.get('/v1/public/events', query: query);
    if (res['data'] is Map) {
      return (res['data']['events'] as List? ?? const [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    }
  } catch (_) {}
  return const [];
});

/// Dynamic contact info bundle (phone, email, address, admissions_phone, admissions_email, working_hours, social_links, map_config, campuses).
final instituteContactProvider = FutureProvider<Map<String, dynamic>>((ref) async {
  final api = ApiService();
  try {
    final res = await api.get('/v1/public/contact', query: _baseQuery());
    if (res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
  } catch (_) {}
  return const {};
});

/// Legacy-named CMS page provider returning `{page, sections}` map for compatibility.
final instituteCmsPageProvider = FutureProvider.family<Map<String, dynamic>?, String>((ref, slug) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final clean = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
  if (clean.isEmpty) return null;
  try {
    final res = await api.get('/v1/public/pages/$clean', query: _baseQuery(campusId), useCache: false);
    if (res['success'] == true && res['data'] is Map) {
      return Map<String, dynamic>.from(res['data'] as Map);
    }
  } catch (_) {}
  return null;
});

/// Invalidates all public website providers whenever CMS admins save changes.
void invalidateAllPublicWebsiteProviders(WidgetRef ref, [String? slug]) {
  ref.invalidate(instituteWebsiteProvider);
  ref.invalidate(instituteAcademicsProvider);
  ref.invalidate(instituteAdmissionsProvider);
  ref.invalidate(instituteGalleriesProvider);
  ref.invalidate(instituteEventsProvider);
  ref.invalidate(instituteContactProvider);
  ref.invalidate(institutePageDetailProvider);
  ref.invalidate(instituteContentProvider);
  ref.invalidate(instituteFacilitiesProvider);
  ref.invalidate(instituteCampusLifeProvider);
  ref.invalidate(instituteCmsPageProvider);
  if (slug != null && slug.trim().isNotEmpty) {
    final clean = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
    ref.invalidate(institutePageDetailProvider(clean));
    ref.invalidate(instituteCmsPageProvider(clean));
  }
  ref.invalidate(institutePublicAnnouncementsProvider);
  ref.invalidate(institutePublicAnnouncementDetailProvider);
  ref.invalidate(institutePublicAchievementsProvider);
  ref.invalidate(institutePublicAchievementDetailProvider);
  ref.invalidate(institutePublicBirthdaysProvider);
}

class PublicAnnouncementsFilter {
  final String category;
  final String academicSession;
  final int? month;
  final String search;
  final String sort;
  final int page;
  final int pageSize;

  const PublicAnnouncementsFilter({
    this.category = 'all',
    this.academicSession = 'all',
    this.month,
    this.search = '',
    this.sort = 'latest',
    this.page = 1,
    this.pageSize = 5,
  });

  @override
  bool operator ==(Object other) =>
      other is PublicAnnouncementsFilter &&
      other.category == category &&
      other.academicSession == academicSession &&
      other.month == month &&
      other.search == search &&
      other.sort == sort &&
      other.page == page &&
      other.pageSize == pageSize;

  @override
  int get hashCode => Object.hash(category, academicSession, month, search, sort, page, pageSize);
}

final institutePublicAnnouncementsProvider =
    FutureProvider.family<Map<String, dynamic>, PublicAnnouncementsFilter>((ref, f) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId)
    ..['sort'] = f.sort
    ..['page'] = '${f.page}'
    ..['page_size'] = '${f.pageSize}';
  if (f.category.isNotEmpty && f.category != 'all') query['category'] = f.category;
  if (f.academicSession.isNotEmpty && f.academicSession != 'all') query['academic_session'] = f.academicSession;
  if (f.month != null) query['month'] = '${f.month}';
  if (f.search.trim().isNotEmpty) query['search'] = f.search.trim();
  try {
    final res = await api.get('/v1/public/announcements', query: query, useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
  } catch (_) {}
  return const {};
});

final institutePublicAnnouncementDetailProvider =
    FutureProvider.family<Map<String, dynamic>?, String>((ref, slug) async {
  final api = ApiService();
  try {
    final res = await api.get('/v1/public/announcements/${Uri.encodeComponent(slug)}', query: _baseQuery(), useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
  } catch (_) {}
  return null;
});

class PublicAchievementsFilter {
  final String category;
  final String level;
  final String classGrade;
  final String academicSession;
  final int? month;
  final int? year;
  final String search;
  final String sort;
  final int page;
  final int pageSize;

  const PublicAchievementsFilter({
    this.category = 'all',
    this.level = 'all',
    this.classGrade = 'all',
    this.academicSession = 'all',
    this.month,
    this.year,
    this.search = '',
    this.sort = 'latest',
    this.page = 1,
    this.pageSize = 9,
  });

  @override
  bool operator ==(Object other) =>
      other is PublicAchievementsFilter &&
      other.category == category &&
      other.level == level &&
      other.classGrade == classGrade &&
      other.academicSession == academicSession &&
      other.month == month &&
      other.year == year &&
      other.search == search &&
      other.sort == sort &&
      other.page == page &&
      other.pageSize == pageSize;

  @override
  int get hashCode => Object.hash(category, level, classGrade, academicSession, month, year, search, sort, page, pageSize);
}

final institutePublicAchievementsProvider =
    FutureProvider.family<Map<String, dynamic>, PublicAchievementsFilter>((ref, f) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final query = _baseQuery(campusId)
    ..['sort'] = f.sort
    ..['page'] = '${f.page}'
    ..['page_size'] = '${f.pageSize}';
  if (f.category.isNotEmpty && f.category != 'all') query['category'] = f.category;
  if (f.level.isNotEmpty && f.level != 'all') query['level'] = f.level;
  if (f.classGrade.isNotEmpty && f.classGrade != 'all') query['class_grade'] = f.classGrade;
  if (f.academicSession.isNotEmpty && f.academicSession != 'all') query['academic_session'] = f.academicSession;
  if (f.month != null) query['month'] = '${f.month}';
  if (f.year != null) query['year'] = '${f.year}';
  if (f.search.trim().isNotEmpty) query['search'] = f.search.trim();
  try {
    final res = await api.get('/v1/public/achievements', query: query, useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
  } catch (_) {}
  return const {};
});

final institutePublicAchievementDetailProvider =
    FutureProvider.family<Map<String, dynamic>?, String>((ref, slug) async {
  final api = ApiService();
  try {
    final res = await api.get('/v1/public/achievements/${Uri.encodeComponent(slug)}', query: _baseQuery(), useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
  } catch (_) {}
  return null;
});

class PublicBirthdayQuery {
  final int month;
  final int year;

  const PublicBirthdayQuery({required this.month, required this.year});

  @override
  bool operator ==(Object other) =>
      other is PublicBirthdayQuery && other.month == month && other.year == year;

  @override
  int get hashCode => Object.hash(month, year);
}

final institutePublicBirthdaysProvider =
    FutureProvider.family<Map<String, dynamic>, PublicBirthdayQuery>((ref, q) async {
  final api = ApiService();
  final campusId = ref.watch(instituteCampusIdProvider);
  final now = DateTime.now();
  final clientDate =
      '${now.year.toString().padLeft(4, '0')}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
  final query = _baseQuery(campusId)
    ..['month'] = '${q.month}'
    ..['year'] = '${q.year}'
    ..['client_date'] = clientDate;
  try {
    final res = await api.get('/v1/public/birthdays', query: query, useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
  } catch (_) {}
  return const {};
});
