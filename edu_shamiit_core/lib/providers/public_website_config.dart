import 'package:flutter/material.dart';

/// Full DB-backed Public Website configuration for a Global, Partner, or Institute portal.
/// Mirrors `public.public_website_configs` and `fn_get_public_website_config`.
class PublicWebsiteConfig {
  final String scopeType;
  final String? scopeId;
  final bool hasCustomOverride;
  final bool isPublished;
  final String brandName;
  final String brandTagline;
  final String? logoUrl;
  final String? faviconUrl;
  final String primaryColor;
  final String secondaryColor;
  final Map<String, bool> sectionVisibility;
  final Map<String, dynamic> hero;
  final Map<String, dynamic> trusted;
  final List<Map<String, dynamic>> stats;
  final Map<String, dynamic> modules;
  final Map<String, dynamic> benefits;
  final Map<String, dynamic> testimonials;
  final Map<String, dynamic> cta;
  final Map<String, dynamic> faq;
  final Map<String, dynamic> helpCenter;
  final Map<String, dynamic> userGuides;
  final Map<String, dynamic> privacy;
  final Map<String, dynamic> terms;
  final Map<String, dynamic> contact;
  final Map<String, dynamic> getStarted;
  final Map<String, dynamic> careers;
  final Map<String, dynamic> footer;
  final Map<String, dynamic> login;

  const PublicWebsiteConfig({
    this.scopeType = 'global',
    this.scopeId,
    this.hasCustomOverride = false,
    this.isPublished = true,
    this.brandName = 'EduSHAMIIT',
    this.brandTagline = 'Smart Management. Better Education.',
    this.logoUrl,
    this.faviconUrl,
    this.primaryColor = '#4F46E5',
    this.secondaryColor = '#6366F1',
    this.sectionVisibility = const {},
    this.hero = const {},
    this.trusted = const {},
    this.stats = const [],
    this.modules = const {},
    this.benefits = const {},
    this.testimonials = const {},
    this.cta = const {},
    this.faq = const {},
    this.helpCenter = const {},
    this.userGuides = const {},
    this.privacy = const {},
    this.terms = const {},
    this.contact = const {},
    this.getStarted = const {},
    this.careers = const {},
    this.footer = const {},
    this.login = const {},
  });

  static Map<String, dynamic> _asMap(dynamic v) =>
      v is Map ? Map<String, dynamic>.from(v) : <String, dynamic>{};

  static List<Map<String, dynamic>> _asMapList(dynamic v) {
    if (v is! List) return <Map<String, dynamic>>[];
    return v.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  static Color parseColor(String? hex, Color fallback) {
    final s = (hex ?? '').trim().replaceFirst('#', '');
    if (s.length == 6) {
      final n = int.tryParse('FF$s', radix: 16);
      if (n != null) return Color(n);
    } else if (s.length == 8) {
      final n = int.tryParse(s, radix: 16);
      if (n != null) return Color(n);
    }
    return fallback;
  }

  Color get primaryColorValue => parseColor(primaryColor, const Color(0xFF4F46E5));
  Color get secondaryColorValue => parseColor(secondaryColor, const Color(0xFF6366F1));
  String get tagline => brandTagline;

  bool isSectionVisible(String key, {bool defaultValue = true}) {
    final val = sectionVisibility[key];
    return val ?? defaultValue;
  }

  String resolvePlaceholders(String input, {String? nameOverride, String? emailOverride}) {
    final name = (nameOverride != null && nameOverride.trim().isNotEmpty)
        ? nameOverride.trim()
        : brandName;
    final email = (emailOverride != null && emailOverride.trim().isNotEmpty)
        ? emailOverride.trim()
        : (contact['email']?.toString().trim().isNotEmpty == true
            ? contact['email'].toString().trim()
            : 'support@shamiit.com');
    return input.replaceAll(r'$name', name).replaceAll(r'$email', email);
  }

  factory PublicWebsiteConfig.fromJson(Map<String, dynamic> json) {
    final rawVis = _asMap(json['section_visibility']);
    final vis = <String, bool>{};
    rawVis.forEach((k, v) {
      if (v is bool) {
        vis[k] = v;
      } else if (v != null) {
        vis[k] = '$v'.toLowerCase() == 'true';
      }
    });

    return PublicWebsiteConfig(
      scopeType: json['scope_type']?.toString() ?? 'global',
      scopeId: json['scope_id']?.toString(),
      hasCustomOverride: json['has_custom_override'] == true,
      isPublished: json['is_published'] != false,
      brandName: json['brand_name']?.toString().trim().isNotEmpty == true
          ? json['brand_name'].toString().trim()
          : 'EduSHAMIIT',
      brandTagline: json['brand_tagline']?.toString().trim().isNotEmpty == true
          ? json['brand_tagline'].toString().trim()
          : 'Smart Management. Better Education.',
      logoUrl: json['logo_url']?.toString(),
      faviconUrl: json['favicon_url']?.toString(),
      primaryColor: json['primary_color']?.toString().trim().isNotEmpty == true
          ? json['primary_color'].toString().trim()
          : '#4F46E5',
      secondaryColor: json['secondary_color']?.toString().trim().isNotEmpty == true
          ? json['secondary_color'].toString().trim()
          : '#6366F1',
      sectionVisibility: vis,
      hero: _asMap(json['hero_config']),
      trusted: _asMap(json['trusted_config']),
      stats: _asMapList(json['stats_config']),
      modules: _asMap(json['modules_config']),
      benefits: _asMap(json['benefits_config']),
      testimonials: _asMap(json['testimonials_config']),
      cta: _asMap(json['cta_config']),
      faq: _asMap(json['faq_config']),
      helpCenter: _asMap(json['help_center_config']),
      userGuides: _asMap(json['user_guides_config']),
      privacy: _asMap(json['privacy_config']),
      terms: _asMap(json['terms_config']),
      contact: _asMap(json['contact_config']),
      getStarted: _asMap(json['get_started_config']),
      careers: _asMap(json['careers_config']),
      footer: _asMap(json['footer_config']),
      login: _asMap(json['login_config']),
    );
  }

  Map<String, dynamic> toJson() => {
        'brand_name': brandName,
        'brand_tagline': brandTagline,
        'logo_url': logoUrl,
        'favicon_url': faviconUrl,
        'primary_color': primaryColor,
        'secondary_color': secondaryColor,
        'section_visibility': sectionVisibility,
        'hero_config': hero,
        'trusted_config': trusted,
        'stats_config': stats,
        'modules_config': modules,
        'benefits_config': benefits,
        'testimonials_config': testimonials,
        'cta_config': cta,
        'faq_config': faq,
        'help_center_config': helpCenter,
        'user_guides_config': userGuides,
        'privacy_config': privacy,
        'terms_config': terms,
        'contact_config': contact,
        'get_started_config': getStarted,
        'careers_config': careers,
        'footer_config': footer,
        'login_config': login,
        'is_published': isPublished,
      };
}
