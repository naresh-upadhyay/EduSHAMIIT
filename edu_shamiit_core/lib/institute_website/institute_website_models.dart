import 'package:flutter/material.dart';

/// Color parser for `#RRGGBB` / `#AARRGGBB` strings stored in DB theme config.
Color parseWebsiteHexColor(String? hex, [Color fallback = const Color(0xFF0B3A82)]) {
  if (hex == null || hex.trim().isEmpty) return fallback;
  var clean = hex.trim().replaceAll('#', '');
  if (clean.length == 6) clean = 'FF$clean';
  if (clean.length != 8) return fallback;
  final val = int.tryParse(clean, radix: 16);
  if (val == null) return fallback;
  return Color(val);
}

/// Extracts the bare PNG/JPG filename from `/api/v1/public/media-asset/<name>` or URL.
String? extractWebsiteAssetFilename(String? rawUrl) {
  if (rawUrl == null || rawUrl.trim().isEmpty) return null;
  final s = rawUrl.trim().split('?').first;
  if (s.startsWith('assets/images/public_ui/')) {
    return s.substring('assets/images/public_ui/'.length);
  }
  final idx = s.lastIndexOf('/');
  final name = idx >= 0 ? s.substring(idx + 1) : s;
  if (name.contains('.')) return name;
  return null;
}

/// Resolves relative DB media URLs (`/api/v1/public/media-asset/...`) against `baseUrl`.
String resolveWebsiteMediaUrl(String? rawUrl, String baseUrl) {
  if (rawUrl == null || rawUrl.trim().isEmpty) return '';
  final s = rawUrl.trim();
  if (s.startsWith('http://') || s.startsWith('https://') || s.startsWith('data:')) {
    return s;
  }
  final cleanBase = baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
  if (s.startsWith('/')) {
    return '$cleanBase$s';
  }
  if (s.startsWith('assets/')) return s;
  return '$cleanBase/api/v1/public/media-asset/$s';
}

/// Maps DB icon string tokens to Material Icons cleanly without hardcoded pages.
IconData resolveWebsiteIcon(String? name, {IconData fallback = Icons.school_rounded}) {
  switch ((name ?? '').toLowerCase().trim()) {
    case 'home':
      return Icons.home_rounded;
    case 'info':
    case 'about':
      return Icons.info_outline_rounded;
    case 'person':
    case 'principal':
      return Icons.person_rounded;
    case 'groups':
    case 'people':
    case 'leadership':
      return Icons.groups_rounded;
    case 'timeline':
    case 'history':
      return Icons.timeline_rounded;
    case 'verified':
    case 'award':
    case 'accreditations':
      return Icons.verified_rounded;
    case 'policy':
    case 'gavel':
      return Icons.policy_rounded;
    case 'school':
    case 'academics':
      return Icons.school_rounded;
    case 'menu_book':
    case 'book':
    case 'curriculum':
    case 'library':
      return Icons.menu_book_rounded;
    case 'grade':
    case 'stages':
      return Icons.layers_rounded;
    case 'assessment':
    case 'analytics':
      return Icons.analytics_rounded;
    case 'calendar':
    case 'calendar_month':
    case 'date_range':
    case 'event':
      return Icons.calendar_month_rounded;
    case 'psychology':
    case 'teaching':
    case 'lightbulb':
      return Icons.lightbulb_outline_rounded;
    case 'support':
    case 'favorite':
      return Icons.volunteer_activism_rounded;
    case 'how_to_reg':
    case 'admissions':
      return Icons.how_to_reg_rounded;
    case 'checklist':
    case 'process':
    case 'fact_check':
      return Icons.fact_check_rounded;
    case 'rule':
    case 'eligibility':
      return Icons.rule_folder_rounded;
    case 'payments':
    case 'fees':
    case 'account_balance_wallet':
      return Icons.payments_rounded;
    case 'schedule':
    case 'important_dates':
      return Icons.event_available_rounded;
    case 'download':
    case 'downloads':
      return Icons.download_rounded;
    case 'help':
    case 'quiz':
    case 'faqs':
      return Icons.help_outline_rounded;
    case 'contact_phone':
    case 'call':
    case 'phone':
      return Icons.phone_in_talk_rounded;
    case 'edit_document':
    case 'apply':
      return Icons.edit_document;
    case 'track_changes':
    case 'track':
      return Icons.track_changes_rounded;
    case 'auto_awesome':
    case 'campus_life':
      return Icons.auto_awesome_rounded;
    case 'sports':
    case 'sports_soccer':
    case 'fitness':
      return Icons.sports_soccer_rounded;
    case 'club':
    case 'diversity':
      return Icons.diversity_3_rounded;
    case 'palette':
    case 'arts':
      return Icons.palette_rounded;
    case 'volunteer':
    case 'community':
      return Icons.handshake_rounded;
    case 'explore':
    case 'trips':
      return Icons.explore_rounded;
    case 'celebration':
    case 'events':
      return Icons.celebration_rounded;
    case 'photo_library':
    case 'gallery':
      return Icons.photo_library_rounded;
    case 'apartment':
    case 'facilities':
      return Icons.apartment_rounded;
    case 'meeting_room':
    case 'classrooms':
      return Icons.meeting_room_rounded;
    case 'science':
    case 'labs':
      return Icons.science_rounded;
    case 'computer':
    case 'tech':
      return Icons.computer_rounded;
    case 'medical_services':
    case 'health':
      return Icons.medical_services_rounded;
    case 'directions_bus':
    case 'transport':
      return Icons.directions_bus_rounded;
    case 'restaurant':
    case 'cafeteria':
      return Icons.restaurant_rounded;
    case 'security':
    case 'shield':
      return Icons.shield_rounded;
    case 'newspaper':
    case 'news':
      return Icons.newspaper_rounded;
    case 'work':
    case 'careers':
      return Icons.work_outline_rounded;
    case 'mail':
    case 'email':
    case 'contact':
      return Icons.mail_outline_rounded;
    case 'check_circle':
      return Icons.check_circle_rounded;
    case 'star':
      return Icons.star_rounded;
    case 'trophy':
    case 'emoji_events':
      return Icons.emoji_events_rounded;
    case 'cake':
    case 'birthday':
      return Icons.cake_rounded;
    case 'campaign':
    case 'announcement':
    case 'announcements':
      return Icons.campaign_rounded;
    default:
      return fallback;
  }
}

class InstituteInfo {
  final String id;
  final String name;
  final String code;
  final String logoUrl;
  final String faviconUrl;
  final String address;
  final String phone;
  final String email;
  final String tagline;
  final String admissionsPhone;
  final String admissionsEmail;
  final String workingHours;
  final Map<String, dynamic> mapConfig;

  const InstituteInfo({
    required this.id,
    required this.name,
    this.code = '',
    this.logoUrl = '',
    this.faviconUrl = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.tagline = 'Learn • Grow • Lead',
    this.admissionsPhone = '',
    this.admissionsEmail = '',
    this.workingHours = '',
    this.mapConfig = const {},
  });

  factory InstituteInfo.fromJson(Map<String, dynamic> json) {
    return InstituteInfo(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      logoUrl: (json['logo_url'] ?? '').toString(),
      faviconUrl: (json['favicon_url'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      tagline: (json['tagline'] ?? 'Learn • Grow • Lead').toString(),
      admissionsPhone: (json['admissions_phone'] ?? json['phone'] ?? '').toString(),
      admissionsEmail: (json['admissions_email'] ?? json['email'] ?? '').toString(),
      workingHours: (json['working_hours'] ?? '').toString(),
      mapConfig: json['map_config'] is Map ? Map<String, dynamic>.from(json['map_config'] as Map) : const {},
    );
  }
}

class InstituteThemeConfig {
  final String templateKey;
  final String primaryColor;
  final String primaryDarkColor;
  final String secondaryColor;
  final String accentColor;
  final String surfaceColor;
  final String mutedBgColor;
  final String headingFont;
  final String bodyFont;
  final String brandName;
  final String tagline;
  final String logoUrl;
  final String faviconUrl;
  final String subpageBannerImageUrl;
  final String heroStyle;
  final String navbarStyle;
  final String footerStyle;
  final int cardRadius;
  final bool darkModeEnabled;
  final bool utilityBarEnabled;
  final String browserTabTitle;
  final String announcementsTicker;
  final String customCssOverrides;
  final Map<String, dynamic> portalLoginLinks;
  final Map<String, dynamic> socialLinks;
  final String workingHours;
  final Map<String, dynamic> mapConfig;
  final Map<String, dynamic> headerLayout;
  final Map<String, dynamic> footerLayout;
  final Map<String, dynamic> layoutConfig;
  final Map<String, dynamic> websiteOptions;
  final String headerCtaLabel;
  final String headerCtaRoute;
  final List<dynamic> footerColumns;
  final Map<String, dynamic> meta;

  const InstituteThemeConfig({
    this.templateKey = 'greenwood_classic',
    this.primaryColor = '#1D63DC',
    this.primaryDarkColor = '#0B3A82',
    this.secondaryColor = '#F59E0B',
    this.accentColor = '#10B981',
    this.surfaceColor = '#FFFFFF',
    this.mutedBgColor = '#F4F7FB',
    this.headingFont = 'Plus Jakarta Sans',
    this.bodyFont = 'Inter',
    this.brandName = '',
    this.tagline = 'Learn • Grow • Lead',
    this.logoUrl = '',
    this.faviconUrl = '',
    this.subpageBannerImageUrl = '/api/v1/public/media-asset/subpage_hero_campus.png',
    this.heroStyle = 'curved_arch',
    this.navbarStyle = 'white_sticky_pill',
    this.footerStyle = 'enterprise_dark_blue',
    this.cardRadius = 14,
    this.darkModeEnabled = false,
    this.utilityBarEnabled = true,
    this.browserTabTitle = '',
    this.announcementsTicker = '',
    this.customCssOverrides = '',
    this.portalLoginLinks = const {
      'login': '/login',
      'label': 'Login',
    },
    this.socialLinks = const {},
    this.workingHours = '',
    this.mapConfig = const {},
    this.headerLayout = const {},
    this.footerLayout = const {},
    this.layoutConfig = const {},
    this.websiteOptions = const {},
    this.headerCtaLabel = 'Apply Now',
    this.headerCtaRoute = '/admissions/apply',
    this.footerColumns = const [],
    this.meta = const {},
  });

  Color get primary => parseWebsiteHexColor(primaryColor, const Color(0xFF1D63DC));
  Color get primaryDark => parseWebsiteHexColor(primaryDarkColor, const Color(0xFF0B3A82));
  Color get secondary => parseWebsiteHexColor(secondaryColor, const Color(0xFFF59E0B));
  Color get accent => parseWebsiteHexColor(accentColor, const Color(0xFF10B981));
  Color get surface => parseWebsiteHexColor(surfaceColor, Colors.white);
  Color get mutedBg => parseWebsiteHexColor(mutedBgColor, const Color(0xFFF4F7FB));

  factory InstituteThemeConfig.fromJson(Map<String, dynamic> json) {
    return InstituteThemeConfig(
      templateKey: (json['template_key'] ?? 'greenwood_classic').toString(),
      primaryColor: (json['primary_color'] ?? '#1D63DC').toString(),
      primaryDarkColor: (json['primary_dark_color'] ?? '#0B3A82').toString(),
      secondaryColor: (json['secondary_color'] ?? '#F59E0B').toString(),
      accentColor: (json['accent_color'] ?? '#10B981').toString(),
      surfaceColor: (json['surface_color'] ?? '#FFFFFF').toString(),
      mutedBgColor: (json['muted_bg_color'] ?? '#F4F7FB').toString(),
      headingFont: (json['font_heading'] ?? json['heading_font'] ?? 'Plus Jakarta Sans').toString(),
      bodyFont: (json['font_body'] ?? json['body_font'] ?? 'Inter').toString(),
      brandName: (json['brand_name'] ?? '').toString(),
      tagline: (json['tagline'] ?? 'Learn • Grow • Lead').toString(),
      logoUrl: (json['logo_url'] ?? '').toString(),
      faviconUrl: (json['favicon_url'] ?? '').toString(),
      subpageBannerImageUrl:
          (json['subpage_banner_image_url'] ?? '/api/v1/public/media-asset/subpage_hero_campus.png').toString(),
      heroStyle: (json['hero_style'] ?? 'curved_arch').toString(),
      navbarStyle: (json['navbar_style'] ?? 'white_sticky_pill').toString(),
      footerStyle: (json['footer_style'] ?? 'enterprise_dark_blue').toString(),
      cardRadius: int.tryParse((json['border_radius_px'] ?? json['card_radius'] ?? 14).toString()) ?? 14,
      darkModeEnabled: json['dark_mode_enabled'] == true,
      utilityBarEnabled: json['utility_bar_enabled'] != false,
      browserTabTitle: (json['browser_tab_title'] ?? '').toString(),
      announcementsTicker: (json['announcements_ticker'] ?? '').toString(),
      customCssOverrides: (json['custom_css_overrides'] ?? '').toString(),
      portalLoginLinks: json['portal_login_links'] is Map
          ? Map<String, dynamic>.from(json['portal_login_links'] as Map)
          : const {'login': '/login', 'label': 'Login'},
      socialLinks: json['social_links'] is Map ? Map<String, dynamic>.from(json['social_links'] as Map) : const {},
      workingHours: (json['working_hours'] ?? '').toString(),
      mapConfig: json['map_config'] is Map ? Map<String, dynamic>.from(json['map_config'] as Map) : const {},
      headerLayout: json['header_layout'] is Map ? Map<String, dynamic>.from(json['header_layout'] as Map) : const {},
      footerLayout: json['footer_layout'] is Map ? Map<String, dynamic>.from(json['footer_layout'] as Map) : const {},
      layoutConfig: json['layout_config'] is Map ? Map<String, dynamic>.from(json['layout_config'] as Map) : const {},
      websiteOptions: json['website_options'] is Map ? Map<String, dynamic>.from(json['website_options'] as Map) : const {},
      headerCtaLabel: (json['header_cta_label'] ?? 'Apply Now').toString(),
      headerCtaRoute: (json['header_cta_route'] ?? '/admissions/apply').toString(),
      footerColumns: json['footer_columns'] is List ? List<dynamic>.from(json['footer_columns'] as List) : const [],
      meta: json['meta'] is Map ? Map<String, dynamic>.from(json['meta'] as Map) : const {},
    );
  }
}

class InstituteCampus {
  final String id;
  final String name;
  final String code;
  final String city;
  final String state;
  final String address;
  final String phone;
  final String email;
  final bool isMain;

  const InstituteCampus({
    required this.id,
    required this.name,
    this.code = '',
    this.city = '',
    this.state = '',
    this.address = '',
    this.phone = '',
    this.email = '',
    this.isMain = false,
  });

  factory InstituteCampus.fromJson(Map<String, dynamic> json) {
    return InstituteCampus(
      id: (json['id'] ?? '').toString(),
      name: (json['name'] ?? '').toString(),
      code: (json['code'] ?? '').toString(),
      city: (json['city'] ?? '').toString(),
      state: (json['state'] ?? '').toString(),
      address: (json['address'] ?? '').toString(),
      phone: (json['phone'] ?? '').toString(),
      email: (json['email'] ?? '').toString(),
      isMain: json['is_main'] == true,
    );
  }
}

class WebsiteNavItem {
  final String id;
  final String menuKey;
  final String? parentId;
  final String label;
  final String routePath;
  final String? iconName;
  final String? badgeText;
  final bool openInNewTab;
  final int sortOrder;
  final List<WebsiteNavItem> children;

  const WebsiteNavItem({
    required this.id,
    this.menuKey = 'header',
    this.parentId,
    required this.label,
    required this.routePath,
    this.iconName,
    this.badgeText,
    this.openInNewTab = false,
    this.sortOrder = 0,
    this.children = const [],
  });

  factory WebsiteNavItem.fromJson(Map<String, dynamic> json, [List<WebsiteNavItem> children = const []]) {
    final rawRoute = (json['target_url'] ?? json['route_path'] ?? '').toString().trim();
    final effectiveRoute = rawRoute.isNotEmpty
        ? rawRoute
        : (children.isNotEmpty ? children.first.routePath : '/');
    return WebsiteNavItem(
      id: (json['id'] ?? '').toString(),
      menuKey: (json['menu_key'] ?? 'header').toString(),
      parentId: json['parent_id']?.toString(),
      label: (json['label'] ?? '').toString(),
      routePath: effectiveRoute,
      iconName: json['icon_name']?.toString(),
      badgeText: json['badge_text']?.toString(),
      openInNewTab: json['open_in_new_tab'] == true,
      sortOrder: int.tryParse((json['sort_order'] ?? 0).toString()) ?? 0,
      children: children,
    );
  }

  static List<WebsiteNavItem> buildTree(List<dynamic> raw) {
    final rows = raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    rows.sort((a, b) => (int.tryParse('${a['sort_order'] ?? 0}') ?? 0).compareTo(int.tryParse('${b['sort_order'] ?? 0}') ?? 0));

    final childrenByParent = <String, List<Map<String, dynamic>>>{};
    final roots = <Map<String, dynamic>>[];

    for (final r in rows) {
      final pid = r['parent_id']?.toString();
      if (pid == null || pid.isEmpty) {
        roots.add(r);
      } else {
        childrenByParent.putIfAbsent(pid, () => []).add(r);
      }
    }

    WebsiteNavItem toNode(Map<String, dynamic> row) {
      final id = (row['id'] ?? '').toString();
      final childMaps = childrenByParent[id] ?? const [];
      return WebsiteNavItem.fromJson(row, childMaps.map(toNode).toList());
    }

    return roots.map(toNode).toList();
  }
}

class WebsitePageSection {
  final String id;
  final String sectionKey;
  final String sectionType;
  final String title;
  final String subtitle;
  final int sortOrder;
  final bool isVisible;
  final Map<String, dynamic> config;
  final Map<String, dynamic> styleConfig;

  const WebsitePageSection({
    required this.id,
    required this.sectionKey,
    required this.sectionType,
    this.title = '',
    this.subtitle = '',
    this.sortOrder = 0,
    this.isVisible = true,
    this.config = const {},
    this.styleConfig = const {},
  });

  factory WebsitePageSection.fromJson(Map<String, dynamic> json) {
    final cfg = json['config'] is Map
        ? Map<String, dynamic>.from(json['config'] as Map)
        : (json['content_json'] is Map ? Map<String, dynamic>.from(json['content_json'] as Map) : const <String, dynamic>{});
    return WebsitePageSection(
      id: (json['id'] ?? '').toString(),
      sectionKey: (json['section_key'] ?? cfg['section_key'] ?? '').toString(),
      sectionType: (json['section_type'] ?? '').toString(),
      title: (json['title'] ?? cfg['title'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? cfg['subtitle'] ?? '').toString(),
      sortOrder: int.tryParse((json['sort_order'] ?? 0).toString()) ?? 0,
      isVisible: json['is_visible'] != false,
      config: cfg,
      styleConfig: json['style_config'] is Map ? Map<String, dynamic>.from(json['style_config'] as Map) : const {},
    );
  }
}

class InstitutePageMeta {
  final String id;
  final String slug;
  final String title;
  final String subtitle;
  final String heroImageUrl;
  final String heroIcon;
  final String eyebrow;
  final String parentGroup;
  final String layoutType;
  final Map<String, dynamic> rightRailConfig;
  final Map<String, dynamic> sidebarConfig;
  final Map<String, dynamic> metadata;
  final List<WebsitePageSection> sections;

  const InstitutePageMeta({
    this.id = '',
    required this.slug,
    this.title = '',
    this.subtitle = '',
    this.heroImageUrl = '',
    this.heroIcon = '',
    this.eyebrow = '',
    this.parentGroup = '',
    this.layoutType = 'standard',
    this.rightRailConfig = const {},
    this.sidebarConfig = const {},
    this.metadata = const {},
    this.sections = const [],
  });

  factory InstitutePageMeta.fromJson(Map<String, dynamic> json, [List<dynamic>? rawSections]) {
    final secs = (rawSections ?? (json['sections'] as List?) ?? const [])
        .whereType<Map>()
        .map((e) => WebsitePageSection.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    return InstitutePageMeta(
      id: (json['id'] ?? '').toString(),
      slug: (json['slug'] ?? '').toString(),
      title: (json['title'] ?? '').toString(),
      subtitle: (json['subtitle'] ?? '').toString(),
      heroImageUrl: (json['hero_image_url'] ?? '').toString(),
      heroIcon: (json['hero_icon'] ?? '').toString(),
      eyebrow: (json['eyebrow'] ?? '').toString(),
      parentGroup: (json['parent_group'] ?? '').toString(),
      layoutType: (json['layout_type'] ?? 'standard').toString(),
      rightRailConfig: json['right_rail_config'] is Map ? Map<String, dynamic>.from(json['right_rail_config'] as Map) : const {},
      sidebarConfig: json['sidebar_config'] is Map ? Map<String, dynamic>.from(json['sidebar_config'] as Map) : const {},
      metadata: json['metadata'] is Map ? Map<String, dynamic>.from(json['metadata'] as Map) : const {},
      sections: secs,
    );
  }
}

class InstituteWebsiteBundle {
  final InstituteInfo institute;
  final InstituteThemeConfig theme;
  final List<InstituteCampus> campuses;
  final List<WebsiteNavItem> navigation;
  final List<WebsiteNavItem> footerNavigation;
  final List<WebsitePageSection> homepageSections;
  final Map<String, dynamic> homepageMeta;
  final Map<String, InstitutePageMeta> pagesMeta;
  final Map<String, dynamic> feeds;
  final Map<String, List<Map<String, dynamic>>> menus;
  final Map<String, dynamic> cmsSettings;
  final String? activeCampusId;

  const InstituteWebsiteBundle({
    required this.institute,
    required this.theme,
    this.campuses = const [],
    this.navigation = const [],
    this.footerNavigation = const [],
    this.homepageSections = const [],
    this.homepageMeta = const {},
    this.pagesMeta = const {},
    this.feeds = const {},
    this.menus = const {},
    this.cmsSettings = const {},
    this.activeCampusId,
  });

  String get displayBrandName => theme.brandName.trim().isNotEmpty ? theme.brandName : institute.name;
  String get displayTagline => theme.tagline.trim().isNotEmpty ? theme.tagline : institute.tagline;
  String get displayLogoUrl => theme.logoUrl.trim().isNotEmpty ? theme.logoUrl : institute.logoUrl;

  Map<String, String> get localizationContext {
    final brand = displayBrandName.trim().isNotEmpty ? displayBrandName.trim() : 'Institute Portal';
    final shortName = institute.code.trim().isNotEmpty ? institute.code.trim() : brand;
    final themeEmail = (theme.meta['contact_email'] ?? '').toString().trim();
    final themePhone = (theme.meta['contact_phone'] ?? '').toString().trim();
    final themeAddr = (theme.meta['address'] ?? theme.meta['contact_address'] ?? '').toString().trim();
    final themeAdmPhone = (theme.meta['admissions_phone'] ?? '').toString().trim();
    final themeAdmEmail = (theme.meta['admissions_email'] ?? '').toString().trim();
    final email = themeEmail.isNotEmpty ? themeEmail : institute.email.trim();
    final phone = themePhone.isNotEmpty ? themePhone : institute.phone.trim();
    final addr = themeAddr.isNotEmpty ? themeAddr : institute.address.trim();
    final siteUrl = (theme.meta['website'] ?? cmsSettings['website'] ?? '').toString().trim();
    return {
      'institute_name': brand,
      'brand_name': brand,
      'school_name': brand,
      'short_name': shortName,
      'institute_short_name': shortName,
      'tagline': displayTagline.trim().isNotEmpty ? displayTagline.trim() : 'Learn · Grow · Lead',
      'address': addr,
      'contact_address': addr,
      'phone': phone,
      'contact_phone': phone,
      'email': email,
      'contact_email': email,
      'admissions_phone': themeAdmPhone.isNotEmpty ? themeAdmPhone : (institute.admissionsPhone.trim().isNotEmpty ? institute.admissionsPhone.trim() : phone),
      'admissions_email': themeAdmEmail.isNotEmpty ? themeAdmEmail : (institute.admissionsEmail.trim().isNotEmpty ? institute.admissionsEmail.trim() : email),
      'website': siteUrl,
      'academic_session': '2026 - 2027',
      'session': '2026 - 2027',
      'year': '${DateTime.now().year}',
    };
  }

  /// Resolves all dynamic CMS template keywords (`{institute_name}`, `{email}`, etc.) cleanly.
  String localizeText(String? raw) => localizeString(raw, localizationContext);

  static String localizeString(String? raw, Map<String, String> ctx) {
    if (raw == null || raw.isEmpty) return '';
    var out = raw;
    if (out.contains('{') || out.toLowerCase().contains('greenwood')) {
      final admEmail = (ctx['admissions_email'] ?? ctx['email'] ?? '').trim();
      final genEmail = (ctx['email'] ?? '').trim();
      final webDom = (ctx['website'] ?? '').trim();
      if (admEmail.isNotEmpty) {
        out = out.replaceAll(RegExp(r'admissions@greenwoodschool\.edu\.in', caseSensitive: false), admEmail);
      }
      if (genEmail.isNotEmpty) {
        out = out.replaceAll(RegExp(r'[A-Za-z0-9._+-]+@greenwoodschool\.edu\.in', caseSensitive: false), genEmail);
      }
      if (webDom.isNotEmpty) {
        out = out.replaceAll(RegExp(r'greenwoodschool\.edu\.in', caseSensitive: false), webDom);
      }
      ctx.forEach((k, v) {
        out = out.replaceAll('{{$k}}', v);
        out = out.replaceAll('{$k}', v);
      });
      final inst = (ctx['institute_name'] ?? '').trim();
      if (inst.isNotEmpty && inst.toLowerCase() != 'greenwood public school') {
        out = out.replaceAll('Greenwood Public School', inst);
        out = out.replaceAll(RegExp(r'\bGreenwood\b'), inst);
      }
    }
    return out;
  }

  static dynamic localizeDynamicJson(dynamic val, Map<String, String> ctx) {
    if (val is String) return localizeString(val, ctx);
    if (val is List) return val.map((e) => localizeDynamicJson(e, ctx)).toList();
    if (val is Map) {
      return val.map((k, v) => MapEntry(k.toString(), localizeDynamicJson(v, ctx)));
    }
    return val;
  }

  String get effectiveTabTitle {
    final seoTitle = localizeText((homepageMeta['seo_title'] ?? '').toString().trim());
    if (seoTitle.isNotEmpty) return seoTitle;
    if (theme.browserTabTitle.trim().isNotEmpty) return localizeText(theme.browserTabTitle.trim());
    if (displayBrandName.trim().isNotEmpty) return displayBrandName.trim();
    return 'Public Portal';
  }

  List<(String, String)> menuLinks(String menuKey, {List<(String, String)> fallback = const []}) {
    final list = menus[menuKey];
    if (list == null || list.isEmpty) return fallback;
    final parsed = <(String, String)>[];
    for (final m in list) {
      final lbl = (m['label'] ?? '').toString().trim();
      final url = (m['target_url'] ?? m['route_path'] ?? '/').toString().trim();
      if (lbl.isNotEmpty) parsed.add((lbl, url.isEmpty ? '/' : url));
    }
    return parsed.isEmpty ? fallback : parsed;
  }

  InstitutePageMeta? pageMetaFor(String slug) {
    final clean = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '').toLowerCase();
    return pagesMeta[clean] ?? pagesMeta['/$clean'];
  }

  List<Map<String, dynamic>> feedList(String key) {
    final raw = feeds[key];
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  factory InstituteWebsiteBundle.fromJson(Map<String, dynamic> json) {
    final inst = InstituteInfo.fromJson(
      json['institute'] is Map ? Map<String, dynamic>.from(json['institute'] as Map) : const {},
    );
    final theme = InstituteThemeConfig.fromJson(
      json['theme'] is Map ? Map<String, dynamic>.from(json['theme'] as Map) : const {},
    );
    final baseForCtx = InstituteWebsiteBundle(institute: inst, theme: theme);
    final lctx = baseForCtx.localizationContext;
    final campuses = (json['campuses'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => InstituteCampus.fromJson(Map<String, dynamic>.from(e)))
        .toList();
    final nav = WebsiteNavItem.buildTree(
      (localizeDynamicJson(json['navigation'] as List? ?? const [], lctx) as List?) ?? const [],
    );
    final footerNav = WebsiteNavItem.buildTree(
      (localizeDynamicJson(json['footer_navigation'] as List? ?? const [], lctx) as List?) ?? const [],
    );
    final rawHp = json['homepage'] is Map ? Map<String, dynamic>.from(json['homepage'] as Map) : const <String, dynamic>{};
    final homepage = (localizeDynamicJson(rawHp, lctx) as Map?)?.cast<String, dynamic>() ?? rawHp;
    final sections = (homepage['sections'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => WebsitePageSection.fromJson(Map<String, dynamic>.from(e)))
        .toList();

    final pagesMetaMap = <String, InstitutePageMeta>{};
    final rawPagesMeta = localizeDynamicJson(json['pages_meta'], lctx);
    if (rawPagesMeta is List) {
      for (final item in rawPagesMeta.whereType<Map>()) {
        final m = Map<String, dynamic>.from(item);
        final meta = InstitutePageMeta.fromJson(m);
        if (meta.slug.isNotEmpty) {
          pagesMetaMap[meta.slug.toLowerCase()] = meta;
        }
      }
    } else if (rawPagesMeta is Map) {
      rawPagesMeta.forEach((k, v) {
        if (v is Map) {
          final m = Map<String, dynamic>.from(v);
          m['slug'] ??= k.toString();
          final meta = InstitutePageMeta.fromJson(m);
          pagesMetaMap[k.toString().toLowerCase()] = meta;
        }
      });
    }

    final parsedMenus = <String, List<Map<String, dynamic>>>{};
    if (json['menus'] is Map) {
      (localizeDynamicJson(json['menus'], lctx) as Map).forEach((k, v) {
        if (v is List) {
          parsedMenus[k.toString()] = v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        }
      });
    }

    final rawFeeds = json['feeds'] is Map ? Map<String, dynamic>.from(json['feeds'] as Map) : const <String, dynamic>{};
    final locFeedsObj = localizeDynamicJson(rawFeeds, lctx);
    final localizedFeeds = locFeedsObj is Map ? Map<String, dynamic>.from(locFeedsObj) : rawFeeds;

    return InstituteWebsiteBundle(
      institute: inst,
      theme: theme,
      campuses: campuses,
      navigation: nav,
      footerNavigation: footerNav,
      homepageSections: sections,
      homepageMeta: homepage,
      pagesMeta: pagesMetaMap,
      feeds: localizedFeeds,
      menus: parsedMenus,
      cmsSettings: json['cms_settings'] is Map ? Map<String, dynamic>.from(json['cms_settings'] as Map) : const {},
      activeCampusId: json['active_campus_id']?.toString(),
    );
  }

  /// Fallback structural navigation if API is temporarily unreachable;
  /// keeps public navigation intact with zero hardcoded brand names.
  static List<WebsiteNavItem> get fallbackStructuralNav => const [
        WebsiteNavItem(id: 'home', label: 'Home', routePath: '/', sortOrder: 1),
        WebsiteNavItem(
          id: 'about',
          label: 'About Us',
          routePath: '/about',
          sortOrder: 2,
          children: [
            WebsiteNavItem(id: 'ab-1', parentId: 'about', label: 'School Overview', routePath: '/about', iconName: 'info'),
            WebsiteNavItem(id: 'ab-2', parentId: 'about', label: "Principal's Message", routePath: '/about/principal-message', iconName: 'person'),
            WebsiteNavItem(id: 'ab-3', parentId: 'about', label: 'Leadership & Management', routePath: '/about/leadership', iconName: 'groups'),
            WebsiteNavItem(id: 'ab-4', parentId: 'about', label: 'Our Journey & History', routePath: '/about/journey', iconName: 'timeline'),
            WebsiteNavItem(id: 'ab-5', parentId: 'about', label: 'Accreditations & Affiliations', routePath: '/about/accreditations', iconName: 'verified'),
            WebsiteNavItem(id: 'ab-6', parentId: 'about', label: 'Policies & Governance', routePath: '/about/policies', iconName: 'policy'),
          ],
        ),
        WebsiteNavItem(
          id: 'academics',
          label: 'Academics',
          routePath: '/academics',
          sortOrder: 3,
          children: [
            WebsiteNavItem(id: 'ac-1', parentId: 'academics', label: 'Academic Overview', routePath: '/academics', iconName: 'school'),
            WebsiteNavItem(id: 'ac-2', parentId: 'academics', label: 'Curriculum & Programmes', routePath: '/academics/programmes', iconName: 'menu_book'),
            WebsiteNavItem(id: 'ac-3', parentId: 'academics', label: 'Grade-wise Learning', routePath: '/academics/grades', iconName: 'grade'),
            WebsiteNavItem(id: 'ac-4', parentId: 'academics', label: 'Assessment & Evaluation', routePath: '/academics/assessment', iconName: 'assessment'),
            WebsiteNavItem(id: 'ac-5', parentId: 'academics', label: 'Academic Calendar', routePath: '/academics/calendar', iconName: 'calendar'),
            WebsiteNavItem(id: 'ac-6', parentId: 'academics', label: 'Teaching & Learning', routePath: '/academics/teaching-learning', iconName: 'psychology'),
            WebsiteNavItem(id: 'ac-7', parentId: 'academics', label: 'Student Support', routePath: '/academics/student-support', iconName: 'support'),
          ],
        ),
        WebsiteNavItem(
          id: 'admissions',
          label: 'Admissions',
          routePath: '/admissions',
          sortOrder: 4,
          children: [
            WebsiteNavItem(id: 'ad-1', parentId: 'admissions', label: 'Admission Overview', routePath: '/admissions', iconName: 'how_to_reg'),
            WebsiteNavItem(id: 'ad-2', parentId: 'admissions', label: 'Admission Process', routePath: '/admissions/process', iconName: 'checklist'),
            WebsiteNavItem(id: 'ad-3', parentId: 'admissions', label: 'Eligibility Criteria', routePath: '/admissions/eligibility', iconName: 'rule'),
            WebsiteNavItem(id: 'ad-4', parentId: 'admissions', label: 'Fee Structure', routePath: '/admissions/fees', iconName: 'payments'),
            WebsiteNavItem(id: 'ad-5', parentId: 'admissions', label: 'Important Dates', routePath: '/admissions/important-dates', iconName: 'schedule'),
            WebsiteNavItem(id: 'ad-6', parentId: 'admissions', label: 'Download Forms', routePath: '/admissions/downloads', iconName: 'download'),
            WebsiteNavItem(id: 'ad-7', parentId: 'admissions', label: 'Admissions FAQs', routePath: '/admissions/faqs', iconName: 'help'),
            WebsiteNavItem(id: 'ad-8', parentId: 'admissions', label: 'Contact Admissions', routePath: '/admissions/contact', iconName: 'contact_phone'),
            WebsiteNavItem(id: 'ad-9', parentId: 'admissions', label: 'Apply Online', routePath: '/admissions/apply', iconName: 'edit_document'),
            WebsiteNavItem(id: 'ad-10', parentId: 'admissions', label: 'Track Application', routePath: '/admissions/track', iconName: 'track_changes'),
          ],
        ),
        WebsiteNavItem(
          id: 'campus-life',
          label: 'Campus Life',
          routePath: '/campus-life',
          sortOrder: 5,
          children: [
            WebsiteNavItem(id: 'cl-1', parentId: 'campus-life', label: 'Campus Life Overview', routePath: '/campus-life', iconName: 'auto_awesome'),
            WebsiteNavItem(id: 'cl-2', parentId: 'campus-life', label: 'Co-curricular Activities', routePath: '/campus-life/co-curricular', iconName: 'psychology'),
            WebsiteNavItem(id: 'cl-3', parentId: 'campus-life', label: 'Sports & Fitness', routePath: '/campus-life/sports', iconName: 'sports'),
            WebsiteNavItem(id: 'cl-4', parentId: 'campus-life', label: 'Clubs & Societies', routePath: '/campus-life/clubs', iconName: 'club'),
            WebsiteNavItem(id: 'cl-5', parentId: 'campus-life', label: 'Arts & Culture', routePath: '/campus-life/arts-culture', iconName: 'palette'),
            WebsiteNavItem(id: 'cl-6', parentId: 'campus-life', label: 'Community Service', routePath: '/campus-life/community-service', iconName: 'volunteer'),
            WebsiteNavItem(id: 'cl-7', parentId: 'campus-life', label: 'Educational Trips', routePath: '/campus-life/trips', iconName: 'explore'),
            WebsiteNavItem(id: 'cl-8', parentId: 'campus-life', label: 'Events & Celebrations', routePath: '/campus-life/events', iconName: 'celebration'),
            WebsiteNavItem(id: 'cl-9', parentId: 'campus-life', label: 'Campus Gallery', routePath: '/campus-life/gallery', iconName: 'photo_library'),
            WebsiteNavItem(id: 'cl-10', parentId: 'campus-life', label: 'Student Life', routePath: '/campus-life/student-life', iconName: 'groups'),
            WebsiteNavItem(id: 'cl-11', parentId: 'campus-life', label: 'Birthday Celebrations', routePath: '/campus-life/birthday', iconName: 'cake'),
          ],
        ),
        WebsiteNavItem(
          id: 'facilities',
          label: 'Facilities',
          routePath: '/facilities',
          sortOrder: 6,
          children: [
            WebsiteNavItem(id: 'fc-1', parentId: 'facilities', label: 'Facilities Overview', routePath: '/facilities', iconName: 'apartment'),
            WebsiteNavItem(id: 'fc-2', parentId: 'facilities', label: 'Classrooms', routePath: '/facilities/classrooms', iconName: 'meeting_room'),
            WebsiteNavItem(id: 'fc-3', parentId: 'facilities', label: 'Laboratories', routePath: '/facilities/laboratories', iconName: 'science'),
            WebsiteNavItem(id: 'fc-4', parentId: 'facilities', label: 'Library', routePath: '/facilities/library', iconName: 'menu_book'),
            WebsiteNavItem(id: 'fc-5', parentId: 'facilities', label: 'Sports Facilities', routePath: '/facilities/sports', iconName: 'sports'),
            WebsiteNavItem(id: 'fc-6', parentId: 'facilities', label: 'Arts & Culture Spaces', routePath: '/facilities/arts-spaces', iconName: 'palette'),
            WebsiteNavItem(id: 'fc-7', parentId: 'facilities', label: 'Technology & ICT', routePath: '/facilities/technology', iconName: 'computer'),
            WebsiteNavItem(id: 'fc-8', parentId: 'facilities', label: 'Health & Safety', routePath: '/facilities/health-safety', iconName: 'medical_services'),
            WebsiteNavItem(id: 'fc-9', parentId: 'facilities', label: 'Transport', routePath: '/facilities/transport', iconName: 'directions_bus'),
            WebsiteNavItem(id: 'fc-10', parentId: 'facilities', label: 'Cafeteria', routePath: '/facilities/cafeteria', iconName: 'restaurant'),
            WebsiteNavItem(id: 'fc-11', parentId: 'facilities', label: 'Campus & Security', routePath: '/facilities/campus-security', iconName: 'security'),
          ],
        ),
        WebsiteNavItem(
          id: 'news',
          label: 'News & Events',
          routePath: '/news-events',
          sortOrder: 7,
          children: [
            WebsiteNavItem(id: 'ne-1', parentId: 'news', label: 'News & Events Hub', routePath: '/news-events', iconName: 'newspaper'),
            WebsiteNavItem(id: 'ne-2', parentId: 'news', label: 'Announcements', routePath: '/news-events/announcements', iconName: 'campaign'),
            WebsiteNavItem(id: 'ne-3', parentId: 'news', label: 'Achievements', routePath: '/news-events/achievements', iconName: 'emoji_events'),
            WebsiteNavItem(id: 'ne-4', parentId: 'news', label: 'Academic Achievements', routePath: '/news-events/achievements/academic', iconName: 'school'),
            WebsiteNavItem(id: 'ne-5', parentId: 'news', label: 'Upcoming Events', routePath: '/campus-life/events', iconName: 'celebration'),
          ],
        ),
        WebsiteNavItem(id: 'contact', label: 'Contact', routePath: '/contact', sortOrder: 8),
      ];
}
