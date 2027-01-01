import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:url_launcher/url_launcher.dart';

import 'package:edu_shamiit_core/providers/permission_provider.dart';
import 'package:edu_shamiit_core/providers/public_website_config.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';

/// Rich, DB-backed studio for customizing Global, Partner, or Institute public websites.
/// Works seamlessly inside both Partner/Platform (`platformMode: true`) and Admin (`platformMode: false`).
class PublicWebsiteStudioWidget extends ConsumerStatefulWidget {
  final bool platformMode;
  final String? initialScopeType;
  final String? initialScopeId;
  final List<Map<String, dynamic>> scopeTargets;
  final VoidCallback? onSaved;
  final VoidCallback? onPreview;

  const PublicWebsiteStudioWidget({
    super.key,
    required this.platformMode,
    this.initialScopeType,
    this.initialScopeId,
    this.scopeTargets = const [],
    this.onSaved,
    this.onPreview,
  });

  @override
  ConsumerState<PublicWebsiteStudioWidget> createState() =>
      _PublicWebsiteStudioWidgetState();
}

class _PublicWebsiteStudioWidgetState
    extends ConsumerState<PublicWebsiteStudioWidget>
    with SingleTickerProviderStateMixin {
  bool _canCreateSite(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canCreate('platform.website.screen.main')
      : rbac.canCreate('website_cms.screen.main');

  bool _canUpdateSite(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canUpdate('platform.website.screen.main')
      : rbac.canUpdate('website_cms.screen.main');

  bool _canDeleteSite(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canDelete('platform.website.screen.main')
      : rbac.canDelete('website_cms.screen.main');
  final _api = ApiService();
  late final TabController _tabCtrl;

  bool _loading = true;
  bool _saving = false;
  bool _uploading = false;
  bool _purgingCache = false;
  String? _error;

  late String _scopeType;
  String? _scopeId;
  bool _hasCustomOverride = false;
  bool _isPublished = true;

  // Brand controllers
  final _brandNameCtrl = TextEditingController();
  final _brandTaglineCtrl = TextEditingController();
  final _logoUrlCtrl = TextEditingController();
  final _faviconUrlCtrl = TextEditingController();
  final _primaryColorCtrl = TextEditingController(text: '#4F46E5');
  final _secondaryColorCtrl = TextEditingController(text: '#6366F1');

  // Visibility flags
  Map<String, bool> _visibility = {
    'hero': true,
    'trusted': true,
    'stats': true,
    'modules': true,
    'benefits': true,
    'testimonials': true,
    'cta': true,
    'careers_nav': true,
    'contact_nav': true,
    'get_started_btn': true,
    'faq': true,
    'help_center': true,
    'user_guides': true,
    'privacy': true,
    'terms': true,
  };

  // Hero controllers & lists
  final _heroBadgeCtrl = TextEditingController();
  final _heroHead1Ctrl = TextEditingController();
  final _heroHeadHiCtrl = TextEditingController();
  final _heroSubtitleCtrl = TextEditingController();
  final _heroPrimaryLblCtrl = TextEditingController();
  final _heroPrimaryRouteCtrl = TextEditingController();
  final _heroSecondaryLblCtrl = TextEditingController();
  final _heroImgCtrl = TextEditingController();
  List<Map<String, dynamic>> _heroHighlights = [];

  // Trusted & Stats
  final _trustedTitleCtrl = TextEditingController();
  final _trustedLogosCtrl = TextEditingController();
  List<Map<String, dynamic>> _statsList = [];

  // Modules & Benefits
  final _modulesTitleCtrl = TextEditingController();
  final _modulesSubtitleCtrl = TextEditingController();
  final _modulesCtaCtrl = TextEditingController();
  List<Map<String, dynamic>> _modulesList = [];

  final _benefitsTitleCtrl = TextEditingController();
  final _benefitsImgCtrl = TextEditingController();
  List<Map<String, dynamic>> _benefitsList = [];

  // Testimonials & CTA
  final _testiTitleCtrl = TextEditingController();
  final _testiSubtitleCtrl = TextEditingController();
  List<Map<String, dynamic>> _testiList = [];

  final _ctaTitleCtrl = TextEditingController();
  final _ctaSubtitleCtrl = TextEditingController();
  final _ctaPrimaryLblCtrl = TextEditingController();
  final _ctaPrimaryRouteCtrl = TextEditingController();
  final _ctaSecondaryLblCtrl = TextEditingController();
  final _ctaSecondaryRouteCtrl = TextEditingController();

  // FAQ, Help Center, User Guides
  final _faqTitleCtrl = TextEditingController();
  final _faqSubtitleCtrl = TextEditingController();
  final _faqIllusCtrl = TextEditingController();
  List<Map<String, dynamic>> _faqItems = [];

  final _helpTitleCtrl = TextEditingController();
  final _helpSubtitleCtrl = TextEditingController();
  final _helpIllusCtrl = TextEditingController();
  List<Map<String, dynamic>> _helpTopics = [];

  final _guidesTitleCtrl = TextEditingController();
  final _guidesSubtitleCtrl = TextEditingController();
  final _guidesIllusCtrl = TextEditingController();
  List<Map<String, dynamic>> _guideArticles = [];

  // Privacy & Terms
  final _privacyTitleCtrl = TextEditingController();
  final _privacySubtitleCtrl = TextEditingController();
  final _privacyUpdatedCtrl = TextEditingController();
  final _privacyIntroCtrl = TextEditingController();
  final _privacyIllusCtrl = TextEditingController();
  List<Map<String, dynamic>> _privacySections = [];

  final _termsTitleCtrl = TextEditingController();
  final _termsSubtitleCtrl = TextEditingController();
  final _termsUpdatedCtrl = TextEditingController();
  final _termsIntroCtrl = TextEditingController();
  final _termsIllusCtrl = TextEditingController();
  List<Map<String, dynamic>> _termsSections = [];

  // Contact, Get Started, Careers
  final _contactTitleCtrl = TextEditingController();
  final _contactSubtitleCtrl = TextEditingController();
  final _contactEmailCtrl = TextEditingController();
  final _contactPhoneCtrl = TextEditingController();
  final _contactAddressCtrl = TextEditingController();
  final _contactHoursCtrl = TextEditingController();
  final _contactLiveChatCtrl = TextEditingController();
  final _contactWhatsappCtrl = TextEditingController();

  final _gsBadgeCtrl = TextEditingController();
  final _gsTitleCtrl = TextEditingController();
  final _gsSubtitleCtrl = TextEditingController();
  final _gsWhyCtrl = TextEditingController();
  final _careersTitleCtrl = TextEditingController();
  final _careersSubtitleCtrl = TextEditingController();

  // Footer & Login
  final _footerDescCtrl = TextEditingController();
  final _footerCopyrightCtrl = TextEditingController();
  final _socialFbCtrl = TextEditingController();
  final _socialIgCtrl = TextEditingController();
  final _socialTwCtrl = TextEditingController();
  final _socialYtCtrl = TextEditingController();

  final _loginTitleCtrl = TextEditingController();
  final _loginSubtitleCtrl = TextEditingController();
  final _loginDescCtrl = TextEditingController();
  final _loginMessageCtrl = TextEditingController();

  static const _colorPalette = [
    '#4F46E5',
    '#059669',
    '#0284C7',
    '#7C3AED',
    '#DC2626',
    '#D97706',
    '#0F172A',
    '#0D9488',
  ];

  static const _visibilityLabels = <String, String>{
    'hero': 'Hero Banner',
    'trusted': 'Trusted Institutions Strip',
    'stats': 'Impact Metrics Bar',
    'modules': 'Modules Showcase',
    'benefits': 'Benefits Section',
    'testimonials': 'Testimonials Section',
    'cta': 'Bottom CTA Banner',
    'careers_nav': 'Careers Navigation Link',
    'contact_nav': 'Contact Us Link',
    'get_started_btn': 'Get Started Button',
    'faq': 'FAQ Page',
    'help_center': 'Help Center Page',
    'user_guides': 'User Guides Page',
    'privacy': 'Privacy Policy Page',
    'terms': 'Terms & Conditions Page',
  };

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 5, vsync: this);
    _scopeType = widget.initialScopeType ??
        (widget.platformMode ? 'partner' : 'institute');
    _scopeId = widget.initialScopeId;
    _loadConfig();
  }

  @override
  void didUpdateWidget(PublicWebsiteStudioWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialScopeType != oldWidget.initialScopeType ||
        widget.initialScopeId != oldWidget.initialScopeId) {
      _scopeType = widget.initialScopeType ?? _scopeType;
      _scopeId = widget.initialScopeId;
      _loadConfig();
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    for (final c in [
      _brandNameCtrl,
      _brandTaglineCtrl,
      _logoUrlCtrl,
      _faviconUrlCtrl,
      _primaryColorCtrl,
      _secondaryColorCtrl,
      _heroBadgeCtrl,
      _heroHead1Ctrl,
      _heroHeadHiCtrl,
      _heroSubtitleCtrl,
      _heroPrimaryLblCtrl,
      _heroPrimaryRouteCtrl,
      _heroSecondaryLblCtrl,
      _heroImgCtrl,
      _trustedTitleCtrl,
      _trustedLogosCtrl,
      _modulesTitleCtrl,
      _modulesSubtitleCtrl,
      _modulesCtaCtrl,
      _benefitsTitleCtrl,
      _benefitsImgCtrl,
      _testiTitleCtrl,
      _testiSubtitleCtrl,
      _ctaTitleCtrl,
      _ctaSubtitleCtrl,
      _ctaPrimaryLblCtrl,
      _ctaPrimaryRouteCtrl,
      _ctaSecondaryLblCtrl,
      _ctaSecondaryRouteCtrl,
      _faqTitleCtrl,
      _faqSubtitleCtrl,
      _faqIllusCtrl,
      _helpTitleCtrl,
      _helpSubtitleCtrl,
      _helpIllusCtrl,
      _guidesTitleCtrl,
      _guidesSubtitleCtrl,
      _guidesIllusCtrl,
      _privacyTitleCtrl,
      _privacySubtitleCtrl,
      _privacyUpdatedCtrl,
      _privacyIntroCtrl,
      _privacyIllusCtrl,
      _termsTitleCtrl,
      _termsSubtitleCtrl,
      _termsUpdatedCtrl,
      _termsIntroCtrl,
      _termsIllusCtrl,
      _contactTitleCtrl,
      _contactSubtitleCtrl,
      _contactEmailCtrl,
      _contactPhoneCtrl,
      _contactAddressCtrl,
      _contactHoursCtrl,
      _contactLiveChatCtrl,
      _contactWhatsappCtrl,
      _gsBadgeCtrl,
      _gsTitleCtrl,
      _gsSubtitleCtrl,
      _gsWhyCtrl,
      _careersTitleCtrl,
      _careersSubtitleCtrl,
      _footerDescCtrl,
      _footerCopyrightCtrl,
      _socialFbCtrl,
      _socialIgCtrl,
      _socialTwCtrl,
      _socialYtCtrl,
      _loginTitleCtrl,
      _loginSubtitleCtrl,
      _loginDescCtrl,
      _loginMessageCtrl,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Map<String, String> _scopeQuery() {
    final q = <String, String>{};
    if (widget.platformMode) {
      q['scope_type'] = _scopeType;
      if (_scopeId != null && _scopeId!.isNotEmpty) {
        q['scope_id'] = _scopeId!;
      }
    } else if (_scopeType == 'institute' &&
        _scopeId != null &&
        _scopeId!.isNotEmpty) {
      q['institute_id'] = _scopeId!;
    }
    return q;
  }

  Future<void> _loadConfig() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final path = widget.platformMode
          ? '/platform/website/config'
          : '/admin/system-config/public-website';
      final res = await _api.get(path, query: _scopeQuery());
      final raw = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : <String, dynamic>{};
      final cfg = PublicWebsiteConfig.fromJson(raw);
      _applyConfigToForm(cfg);
      if (mounted) {
        setState(() {
          _loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _applyConfigToForm(PublicWebsiteConfig cfg) {
    _hasCustomOverride = cfg.hasCustomOverride;
    _isPublished = cfg.isPublished;
    _brandNameCtrl.text = cfg.brandName;
    _brandTaglineCtrl.text = cfg.brandTagline;
    _logoUrlCtrl.text = cfg.logoUrl ?? '';
    _faviconUrlCtrl.text = cfg.faviconUrl ?? '';
    _primaryColorCtrl.text = cfg.primaryColor;
    _secondaryColorCtrl.text = cfg.secondaryColor;

    final nextVis = Map<String, bool>.from(_visibility);
    cfg.sectionVisibility.forEach((k, v) => nextVis[k] = v);
    _visibility = nextVis;

    _heroBadgeCtrl.text = cfg.hero['badge']?.toString() ?? '';
    _heroHead1Ctrl.text = cfg.hero['headline_line1']?.toString() ?? '';
    _heroHeadHiCtrl.text = cfg.hero['headline_highlight']?.toString() ?? '';
    _heroSubtitleCtrl.text = cfg.hero['subtitle']?.toString() ?? '';
    _heroPrimaryLblCtrl.text = cfg.hero['primary_cta_label']?.toString() ?? '';
    _heroPrimaryRouteCtrl.text =
        cfg.hero['primary_cta_route']?.toString() ?? '/contact';
    _heroSecondaryLblCtrl.text =
        cfg.hero['secondary_cta_label']?.toString() ?? '';
    _heroImgCtrl.text = cfg.hero['image_url']?.toString() ?? '';
    _heroHighlights = _cloneList(cfg.hero['highlights']);

    _trustedTitleCtrl.text = cfg.trusted['title']?.toString() ?? '';
    final rawLogos = cfg.trusted['logos'];
    if (rawLogos is List) {
      _trustedLogosCtrl.text = rawLogos.map((e) => e.toString()).join('\n');
    } else {
      _trustedLogosCtrl.text = '';
    }

    _statsList = cfg.stats.map((e) => Map<String, dynamic>.from(e)).toList();

    _modulesTitleCtrl.text = cfg.modules['title']?.toString() ?? '';
    _modulesSubtitleCtrl.text = cfg.modules['subtitle']?.toString() ?? '';
    _modulesCtaCtrl.text = cfg.modules['cta_label']?.toString() ?? '';
    _modulesList = _cloneList(cfg.modules['items']);

    _benefitsTitleCtrl.text = cfg.benefits['title']?.toString() ?? '';
    _benefitsImgCtrl.text = cfg.benefits['image_url']?.toString() ?? '';
    _benefitsList = _cloneList(cfg.benefits['items']);

    _testiTitleCtrl.text = cfg.testimonials['title']?.toString() ?? '';
    _testiSubtitleCtrl.text = cfg.testimonials['subtitle']?.toString() ?? '';
    _testiList = _cloneList(cfg.testimonials['items']);

    _ctaTitleCtrl.text = cfg.cta['title']?.toString() ?? '';
    _ctaSubtitleCtrl.text = cfg.cta['subtitle']?.toString() ?? '';
    _ctaPrimaryLblCtrl.text = cfg.cta['primary_label']?.toString() ?? '';
    _ctaPrimaryRouteCtrl.text = cfg.cta['primary_route']?.toString() ?? '/contact';
    _ctaSecondaryLblCtrl.text = cfg.cta['secondary_label']?.toString() ?? '';
    _ctaSecondaryRouteCtrl.text =
        cfg.cta['secondary_route']?.toString() ?? '/get-started';

    _faqTitleCtrl.text = cfg.faq['title']?.toString() ?? '';
    _faqSubtitleCtrl.text = cfg.faq['subtitle']?.toString() ?? '';
    _faqIllusCtrl.text = cfg.faq['illustration_url']?.toString() ?? '';
    _faqItems = _cloneList(cfg.faq['items']);

    _helpTitleCtrl.text = cfg.helpCenter['title']?.toString() ?? '';
    _helpSubtitleCtrl.text = cfg.helpCenter['subtitle']?.toString() ?? '';
    _helpIllusCtrl.text = cfg.helpCenter['illustration_url']?.toString() ?? '';
    _helpTopics = _cloneList(cfg.helpCenter['topics']);

    _guidesTitleCtrl.text = cfg.userGuides['title']?.toString() ?? '';
    _guidesSubtitleCtrl.text = cfg.userGuides['subtitle']?.toString() ?? '';
    _guidesIllusCtrl.text = cfg.userGuides['illustration_url']?.toString() ?? '';
    _guideArticles = _cloneList(cfg.userGuides['articles']);

    _privacyTitleCtrl.text = cfg.privacy['title']?.toString() ?? '';
    _privacySubtitleCtrl.text = cfg.privacy['subtitle']?.toString() ?? '';
    _privacyUpdatedCtrl.text = cfg.privacy['last_updated']?.toString() ?? '';
    _privacyIntroCtrl.text = cfg.privacy['intro']?.toString() ?? '';
    _privacyIllusCtrl.text = cfg.privacy['illustration_url']?.toString() ?? '';
    _privacySections = _cloneList(cfg.privacy['sections']);

    _termsTitleCtrl.text = cfg.terms['title']?.toString() ?? '';
    _termsSubtitleCtrl.text = cfg.terms['subtitle']?.toString() ?? '';
    _termsUpdatedCtrl.text = cfg.terms['last_updated']?.toString() ?? '';
    _termsIntroCtrl.text = cfg.terms['intro']?.toString() ?? '';
    _termsIllusCtrl.text = cfg.terms['illustration_url']?.toString() ?? '';
    _termsSections = _cloneList(cfg.terms['sections']);

    _contactTitleCtrl.text = cfg.contact['hero_title']?.toString() ??
        cfg.contact['title']?.toString() ??
        '';
    _contactSubtitleCtrl.text = cfg.contact['hero_subtitle']?.toString() ??
        cfg.contact['subtitle']?.toString() ??
        '';
    _contactEmailCtrl.text = cfg.contact['email']?.toString() ?? '';
    _contactPhoneCtrl.text = cfg.contact['phone']?.toString() ?? '';
    _contactAddressCtrl.text = cfg.contact['address']?.toString() ?? '';
    _contactHoursCtrl.text = cfg.contact['hours']?.toString() ??
        cfg.contact['support_hours']?.toString() ??
        '';
    _contactLiveChatCtrl.text = cfg.contact['live_chat_info']?.toString() ?? '';
    _contactWhatsappCtrl.text = cfg.contact['whatsapp_number']?.toString() ?? '';

    _gsBadgeCtrl.text = cfg.getStarted['badge']?.toString() ?? '';
    _gsTitleCtrl.text = cfg.getStarted['title']?.toString() ?? '';
    _gsSubtitleCtrl.text = cfg.getStarted['subtitle']?.toString() ?? '';
    _gsWhyCtrl.text = cfg.getStarted['why_title']?.toString() ?? '';

    _careersTitleCtrl.text = cfg.careers['title']?.toString() ?? '';
    _careersSubtitleCtrl.text = cfg.careers['subtitle']?.toString() ?? '';

    _footerDescCtrl.text = cfg.footer['description']?.toString() ?? '';
    _footerCopyrightCtrl.text = cfg.footer['copyright']?.toString() ?? '';
    final social = cfg.footer['social'] is Map
        ? Map<String, dynamic>.from(cfg.footer['social'])
        : <String, dynamic>{};
    _socialFbCtrl.text = social['facebook']?.toString() ?? '';
    _socialIgCtrl.text = social['instagram']?.toString() ?? '';
    _socialTwCtrl.text = social['twitter']?.toString() ?? '';
    _socialYtCtrl.text = social['youtube']?.toString() ?? '';

    _loginTitleCtrl.text = cfg.login['login_title']?.toString() ?? '';
    _loginSubtitleCtrl.text = cfg.login['login_subtitle']?.toString() ?? '';
    _loginDescCtrl.text = cfg.login['login_desc']?.toString() ?? '';
    _loginMessageCtrl.text = cfg.login['login_message']?.toString() ?? '';
  }

  List<Map<String, dynamic>> _cloneList(dynamic src) {
    if (src is! List) return [];
    return src.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Map<String, dynamic> _buildPayload() {
    final trustedLogos = _trustedLogosCtrl.text
        .split('\n')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();

    return {
      'brand_name': _brandNameCtrl.text.trim(),
      'brand_tagline': _brandTaglineCtrl.text.trim(),
      'logo_url': _logoUrlCtrl.text.trim(),
      'favicon_url': _faviconUrlCtrl.text.trim(),
      'primary_color': _primaryColorCtrl.text.trim().isNotEmpty
          ? _primaryColorCtrl.text.trim()
          : '#4F46E5',
      'secondary_color': _secondaryColorCtrl.text.trim().isNotEmpty
          ? _secondaryColorCtrl.text.trim()
          : '#6366F1',
      'is_published': _isPublished,
      'section_visibility': _visibility,
      'hero_config': {
        'badge': _heroBadgeCtrl.text.trim(),
        'headline_line1': _heroHead1Ctrl.text.trim(),
        'headline_highlight': _heroHeadHiCtrl.text.trim(),
        'subtitle': _heroSubtitleCtrl.text.trim(),
        'primary_cta_label': _heroPrimaryLblCtrl.text.trim(),
        'primary_cta_route': _heroPrimaryRouteCtrl.text.trim(),
        'secondary_cta_label': _heroSecondaryLblCtrl.text.trim(),
        'secondary_cta_section': 'features',
        'image_url': _heroImgCtrl.text.trim(),
        'highlights': _heroHighlights,
      },
      'trusted_config': {
        'title': _trustedTitleCtrl.text.trim(),
        'logos': trustedLogos,
      },
      'stats_config': _statsList,
      'modules_config': {
        'title': _modulesTitleCtrl.text.trim(),
        'subtitle': _modulesSubtitleCtrl.text.trim(),
        'cta_label': _modulesCtaCtrl.text.trim(),
        'items': _modulesList,
      },
      'benefits_config': {
        'title': _benefitsTitleCtrl.text.trim(),
        'image_url': _benefitsImgCtrl.text.trim(),
        'items': _benefitsList,
      },
      'testimonials_config': {
        'title': _testiTitleCtrl.text.trim(),
        'subtitle': _testiSubtitleCtrl.text.trim(),
        'items': _testiList,
      },
      'cta_config': {
        'title': _ctaTitleCtrl.text.trim(),
        'subtitle': _ctaSubtitleCtrl.text.trim(),
        'primary_label': _ctaPrimaryLblCtrl.text.trim(),
        'primary_route': _ctaPrimaryRouteCtrl.text.trim(),
        'secondary_label': _ctaSecondaryLblCtrl.text.trim(),
        'secondary_route': _ctaSecondaryRouteCtrl.text.trim(),
      },
      'faq_config': {
        'title': _faqTitleCtrl.text.trim(),
        'subtitle': _faqSubtitleCtrl.text.trim(),
        'illustration_url': _faqIllusCtrl.text.trim(),
        'items': _faqItems,
      },
      'help_center_config': {
        'title': _helpTitleCtrl.text.trim(),
        'subtitle': _helpSubtitleCtrl.text.trim(),
        'illustration_url': _helpIllusCtrl.text.trim(),
        'topics': _helpTopics,
      },
      'user_guides_config': {
        'title': _guidesTitleCtrl.text.trim(),
        'subtitle': _guidesSubtitleCtrl.text.trim(),
        'illustration_url': _guidesIllusCtrl.text.trim(),
        'articles': _guideArticles,
      },
      'privacy_config': {
        'title': _privacyTitleCtrl.text.trim(),
        'subtitle': _privacySubtitleCtrl.text.trim(),
        'last_updated': _privacyUpdatedCtrl.text.trim(),
        'intro': _privacyIntroCtrl.text.trim(),
        'illustration_url': _privacyIllusCtrl.text.trim(),
        'sections': _privacySections,
      },
      'terms_config': {
        'title': _termsTitleCtrl.text.trim(),
        'subtitle': _termsSubtitleCtrl.text.trim(),
        'last_updated': _termsUpdatedCtrl.text.trim(),
        'intro': _termsIntroCtrl.text.trim(),
        'illustration_url': _termsIllusCtrl.text.trim(),
        'sections': _termsSections,
      },
      'contact_config': {
        'title': _contactTitleCtrl.text.trim(),
        'hero_title': _contactTitleCtrl.text.trim(),
        'subtitle': _contactSubtitleCtrl.text.trim(),
        'hero_subtitle': _contactSubtitleCtrl.text.trim(),
        'email': _contactEmailCtrl.text.trim(),
        'phone': _contactPhoneCtrl.text.trim(),
        'address': _contactAddressCtrl.text.trim(),
        'hours': _contactHoursCtrl.text.trim(),
        'support_hours': _contactHoursCtrl.text.trim(),
        'live_chat_info': _contactLiveChatCtrl.text.trim(),
        'whatsapp_number': _contactWhatsappCtrl.text.trim(),
      },
      'get_started_config': {
        'badge': _gsBadgeCtrl.text.trim(),
        'title': _gsTitleCtrl.text.trim(),
        'subtitle': _gsSubtitleCtrl.text.trim(),
        'why_title': _gsWhyCtrl.text.trim(),
      },
      'careers_config': {
        'title': _careersTitleCtrl.text.trim(),
        'subtitle': _careersSubtitleCtrl.text.trim(),
      },
      'footer_config': {
        'description': _footerDescCtrl.text.trim(),
        'copyright': _footerCopyrightCtrl.text.trim(),
        'social': {
          'facebook': _socialFbCtrl.text.trim(),
          'instagram': _socialIgCtrl.text.trim(),
          'twitter': _socialTwCtrl.text.trim(),
          'youtube': _socialYtCtrl.text.trim(),
        },
      },
      'login_config': {
        'login_title': _loginTitleCtrl.text.trim(),
        'login_subtitle': _loginSubtitleCtrl.text.trim(),
        'login_desc': _loginDescCtrl.text.trim(),
        'login_message': _loginMessageCtrl.text.trim(),
      },
    };
  }

  String _buildEndpointWithScope(String basePath) {
    final q = _scopeQuery();
    if (q.isEmpty) return basePath;
    final qs = q.entries
        .map((e) =>
            '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
        .join('&');
    return '$basePath?$qs';
  }

  Future<void> _saveConfig() async {
    setState(() => _saving = true);
    try {
      final base = widget.platformMode
          ? '/platform/website/config'
          : '/admin/system-config/public-website';
      final res = await _api.put(_buildEndpointWithScope(base), _buildPayload());
      final raw = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : <String, dynamic>{};
      if (raw.isNotEmpty) {
        _applyConfigToForm(PublicWebsiteConfig.fromJson(raw));
      }
      widget.onSaved?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Public website changes saved & published to DB!'),
            backgroundColor: Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _purgePublicCache() async {
    if (_purgingCache) return;
    setState(() => _purgingCache = true);
    try {
      final base = widget.platformMode
          ? '/platform/website/cache/purge'
          : '/admin/system-config/public-website/cache/purge';
      final res = await _api.post(_buildEndpointWithScope(base), {
        'purge_cloudflare': true,
        'warm_cache': true,
      });
      final d = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : <String, dynamic>{};
      final diskCleared = d['disk_snapshots_cleared'] ?? 0;
      final redisCleared = d['redis_keys_cleared'] ?? 0;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Public cache cleared ($diskCleared snapshots, $redisCleared Redis keys). Visitors & bots see live DB updates immediately!',
            ),
            backgroundColor: const Color(0xFF059669),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Clear cache failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _purgingCache = false);
    }
  }

  Future<void> _resetToDefaults() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Reset Public Website to Defaults?'),
        content: const Text(
          'This removes custom overrides for the selected portal and restores inherited global defaults.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFDC2626),
              foregroundColor: Colors.white,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Reset Overrides'),
          ),
        ],
      ),
    );
    if (confirm != true) return;

    setState(() => _saving = true);
    try {
      final q = _scopeQuery();
      final qs = q.isEmpty
          ? ''
          : '?${q.entries.map((e) => '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}').join('&')}';
      final path = widget.platformMode
          ? '/platform/website/reset$qs'
          : '/admin/system-config/public-website/reset$qs';
      final res = await _api.post(path, {});
      final raw = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : <String, dynamic>{};
      _applyConfigToForm(PublicWebsiteConfig.fromJson(raw));
      widget.onSaved?.call();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Restored default public website configuration.'),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Reset failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _uploadAsset(
      String assetType, TextEditingController targetCtrl) async {
    final picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return;
    final file = picked.files.first;
    final bytes = file.bytes;
    if (bytes == null) return;

    setState(() => _uploading = true);
    try {
      final q = _scopeQuery();
      final qs = <String, String>{
        ...q,
        if (widget.platformMode) 'asset_type': assetType else 'file_type': assetType,
      };
      final queryStr = qs.entries
          .map((e) =>
              '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final endpoint = widget.platformMode
          ? '/platform/website/upload?$queryStr'
          : '/admin/system-config/upload?$queryStr';
      final res = await _api.multipartPostBytes(
        endpoint,
        bytes,
        file.name.isNotEmpty ? file.name : '$assetType.png',
        'file',
        timeout: const Duration(seconds: 60),
      );
      final data = res['data'] is Map
          ? Map<String, dynamic>.from(res['data'])
          : <String, dynamic>{};
      final url = data['url']?.toString() ?? '';
      if (url.isNotEmpty) {
        setState(() {
          targetCtrl.text = url;
        });
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Uploaded $assetType image successfully.')),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _openPreview() async {
    if (widget.onPreview != null) {
      widget.onPreview!();
      return;
    }
    final uri = Uri.parse('/');
    await launchUrl(uri, mode: LaunchMode.platformDefault);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor =
        isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final accent = PublicWebsiteConfig.parseColor(
        _primaryColorCtrl.text, const Color(0xFF4F46E5));

    if (_loading) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(48),
          child: CircularProgressIndicator(),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Color(0xFFEF4444), size: 42),
              const SizedBox(height: 12),
              Text(
                'Unable to load Public Website configuration',
                style: GoogleFonts.outfit(
                    fontSize: 16, fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 6),
              Text(_error!, textAlign: TextAlign.center),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _loadConfig,
                icon: const Icon(Icons.refresh),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final hasBoundedH = constraints.hasBoundedHeight &&
            constraints.maxHeight.isFinite;
        final tabBarView = TabBarView(
          controller: _tabCtrl,
          children: [
            _buildBrandAndVisibilityTab(cardColor, borderColor, accent),
            _buildLandingSectionsTab(cardColor, borderColor, accent),
            _buildFaqHelpGuidesTab(cardColor, borderColor, accent),
            _buildLegalContactTab(cardColor, borderColor, accent),
            _buildFooterLoginTab(cardColor, borderColor, accent),
          ],
        );

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: hasBoundedH ? MainAxisSize.max : MainAxisSize.min,
          children: [
        // Top Header & Scope Bar
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: borderColor),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 12,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.public_rounded, color: accent, size: 22),
                      const SizedBox(width: 8),
                      Text(
                        'Public Website & Branding CMS',
                        style: GoogleFonts.outfit(
                            fontSize: 18, fontWeight: FontWeight.bold),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                          color: (_hasCustomOverride
                                  ? const Color(0xFF10B981)
                                  : const Color(0xFF6366F1))
                              .withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Text(
                          _hasCustomOverride
                              ? 'Custom Portal Active'
                              : 'Using Global Defaults',
                          style: GoogleFonts.dmSans(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: _hasCustomOverride
                                ? const Color(0xFF059669)
                                : const Color(0xFF4F46E5),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Every headline, page, visibility toggle, illustration, color & link comes live from DB for your visitors.',
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: theme.textTheme.bodySmall?.color
                          ?.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  if (widget.scopeTargets.isNotEmpty)
                    SizedBox(
                      width: 260,
                      child: AppSearchableDropdown<String>(
                        label: 'Target Portal',
                        hint: 'Select Portal Scope',
                        value: '$_scopeType:${_scopeId ?? ''}',
                        items: widget.scopeTargets
                            .map((t) =>
                                '${t['scope_type'] ?? 'partner'}:${t['scope_id'] ?? ''}')
                            .toList(),
                        itemLabel: (key) {
                          final match = widget.scopeTargets.firstWhere(
                            (t) =>
                                '${t['scope_type'] ?? 'partner'}:${t['scope_id'] ?? ''}' ==
                                key,
                            orElse: () => const {},
                          );
                          return match['label']?.toString() ?? 'Portal Website';
                        },
                        onChanged: (val) {
                          if (val == null) return;
                          final idx = val.indexOf(':');
                          final nextType =
                              idx > 0 ? val.substring(0, idx) : 'partner';
                          final nextId =
                              idx >= 0 ? val.substring(idx + 1) : '';
                          setState(() {
                            _scopeType = nextType;
                            _scopeId = nextId.isEmpty ? null : nextId;
                          });
                          _loadConfig();
                        },
                      ),
                    ),
                  OutlinedButton.icon(
                    onPressed: _openPreview,
                    icon: const Icon(Icons.open_in_new, size: 16),
                    label: const Text('Preview Public Site'),
                  ),
                  if (_canUpdateSite(UnifiedRbacAccessor.watch(ref)))
                    OutlinedButton.icon(
                      onPressed:
                          (_saving || _purgingCache) ? null : _purgePublicCache,
                      icon: _purgingCache
                          ? const SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.cleaning_services_rounded,
                              size: 16),
                      label:
                          Text(_purgingCache ? 'Clearing...' : 'Clear Cache'),
                    ),
                  if (_scopeType != 'global' &&
                      _canUpdateSite(UnifiedRbacAccessor.watch(ref)))
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _resetToDefaults,
                      icon: const Icon(Icons.restore_rounded, size: 16),
                      label: const Text('Reset Default'),
                    ),
                  if (_canUpdateSite(UnifiedRbacAccessor.watch(ref)))
                    ElevatedButton.icon(
                      onPressed: (_saving || _uploading) ? null : _saveConfig,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 12),
                      ),
                      icon: _saving
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  strokeWidth: 2, color: Colors.white),
                            )
                          : const Icon(Icons.save_rounded, size: 18),
                      label: Text(_saving ? 'Saving...' : 'Save & Publish'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Editor Section Tabs
        Container(
          decoration: BoxDecoration(
            color: cardColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderColor),
          ),
          child: TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            labelColor: accent,
            indicatorColor: accent,
            tabs: const [
              Tab(
                  icon: Icon(Icons.palette_outlined, size: 18),
                  text: 'Brand & Visibility'),
              Tab(
                  icon: Icon(Icons.web_outlined, size: 18),
                  text: 'Landing Sections'),
              Tab(
                  icon: Icon(Icons.help_outline_rounded, size: 18),
                  text: 'FAQ, Help & Guides'),
              Tab(
                  icon: Icon(Icons.gavel_outlined, size: 18),
                  text: 'Legal & Contact'),
              Tab(
                  icon: Icon(Icons.view_stream_outlined, size: 18),
                  text: 'Footer & Login'),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (hasBoundedH)
          Expanded(child: tabBarView)
        else
          SizedBox(height: 760, child: tabBarView),
      ],
    );
      },
    );
  }

  Widget _sectionCard({
    required Color cardColor,
    required Color borderColor,
    required String title,
    String? subtitle,
    Widget? trailing,
    required List<Widget> children,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title,
                        style: GoogleFonts.outfit(
                            fontSize: 16, fontWeight: FontWeight.bold)),
                    if (subtitle != null && subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(subtitle,
                          style: GoogleFonts.dmSans(
                              fontSize: 12, color: Colors.grey)),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing,
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label, {
    int maxLines = 1,
    String? hint,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        controller: ctrl,
        maxLines: maxLines,
        decoration: InputDecoration(
          labelText: label,
          hintText: hint,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
          isDense: true,
        ),
      ),
    );
  }

  Widget _imageField(
    String label,
    String assetType,
    TextEditingController ctrl,
    Color accent,
  ) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: TextField(
              controller: ctrl,
              decoration: InputDecoration(
                labelText: label,
                hintText: 'https://... or upload image',
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                isDense: true,
              ),
            ),
          ),
          if (_canUpdateSite(UnifiedRbacAccessor.watch(ref))) ...[
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: _uploading ? null : () => _uploadAsset(assetType, ctrl),
              style: ElevatedButton.styleFrom(
                backgroundColor: accent.withValues(alpha: 0.12),
                foregroundColor: accent,
                elevation: 0,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
              ),
              icon: const Icon(Icons.upload_rounded, size: 18),
              label: const Text('Upload'),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildBrandAndVisibilityTab(
      Color cardColor, Color borderColor, Color accent) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Identity & Theme Colors',
            subtitle:
                'Brand name, tagline, logo, favicon, and theme colors shown on all public pages and navbar.',
            trailing: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Published',
                    style: GoogleFonts.dmSans(
                        fontSize: 12, fontWeight: FontWeight.w600)),
                const SizedBox(width: 6),
                Switch(
                  value: _isPublished,
                  onChanged: (v) => setState(() => _isPublished = v),
                ),
              ],
            ),
            children: [
              LayoutBuilder(builder: (ctx, c) {
                final wide = c.maxWidth >= 700;
                final f1 = _field(_brandNameCtrl, 'Portal / Brand Name',
                    hint: 'e.g. Acme Learning Cloud');
                final f2 = _field(_brandTaglineCtrl, 'Brand Tagline',
                    hint: 'e.g. Smart Management. Better Education.');
                if (!wide) return Column(children: [f1, f2]);
                return Row(children: [
                  Expanded(child: f1),
                  const SizedBox(width: 12),
                  Expanded(child: f2),
                ]);
              }),
              _imageField('Brand Logo URL', 'logo', _logoUrlCtrl, accent),
              _imageField('Browser Favicon URL', 'favicon', _faviconUrlCtrl, accent),
              LayoutBuilder(builder: (ctx, c) {
                final wide = c.maxWidth >= 700;
                final p1 = _field(_primaryColorCtrl, 'Primary Hex Color',
                    hint: '#4F46E5');
                final p2 = _field(_secondaryColorCtrl, 'Secondary Hex Color',
                    hint: '#6366F1');
                if (!wide) return Column(children: [p1, p2]);
                return Row(children: [
                  Expanded(child: p1),
                  const SizedBox(width: 12),
                  Expanded(child: p2),
                ]);
              }),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: _colorPalette.map((hex) {
                  final color = PublicWebsiteConfig.parseColor(hex, accent);
                  final selected =
                      _primaryColorCtrl.text.trim().toUpperCase() == hex;
                  return InkWell(
                    onTap: () => setState(() => _primaryColorCtrl.text = hex),
                    child: Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                        color: color,
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: selected ? Colors.black : Colors.white,
                          width: selected ? 2.5 : 1.5,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Public Page & Section Visibility',
            subtitle:
                'Control which landing page sections and navigation links visitors can see.',
            children: [
              LayoutBuilder(builder: (ctx, c) {
                final cols = c.maxWidth >= 900 ? 3 : (c.maxWidth >= 560 ? 2 : 1);
                final keys = _visibilityLabels.keys.toList();
                return GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: cols,
                    childAspectRatio: 4.5,
                    crossAxisSpacing: 10,
                    mainAxisSpacing: 8,
                  ),
                  itemCount: keys.length,
                  itemBuilder: (_, idx) {
                    final k = keys[idx];
                    final val = _visibility[k] ?? true;
                    return Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: borderColor),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              _visibilityLabels[k]!,
                              style: GoogleFonts.dmSans(
                                  fontSize: 12, fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Switch(
                            value: val,
                            onChanged: (nv) =>
                                setState(() => _visibility[k] = nv),
                          ),
                        ],
                      ),
                    );
                  },
                );
              }),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLandingSectionsTab(
      Color cardColor, Color borderColor, Color accent) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Hero Banner',
            subtitle: 'Use \$name anywhere to dynamically insert Brand Name.',
            children: [
              _field(_heroBadgeCtrl, 'Top Badge Text'),
              Row(children: [
                Expanded(child: _field(_heroHead1Ctrl, 'Headline Line 1')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_heroHeadHiCtrl, 'Headline Accent Line')),
              ]),
              _field(_heroSubtitleCtrl, 'Hero Subtitle', maxLines: 3),
              Row(children: [
                Expanded(
                    child: _field(_heroPrimaryLblCtrl, 'Primary Button Label')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_heroPrimaryRouteCtrl, 'Primary Button Route')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_heroSecondaryLblCtrl, 'Secondary Button Label')),
              ]),
              _imageField(
                  'Hero Illustration / Image URL', 'hero', _heroImgCtrl, accent),
              _buildListEditorCard(
                title: 'Hero Highlights',
                items: _heroHighlights,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'subtitle',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Highlight' : 'Edit Highlight',
                  fields: const [
                    {'key': 'title', 'label': 'Title'},
                    {'key': 'subtitle', 'label': 'Subtitle'},
                    {'key': 'icon', 'label': 'Icon (verified_user, thumb_up, support_agent)'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _heroHighlights.add(m);
                    } else {
                      _heroHighlights[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _heroHighlights.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Trusted Strip & Key Metrics',
            children: [
              _field(_trustedTitleCtrl, 'Trusted Section Heading'),
              _field(_trustedLogosCtrl, 'Partner / Institution Names (one per line)',
                  maxLines: 4),
              _buildListEditorCard(
                title: 'Statistics Strip',
                items: _statsList,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'value',
                secondaryField: 'label',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Stat' : 'Edit Stat',
                  fields: const [
                    {'key': 'value', 'label': 'Metric Value (e.g. 500+)'},
                    {'key': 'label', 'label': 'Label (e.g. Institutions)'},
                    {'key': 'icon', 'label': 'Icon (apartment, school, groups, analytics)'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _statsList.add(m);
                    } else {
                      _statsList[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _statsList.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Modules Showcase & Benefits',
            children: [
              _field(_modulesTitleCtrl, 'Modules Heading'),
              _field(_modulesSubtitleCtrl, 'Modules Subtitle', maxLines: 2),
              _field(_modulesCtaCtrl, 'Modules CTA Label'),
              _buildListEditorCard(
                title: 'Module Cards',
                items: _modulesList,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'description',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Module Card' : 'Edit Module Card',
                  fields: const [
                    {'key': 'title', 'label': 'Module Title'},
                    {'key': 'description', 'label': 'Description', 'lines': '3'},
                    {'key': 'icon', 'label': 'Icon (people, how_to_reg, assignment, receipt_long, directions_bus, local_library)'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _modulesList.add(m);
                    } else {
                      _modulesList[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _modulesList.removeAt(idx)),
              ),
              const SizedBox(height: 16),
              _field(_benefitsTitleCtrl, 'Benefits Heading'),
              _imageField(
                  'Benefits Illustration URL', 'benefits', _benefitsImgCtrl, accent),
              _buildListEditorCard(
                title: 'Benefit Points',
                items: _benefitsList,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'description',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Benefit' : 'Edit Benefit',
                  fields: const [
                    {'key': 'title', 'label': 'Benefit Title'},
                    {'key': 'description', 'label': 'Description', 'lines': '2'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _benefitsList.add(m);
                    } else {
                      _benefitsList[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _benefitsList.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Testimonials & Bottom Call-to-Action',
            children: [
              _field(_testiTitleCtrl, 'Testimonials Heading'),
              _field(_testiSubtitleCtrl, 'Testimonials Subtitle'),
              _buildListEditorCard(
                title: 'Customer Testimonials',
                items: _testiList,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'name',
                secondaryField: 'role',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Testimonial' : 'Edit Testimonial',
                  fields: const [
                    {'key': 'name', 'label': 'Author Name'},
                    {'key': 'role', 'label': 'Role / Institution'},
                    {'key': 'quote', 'label': 'Quote', 'lines': '3'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _testiList.add(m);
                    } else {
                      _testiList[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _testiList.removeAt(idx)),
              ),
              const SizedBox(height: 16),
              _field(_ctaTitleCtrl, 'CTA Banner Title'),
              _field(_ctaSubtitleCtrl, 'CTA Banner Subtitle', maxLines: 2),
              Row(children: [
                Expanded(child: _field(_ctaPrimaryLblCtrl, 'Primary CTA Label')),
                const SizedBox(width: 12),
                Expanded(child: _field(_ctaPrimaryRouteCtrl, 'Primary CTA Route')),
              ]),
              Row(children: [
                Expanded(
                    child: _field(_ctaSecondaryLblCtrl, 'Secondary CTA Label')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_ctaSecondaryRouteCtrl, 'Secondary CTA Route')),
              ]),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFaqHelpGuidesTab(
      Color cardColor, Color borderColor, Color accent) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'FAQ Page',
            children: [
              _field(_faqTitleCtrl, 'FAQ Title'),
              _field(_faqSubtitleCtrl, 'FAQ Subtitle', maxLines: 2),
              _imageField('FAQ Illustration URL', 'faq', _faqIllusCtrl, accent),
              _buildListEditorCard(
                title: 'FAQ Questions & Answers',
                items: _faqItems,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'question',
                secondaryField: 'category',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add FAQ' : 'Edit FAQ',
                  fields: const [
                    {'key': 'category', 'label': 'Category (Getting Started, Account & Security, Features & Modules, Billing & Payments)'},
                    {'key': 'question', 'label': 'Question'},
                    {'key': 'answer', 'label': 'Answer', 'lines': '4'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _faqItems.add(m);
                    } else {
                      _faqItems[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _faqItems.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Help Center Page',
            children: [
              _field(_helpTitleCtrl, 'Help Center Title'),
              _field(_helpSubtitleCtrl, 'Help Center Subtitle', maxLines: 2),
              _imageField('Help Center Illustration URL', 'help_center',
                  _helpIllusCtrl, accent),
              _buildListEditorCard(
                title: 'Help Topics',
                items: _helpTopics,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'summary',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Topic' : 'Edit Topic',
                  fields: const [
                    {'key': 'title', 'label': 'Topic Title'},
                    {'key': 'summary', 'label': 'Summary', 'lines': '2'},
                    {'key': 'category', 'label': 'Target Category'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _helpTopics.add(m);
                    } else {
                      _helpTopics[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _helpTopics.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'User Guides Page',
            children: [
              _field(_guidesTitleCtrl, 'User Guides Title'),
              _field(_guidesSubtitleCtrl, 'User Guides Subtitle', maxLines: 2),
              _imageField('User Guides Illustration URL', 'user_guides',
                  _guidesIllusCtrl, accent),
              _buildListEditorCard(
                title: 'Guide Articles',
                items: _guideArticles,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'category',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Guide Article' : 'Edit Guide Article',
                  fields: const [
                    {'key': 'id', 'label': 'Slug / ID'},
                    {'key': 'category', 'label': 'Category'},
                    {'key': 'title', 'label': 'Title'},
                    {'key': 'readTime', 'label': 'Read Time (e.g. 4 min read)'},
                    {'key': 'summary', 'label': 'Summary', 'lines': '2'},
                    {'key': 'content', 'label': 'Markdown Content', 'lines': '6'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _guideArticles.add(m);
                    } else {
                      _guideArticles[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _guideArticles.removeAt(idx)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildLegalContactTab(
      Color cardColor, Color borderColor, Color accent) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Privacy Policy Page',
            children: [
              Row(children: [
                Expanded(child: _field(_privacyTitleCtrl, 'Page Title')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_privacyUpdatedCtrl, 'Last Updated Label')),
              ]),
              _field(_privacySubtitleCtrl, 'Page Subtitle'),
              _field(_privacyIntroCtrl, 'Introduction Paragraph', maxLines: 3),
              _imageField('Privacy Illustration URL', 'privacy',
                  _privacyIllusCtrl, accent),
              _buildListEditorCard(
                title: 'Policy Clauses',
                items: _privacySections,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'content',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Privacy Clause' : 'Edit Privacy Clause',
                  fields: const [
                    {'key': 'title', 'label': 'Clause Heading'},
                    {'key': 'content', 'label': 'Clause Body', 'lines': '4'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _privacySections.add(m);
                    } else {
                      _privacySections[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) =>
                    setState(() => _privacySections.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Terms & Conditions Page',
            children: [
              Row(children: [
                Expanded(child: _field(_termsTitleCtrl, 'Page Title')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_termsUpdatedCtrl, 'Last Updated Label')),
              ]),
              _field(_termsSubtitleCtrl, 'Page Subtitle'),
              _field(_termsIntroCtrl, 'Introduction Paragraph', maxLines: 3),
              _imageField(
                  'Terms Illustration URL', 'terms', _termsIllusCtrl, accent),
              _buildListEditorCard(
                title: 'Terms Clauses',
                items: _termsSections,
                accent: accent,
                borderColor: borderColor,
                primaryField: 'title',
                secondaryField: 'content',
                onAddOrEdit: (existing, idx) => _editMapDialog(
                  title: existing == null ? 'Add Terms Clause' : 'Edit Terms Clause',
                  fields: const [
                    {'key': 'title', 'label': 'Clause Heading'},
                    {'key': 'content', 'label': 'Clause Body', 'lines': '4'},
                  ],
                  initial: existing,
                  onSave: (m) => setState(() {
                    if (idx == null) {
                      _termsSections.add(m);
                    } else {
                      _termsSections[idx] = m;
                    }
                  }),
                ),
                onDelete: (idx) => setState(() => _termsSections.removeAt(idx)),
              ),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Contact Desk, Get Started & Careers',
            children: [
              _field(_contactTitleCtrl, 'Contact Hero Heading'),
              _field(_contactSubtitleCtrl, 'Contact Hero Subtitle', maxLines: 2),
              Row(children: [
                Expanded(child: _field(_contactEmailCtrl, 'Support Email')),
                const SizedBox(width: 12),
                Expanded(child: _field(_contactPhoneCtrl, 'Support Phone')),
              ]),
              Row(children: [
                Expanded(child: _field(_contactHoursCtrl, 'Support Hours')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_contactWhatsappCtrl, 'WhatsApp Number')),
              ]),
              _field(_contactAddressCtrl, 'Office / Campus Address', maxLines: 2),
              _field(_contactLiveChatCtrl, 'Live Chat Info Label'),
              const Divider(height: 28),
              Row(children: [
                Expanded(child: _field(_gsBadgeCtrl, 'Get Started Badge')),
                const SizedBox(width: 12),
                Expanded(child: _field(_gsTitleCtrl, 'Get Started Headline')),
              ]),
              _field(_gsSubtitleCtrl, 'Get Started Subtitle', maxLines: 2),
              _field(_gsWhyCtrl, 'Get Started Highlights Title'),
              Row(children: [
                Expanded(child: _field(_careersTitleCtrl, 'Careers Page Title')),
                const SizedBox(width: 12),
                Expanded(
                    child: _field(_careersSubtitleCtrl, 'Careers Subtitle')),
              ]),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFooterLoginTab(
      Color cardColor, Color borderColor, Color accent) {
    return SingleChildScrollView(
      child: Column(
        children: [
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Public Footer & Social Links',
            children: [
              _field(_footerDescCtrl, 'Footer About Description', maxLines: 3),
              _field(_footerCopyrightCtrl, 'Footer Copyright Notice',
                  hint: '© 2026 \$name. All rights reserved.'),
              Row(children: [
                Expanded(child: _field(_socialFbCtrl, 'Facebook URL')),
                const SizedBox(width: 12),
                Expanded(child: _field(_socialIgCtrl, 'Instagram URL')),
              ]),
              Row(children: [
                Expanded(child: _field(_socialTwCtrl, 'X / Twitter URL')),
                const SizedBox(width: 12),
                Expanded(child: _field(_socialYtCtrl, 'YouTube URL')),
              ]),
            ],
          ),
          _sectionCard(
            cardColor: cardColor,
            borderColor: borderColor,
            title: 'Login Screen Personalization',
            subtitle:
                'Synced automatically to federated_partners branding so your Login page stays aligned with your public portal.',
            children: [
              _field(_loginTitleCtrl, 'Login Left Banner Title'),
              _field(_loginSubtitleCtrl, 'Login Subtitle'),
              _field(_loginDescCtrl, 'Login Description', maxLines: 3),
              _field(_loginMessageCtrl, 'Notice / Welcome Banner Message',
                  maxLines: 2),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildListEditorCard({
    required String title,
    required List<Map<String, dynamic>> items,
    required Color accent,
    required Color borderColor,
    required String primaryField,
    required String secondaryField,
    required void Function(Map<String, dynamic>? existing, int? index) onAddOrEdit,
    required void Function(int index) onDelete,
  }) {
    return Container(
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('$title (${items.length})',
                  style: GoogleFonts.outfit(
                      fontSize: 13, fontWeight: FontWeight.bold)),
              if (_canCreateSite(UnifiedRbacAccessor.read(ref)) ||
                  _canUpdateSite(UnifiedRbacAccessor.read(ref)))
                TextButton.icon(
                  onPressed: () => onAddOrEdit(null, null),
                  icon: Icon(Icons.add_circle_outline, size: 16, color: accent),
                  label: Text('Add Item', style: TextStyle(color: accent)),
                ),
            ],
          ),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text('No items added yet.',
                  style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
            )
          else
            ...items.asMap().entries.map((entry) {
              final idx = entry.key;
              final m = entry.value;
              final rbac = UnifiedRbacAccessor.read(ref);
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(m[primaryField]?.toString() ?? 'Item ${idx + 1}',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                subtitle: Text(m[secondaryField]?.toString() ?? '',
                    maxLines: 1, overflow: TextOverflow.ellipsis),
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_canUpdateSite(rbac))
                      IconButton(
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => onAddOrEdit(m, idx),
                      ),
                    if (_canDeleteSite(rbac))
                      IconButton(
                        icon: const Icon(Icons.delete_outline,
                            size: 18, color: Color(0xFFEF4444)),
                        onPressed: () => onDelete(idx),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Future<void> _editMapDialog({
    required String title,
    required List<Map<String, String>> fields,
    Map<String, dynamic>? initial,
    required void Function(Map<String, dynamic> updated) onSave,
  }) async {
    final ctrls = <String, TextEditingController>{};
    for (final f in fields) {
      final key = f['key']!;
      ctrls[key] =
          TextEditingController(text: initial?[key]?.toString() ?? '');
    }

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: fields.map((f) {
                final key = f['key']!;
                final lines = int.tryParse(f['lines'] ?? '1') ?? 1;
                return Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: TextField(
                    controller: ctrls[key],
                    maxLines: lines,
                    decoration: InputDecoration(
                      labelText: f['label'],
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                );
              }).toList(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Apply'),
          ),
        ],
      ),
    );

    if (saved == true) {
      final out = Map<String, dynamic>.from(initial ?? {});
      for (final f in fields) {
        final key = f['key']!;
        out[key] = ctrls[key]!.text.trim();
      }
      onSave(out);
    }
    for (final c in ctrls.values) {
      c.dispose();
    }
  }
}
