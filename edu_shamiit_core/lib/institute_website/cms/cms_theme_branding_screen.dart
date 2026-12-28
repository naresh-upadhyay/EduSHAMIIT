import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 8 — Visual Theme & Branding Customizer (`/admin/website/theme`).
class WebsiteCmsThemeScreen extends ConsumerStatefulWidget {
  const WebsiteCmsThemeScreen({super.key});

  @override
  ConsumerState<WebsiteCmsThemeScreen> createState() => _WebsiteCmsThemeScreenState();
}

class _WebsiteCmsThemeScreenState extends ConsumerState<WebsiteCmsThemeScreen> {
  int _activeTab = 0;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  String _previewMode = 'desktop';
  List<Map<String, dynamic>> _versions = [];

  final _brandNameCtrl = TextEditingController();
  final _taglineCtrl = TextEditingController();
  final _shortDescCtrl = TextEditingController();
  final _tabTitleCtrl = TextEditingController();
  final _logoUrlCtrl = TextEditingController();
  final _altLogoUrlCtrl = TextEditingController();
  final _faviconUrlCtrl = TextEditingController();
  final _subpageBannerCtrl = TextEditingController();
  final _ogImgCtrl = TextEditingController();

  final _primaryHexCtrl = TextEditingController(text: '#1D63DC');
  final _primaryDarkHexCtrl = TextEditingController(text: '#0B3A82');
  final _secondaryHexCtrl = TextEditingController(text: '#2563EB');
  final _accentHexCtrl = TextEditingController(text: '#F59E0B');
  final _surfaceHexCtrl = TextEditingController(text: '#FFFFFF');
  final _mutedBgHexCtrl = TextEditingController(text: '#F4F7FC');

  String _headingFont = 'Plus Jakarta Sans';
  String _bodyFont = 'Inter';
  double _borderRadius = 14;
  double _maxWidth = 1280;
  double _sectionSpacing = 48;

  bool _showTagline = true;
  bool _showSearch = false;
  bool _stickyHeader = true;
  bool _showApplyBtn = true;
  bool _darkLogoOnDarkBg = true;

  static const _presets = [
    ('classic_blue', 'Classic Blue', '#1D63DC', '#0B3A82', '#2563EB', '#F59E0B'),
    ('modern_blue', 'Modern Blue', '#0B63E6', '#0F1B3D', '#2D8CFF', '#22C55E'),
    ('emerald_green', 'Emerald Campus', '#059669', '#064E3B', '#10B981', '#F59E0B'),
    ('royal_purple', 'Royal Academy', '#7C3AED', '#4C1D95', '#8B5CF6', '#EC4899'),
    ('warm_amber', 'Heritage Amber', '#D97706', '#78350F', '#F59E0B', '#0EA5E9'),
    ('minimal_teal', 'Minimal Teal', '#0D9488', '#134E4A', '#14B8A6', '#F59E0B'),
  ];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _brandNameCtrl.dispose();
    _taglineCtrl.dispose();
    _shortDescCtrl.dispose();
    _tabTitleCtrl.dispose();
    _logoUrlCtrl.dispose();
    _altLogoUrlCtrl.dispose();
    _faviconUrlCtrl.dispose();
    _subpageBannerCtrl.dispose();
    _ogImgCtrl.dispose();
    _primaryHexCtrl.dispose();
    _primaryDarkHexCtrl.dispose();
    _secondaryHexCtrl.dispose();
    _accentHexCtrl.dispose();
    _surfaceHexCtrl.dispose();
    _mutedBgHexCtrl.dispose();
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
      final theme = await repo.getTheme();
      final vers = await repo.listThemeVersions();
      InstituteWebsiteBundle? resolvedBundle;
      try {
        resolvedBundle = await ref.read(instituteWebsiteProvider.future);
      } catch (_) {
        resolvedBundle = ref.read(instituteWebsiteProvider).valueOrNull;
      }
      final hydrated = <String, dynamic>{
        ...theme,
        if ((theme['brand_name'] ?? '').toString().trim().isEmpty && (resolvedBundle?.institute.name.isNotEmpty ?? false))
          'brand_name': resolvedBundle!.institute.name,
        if ((theme['tagline'] ?? '').toString().trim().isEmpty && (resolvedBundle?.institute.tagline.isNotEmpty ?? false))
          'tagline': resolvedBundle!.institute.tagline,
        if ((theme['logo_url'] ?? '').toString().trim().isEmpty && (resolvedBundle?.institute.logoUrl.isNotEmpty ?? false))
          'logo_url': resolvedBundle!.institute.logoUrl,
        if ((theme['favicon_url'] ?? '').toString().trim().isEmpty && (resolvedBundle?.institute.faviconUrl.isNotEmpty ?? false))
          'favicon_url': resolvedBundle!.institute.faviconUrl,
        if ((theme['subpage_banner_image_url'] ?? '').toString().trim().isEmpty && (resolvedBundle?.theme.subpageBannerImageUrl.isNotEmpty ?? false))
          'subpage_banner_image_url': resolvedBundle!.theme.subpageBannerImageUrl,
      };
      _applyFromMap(hydrated);
      if (mounted) setState(() => _versions = vers);
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _applyFromMap(Map<String, dynamic> t) {
    _brandNameCtrl.text = (t['brand_name'] ?? '').toString();
    _taglineCtrl.text = (t['tagline'] ?? '').toString();
    _shortDescCtrl.text = (t['short_description'] ?? '').toString();
    _tabTitleCtrl.text = (t['browser_tab_title'] ?? '').toString();
    _logoUrlCtrl.text = (t['logo_url'] ?? '').toString();
    _altLogoUrlCtrl.text = (t['alt_logo_dark_url'] ?? '').toString();
    _faviconUrlCtrl.text = (t['favicon_url'] ?? '').toString();
    _subpageBannerCtrl.text = (t['subpage_banner_image_url'] ?? '').toString();

    _primaryHexCtrl.text = (t['primary_color'] ?? '#1D63DC').toString();
    _primaryDarkHexCtrl.text = (t['primary_dark_color'] ?? '#0B3A82').toString();
    _secondaryHexCtrl.text = (t['secondary_color'] ?? '#2563EB').toString();
    _accentHexCtrl.text = (t['accent_color'] ?? '#F59E0B').toString();
    _surfaceHexCtrl.text = (t['surface_color'] ?? '#FFFFFF').toString();
    _mutedBgHexCtrl.text = (t['muted_bg_color'] ?? '#F4F7FC').toString();

    _headingFont = (t['font_heading'] ?? 'Plus Jakarta Sans').toString();
    _bodyFont = (t['font_body'] ?? 'Inter').toString();
    _borderRadius = ((t['border_radius_px'] as num?)?.toDouble() ?? 14).clamp(0, 32);

    final opts = (t['website_options'] as Map?) ?? const {};
    _showTagline = opts['show_tagline'] != false;
    _showSearch = opts['show_search'] == true;
    _stickyHeader = opts['sticky_header'] != false;
    _showApplyBtn = opts['show_apply_btn'] != false;
    _darkLogoOnDarkBg = opts['dark_logo_on_dark_bg'] != false;

    final layout = (t['layout_config'] as Map?) ?? const {};
    _maxWidth = ((layout['max_width'] as num?)?.toDouble() ?? 1280).clamp(960, 1440);
    _sectionSpacing = ((layout['section_spacing'] as num?)?.toDouble() ?? 48).clamp(16, 96);

    final seo = (t['seo_defaults'] as Map?) ?? const {};
    _ogImgCtrl.text = (seo['og_image_url'] ?? '').toString();
  }

  Map<String, dynamic> _toPayload() => {
        'brand_name': _brandNameCtrl.text.trim(),
        'tagline': _taglineCtrl.text.trim(),
        'short_description': _shortDescCtrl.text.trim(),
        'browser_tab_title': _tabTitleCtrl.text.trim(),
        'logo_url': _logoUrlCtrl.text.trim(),
        'alt_logo_dark_url': _altLogoUrlCtrl.text.trim(),
        'favicon_url': _faviconUrlCtrl.text.trim(),
        'subpage_banner_image_url': _subpageBannerCtrl.text.trim(),
        'primary_color': _primaryHexCtrl.text.trim(),
        'primary_dark_color': _primaryDarkHexCtrl.text.trim(),
        'secondary_color': _secondaryHexCtrl.text.trim(),
        'accent_color': _accentHexCtrl.text.trim(),
        'surface_color': _surfaceHexCtrl.text.trim(),
        'muted_bg_color': _mutedBgHexCtrl.text.trim(),
        'font_heading': _headingFont,
        'font_body': _bodyFont,
        'border_radius_px': _borderRadius.round(),
        'typography_config': {'heading_font': _headingFont, 'body_font': _bodyFont},
        'layout_config': {'max_width': _maxWidth.round(), 'section_spacing': _sectionSpacing.round()},
        'website_options': {
          'show_tagline': _showTagline,
          'show_search': _showSearch,
          'sticky_header': _stickyHeader,
          'show_apply_btn': _showApplyBtn,
          'dark_logo_on_dark_bg': _darkLogoOnDarkBg,
        },
        'seo_defaults': {'og_image_url': _ogImgCtrl.text.trim()},
      };

  Future<void> _save() async {
    setState(() => _saving = true);
    try {
      await ref.read(websiteCmsRepositoryProvider).saveTheme(_toPayload());
      invalidateAllPublicWebsiteProviders(ref);
      _versions = await ref.read(websiteCmsRepositoryProvider).listThemeVersions();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Theme & branding updated cleanly! Public site reflects changes immediately.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving theme: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _load);

    final ct = CmsTheme.of(context);
    final primary = parseWebsiteHexColor(_primaryHexCtrl.text, ct.primary);
    final primaryDark = parseWebsiteHexColor(_primaryDarkHexCtrl.text, CmsColors.navy);

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.palette_outlined,
            title: 'Website CMS – Theme & Branding',
            subtitle: 'Customize logos, palette, typography, components & layout presets dynamically.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Theme & Branding', null)],
            actions: [
              OutlinedButton.icon(
                onPressed: () {
                  final jsonText = const JsonEncoder.withIndent('  ').convert(_toPayload());
                  Clipboard.setData(ClipboardData(text: jsonText));
                  ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Theme JSON copied to clipboard.')));
                },
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('Export'),
              ),
              OutlinedButton.icon(
                onPressed: () => context.go('/'),
                icon: const Icon(Icons.visibility_outlined, size: 16),
                label: const Text('Preview Website'),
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
              ('Branding', Icons.badge_outlined, null),
              ('Theme & Colours', Icons.color_lens_outlined, null),
              ('Typography', Icons.text_fields_rounded, null),
              ('Layout & Options', Icons.tune_rounded, null),
              ('Version History', Icons.history_rounded, null),
            ],
          ),
          const SizedBox(height: 14),

          LayoutBuilder(
            builder: (_, c) {
              final wide = c.maxWidth >= 1040;
              final Widget leftForm = switch (_activeTab) {
                0 => Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CMSSectionCard(
                        title: 'Institute Branding',
                        icon: Icons.badge_outlined,
                        child: Column(
                          children: [
                            CMSFormField(label: 'Institute Name', controller: _brandNameCtrl, onChanged: (_) => setState(() {})),
                            const SizedBox(height: 10),
                            CMSFormField(label: 'Tagline', controller: _taglineCtrl, onChanged: (_) => setState(() {})),
                            const SizedBox(height: 10),
                            CMSFormField(label: 'Short Description', controller: _shortDescCtrl, maxLines: 2),
                            const SizedBox(height: 10),
                            CMSFormField(label: 'Browser Tab Title', controller: _tabTitleCtrl),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      CMSSectionCard(
                        title: 'Logos & Brand Assets',
                        icon: Icons.image_outlined,
                        child: Column(
                          children: [
                            CMSImageUploader(label: 'Primary Logo (Light)', controller: _logoUrlCtrl, onChanged: () => setState(() {})),
                            const SizedBox(height: 10),
                            CMSImageUploader(label: 'Alternate Logo (Dark)', controller: _altLogoUrlCtrl, onChanged: () => setState(() {})),
                            const SizedBox(height: 10),
                            CMSImageUploader(label: 'Favicon', controller: _faviconUrlCtrl, onChanged: () => setState(() {})),
                            const SizedBox(height: 10),
                            CMSImageUploader(label: 'Default Subpage Hero Banner', controller: _subpageBannerCtrl, onChanged: () => setState(() {})),
                            const SizedBox(height: 10),
                            CMSImageUploader(label: 'Default Social Share (OG) Image', controller: _ogImgCtrl, onChanged: () => setState(() {})),
                          ],
                        ),
                      ),
                    ],
                  ),
                1 => CMSSectionCard(
                    title: 'Brand Colours',
                    icon: Icons.color_lens_outlined,
                    child: Column(
                      children: [
                        _colorInput(ct, 'Primary Colour', _primaryHexCtrl),
                        _colorInput(ct, 'Primary Dark (Header / Footer)', _primaryDarkHexCtrl),
                        _colorInput(ct, 'Secondary Colour', _secondaryHexCtrl),
                        _colorInput(ct, 'Accent / Highlight Colour', _accentHexCtrl),
                        _colorInput(ct, 'Surface Colour', _surfaceHexCtrl),
                        _colorInput(ct, 'Page Background Colour', _mutedBgHexCtrl),
                      ],
                    ),
                  ),
                2 => CMSSectionCard(
                    title: 'Typography',
                    icon: Icons.text_fields_rounded,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        CMSLookupDropdown(
                          lookupKey: 'CMS_FONT_FAMILY',
                          value: _headingFont,
                          label: 'Heading Font Family',
                          onChanged: (v) => setState(() => _headingFont = v ?? _headingFont),
                        ),
                        const SizedBox(height: 12),
                        CMSLookupDropdown(
                          lookupKey: 'CMS_FONT_FAMILY',
                          value: _bodyFont,
                          label: 'Body Font Family',
                          onChanged: (v) => setState(() => _bodyFont = v ?? _bodyFont),
                        ),
                        const SizedBox(height: 16),
                        Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Heading Preview ($_headingFont)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: ct.heading)),
                              const SizedBox(height: 6),
                              Text('This is a live sample body paragraph configured with $_bodyFont across your public portal.', style: TextStyle(fontSize: 13, color: ct.textMuted)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                3 => CMSSectionCard(
                    title: 'Website Options & Component Radius',
                    icon: Icons.tune_rounded,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _showTagline, title: Text('Show Institute Tagline in Header', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _showTagline = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _stickyHeader, title: Text('Enable Sticky Header', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _stickyHeader = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _showApplyBtn, title: Text('Show "Apply Now" Header Button', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _showApplyBtn = v)),
                        SwitchListTile(contentPadding: EdgeInsets.zero, value: _darkLogoOnDarkBg, title: Text('Enable Dark Logo on Dark Background', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _darkLogoOnDarkBg = v)),
                        Divider(color: ct.border),
                        Text('Component Border Radius: ${_borderRadius.round()} px', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.textDark)),
                        Slider(value: _borderRadius, min: 0, max: 32, divisions: 16, onChanged: (v) => setState(() => _borderRadius = v)),
                        Text('Container Max Width: ${_maxWidth.round()} px', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.textDark)),
                        Slider(value: _maxWidth, min: 960, max: 1440, divisions: 12, onChanged: (v) => setState(() => _maxWidth = v)),
                      ],
                    ),
                  ),
                _ => CMSSectionCard(
                    title: 'Theme Version History',
                    icon: Icons.history_rounded,
                    child: _versions.isEmpty
                        ? const CMSEmptyState(icon: Icons.history, title: 'No saved theme snapshots', message: 'Save changes above to create rollback checkpoints.')
                        : Column(
                            children: _versions.map((v) => ListTile(
                                  title: Text('Theme v${v['version_number']} • ${v['change_note'] ?? 'Saved'}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: ct.heading)),
                                  trailing: OutlinedButton(
                                    onPressed: () async {
                                      final restored = await ref.read(websiteCmsRepositoryProvider).rollbackThemeVersion(v['id'].toString());
                                      _applyFromMap(restored);
                                      invalidateAllPublicWebsiteProviders(ref);
                                      if (mounted) setState(() {});
                                    },
                                    child: const Text('Restore'),
                                  ),
                                )).toList(),
                          ),
                  ),
              };

              final rightPreview = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    title: 'Live Theme Preview',
                    icon: Icons.preview_rounded,
                    child: SizedBox(
                      height: 300,
                      child: CMSResponsivePreview(
                        mode: _previewMode,
                        onModeChanged: (m) => setState(() => _previewMode = m),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                              color: Colors.white,
                              child: Row(
                                children: [
                                  WebsiteMediaImage(url: _logoUrlCtrl.text, fallbackAsset: 'brand_crest_logo.png', width: 32, height: 32, borderRadius: BorderRadius.circular(8)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(_brandNameCtrl.text.isEmpty ? 'Institute Name' : _brandNameCtrl.text, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: FontWeight.w900, fontSize: 13.5, color: primaryDark)),
                                        if (_showTagline && _taglineCtrl.text.isNotEmpty)
                                          Text(_taglineCtrl.text, style: const TextStyle(fontSize: 10.5, color: CmsColors.textMuted)),
                                      ],
                                    ),
                                  ),
                                  if (_showApplyBtn)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                                      decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(_borderRadius * 0.6)),
                                      child: const Text('Apply Now', style: TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700)),
                                    ),
                                ],
                              ),
                            ),
                            Expanded(
                              child: Container(
                                padding: const EdgeInsets.all(18),
                                decoration: BoxDecoration(gradient: LinearGradient(colors: [primaryDark, primary])),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(_taglineCtrl.text.isEmpty ? 'Learn • Grow • Lead' : _taglineCtrl.text, style: const TextStyle(color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                                    const SizedBox(height: 6),
                                    Text(_shortDescCtrl.text.isEmpty ? 'Live dynamic branding across all pages.' : _shortDescCtrl.text, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  CMSSectionCard(
                    title: 'Theme Presets',
                    icon: Icons.auto_awesome_outlined,
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: _presets.map((p) {
                        final pCol = parseWebsiteHexColor(p.$3);
                        final dCol = parseWebsiteHexColor(p.$4);
                        return InkWell(
                          onTap: () => setState(() {
                            _primaryHexCtrl.text = p.$3;
                            _primaryDarkHexCtrl.text = p.$4;
                            _secondaryHexCtrl.text = p.$5;
                            _accentHexCtrl.text = p.$6;
                          }),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            width: 118,
                            padding: const EdgeInsets.all(10),
                            decoration: BoxDecoration(
                              color: ct.surfaceAlt,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: _primaryHexCtrl.text.toUpperCase() == p.$3 ? ct.primary : ct.border,
                                width: _primaryHexCtrl.text.toUpperCase() == p.$3 ? 1.8 : 1,
                              ),
                            ),
                            child: Column(
                              children: [
                                Container(
                                  height: 36,
                                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(7), gradient: LinearGradient(colors: [dCol, pCol])),
                                ),
                                const SizedBox(height: 6),
                                Text(p.$2, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ct.heading)),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                ],
              );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 6, child: leftForm),
                    const SizedBox(width: 16),
                    Expanded(flex: 5, child: rightPreview),
                  ],
                );
              }
              return Column(children: [leftForm, const SizedBox(height: 16), rightPreview]);
            },
          ),
        ],
      ),
    );
  }

  Widget _colorInput(CmsTheme ct, String label, TextEditingController ctrl) {
    final c = parseWebsiteHexColor(ctrl.text, ct.primary);
    const quickHexes = ['#1D63DC', '#0B3A82', '#059669', '#7C3AED', '#D97706', '#0F172A'];
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(9), border: Border.all(color: ct.border)),
              ),
              const SizedBox(width: 10),
              Expanded(child: CMSFormField(label: label, controller: ctrl, onChanged: (_) => setState(() {}))),
            ],
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            children: quickHexes.map((hex) => InkWell(
                  onTap: () => setState(() => ctrl.text = hex),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 20,
                    height: 20,
                    decoration: BoxDecoration(
                      color: parseWebsiteHexColor(hex),
                      shape: BoxShape.circle,
                      border: Border.all(color: ctrl.text.toUpperCase() == hex ? ct.heading : ct.border, width: ctrl.text.toUpperCase() == hex ? 2 : 1),
                    ),
                  ),
                )).toList(),
          ),
        ],
      ),
    );
  }
}
