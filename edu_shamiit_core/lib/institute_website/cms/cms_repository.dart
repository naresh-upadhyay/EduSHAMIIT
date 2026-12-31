import 'dart:typed_data';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shared API & Lookup repository for all 12 Website CMS Admin screens.
class WebsiteCmsRepository {
  final ApiService _api = ApiService();

  Future<void> ensureLookupsLoaded({bool force = false}) async {
    await SystemLookupService.instance.ensureLoaded(force: force, platformMode: false);
  }

  List<SystemLookupOption> lookupOptions(
    String keyCode, {
    bool includeAll = false,
    String allLabel = 'All',
  }) {
    final opts = SystemLookupService.instance.cachedOptions(keyCode, platformMode: false);
    if (!includeAll) return opts;
    return [
      SystemLookupOption(code: 'all', label: allLabel),
      ...opts,
    ];
  }

  Future<List<Map<String, dynamic>>> fetchCampuses() async {
    try {
      final res = await _api.get('/campuses', useCache: false);
      final raw = res['data'];
      if (raw is List) {
        return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
      if (raw is Map && raw['campuses'] is List) {
        return (raw['campuses'] as List).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      }
    } catch (_) {}
    return const [];
  }

  // ─── Dashboard ─────────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getDashboardFull({int days = 30}) async {
    final res = await _api.get('/v1/admin/website/dashboard/full', query: {'days': '$days'}, useCache: false);
    if (res['data'] is Map) return Map<String, dynamic>.from(res['data'] as Map);
    return const {};
  }

  // ─── Pages, Edit Page & Page Builder ───────────────────────────────────────
  Future<List<Map<String, dynamic>>> listPages({
    String? search,
    String? category,
    String? status,
    String? campusId,
    String? pageType,
  }) async {
    final q = <String, dynamic>{};
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    if (category != null && category.isNotEmpty && category != 'all') q['category'] = category;
    if (status != null && status.isNotEmpty && status != 'all') q['status'] = status;
    if (campusId != null && campusId.isNotEmpty && campusId != 'all') q['campus_id'] = campusId;
    if (pageType != null && pageType.isNotEmpty && pageType != 'all') q['page_type'] = pageType;
    final res = await _api.get('/v1/admin/website/pages', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> createPage(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/pages', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> getPageDetail(String pageId) async {
    final res = await _api.get('/v1/admin/website/pages/$pageId', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> updatePageFull(String pageId, Map<String, dynamic> payload) async {
    final res = await _api.put('/v1/admin/website/pages/$pageId', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> transitionPageWorkflow(String pageId, String status) async {
    await _api.put('/v1/admin/website/pages/$pageId/workflow', {'workflow_status': status});
  }

  Future<Map<String, dynamic>> duplicatePage(String pageId) async {
    final res = await _api.post('/v1/admin/website/pages/$pageId/duplicate', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> pageLifecycle(String pageId, String action) async {
    await _api.post('/v1/admin/website/pages/$pageId/lifecycle', {'action': action});
  }

  Future<List<Map<String, dynamic>>> listSectionTemplates() async {
    final res = await _api.get('/v1/admin/website/section-templates', useCache: true);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> bulkSaveSections(
    String pageId,
    List<Map<String, dynamic>> sections, {
    String? changeNote,
  }) async {
    final res = await _api.put('/v1/admin/website/pages/$pageId/sections/bulk', {
      'sections': sections,
      if (changeNote != null) 'change_note': changeNote,
    });
    final raw = res['data']?['sections'] as List? ?? const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> listPageVersions(String pageId) async {
    final res = await _api.get('/v1/admin/website/pages/$pageId/versions', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<void> rollbackPageVersion(String pageId, String versionId) async {
    await _api.post('/v1/admin/website/pages/$pageId/rollback/$versionId', {});
  }

  // ─── Content Management ────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getContentStats() async {
    final res = await _api.get('/v1/admin/website/content-stats', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listContent(
    String contentType, {
    String? status,
    String? category,
    String? campusId,
    String? search,
  }) async {
    final q = <String, dynamic>{};
    if (status != null && status.isNotEmpty && status != 'all') q['status'] = status;
    if (category != null && category.isNotEmpty && category != 'all') q['category'] = category;
    if (campusId != null && campusId.isNotEmpty && campusId != 'all') q['campus_id'] = campusId;
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    final res = await _api.get('/v1/admin/website/content/$contentType', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertContent(String contentType, Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/content/$contentType', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> transitionContentWorkflow(String contentType, String itemId, String status, {String? reason}) async {
    await _api.put('/v1/admin/website/content/$contentType/$itemId/workflow', {
      'workflow_status': status,
      if (reason != null && reason.isNotEmpty) 'reason': reason,
    });
  }

  Future<void> deleteContent(String contentType, String itemId) async {
    await _api.delete('/v1/admin/website/content/$contentType/$itemId');
  }

  Future<List<Map<String, dynamic>>> listProgrammes() async {
    final res = await _api.get('/v1/admin/website/programmes', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertProgramme(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/programmes', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listFacilities() async {
    final res = await _api.get('/v1/admin/website/facilities', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertFacility(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/facilities', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listCampusLife() async {
    final res = await _api.get('/v1/admin/website/campus-life', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertCampusLife(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/campus-life', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listGalleries() async {
    final res = await _api.get('/v1/admin/website/galleries', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertGallery(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/galleries', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  // ─── Media Library ─────────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> listMediaFolders() async {
    final res = await _api.get('/v1/admin/website/media/folders', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertMediaFolder(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/media/folders', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteMediaFolder(String folderId) async {
    await _api.delete('/v1/admin/website/media/folders/$folderId');
  }

  Future<Map<String, dynamic>> listMedia({
    String? mediaGroup,
    String? folderId,
    String? campusId,
    String? search,
  }) async {
    final q = <String, dynamic>{};
    if (mediaGroup != null && mediaGroup.isNotEmpty && mediaGroup != 'all') q['media_group'] = mediaGroup;
    if (folderId != null && folderId.isNotEmpty && folderId != 'all') q['folder_id'] = folderId;
    if (campusId != null && campusId.isNotEmpty && campusId != 'all') q['campus_id'] = campusId;
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    final res = await _api.get('/v1/admin/website/media', query: q, useCache: false);
    return {
      'items': (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList(),
      'summary': (res['summary'] as Map?)?.cast<String, dynamic>() ?? const <String, dynamic>{},
    };
  }

  Future<Map<String, dynamic>> uploadMediaBytes(
    Uint8List bytes,
    String fileName, {
    String? altText,
    String? caption,
    String? folderId,
    String? campusId,
    bool consentVerified = true,
  }) async {
    final qp = <String, String>{
      'consent_verified': consentVerified.toString(),
      if (altText != null && altText.isNotEmpty) 'alt_text': altText,
      if (caption != null && caption.isNotEmpty) 'caption': caption,
      if (folderId != null && folderId.isNotEmpty && folderId != 'all') 'folder_id': folderId,
      if (campusId != null && campusId.isNotEmpty && campusId != 'all') 'campus_id': campusId,
    };
    final qs = Uri(queryParameters: qp).query;
    final res = await _api.multipartPostBytes(
      '/v1/admin/website/media/upload${qs.isNotEmpty ? '?$qs' : ''}',
      bytes,
      fileName,
      'file',
    );
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> updateMediaAsset(String assetId, Map<String, dynamic> payload) async {
    final res = await _api.put('/v1/admin/website/media/$assetId', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteMediaAsset(String assetId) async {
    await _api.delete('/v1/admin/website/media/$assetId');
  }

  // ─── Navigation & Menus ────────────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> listMenus() async {
    final res = await _api.get('/v1/admin/website/menus', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertMenu(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/menus', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> duplicateMenu(String menuId) async {
    await _api.post('/v1/admin/website/menus/$menuId/duplicate', {});
  }

  Future<void> deleteMenu(String menuId) async {
    await _api.delete('/v1/admin/website/menus/$menuId');
  }

  Future<List<Map<String, dynamic>>> listNavigationItems(String menuKey) async {
    final res = await _api.get('/v1/admin/website/navigation', query: {'menu_key': menuKey}, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertNavigationItem(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/navigation', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> reorderNavigationItems(List<Map<String, dynamic>> items) async {
    await _api.put('/v1/admin/website/navigation/reorder', {'items': items});
  }

  Future<void> deleteNavigationItem(String itemId) async {
    await _api.delete('/v1/admin/website/navigation/$itemId');
  }

  Future<List<Map<String, dynamic>>> findBrokenNavLinks() async {
    final res = await _api.get('/v1/admin/website/navigation/broken-links', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  // ─── Theme & Branding ──────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getTheme({String? campusId}) async {
    final q = <String, dynamic>{if (campusId != null && campusId.isNotEmpty && campusId != 'all') 'campus_id': campusId};
    final res = await _api.get('/v1/admin/website/theme', query: q, useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> saveTheme(Map<String, dynamic> payload) async {
    final res = await _api.put('/v1/admin/website/theme', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<List<Map<String, dynamic>>> listThemeVersions({String? themeId}) async {
    final q = <String, dynamic>{if (themeId != null && themeId.isNotEmpty) 'theme_id': themeId};
    final res = await _api.get('/v1/admin/website/theme/versions', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> rollbackThemeVersion(String versionId) async {
    final res = await _api.post('/v1/admin/website/theme/rollback/$versionId', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  // ─── Forms Builder & Enquiries ─────────────────────────────────────────────
  Future<List<Map<String, dynamic>>> listForms({String? formType, String? status, String? search}) async {
    final q = <String, dynamic>{
      if (formType != null && formType.isNotEmpty && formType != 'all') 'form_type': formType,
      if (status != null && status.isNotEmpty && status != 'all') 'status': status,
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final res = await _api.get('/v1/admin/website/forms', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> getFormDetail(String formId) async {
    final res = await _api.get('/v1/admin/website/forms/$formId', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> upsertForm(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/forms', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteForm(String formId) async {
    await _api.delete('/v1/admin/website/forms/$formId');
  }

  Future<Map<String, dynamic>> listEnquiries({
    String? status,
    String? formType,
    String? campusId,
    String? search,
  }) async {
    final q = <String, dynamic>{
      if (status != null && status.isNotEmpty && status != 'all') 'status': status,
      if (formType != null && formType.isNotEmpty && formType != 'all') 'form_type': formType,
      if (campusId != null && campusId.isNotEmpty && campusId != 'all') 'campus_id': campusId,
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final res = await _api.get('/v1/admin/website/enquiries', query: q, useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {'stats': {}, 'items': []};
  }

  Future<Map<String, dynamic>> getEnquiryDetail(String enquiryId) async {
    final res = await _api.get('/admin/contact-queries/$enquiryId', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> updateEnquiryStatusOrAssign(String enquiryId, Map<String, dynamic> payload) async {
    await _api.post('/admin/contact-queries/$enquiryId/assign', payload);
  }

  Future<void> replyOrNoteEnquiry(String enquiryId, Map<String, dynamic> payload) async {
    await _api.post('/admin/contact-queries/$enquiryId/reply', payload);
  }

  // ─── SEO & Analytics ───────────────────────────────────────────────────────
  Future<Map<String, dynamic>> getSeoOverview({int days = 30, String? campusId}) async {
    final q = <String, dynamic>{
      'days': '$days',
      if (campusId != null && campusId.isNotEmpty && campusId != 'all') 'campus_id': campusId,
    };
    final res = await _api.get('/v1/admin/website/seo/overview', query: q, useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> runSeoAudit() async {
    final res = await _api.post('/v1/admin/website/seo/audit', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> autoOptimizeMissingSeo() async {
    final res = await _api.post('/v1/admin/website/seo/auto-optimize', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> upsertRedirect(Map<String, dynamic> payload) async {
    await _api.post('/v1/admin/website/seo/redirects', payload);
  }

  Future<void> deleteRedirect(String redirectId) async {
    await _api.delete('/v1/admin/website/seo/redirects/$redirectId');
  }

  Future<void> upsertKeyword(Map<String, dynamic> payload) async {
    await _api.post('/v1/admin/website/seo/keywords', payload);
  }

  Future<void> deleteKeyword(String keywordId) async {
    await _api.delete('/v1/admin/website/seo/keywords/$keywordId');
  }

  // ─── Settings, Permissions, Audit Logs & Config Rollback ───────────────────
  Future<Map<String, dynamic>> getSettings({String? campusId}) async {
    final q = <String, dynamic>{if (campusId != null && campusId.isNotEmpty && campusId != 'all') 'campus_id': campusId};
    final res = await _api.get('/v1/admin/website/settings', query: q, useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> saveSettings(Map<String, dynamic> payload) async {
    final res = await _api.put('/v1/admin/website/settings', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> saveRolePermission(Map<String, dynamic> payload) async {
    await _api.post('/v1/admin/website/settings/permissions', payload);
  }

  Future<List<Map<String, dynamic>>> listAuditLogs({String? search, int limit = 50}) async {
    final q = <String, dynamic>{
      'limit': '$limit',
      if (search != null && search.trim().isNotEmpty) 'search': search.trim(),
    };
    final res = await _api.get('/v1/admin/website/audit-logs', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<List<Map<String, dynamic>>> listConfigVersions() async {
    final res = await _api.get('/v1/admin/website/config/versions', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> rollbackConfigVersion(String versionId) async {
    final res = await _api.post('/v1/admin/website/config/rollback/$versionId', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> replaceMediaBytes(String assetId, Uint8List bytes, String fileName) async {
    final res = await _api.multipartPostBytes('/v1/admin/website/media/$assetId/replace', bytes, fileName, 'file');
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> pingIndexNow({String? slug}) async {
    final res = await _api.post('/v1/admin/website/seo/indexnow/ping', {if (slug != null && slug.isNotEmpty) 'slug': slug});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? res;
  }

  Future<Map<String, dynamic>> testIntegration(String integrationKey) async {
    final res = await _api.post('/v1/admin/website/settings/integrations/test', {'integration': integrationKey});
    return Map<String, dynamic>.from(res);
  }

  Future<Map<String, dynamic>> clearWebsiteCache() async {
    final res = await _api.post('/v1/admin/website/cache/purge', {
      'purge_cloudflare': true,
      'warm_cache': true,
    });
    final map = Map<String, dynamic>.from(res);
    final d = map['data'] is Map ? Map<String, dynamic>.from(map['data']) : const {};
    if (!map.containsKey('message') || '${map['message'] ?? ''}'.trim().isEmpty) {
      map['message'] =
          'Cache cleared (${d['disk_snapshots_cleared'] ?? 0} snapshots, ${d['redis_keys_cleared'] ?? 0} Redis keys) & re-warmed.';
    }
    return map;
  }

  Future<Map<String, dynamic>> testWebhook(String url) async {
    final res = await _api.post('/v1/admin/website/settings/webhooks/test', {'url': url});
    return Map<String, dynamic>.from(res);
  }

  // ─── News & Events CMS: Announcements, Categories, Achievements, Levels, Gallery, Settings ───
  Future<List<Map<String, dynamic>>> listCmsAnnouncements({
    String? category,
    String? academicSession,
    String? status,
    String? priority,
    String? search,
  }) async {
    final q = <String, dynamic>{};
    if (category != null && category.isNotEmpty && category != 'all') q['category'] = category;
    if (academicSession != null && academicSession.isNotEmpty && academicSession != 'all') q['academic_session'] = academicSession;
    if (status != null && status.isNotEmpty && status != 'all') q['status'] = status;
    if (priority != null && priority.isNotEmpty && priority != 'all') q['priority'] = priority;
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    final res = await _api.get('/v1/admin/website/announcements', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> getCmsAnnouncementDetail(String id) async {
    final res = await _api.get('/v1/admin/website/announcements/$id', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> upsertCmsAnnouncementFull(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/announcements', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> duplicateCmsAnnouncement(String id) async {
    final res = await _api.post('/v1/admin/website/announcements/$id/duplicate', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteCmsAnnouncement(String id) async {
    await _api.delete('/v1/admin/website/announcements/$id');
  }

  Future<List<Map<String, dynamic>>> listAnnouncementCategories() async {
    final res = await _api.get('/v1/admin/website/announcement-categories', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertAnnouncementCategory(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/announcement-categories', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteAnnouncementCategory(String id, {String? reassignTo}) async {
    await _api.delete(
      '/v1/admin/website/announcement-categories/$id${reassignTo != null && reassignTo.isNotEmpty ? '?reassign_to=${Uri.encodeComponent(reassignTo)}' : ''}',
    );
  }

  Future<List<Map<String, dynamic>>> listCmsAchievements({
    String? category,
    String? level,
    String? academicSession,
    String? classGrade,
    String? status,
    String? search,
  }) async {
    final q = <String, dynamic>{};
    if (category != null && category.isNotEmpty && category != 'all') q['category'] = category;
    if (level != null && level.isNotEmpty && level != 'all') q['level'] = level;
    if (academicSession != null && academicSession.isNotEmpty && academicSession != 'all') q['academic_session'] = academicSession;
    if (classGrade != null && classGrade.isNotEmpty && classGrade != 'all') q['class_grade'] = classGrade;
    if (status != null && status.isNotEmpty && status != 'all') q['status'] = status;
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    final res = await _api.get('/v1/admin/website/achievements', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> getCmsAchievementDetail(String id) async {
    final res = await _api.get('/v1/admin/website/achievements/$id', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> upsertCmsAchievementFull(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/achievements', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> duplicateCmsAchievement(String id) async {
    final res = await _api.post('/v1/admin/website/achievements/$id/duplicate', {});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteCmsAchievement(String id) async {
    await _api.delete('/v1/admin/website/achievements/$id');
  }

  Future<List<Map<String, dynamic>>> listAchievementCategories() async {
    final res = await _api.get('/v1/admin/website/achievement-categories', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertAchievementCategory(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/achievement-categories', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteAchievementCategory(String id, {String? reassignTo}) async {
    await _api.delete(
      '/v1/admin/website/achievement-categories/$id${reassignTo != null && reassignTo.isNotEmpty ? '?reassign_to=${Uri.encodeComponent(reassignTo)}' : ''}',
    );
  }

  Future<List<Map<String, dynamic>>> listAchievementLevels() async {
    final res = await _api.get('/v1/admin/website/achievement-levels', useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertAchievementLevel(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/achievement-levels', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteAchievementLevel(String id) async {
    await _api.delete('/v1/admin/website/achievement-levels/$id');
  }

  Future<List<Map<String, dynamic>>> listAchievementGallery({
    String? achievementId,
    String? category,
    String? academicSession,
  }) async {
    final q = <String, dynamic>{};
    if (achievementId != null && achievementId.isNotEmpty) q['achievement_id'] = achievementId;
    if (category != null && category.isNotEmpty && category != 'all') q['category'] = category;
    if (academicSession != null && academicSession.isNotEmpty && academicSession != 'all') q['academic_session'] = academicSession;
    final res = await _api.get('/v1/admin/website/achievement-gallery', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> upsertAchievementGalleryItem(Map<String, dynamic> payload) async {
    final res = await _api.post('/v1/admin/website/achievement-gallery', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<void> deleteAchievementGalleryItem(String id) async {
    await _api.delete('/v1/admin/website/achievement-gallery/$id');
  }

  Future<List<Map<String, dynamic>>> searchStudents({String? search, String? className}) async {
    final q = <String, dynamic>{};
    if (search != null && search.trim().isNotEmpty) q['search'] = search.trim();
    if (className != null && className.isNotEmpty && className != 'all') q['class_name'] = className;
    final res = await _api.get('/v1/admin/website/students/search', query: q, useCache: false);
    return (res['data'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Future<Map<String, dynamic>> getNewsEventsSettings() async {
    final res = await _api.get('/v1/admin/website/news-events/settings', useCache: false);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> saveNewsEventsSettings(Map<String, dynamic> payload) async {
    final res = await _api.put('/v1/admin/website/news-events/settings', payload);
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }

  Future<Map<String, dynamic>> manageBirthdays({String action = 'list', Map<String, dynamic>? payload}) async {
    if (action == 'list') {
      final res = await _api.get('/v1/admin/website/birthdays/manage', useCache: false);
      return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
    }
    final res = await _api.post('/v1/admin/website/birthdays/manage', {'action': action, ...?payload});
    return (res['data'] as Map?)?.cast<String, dynamic>() ?? const {};
  }
}

final websiteCmsRepositoryProvider = Provider<WebsiteCmsRepository>((ref) => WebsiteCmsRepository());
