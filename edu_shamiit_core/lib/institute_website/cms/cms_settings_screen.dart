import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../institute_website_provider.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 12 — Enterprise 8-Tab Website CMS Settings (`/admin/website/settings`).
class WebsiteCmsSettingsScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const WebsiteCmsSettingsScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<WebsiteCmsSettingsScreen> createState() => _WebsiteCmsSettingsScreenState();
}

class _WebsiteCmsSettingsScreenState extends ConsumerState<WebsiteCmsSettingsScreen> {
  int _activeTab = 0;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  String? _campusScopeId; // null => Entire Institute
  List<Map<String, dynamic>> _campuses = [];
  List<Map<String, dynamic>> _rolePerms = [];
  List<Map<String, dynamic>> _auditLogs = [];
  List<Map<String, dynamic>> _configVersions = [];

  // General
  final _brandTitleCtrl = TextEditingController();
  final _taglineCtrl = TextEditingController();
  final _academicSessionCtrl = TextEditingController(text: '2026-27');
  String _siteLang = 'en';
  String _timezone = 'Asia/Kolkata';
  bool _maintenanceMode = false;
  bool _allowSiteSearch = true;
  bool _multiLanguage = false;
  bool _cookieConsent = true;
  bool _accessibilityTools = true;

  // Contact & Social
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _fbCtrl = TextEditingController();
  final _igCtrl = TextEditingController();
  final _ytCtrl = TextEditingController();
  final _liCtrl = TextEditingController();
  final _xCtrl = TextEditingController();

  // Content Display & Default SEO
  int _itemsPerPage = 10;
  bool _showAuthor = true;
  bool _showPublishedDate = true;
  bool _enableSharing = true;
  bool _enableComments = false;
  final _defaultSeoTitleCtrl = TextEditingController();
  final _defaultSeoDescCtrl = TextEditingController();
  final _defaultKeywordsCtrl = TextEditingController();
  final _fallbackImgCtrl = TextEditingController();

  // Integrations (secrets masked server-side)
  final _ga4IdCtrl = TextEditingController();
  bool _ga4Enabled = false;
  final _gscPropCtrl = TextEditingController();
  bool _gscEnabled = false;
  final _recaptchaKeyCtrl = TextEditingController();
  bool _recaptchaEnabled = false;
  final _smtpFromCtrl = TextEditingController();
  bool _smtpEnabled = false;
  bool _mapsEnabled = true;

  // Notifications
  final Map<String, bool> _notifs = {
    'new_enquiry_email': true,
    'new_enquiry_inapp': true,
    'form_submission_email': true,
    'content_approval_alert': true,
    'content_rejection_alert': true,
    'content_publish_alert': true,
    'event_registration_alert': true,
    'media_upload_alert': false,
    'system_alert': true,
  };

  // Workflows
  bool _pageApprovalReq = false;
  bool _contentApprovalReq = false;
  bool _mediaApprovalReq = false;
  bool _autoAssignEnq = true;
  String _defaultReviewerRole = 'approver';

  // Security & Sandbox
  bool _cmsTwoFactor = true;
  bool _restrictByIp = false;
  int _sessionTimeout = 60;
  String _passwordPolicy = 'strong';
  final _headMetaCtrl = TextEditingController();
  final _footerNoteCtrl = TextEditingController();

  String _auditSearch = '';

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 7);
    _load();
  }

  @override
  void dispose() {
    _brandTitleCtrl.dispose();
    _taglineCtrl.dispose();
    _academicSessionCtrl.dispose();
    _phoneCtrl.dispose();
    _emailCtrl.dispose();
    _addressCtrl.dispose();
    _fbCtrl.dispose();
    _igCtrl.dispose();
    _ytCtrl.dispose();
    _liCtrl.dispose();
    _xCtrl.dispose();
    _defaultSeoTitleCtrl.dispose();
    _defaultSeoDescCtrl.dispose();
    _defaultKeywordsCtrl.dispose();
    _fallbackImgCtrl.dispose();
    _ga4IdCtrl.dispose();
    _gscPropCtrl.dispose();
    _recaptchaKeyCtrl.dispose();
    _smtpFromCtrl.dispose();
    _headMetaCtrl.dispose();
    _footerNoteCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.getSettings(campusId: _campusScopeId),
        repo.fetchCampuses(),
        repo.listAuditLogs(search: _auditSearch),
        repo.listConfigVersions(),
      ]);
      final data = res[0] as Map<String, dynamic>;
      _campuses = res[1] as List<Map<String, dynamic>>;
      _auditLogs = res[2] as List<Map<String, dynamic>>;
      _configVersions = res[3] as List<Map<String, dynamic>>;
      _hydrate(data);
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _hydrate(Map<String, dynamic> data) {
    final s = (data['settings'] as Map?)?.cast<String, dynamic>() ?? {};
    final gen = (s['general_settings'] as Map?) ?? {};
    final cs = (s['contact_social_settings'] as Map?) ?? {};
    final disp = (s['content_display_settings'] as Map?) ?? {};
    final seo = (s['default_seo_settings'] as Map?) ?? {};
    final integ = (s['integrations_config'] as Map?) ?? {};
    final notif = (s['notification_preferences'] as Map?) ?? {};
    final wf = (s['workflow_settings'] as Map?) ?? {};
    final sec = (s['security_settings'] as Map?) ?? {};
    final ccs = (s['custom_code_sandbox'] as Map?) ?? {};

    _brandTitleCtrl.text = (data['brand_title'] ?? '').toString();
    _taglineCtrl.text = (data['tagline'] ?? '').toString();
    _academicSessionCtrl.text = (gen['academic_session'] ?? '2026-27').toString();
    _siteLang = (gen['site_language'] ?? 'en').toString();
    _timezone = (gen['timezone'] ?? 'Asia/Kolkata').toString();
    _maintenanceMode = gen['maintenance_mode'] == true;
    _allowSiteSearch = gen['allow_site_search'] != false;
    _multiLanguage = gen['multi_language'] == true;
    _cookieConsent = gen['cookie_consent'] != false;
    _accessibilityTools = gen['accessibility_tools'] != false;

    _phoneCtrl.text = (cs['phone'] ?? '').toString();
    _emailCtrl.text = (cs['email'] ?? '').toString();
    _addressCtrl.text = (cs['address'] ?? '').toString();
    final socials = (cs['social_links'] as List? ?? const []).whereType<Map>().toList();
    String findSoc(String plat) => socials.where((x) => (x['platform'] ?? '').toString().toLowerCase() == plat).map((x) => (x['url'] ?? '').toString()).firstOrNull ?? '';
    _fbCtrl.text = findSoc('facebook');
    _igCtrl.text = findSoc('instagram');
    _ytCtrl.text = findSoc('youtube');
    _liCtrl.text = findSoc('linkedin');
    _xCtrl.text = findSoc('x');

    _itemsPerPage = (disp['items_per_page'] as num?)?.toInt() ?? 10;
    _showAuthor = disp['show_author'] != false;
    _showPublishedDate = disp['show_published_date'] != false;
    _enableSharing = disp['enable_sharing'] != false;
    _enableComments = disp['enable_comments'] == true;
    _fallbackImgCtrl.text = (disp['default_fallback_image'] ?? '').toString();

    _defaultSeoTitleCtrl.text = (seo['meta_title'] ?? '').toString();
    _defaultSeoDescCtrl.text = (seo['meta_description'] ?? '').toString();
    _defaultKeywordsCtrl.text = (seo['keywords'] is List) ? (seo['keywords'] as List).join(', ') : '';

    _ga4Enabled = integ['ga4']?['enabled'] == true;
    _ga4IdCtrl.text = (integ['ga4']?['measurement_id'] ?? '').toString();
    _gscEnabled = integ['search_console']?['enabled'] == true;
    _gscPropCtrl.text = (integ['search_console']?['property_url'] ?? '').toString();
    _recaptchaEnabled = integ['recaptcha']?['enabled'] == true;
    _recaptchaKeyCtrl.text = (integ['recaptcha']?['site_key'] ?? '').toString();
    _smtpEnabled = integ['smtp']?['enabled'] == true;
    _smtpFromCtrl.text = (integ['smtp']?['from_email'] ?? '').toString();
    _mapsEnabled = integ['google_maps']?['enabled'] != false;

    for (final k in _notifs.keys.toList()) {
      if (notif.containsKey(k)) _notifs[k] = notif[k] == true;
    }

    _pageApprovalReq = wf['page_approval_required'] == true;
    _contentApprovalReq = wf['content_approval_required'] == true;
    _mediaApprovalReq = wf['media_approval_required'] == true;
    _autoAssignEnq = wf['auto_assign_enquiries'] != false;
    _defaultReviewerRole = (wf['default_reviewer_role'] ?? 'approver').toString();

    _cmsTwoFactor = sec['enable_two_factor_cms'] != false;
    _restrictByIp = sec['restrict_by_ip'] == true;
    _sessionTimeout = (sec['session_timeout_minutes'] as num?)?.toInt() ?? 60;
    _passwordPolicy = (sec['password_policy'] ?? 'strong').toString();
    _headMetaCtrl.text = (ccs['head_meta'] ?? '').toString();
    _footerNoteCtrl.text = (ccs['footer_note'] ?? '').toString();

    _rolePerms = (data['role_permissions'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
  }

  Map<String, dynamic> _buildPayload() {
    final socials = <Map<String, String>>[
      if (_fbCtrl.text.trim().isNotEmpty) {'platform': 'facebook', 'url': _fbCtrl.text.trim()},
      if (_igCtrl.text.trim().isNotEmpty) {'platform': 'instagram', 'url': _igCtrl.text.trim()},
      if (_ytCtrl.text.trim().isNotEmpty) {'platform': 'youtube', 'url': _ytCtrl.text.trim()},
      if (_liCtrl.text.trim().isNotEmpty) {'platform': 'linkedin', 'url': _liCtrl.text.trim()},
      if (_xCtrl.text.trim().isNotEmpty) {'platform': 'x', 'url': _xCtrl.text.trim()},
    ];
    return {
      'campus_id': _campusScopeId,
      'brand_title': _brandTitleCtrl.text.trim(),
      'tagline': _taglineCtrl.text.trim(),
      'general_settings': {
        'site_language': _siteLang,
        'timezone': _timezone,
        'academic_session': _academicSessionCtrl.text.trim(),
        'maintenance_mode': _maintenanceMode,
        'allow_site_search': _allowSiteSearch,
        'multi_language': _multiLanguage,
        'cookie_consent': _cookieConsent,
        'accessibility_tools': _accessibilityTools,
      },
      'contact_social_settings': {
        'phone': _phoneCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'social_links': socials,
      },
      'content_display_settings': {
        'items_per_page': _itemsPerPage,
        'show_author': _showAuthor,
        'show_published_date': _showPublishedDate,
        'enable_sharing': _enableSharing,
        'enable_comments': _enableComments,
        'default_fallback_image': _fallbackImgCtrl.text.trim(),
      },
      'default_seo_settings': {
        'meta_title': _defaultSeoTitleCtrl.text.trim(),
        'meta_description': _defaultSeoDescCtrl.text.trim(),
        'keywords': _defaultKeywordsCtrl.text.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList(),
      },
      'integrations_config': {
        'ga4': {'enabled': _ga4Enabled, 'measurement_id': _ga4IdCtrl.text.trim(), 'status': _ga4Enabled && _ga4IdCtrl.text.isNotEmpty ? 'connected' : 'not_configured'},
        'search_console': {'enabled': _gscEnabled, 'property_url': _gscPropCtrl.text.trim(), 'status': _gscEnabled ? 'connected' : 'not_configured'},
        'recaptcha': {'enabled': _recaptchaEnabled, 'site_key': _recaptchaKeyCtrl.text.trim(), 'status': _recaptchaEnabled ? 'connected' : 'not_configured'},
        'smtp': {'enabled': _smtpEnabled, 'from_email': _smtpFromCtrl.text.trim(), 'status': _smtpEnabled ? 'configured' : 'not_configured'},
        'google_maps': {'enabled': _mapsEnabled, 'status': _mapsEnabled ? 'connected' : 'disabled'},
      },
      'notification_preferences': _notifs,
      'workflow_settings': {
        'page_approval_required': _pageApprovalReq,
        'content_approval_required': _contentApprovalReq,
        'media_approval_required': _mediaApprovalReq,
        'auto_assign_enquiries': _autoAssignEnq,
        'default_reviewer_role': _defaultReviewerRole,
      },
      'security_settings': {
        'enable_two_factor_cms': _cmsTwoFactor,
        'restrict_by_ip': _restrictByIp,
        'session_timeout_minutes': _sessionTimeout,
        'password_policy': _passwordPolicy,
      },
      'custom_code_sandbox': {
        'head_meta': _headMetaCtrl.text,
        'footer_note': _footerNoteCtrl.text,
      },
    };
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      final data = await repo.saveSettings(_buildPayload());
      _hydrate(data);
      ref.invalidate(instituteWebsiteProvider);
      _configVersions = await repo.listConfigVersions();
      _auditLogs = await repo.listAuditLogs(search: _auditSearch);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Website CMS settings saved cleanly.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving settings: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _load);

    final ct = CmsTheme.of(context);
    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.settings_outlined,
            title: 'Website CMS – Settings',
            subtitle: 'Configure global website preferences, integrations, workflows, RBAC permissions & audit logs.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Settings', null)],
            actions: [
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: const JsonEncoder.withIndent('  ').convert(_buildPayload())));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('CMS Configuration JSON copied to clipboard.')));
                },
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('Export JSON'),
              ),
              ElevatedButton.icon(
                onPressed: _saving ? null : _save,
                icon: const Icon(Icons.save_outlined, size: 17),
                label: Text(_saving ? 'Saving...' : 'Save Changes'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),
          CMSPillTabBar(
            selectedIndex: _activeTab,
            onSelected: (i) => setState(() => _activeTab = i),
            tabs: const [
              ('General', Icons.public_rounded, null),
              ('Integrations', Icons.hub_outlined, null),
              ('Notifications', Icons.notifications_active_outlined, null),
              ('Workflows', Icons.account_tree_outlined, null),
              ('Permissions', Icons.admin_panel_settings_outlined, null),
              ('Campus & Institute', Icons.domain_rounded, null),
              ('Advanced', Icons.security_outlined, null),
              ('Audit & Logs', Icons.history_rounded, null),
            ],
          ),
          const SizedBox(height: 14),
          switch (_activeTab) {
            0 => LayoutBuilder(
                builder: (_, c) {
                  final wide = c.maxWidth >= 900;
                  final prefs = CMSSectionCard(
                    title: 'Website Preferences',
                    icon: Icons.public_rounded,
                    child: Column(
                      children: [
                        CMSFormField(label: 'Website Title', controller: _brandTitleCtrl, required: true),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Tagline', controller: _taglineCtrl),
                        const SizedBox(height: 8),
                        CMSLookupDropdown(lookupKey: 'CMS_LANGUAGE', value: _siteLang, label: 'Site Language', onChanged: (v) => setState(() => _siteLang = v ?? 'en')),
                        const SizedBox(height: 8),
                        CMSLookupDropdown(lookupKey: 'CMS_TIMEZONE', value: _timezone, label: 'Default Time Zone', onChanged: (v) => setState(() => _timezone = v ?? 'Asia/Kolkata')),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Academic Session', controller: _academicSessionCtrl),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _maintenanceMode, title: Text('Maintenance Mode', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _maintenanceMode = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _allowSiteSearch, title: Text('Allow Site Search', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _allowSiteSearch = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _cookieConsent, title: Text('Show Cookie Consent', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _cookieConsent = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _accessibilityTools, title: Text('Enable Accessibility Tools', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _accessibilityTools = v)),
                      ],
                    ),
                  );
                  final right = Column(
                    children: [
                      CMSSectionCard(
                        title: 'Content & Display Settings',
                        icon: Icons.display_settings_outlined,
                        child: Column(
                          children: [
                            SwitchListTile(contentPadding: EdgeInsets.zero, value: _showAuthor, title: Text('Show Author Information', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _showAuthor = v)),
                            SwitchListTile(contentPadding: EdgeInsets.zero, value: _showPublishedDate, title: Text('Show Published Date', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _showPublishedDate = v)),
                            SwitchListTile(contentPadding: EdgeInsets.zero, value: _enableSharing, title: Text('Enable Social Sharing', style: TextStyle(fontSize: 12.5, color: ct.textDark)), onChanged: (v) => setState(() => _enableSharing = v)),
                            CMSImageUploader(label: 'Default Fallback Banner', controller: _fallbackImgCtrl, onChanged: () => setState(() {})),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      CMSSectionCard(
                        title: 'Default SEO Settings',
                        icon: Icons.search_rounded,
                        child: Column(
                          children: [
                            CMSFormField(label: 'Default Meta Title', controller: _defaultSeoTitleCtrl),
                            const SizedBox(height: 8),
                            CMSFormField(label: 'Default Meta Description', controller: _defaultSeoDescCtrl, maxLines: 2),
                            const SizedBox(height: 8),
                            CMSFormField(label: 'Default Keywords (comma-separated)', controller: _defaultKeywordsCtrl),
                          ],
                        ),
                      ),
                    ],
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [Expanded(child: prefs), const SizedBox(width: 14), Expanded(child: right)],
                    );
                  }
                  return Column(children: [prefs, const SizedBox(height: 14), right]);
                },
              ),
            1 => CMSSectionCard(
                title: 'Integrations & Services (Credentials Masked Server-Side)',
                icon: Icons.hub_outlined,
                child: Column(
                  children: [
                    SwitchListTile(value: _ga4Enabled, title: Text('Google Analytics 4', style: TextStyle(color: ct.heading, fontWeight: FontWeight.w700)), subtitle: Text('Track website traffic & visitor metrics', style: TextStyle(color: ct.textMuted)), onChanged: (v) => setState(() => _ga4Enabled = v)),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: CMSFormField(label: 'GA4 Measurement ID', controller: _ga4IdCtrl, hint: 'G-XXXXXXXXXX')),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final res = await ref.read(websiteCmsRepositoryProvider).testIntegration('ga4');
                            messenger.showSnackBar(SnackBar(content: Text('${res['message'] ?? 'Checked GA4'}')));
                          },
                          child: const Text('Test'),
                        ),
                      ],
                    ),
                    Divider(height: 20, color: ct.border),
                    SwitchListTile(value: _gscEnabled, title: Text('Google Search Console', style: TextStyle(color: ct.heading, fontWeight: FontWeight.w700)), subtitle: Text('Search indexing & query insights', style: TextStyle(color: ct.textMuted)), onChanged: (v) => setState(() => _gscEnabled = v)),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: CMSFormField(label: 'Search Console Property URL', controller: _gscPropCtrl, hint: 'https://school.edu.in')),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final res = await ref.read(websiteCmsRepositoryProvider).testIntegration('search_console');
                            messenger.showSnackBar(SnackBar(content: Text('${res['message'] ?? 'Checked Search Console'}')));
                          },
                          child: const Text('Verify'),
                        ),
                      ],
                    ),
                    Divider(height: 20, color: ct.border),
                    SwitchListTile(value: _recaptchaEnabled, title: Text('reCAPTCHA Bot Protection', style: TextStyle(color: ct.heading, fontWeight: FontWeight.w700)), onChanged: (v) => setState(() => _recaptchaEnabled = v)),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: CMSFormField(label: 'reCAPTCHA Site Key', controller: _recaptchaKeyCtrl)),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final res = await ref.read(websiteCmsRepositoryProvider).testIntegration('recaptcha');
                            messenger.showSnackBar(SnackBar(content: Text('${res['message'] ?? 'Checked reCAPTCHA'}')));
                          },
                          child: const Text('Test'),
                        ),
                      ],
                    ),
                    Divider(height: 20, color: ct.border),
                    SwitchListTile(value: _smtpEnabled, title: Text('SMTP Outbound Notifications', style: TextStyle(color: ct.heading, fontWeight: FontWeight.w700)), onChanged: (v) => setState(() => _smtpEnabled = v)),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Expanded(child: CMSFormField(label: 'From Email Address', controller: _smtpFromCtrl, hint: 'admissions@school.edu.in')),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          onPressed: () async {
                            final messenger = ScaffoldMessenger.of(context);
                            final res = await ref.read(websiteCmsRepositoryProvider).testIntegration('smtp');
                            messenger.showSnackBar(SnackBar(content: Text('${res['message'] ?? 'Checked SMTP'}')));
                          },
                          child: const Text('Test'),
                        ),
                      ],
                    ),
                    Divider(height: 20, color: ct.border),
                    SwitchListTile(value: _mapsEnabled, title: Text('Google Maps Campus Embed', style: TextStyle(color: ct.heading, fontWeight: FontWeight.w700)), onChanged: (v) => setState(() => _mapsEnabled = v)),
                  ],
                ),
              ),
            2 => CMSSectionCard(
                title: 'CMS Notification Alerts',
                icon: Icons.notifications_active_outlined,
                child: Column(
                  children: _notifs.keys
                      .map((k) => SwitchListTile(
                            value: _notifs[k] ?? false,
                            title: Text(k.replaceAll('_', ' ').toUpperCase(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: ct.textDark)),
                            onChanged: (v) => setState(() => _notifs[k] = v),
                          ))
                      .toList(),
                ),
              ),
            3 => CMSSectionCard(
                title: 'Content & Page Approval Workflows',
                icon: Icons.account_tree_outlined,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SwitchListTile(value: _pageApprovalReq, title: Text('Require Reviewer Approval Before Publishing Pages', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _pageApprovalReq = v)),
                    SwitchListTile(value: _contentApprovalReq, title: Text('Require Reviewer Approval Before Publishing Content', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _contentApprovalReq = v)),
                    SwitchListTile(value: _mediaApprovalReq, title: Text('Require Approval for Public Media Uploads', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _mediaApprovalReq = v)),
                    SwitchListTile(value: _autoAssignEnq, title: Text('Automatically Assign Enquiries by Department', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _autoAssignEnq = v)),
                    const SizedBox(height: 12),
                    CMSLookupDropdown(
                      lookupKey: 'CMS_CMS_ROLE',
                      value: _defaultReviewerRole,
                      label: 'Default Reviewer Role',
                      onChanged: (v) => setState(() => _defaultReviewerRole = v ?? 'approver'),
                    ),
                  ],
                ),
              ),
            4 => CMSSectionCard(
                title: 'Role-Based Website CMS Permissions',
                icon: Icons.admin_panel_settings_outlined,
                child: LayoutBuilder(
                  builder: (_, c) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: c.maxWidth),
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(ct.surfaceAlt),
                        columns: [
                          DataColumn(label: Text('Role', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Edit Pages', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Publish', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Create Content', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Approve', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Media', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Forms', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('SEO', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                          DataColumn(label: Text('Settings', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading))),
                        ],
                        rows: _rolePerms.map((rp) {
                          Future<void> toggle(String field, bool val) async {
                            setState(() => rp[field] = val);
                            await ref.read(websiteCmsRepositoryProvider).saveRolePermission({'role_code': rp['role_code'], field: val});
                          }

                          return DataRow(cells: [
                            DataCell(Text((rp['role_label'] ?? rp['role_code']).toString(), style: TextStyle(fontWeight: FontWeight.w700, color: ct.heading))),
                            DataCell(Checkbox(value: rp['can_edit_pages'] == true, onChanged: (v) => toggle('can_edit_pages', v == true))),
                            DataCell(Checkbox(value: rp['can_publish_pages'] == true, onChanged: (v) => toggle('can_publish_pages', v == true))),
                            DataCell(Checkbox(value: rp['can_create_content'] == true, onChanged: (v) => toggle('can_create_content', v == true))),
                            DataCell(Checkbox(value: rp['can_approve_content'] == true, onChanged: (v) => toggle('can_approve_content', v == true))),
                            DataCell(Checkbox(value: rp['can_manage_media'] == true, onChanged: (v) => toggle('can_manage_media', v == true))),
                            DataCell(Checkbox(value: rp['can_manage_forms'] == true, onChanged: (v) => toggle('can_manage_forms', v == true))),
                            DataCell(Checkbox(value: rp['can_manage_seo'] == true, onChanged: (v) => toggle('can_manage_seo', v == true))),
                            DataCell(Checkbox(value: rp['can_manage_settings'] == true, onChanged: (v) => toggle('can_manage_settings', v == true))),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
            5 => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Scope Selector (Institute Defaults vs Campus Overrides)',
                    icon: Icons.domain_rounded,
                    child: CMSCampusDropdown(
                      campuses: _campuses,
                      value: _campusScopeId ?? 'all',
                      allLabel: 'Entire Institute (All Campuses)',
                      label: 'Apply Settings To',
                      onChanged: (v) {
                        _campusScopeId = (v == null || v == 'all') ? null : v;
                        _load();
                      },
                    ),
                  ),
                  const SizedBox(height: 14),
                  CMSSectionCard(
                    title: 'Contact & Social Media Links',
                    icon: Icons.call_outlined,
                    child: Column(
                      children: [
                        Row(children: [Expanded(child: CMSFormField(label: 'Phone', controller: _phoneCtrl)), const SizedBox(width: 10), Expanded(child: CMSFormField(label: 'Email', controller: _emailCtrl))]),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Campus Address', controller: _addressCtrl),
                        const SizedBox(height: 8),
                        Row(children: [Expanded(child: CMSFormField(label: 'Facebook URL', controller: _fbCtrl)), const SizedBox(width: 10), Expanded(child: CMSFormField(label: 'Instagram URL', controller: _igCtrl))]),
                        const SizedBox(height: 8),
                        Row(children: [Expanded(child: CMSFormField(label: 'YouTube URL', controller: _ytCtrl)), const SizedBox(width: 10), Expanded(child: CMSFormField(label: 'LinkedIn / X URL', controller: _liCtrl))]),
                      ],
                    ),
                  ),
                ],
              ),
            6 => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Security & Sanitized Custom Code Sandbox',
                    icon: Icons.security_outlined,
                    trailing: OutlinedButton.icon(
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final res = await ref.read(websiteCmsRepositoryProvider).clearWebsiteCache();
                        messenger.showSnackBar(SnackBar(content: Text('${res['message'] ?? 'Cache cleared'}')));
                      },
                      icon: const Icon(Icons.cleaning_services_outlined, size: 15),
                      label: const Text('Clear Cache'),
                    ),
                    child: Column(
                      children: [
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _cmsTwoFactor, title: Text('Require 2FA for CMS Publishers', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _cmsTwoFactor = v)),
                        CMSLookupDropdown(lookupKey: 'CMS_PASSWORD_POLICY', value: _passwordPolicy, label: 'Password Policy', onChanged: (v) => setState(() => _passwordPolicy = v ?? 'strong')),
                        const SizedBox(height: 10),
                        CMSFormField(label: 'Sanitized Header Meta / Verification Tag', controller: _headMetaCtrl, maxLines: 2),
                        const SizedBox(height: 8),
                        CMSFormField(label: 'Sanitized Footer Compliance Note', controller: _footerNoteCtrl, maxLines: 2),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  CMSSectionCard(
                    title: 'Configuration Backup & Version Rollback',
                    icon: Icons.restore_rounded,
                    child: _configVersions.isEmpty
                        ? Text('No backups yet. Save settings above to create a versioned backup.', style: TextStyle(color: ct.textMuted))
                        : Column(
                            children: _configVersions
                                .take(8)
                                .map((v) => ListTile(
                                      dense: true,
                                      title: Text('Config v${v['version_number']} • ${v['change_note'] ?? 'Saved'}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                                      trailing: OutlinedButton(
                                        onPressed: () async {
                                          final data = await ref.read(websiteCmsRepositoryProvider).rollbackConfigVersion(v['id'].toString());
                                          _hydrate(data);
                                          if (mounted) setState(() {});
                                        },
                                        child: const Text('Restore'),
                                      ),
                                    ))
                                .toList(),
                          ),
                  ),
                ],
              ),
            _ => Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    child: CMSSearchField(
                      hint: 'Search audit logs by user, action, resource...',
                      onChanged: (q) async {
                        _auditSearch = q;
                        final logs = await ref.read(websiteCmsRepositoryProvider).listAuditLogs(search: q);
                        if (mounted) setState(() => _auditLogs = logs);
                      },
                    ),
                  ),
                  const SizedBox(height: 10),
                  CMSDataTable(
                    columns: const ['User', 'Action', 'Module / Resource', 'Timestamp', 'Status'],
                    totalCount: _auditLogs.length,
                    page: 1,
                    pageSize: _auditLogs.length.clamp(1, 50),
                    onPageChanged: (_) {},
                    rows: _auditLogs
                        .map((a) => [
                              Text((a['user_name'] ?? 'Admin').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                              Text((a['action'] ?? '').toString(), style: TextStyle(fontSize: 12.5, color: ct.textDark)),
                              Text('${a['resource_type'] ?? ''}: ${a['resource'] ?? ''}', style: TextStyle(fontSize: 12, color: ct.textMuted)),
                              Text('${a['created_at'] ?? ''}'.substring(0, ('${a['created_at'] ?? ''}'.length).clamp(0, 16)).replaceAll('T', ' '), style: TextStyle(fontSize: 11.5, color: ct.textDark)),
                              CMSStatusBadge(status: (a['status'] ?? 'success').toString()),
                            ])
                        .toList(),
                  ),
                ],
              ),
          },
        ],
      ),
    );
  }
}
