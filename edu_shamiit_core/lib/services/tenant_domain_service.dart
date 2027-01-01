import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb, visibleForTesting, debugPrint;
import 'package:http/http.dart' as http;
import '../config/app_config.dart';
import '../config/app_config_host.dart';

/// Resolves and holds the active custom-domain tenant binding for the current host.
/// When running on a registered institute custom domain (e.g. `portal.institute.edu`),
/// `isTenantDomain` is true and all auth/session checks strictly bind logins to
/// [instituteId], blocking cross-tenant sessions and platform admin access.
class TenantDomainService {
  TenantDomainService._();
  static final TenantDomainService instance = TenantDomainService._();

  bool _initialized = false;
  bool _testHostForced = false;
  bool isTenantDomain = false;
  bool isPartnerDomain = false;
  bool isPlatformHost = false;
  bool isUnregistered = false;
  bool isActive = true;
  String activeHost = '';
  String? partnerId;
  String? partnerCode;
  String? companyName;
  int? maxInstitutesQuota;
  String? instituteId;
  String? instituteName;
  String? logoUrl;
  String? portalType;
  Map<String, dynamic> branding = const {};
  Map<String, dynamic>? systemConfig;

  bool get isInitialized => _initialized;

  /// True when running on a non-local web hostname that is either unregistered or deactivated/archived.
  bool get isBlockedPortal =>
      activeHost.isNotEmpty &&
      (_testHostForced || !AppConfig.isWebLocalHost(activeHost)) &&
      (isUnregistered || (!isPlatformHost && !isActive));

  /// Headers attached to HTTP calls so backend tenant lock can inspect the
  /// frontend domain consistently even across dev/proxy topologies.
  Map<String, String> get tenantHeaders {
    if (activeHost.isEmpty) return const {};
    if (!_testHostForced && AppConfig.isWebLocalHost(activeHost)) {
      return const {};
    }
    return {'X-Tenant-Host': activeHost};
  }

  /// Checks whether an authenticated user's [userInstituteId] is allowed on the
  /// current host. Always true on platform/localhost hosts; requires exact match
  /// on custom institute domains.
  bool matchesInstituteId(String? userInstituteId) {
    if (!isTenantDomain || instituteId == null || instituteId!.isEmpty) {
      return true;
    }
    final normalizedUserInstitute = (userInstituteId ?? '').trim().toLowerCase();
    return normalizedUserInstitute.isNotEmpty &&
        normalizedUserInstitute == instituteId!.trim().toLowerCase();
  }

  /// Multi-tenant & multi-organization domain scope check across Partner,
  /// Platform HQ, and Institute portals.
  bool matchesTenantScope(
    Map<String, dynamic>? userData, {
    bool isPlatformMode = false,
  }) {
    if (!isTenantDomain) return true;
    if (userData == null || userData.isEmpty) return false;

    final memberships = userData['memberships'];
    bool hasMembershipFor(String targetId) {
      final t = targetId.trim().toLowerCase();
      if (t.isEmpty || memberships is! List) return false;
      for (final m in memberships) {
        if (m is Map) {
          final oid = (m['org_id'] ?? m['institute_id'] ?? m['partner_id'] ?? '')
              .toString()
              .trim()
              .toLowerCase();
          if (oid == t) return true;
        }
      }
      return false;
    }

    if (isPlatformMode || isPartnerDomain) {
      final targetPartner = (partnerId ?? instituteId ?? '').trim().toLowerCase();
      if (targetPartner.isEmpty) return true;

      final userPartner = (userData['partner_id'] ?? '').toString().trim().toLowerCase();
      if (userPartner == targetPartner) return true;

      final userOrg = (userData['org_id'] ?? '').toString().trim().toLowerCase();
      if (userOrg == targetPartner) return true;

      final allowedPartners = userData['allowed_partner_ids'];
      if (allowedPartners is List &&
          allowedPartners.any((e) => e.toString().trim().toLowerCase() == targetPartner)) {
        return true;
      }

      if (hasMembershipFor(targetPartner)) return true;

      // Root Platform Owner / SHAMIIT HQ owner retains global access
      if (userData['is_root_platform_owner'] == true || userData['is_company_owner'] == true) {
        return true;
      }
      return false;
    }

    final targetInstitute = (instituteId ?? '').trim().toLowerCase();
    if (targetInstitute.isEmpty) return true;

    final directInst = (userData['institute_id'] ?? userData['effective_institute_id'] ?? userData['org_id'] ?? '')
        .toString()
        .trim()
        .toLowerCase();
    if (directInst == targetInstitute) return true;

    final scopedInstitutes = userData['scoped_institute_ids'];
    if (scopedInstitutes is List &&
        scopedInstitutes.any((e) => e.toString().trim().toLowerCase() == targetInstitute)) {
      return true;
    }

    return hasMembershipFor(targetInstitute);
  }

  /// Resolves tenant metadata from `/api/public/tenant-by-host`.
  /// Never throws — falls back gracefully so offline/dev launches still boot.
  Future<void> initialize({
    String? hostOverride,
    bool forceRefresh = false,
  }) async {
    if (_initialized && !forceRefresh && hostOverride == null) return;

    final rawHost = hostOverride ?? (kIsWeb ? getWebHostname() : '');
    activeHost = rawHost.trim().toLowerCase();
    _testHostForced = hostOverride != null && hostOverride.trim().isNotEmpty;

    if (activeHost.isEmpty) {
      isTenantDomain = false;
      isPartnerDomain = false;
      isPlatformHost = false;
      partnerId = null;
      partnerCode = null;
      companyName = null;
      maxInstitutesQuota = null;
      instituteId = null;
      instituteName = null;
      logoUrl = null;
      portalType = null;
      branding = const {};
      systemConfig = null;
      _initialized = true;
      return;
    }

    try {
      final uri = Uri.parse('${AppConfig.apiBaseUrl}/public/tenant-by-host')
          .replace(queryParameters: {'host': activeHost});
      final response = await http
          .get(uri, headers: {'Accept': 'application/json'})
          .timeout(const Duration(seconds: 3));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map && decoded['success'] == true && decoded['data'] is Map) {
          final data = Map<String, dynamic>.from(decoded['data'] as Map);
          applyResolution(data);
        }
      }
    } catch (e) {
      debugPrint('[TenantDomainService] Domain lookup skipped: $e');
    } finally {
      _initialized = true;
    }
  }

  void applyResolution(Map<String, dynamic> data) {
    final rawPartnerId = data['partner_id']?.toString().trim() ?? '';
    final rawInstituteId = data['institute_id']?.toString().trim() ?? '';
    final rawPortal = data['portal_type']?.toString().trim() ?? '';
    isPartnerDomain = data['is_partner_domain'] == true || rawPortal == 'partner';
    isTenantDomain = data['is_tenant_domain'] == true &&
        (rawInstituteId.isNotEmpty || rawPartnerId.isNotEmpty);
    isPlatformHost = data['is_platform_host'] == true;
    isUnregistered = data['is_unregistered'] == true;
    isActive = data.containsKey('is_active')
        ? data['is_active'] == true
        : (isPlatformHost || isTenantDomain);
    partnerId = rawPartnerId.isNotEmpty ? rawPartnerId : null;
    final rawPartnerCode = data['partner_code']?.toString().trim() ?? '';
    partnerCode = rawPartnerCode.isNotEmpty ? rawPartnerCode : null;
    final rawComp = data['company_name']?.toString().trim() ?? '';
    companyName = rawComp.isNotEmpty ? rawComp : null;
    maxInstitutesQuota = (data['max_institutes_quota'] as num?)?.toInt();
    instituteId = rawInstituteId.isNotEmpty ? rawInstituteId : partnerId;
    final rawName = data['institute_name']?.toString().trim() ?? '';
    instituteName = rawName.isNotEmpty ? rawName : companyName;
    final rawLogo = data['logo_url']?.toString().trim() ?? '';
    logoUrl = rawLogo.isNotEmpty ? rawLogo : null;
    portalType = rawPortal.isNotEmpty ? rawPortal : null;
    branding = data['branding'] is Map
        ? Map<String, dynamic>.from(data['branding'] as Map)
        : const {};
    systemConfig = data['system_config'] is Map
        ? Map<String, dynamic>.from(data['system_config'] as Map)
        : null;
    if (data['central_auth_base_url'] != null &&
        data['central_auth_base_url'].toString().trim().isNotEmpty) {
      AppConfig.setCentralAuthBaseUrl(data['central_auth_base_url'].toString());
    }
    if (data['host'] != null && data['host'].toString().trim().isNotEmpty) {
      activeHost = data['host'].toString().trim().toLowerCase();
    }
  }

  @visibleForTesting
  void configureForTest({
    required String host,
    bool isTenantDomain = false,
    bool isPartnerDomain = false,
    bool isPlatformHost = false,
    bool isUnregistered = false,
    bool isActive = true,
    String? instituteId,
    String? instituteName,
    String? logoUrl,
    String? portalType,
    Map<String, dynamic> branding = const {},
  }) {
    _initialized = true;
    _testHostForced = true;
    activeHost = host.trim().toLowerCase();
    this.isTenantDomain = isTenantDomain;
    this.isPartnerDomain = isPartnerDomain;
    this.isPlatformHost = isPlatformHost;
    this.isUnregistered = isUnregistered;
    this.isActive = isActive;
    this.instituteId = instituteId;
    this.instituteName = instituteName;
    this.logoUrl = logoUrl;
    this.portalType = portalType;
    this.branding = branding;
  }

  @visibleForTesting
  void resetForTest() {
    _initialized = false;
    _testHostForced = false;
    isTenantDomain = false;
    isPartnerDomain = false;
    isPlatformHost = false;
    isUnregistered = false;
    isActive = true;
    activeHost = '';
    partnerId = null;
    partnerCode = null;
    companyName = null;
    maxInstitutesQuota = null;
    instituteId = null;
    instituteName = null;
    logoUrl = null;
    portalType = null;
    branding = const {};
    systemConfig = null;
  }
}
