import 'dart:convert';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// Shared SEO Evaluation result for any CMS page or live studio state.
class PageSeoEvaluation {
  final int score;
  final int passedCount;
  final List<(String label, bool passed, String detail)> checks;

  const PageSeoEvaluation({
    required this.score,
    required this.passedCount,
    required this.checks,
  });
}

/// Evaluates page SEO readiness against 8 enterprise ranking & social criteria.
PageSeoEvaluation evaluatePageSeo({
  required String title,
  required String slug,
  required String seoTitle,
  required String seoDescription,
  required String focusKeyword,
  required String canonicalUrl,
  required String ogImageUrl,
  required bool indexingEnabled,
  required String jsonLdText,
}) {
  final effTitle = seoTitle.trim().isNotEmpty ? seoTitle.trim() : title.trim();
  final effDesc = seoDescription.trim();
  final kw = focusKeyword.trim().toLowerCase();
  final cleanSlug = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '');

  bool validJsonLd = false;
  if (jsonLdText.trim().isNotEmpty && jsonLdText.trim() != '{}') {
    try {
      final decoded = jsonDecode(jsonLdText);
      validJsonLd = decoded is Map && decoded.isNotEmpty;
    } catch (_) {
      validJsonLd = false;
    }
  }

  final checks = <(String, bool, String)>[
    (
      'SEO Title length 20–65 chars (${effTitle.length})',
      effTitle.length >= 20 && effTitle.length <= 65,
      effTitle.isEmpty ? 'Add a clear headline for Google results.' : (effTitle.length > 65 ? 'Trim title so it is not truncated.' : 'Good length for SERP display.'),
    ),
    (
      'Meta Description 70–160 chars (${effDesc.length})',
      effDesc.length >= 70 && effDesc.length <= 165,
      effDesc.isEmpty ? 'Write a compelling 120–155 char snippet.' : (effDesc.length < 70 ? 'Expand description for better CTR.' : 'Optimal snippet length.'),
    ),
    (
      'Focus Keyword in Title or Description',
      kw.isNotEmpty && (effTitle.toLowerCase().contains(kw) || effDesc.toLowerCase().contains(kw)),
      kw.isEmpty ? 'Set a target focus keyword.' : 'Keyword signals topical relevance.',
    ),
    (
      'Clean SEO URL Slug',
      cleanSlug.isNotEmpty && RegExp(r'^[a-z0-9\-/]+$').hasMatch(cleanSlug) && cleanSlug.length <= 65,
      '/$cleanSlug',
    ),
    (
      'Canonical URL Set / Normalized',
      canonicalUrl.trim().isNotEmpty || cleanSlug.isNotEmpty,
      canonicalUrl.trim().isNotEmpty ? canonicalUrl.trim() : 'Auto-resolved from slug',
    ),
    (
      'Social Share (OG) Image Attached',
      ogImageUrl.trim().isNotEmpty,
      ogImageUrl.trim().isNotEmpty ? '1200×630 card ready for WhatsApp & LinkedIn.' : 'Attach hero/banner image for rich sharing.',
    ),
    (
      'Search Engine Indexing Enabled',
      indexingEnabled,
      indexingEnabled ? 'Visible to Googlebot & XML Sitemap.' : 'Page marked noindex.',
    ),
    (
      'Schema.org JSON-LD Structured Data',
      validJsonLd,
      validJsonLd ? 'Valid Schema.org rich snippet payload.' : 'Click "Generate Schema" to add JSON-LD.',
    ),
  ];

  final passed = checks.where((c) => c.$2).length;
  final score = ((passed / checks.length) * 100).round();
  return PageSeoEvaluation(score: score, passedCount: passed, checks: checks);
}

/// Interactive state holder for embedding Page SEO Studio in dialogs & inspectors.
class PageSeoController {
  final TextEditingController seoTitleCtrl;
  final TextEditingController seoDescCtrl;
  final TextEditingController focusKwCtrl;
  final TextEditingController seoKeywordsCtrl;
  final TextEditingController canonicalCtrl;
  final TextEditingController ogTitleCtrl;
  final TextEditingController ogDescCtrl;
  final TextEditingController ogImgCtrl;
  final TextEditingController jsonLdCtrl;
  String robots;
  bool indexingEnabled;
  bool includeInSitemap;
  String twitterCardType;
  String schemaType;

  PageSeoController({
    required Map<String, dynamic> page,
  })  : seoTitleCtrl = TextEditingController(text: (page['seo_title'] ?? '').toString()),
        seoDescCtrl = TextEditingController(text: (page['seo_description'] ?? '').toString()),
        focusKwCtrl = TextEditingController(
          text: ((page['metadata'] is Map ? page['metadata']['focus_keyword'] : null) ??
                  (page['seo_keywords'] ?? '').toString().split(',').firstOrNull ??
                  '')
              .toString()
              .trim(),
        ),
        seoKeywordsCtrl = TextEditingController(
          text: (page['seo_keywords'] ??
                  (page['target_keywords'] is List ? (page['target_keywords'] as List).join(', ') : ''))
              .toString(),
        ),
        canonicalCtrl = TextEditingController(text: (page['canonical_url'] ?? '').toString()),
        ogTitleCtrl = TextEditingController(text: (page['og_title'] ?? '').toString()),
        ogDescCtrl = TextEditingController(text: (page['og_description'] ?? '').toString()),
        ogImgCtrl = TextEditingController(
          text: (page['og_image_url'] ?? page['hero_image_url'] ?? '').toString(),
        ),
        jsonLdCtrl = TextEditingController(
          text: (page['json_ld'] is Map && (page['json_ld'] as Map).isNotEmpty)
              ? const JsonEncoder.withIndent('  ').convert(page['json_ld'])
              : '',
        ),
        robots = (page['robots_directive'] ?? 'index, follow').toString(),
        indexingEnabled = page['indexing_enabled'] != false,
        includeInSitemap = !(page['metadata'] is Map && page['metadata']['exclude_sitemap'] == true),
        twitterCardType = ((page['metadata'] is Map ? page['metadata']['twitter_card'] : null) ?? 'summary_large_image').toString(),
        schemaType = ((page['json_ld'] is Map ? page['json_ld']['@type'] : null) ??
                (page['is_homepage'] == true ? 'EducationalOrganization' : 'WebPage'))
            .toString();

  void dispose() {
    seoTitleCtrl.dispose();
    seoDescCtrl.dispose();
    focusKwCtrl.dispose();
    seoKeywordsCtrl.dispose();
    canonicalCtrl.dispose();
    ogTitleCtrl.dispose();
    ogDescCtrl.dispose();
    ogImgCtrl.dispose();
    jsonLdCtrl.dispose();
  }

  void generateSmartSeo({
    required String pageTitle,
    required String pageSubtitle,
    required String pageGroup,
    required String slug,
    required String heroImgUrl,
    required String instituteName,
  }) {
    final inst = instituteName.trim().isNotEmpty ? instituteName.trim() : 'Our Institute';
    final cleanTitle = pageTitle.trim().isNotEmpty ? pageTitle.trim() : 'Home';
    final cleanSlug = slug.trim().replaceAll(RegExp(r'^/+|/+$'), '');

    final rawSeoTitle = cleanSlug == 'home' || cleanSlug.isEmpty
        ? '$inst — Official Website & Admissions'
        : '$cleanTitle | $inst';
    seoTitleCtrl.text = rawSeoTitle.length > 62 ? rawSeoTitle.substring(0, 62) : rawSeoTitle;

    final subClean = pageSubtitle.replaceAll('{institute_name}', inst).trim();
    var rawDesc = subClean.isNotEmpty
        ? subClean
        : 'Explore $cleanTitle at $inst. View curriculum, campus life, facilities, notices, and admissions details.';
    if (rawDesc.length < 95) {
      rawDesc = '$rawDesc Explore $cleanTitle, facilities, academic highlights & admissions at $inst.';
    }
    seoDescCtrl.text = rawDesc.length > 158 ? '${rawDesc.substring(0, 155)}...' : rawDesc;

    if (focusKwCtrl.text.trim().isEmpty) {
      focusKwCtrl.text = cleanSlug == 'home' ? inst : cleanTitle;
    }
    if (seoKeywordsCtrl.text.trim().isEmpty) {
      seoKeywordsCtrl.text = '${focusKwCtrl.text.trim()}, $pageGroup, $inst'.toLowerCase();
    }
    if (ogTitleCtrl.text.trim().isEmpty) {
      ogTitleCtrl.text = seoTitleCtrl.text;
    }
    if (ogDescCtrl.text.trim().isEmpty) {
      ogDescCtrl.text = seoDescCtrl.text;
    }
    if (ogImgCtrl.text.trim().isEmpty) {
      ogImgCtrl.text = heroImgUrl.trim().isNotEmpty ? heroImgUrl.trim() : '/api/v1/public/media-asset/subpage_hero_campus.png';
    }
    if (canonicalCtrl.text.trim().isEmpty) {
      canonicalCtrl.text = cleanSlug == 'home' || cleanSlug.isEmpty ? '/' : '/$cleanSlug';
    }
    generateJsonLd(instituteName: inst, pageTitle: cleanTitle);
  }

  void generateJsonLd({required String instituteName, required String pageTitle}) {
    final map = <String, dynamic>{
      '@context': 'https://schema.org',
      '@type': schemaType,
      'name': seoTitleCtrl.text.trim().isNotEmpty ? seoTitleCtrl.text.trim() : pageTitle,
      'description': seoDescCtrl.text.trim(),
      if (canonicalCtrl.text.trim().isNotEmpty) 'url': canonicalCtrl.text.trim(),
      'publisher': {
        '@type': 'EducationalOrganization',
        'name': instituteName,
      },
    };
    jsonLdCtrl.text = const JsonEncoder.withIndent('  ').convert(map);
  }

  Map<String, dynamic> toPayload({Map<String, dynamic>? existingMetadata}) {
    Map<String, dynamic> parsedJsonLd = {};
    if (jsonLdCtrl.text.trim().isNotEmpty) {
      try {
        final d = jsonDecode(jsonLdCtrl.text);
        if (d is Map) parsedJsonLd = Map<String, dynamic>.from(d);
      } catch (_) {}
    }
    final kwList = seoKeywordsCtrl.text
        .split(',')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (focusKwCtrl.text.trim().isNotEmpty && !kwList.contains(focusKwCtrl.text.trim())) {
      kwList.insert(0, focusKwCtrl.text.trim());
    }
    return {
      'seo_title': seoTitleCtrl.text.trim(),
      'seo_description': seoDescCtrl.text.trim(),
      'seo_keywords': seoKeywordsCtrl.text.trim(),
      'target_keywords': kwList,
      'canonical_url': canonicalCtrl.text.trim(),
      'og_title': ogTitleCtrl.text.trim(),
      'og_description': ogDescCtrl.text.trim(),
      'og_image_url': ogImgCtrl.text.trim(),
      'robots_directive': indexingEnabled ? robots : 'noindex, nofollow',
      'indexing_enabled': indexingEnabled,
      'json_ld': parsedJsonLd,
      'metadata': {
        ...?existingMetadata,
        'focus_keyword': focusKwCtrl.text.trim(),
        'twitter_card': twitterCardType,
        'exclude_sitemap': !includeInSitemap,
      },
    };
  }
}

/// Full 2-Column Enterprise Page SEO Studio Modal (matching master_shamiit_com + Mockups).
Future<bool> showPageSeoStudioDialog(
  BuildContext context,
  WidgetRef ref, {
  required Map<String, dynamic> page,
  InstituteWebsiteBundle? bundle,
}) async {
  final ctrl = PageSeoController(page: page);
  int editorTab = 0;
  bool serpMobile = false;
  bool saving = false;

  final resolvedBundle = bundle ??
      ref.read(instituteWebsiteProvider).valueOrNull ??
      const InstituteWebsiteBundle(
        institute: InstituteInfo(id: '', name: 'Institute Portal', code: ''),
        theme: InstituteThemeConfig(),
      );
  final instName = resolvedBundle.displayBrandName.isNotEmpty
      ? resolvedBundle.displayBrandName
      : (resolvedBundle.institute.name.isNotEmpty ? resolvedBundle.institute.name : 'Institute Portal');

  final saved = await showDialog<bool>(
    context: context,
    barrierDismissible: false,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setDlg) {
        final ct = CmsTheme.of(ctx);
        final pageTitle = (page['title'] ?? 'Untitled Page').toString();
        final pageSub = (page['subtitle'] ?? '').toString();
        final pageSlug = (page['slug'] ?? 'home').toString();
        final pageGroup = (page['page_group'] ?? 'general').toString();

        final eval = evaluatePageSeo(
          title: pageTitle,
          slug: pageSlug,
          seoTitle: ctrl.seoTitleCtrl.text,
          seoDescription: ctrl.seoDescCtrl.text,
          focusKeyword: ctrl.focusKwCtrl.text,
          canonicalUrl: ctrl.canonicalCtrl.text,
          ogImageUrl: ctrl.ogImgCtrl.text,
          indexingEnabled: ctrl.indexingEnabled,
          jsonLdText: ctrl.jsonLdCtrl.text,
        );

        final scoreColor = eval.score >= 80
            ? CmsColors.emerald
            : (eval.score >= 55 ? CmsColors.amber : CmsColors.rose);

        return Dialog(
          backgroundColor: ct.card,
          insetPadding: const EdgeInsets.all(20),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1180, maxHeight: 840),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Studio Header
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                  decoration: BoxDecoration(
                    color: ct.surfaceAlt,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
                    border: Border(bottom: BorderSide(color: ct.border)),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 40,
                            height: 40,
                            decoration: BoxDecoration(
                              color: ct.primary.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Icon(Icons.travel_explore_rounded, color: ct.primary, size: 22),
                          ),
                          const SizedBox(width: 12),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Page SEO Studio — $pageTitle', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: ct.heading)),
                              Text(
                                pageSlug == 'home' ? '/  •  $pageGroup' : '/$pageSlug  •  $pageGroup',
                                style: TextStyle(fontSize: 11.5, color: ct.textMuted),
                              ),
                            ],
                          ),
                        ],
                      ),
                      Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            decoration: BoxDecoration(
                              color: scoreColor.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(color: scoreColor.withValues(alpha: 0.45)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_outlined, size: 15, color: scoreColor),
                                const SizedBox(width: 6),
                                Text(
                                  'SEO Score: ${eval.score}/100 (${eval.passedCount}/${eval.checks.length})',
                                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: scoreColor),
                                ),
                              ],
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => setDlg(() {
                              ctrl.generateSmartSeo(
                                pageTitle: pageTitle,
                                pageSubtitle: pageSub,
                                pageGroup: pageGroup,
                                slug: pageSlug,
                                heroImgUrl: (page['hero_image_url'] ?? '').toString(),
                                instituteName: instName,
                              );
                            }),
                            icon: const Icon(Icons.auto_awesome_outlined, size: 16),
                            label: const Text('Auto-Generate Smart SEO'),
                          ),
                          IconButton(onPressed: () => Navigator.pop(ctx, false), icon: const Icon(Icons.close_rounded)),
                        ],
                      ),
                    ],
                  ),
                ),

                // Main Studio Body
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(20),
                    child: LayoutBuilder(
                      builder: (_, c) {
                        final wide = c.maxWidth >= 860;
                        final leftEditor = PageSeoStudioEditorColumn(
                          ctrl: ctrl,
                          editorTab: editorTab,
                          onTabChanged: (t) => setDlg(() => editorTab = t),
                          onChanged: () => setDlg(() {}),
                          pageTitle: pageTitle,
                          instituteName: instName,
                        );
                        final rightPreviews = PageSeoStudioPreviewColumn(
                          ctrl: ctrl,
                          eval: eval,
                          pageTitle: pageTitle,
                          pageSubtitle: pageSub,
                          pageSlug: pageSlug,
                          instituteName: instName,
                          logoUrl: resolvedBundle.displayLogoUrl,
                          serpMobile: serpMobile,
                          onToggleSerpDevice: (m) => setDlg(() => serpMobile = m),
                        );

                        if (wide) {
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(flex: 6, child: leftEditor),
                              const SizedBox(width: 18),
                              Expanded(flex: 5, child: rightPreviews),
                            ],
                          );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [leftEditor, const SizedBox(height: 18), rightPreviews],
                        );
                      },
                    ),
                  ),
                ),

                // Footer Actions
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                  decoration: BoxDecoration(
                    color: ct.surfaceAlt,
                    borderRadius: const BorderRadius.vertical(bottom: Radius.circular(18)),
                    border: Border(top: BorderSide(color: ct.border)),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
                      const SizedBox(width: 10),
                      ElevatedButton.icon(
                        onPressed: saving
                            ? null
                            : () async {
                                setDlg(() => saving = true);
                                try {
                                  final existingMeta = page['metadata'] is Map
                                      ? Map<String, dynamic>.from(page['metadata'] as Map)
                                      : const <String, dynamic>{};
                                  await ref.read(websiteCmsRepositoryProvider).updatePageFull(
                                    page['id'].toString(),
                                    {
                                      ...ctrl.toPayload(existingMetadata: existingMeta),
                                      'change_note': 'Updated via Page SEO Studio (Score ${eval.score}/100)',
                                    },
                                  );
                                  invalidateAllPublicWebsiteProviders(ref, (page['slug'] ?? '').toString());
                                  if (ctx.mounted) Navigator.pop(ctx, true);
                                } catch (e) {
                                  if (ctx.mounted) {
                                    ScaffoldMessenger.of(ctx).showSnackBar(SnackBar(content: Text('Failed to save SEO settings: $e')));
                                  }
                                } finally {
                                  if (ctx.mounted) setDlg(() => saving = false);
                                }
                              },
                        icon: const Icon(Icons.save_outlined, size: 17),
                        label: Text(saving ? 'Saving...' : 'Save SEO Settings'),
                        style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    ),
  );

  ctrl.dispose();
  if (saved == true && context.mounted) {
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Page SEO & Schema metadata saved cleanly!')));
  }
  return saved == true;
}

/// Reusable Left Editor Column (Search Meta, Social & OG, Schema JSON-LD).
class PageSeoStudioEditorColumn extends StatelessWidget {
  final PageSeoController ctrl;
  final int editorTab;
  final ValueChanged<int> onTabChanged;
  final VoidCallback onChanged;
  final String pageTitle;
  final String instituteName;

  const PageSeoStudioEditorColumn({
    super.key,
    required this.ctrl,
    required this.editorTab,
    required this.onTabChanged,
    required this.onChanged,
    required this.pageTitle,
    required this.instituteName,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final titleLen = ctrl.seoTitleCtrl.text.trim().length;
    final descLen = ctrl.seoDescCtrl.text.trim().length;
    final titleGood = titleLen >= 20 && titleLen <= 65;
    final descGood = descLen >= 70 && descLen <= 165;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CMSPillTabBar(
          selectedIndex: editorTab,
          onSelected: onTabChanged,
          tabs: const [
            ('Search Meta', Icons.search_rounded, null),
            ('Social & Open Graph', Icons.share_outlined, null),
            ('Schema JSON-LD', Icons.code_rounded, null),
          ],
        ),
        const SizedBox(height: 14),
        if (editorTab == 0)
          CMSSectionCard(
            title: 'Search Engine Optimization Meta',
            icon: Icons.manage_search_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CMSFormField(
                  label: 'Focus Keyword',
                  controller: ctrl.focusKwCtrl,
                  hint: 'e.g. CBSE admissions, science labs',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 10),
                CMSFormField(
                  label: 'SEO Title (<title>)',
                  controller: ctrl.seoTitleCtrl,
                  hint: 'Recommended: 30–60 characters',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 5),
                _lengthMeter(ct, '$titleLen / 65 characters', (titleLen / 65).clamp(0.0, 1.0), titleGood),
                const SizedBox(height: 12),
                CMSFormField(
                  label: 'SEO Meta Description',
                  controller: ctrl.seoDescCtrl,
                  maxLines: 3,
                  hint: 'Compelling summary shown under your page title in Google Search (80–160 chars)',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 5),
                _lengthMeter(ct, '$descLen / 160 characters', (descLen / 160).clamp(0.0, 1.0), descGood),
                const SizedBox(height: 12),
                CMSFormField(
                  label: 'Target Keywords (comma-separated)',
                  controller: ctrl.seoKeywordsCtrl,
                  hint: 'admissions, curriculum, campus life',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 10),
                CMSFormField(
                  label: 'Canonical URL (Optional)',
                  controller: ctrl.canonicalCtrl,
                  hint: 'e.g. /admissions/process',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 10),
                CMSLookupDropdown(
                  lookupKey: 'CMS_ROBOTS_DIRECTIVE',
                  value: ctrl.robots,
                  label: 'Robots Directive',
                  onChanged: (v) {
                    ctrl.robots = v ?? ctrl.robots;
                    onChanged();
                  },
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Allow Search Engine Indexing (index, follow)',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark),
                      ),
                    ),
                    Switch(
                      value: ctrl.indexingEnabled,
                      onChanged: (v) {
                        ctrl.indexingEnabled = v;
                        onChanged();
                      },
                    ),
                  ],
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Include URL in Dynamic XML Sitemap',
                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark),
                      ),
                    ),
                    Switch(
                      value: ctrl.includeInSitemap,
                      onChanged: (v) {
                        ctrl.includeInSitemap = v;
                        onChanged();
                      },
                    ),
                  ],
                ),
              ],
            ),
          )
        else if (editorTab == 1)
          CMSSectionCard(
            title: 'Open Graph (Facebook / LinkedIn / WhatsApp) & X Card',
            icon: Icons.share_rounded,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                CMSFormField(
                  label: 'Open Graph Title (og:title)',
                  controller: ctrl.ogTitleCtrl,
                  hint: 'Defaults to SEO Title if left blank',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 10),
                CMSFormField(
                  label: 'Open Graph Description (og:description)',
                  controller: ctrl.ogDescCtrl,
                  maxLines: 3,
                  hint: 'Defaults to Meta Description if left blank',
                  onChanged: (_) => onChanged(),
                ),
                const SizedBox(height: 12),
                CMSImageUploader(
                  label: 'Social Share Image (Recommended 1200×630)',
                  controller: ctrl.ogImgCtrl,
                  onChanged: onChanged,
                ),
                const SizedBox(height: 12),
                AppSearchableDropdown<String>(
                  value: ctrl.twitterCardType,
                  items: const ['summary_large_image', 'summary'],
                  itemLabel: (v) => v == 'summary_large_image' ? 'Summary Card with Large Image' : 'Compact Summary Card',
                  label: 'X / Twitter Card Type',
                  onChanged: (v) {
                    ctrl.twitterCardType = v ?? 'summary_large_image';
                    onChanged();
                  },
                ),
              ],
            ),
          )
        else
          CMSSectionCard(
            title: 'Schema.org Structured Data (JSON-LD)',
            icon: Icons.data_object_rounded,
            trailing: OutlinedButton.icon(
              onPressed: () {
                ctrl.generateJsonLd(instituteName: instituteName, pageTitle: pageTitle);
                onChanged();
              },
              icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
              label: const Text('Generate Schema', style: TextStyle(fontSize: 12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSearchableDropdown<String>(
                  value: ctrl.schemaType,
                  items: const ['WebPage', 'EducationalOrganization', 'AboutPage', 'ContactPage', 'Course', 'FAQPage', 'Event'],
                  itemLabel: (s) => '@type: $s',
                  label: 'Schema.org Entity Type',
                  onChanged: (v) {
                    ctrl.schemaType = v ?? 'WebPage';
                    onChanged();
                  },
                ),
                const SizedBox(height: 10),
                Text('JSON-LD Payload', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                const SizedBox(height: 6),
                TextField(
                  controller: ctrl.jsonLdCtrl,
                  maxLines: 10,
                  onChanged: (_) => onChanged(),
                  style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: ct.textDark),
                  decoration: InputDecoration(
                    hintText: '{"@context": "https://schema.org", "@type": "WebPage", ...}',
                    hintStyle: TextStyle(color: ct.textMuted),
                    filled: true,
                    fillColor: ct.inputFill,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: ct.border)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(10), borderSide: BorderSide(color: ct.border)),
                  ),
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton.icon(
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: ctrl.jsonLdCtrl.text));
                      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('JSON-LD copied to clipboard.')));
                    },
                    icon: const Icon(Icons.copy_rounded, size: 14),
                    label: const Text('Copy JSON-LD', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _lengthMeter(CmsTheme ct, String label, double progress, bool optimal) {
    final c = optimal ? CmsColors.emerald : CmsColors.amber;
    return Row(
      children: [
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(value: progress, minHeight: 5, color: c, backgroundColor: ct.surfaceAlt),
          ),
        ),
        const SizedBox(width: 8),
        Text(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c)),
      ],
    );
  }
}

/// Reusable Right Preview & Audit Column (Google SERP Card, Social Card & 8-Check Audit).
class PageSeoStudioPreviewColumn extends StatelessWidget {
  final PageSeoController ctrl;
  final PageSeoEvaluation eval;
  final String pageTitle;
  final String pageSubtitle;
  final String pageSlug;
  final String instituteName;
  final String logoUrl;
  final bool serpMobile;
  final ValueChanged<bool> onToggleSerpDevice;

  const PageSeoStudioPreviewColumn({
    super.key,
    required this.ctrl,
    required this.eval,
    required this.pageTitle,
    required this.pageSubtitle,
    required this.pageSlug,
    required this.instituteName,
    required this.logoUrl,
    required this.serpMobile,
    required this.onToggleSerpDevice,
  });

  @override
  Widget build(BuildContext context) {
    final ct = CmsTheme.of(context);
    final effTitle = ctrl.seoTitleCtrl.text.trim().isNotEmpty ? ctrl.seoTitleCtrl.text.trim() : '$pageTitle | $instituteName';
    final effDesc = ctrl.seoDescCtrl.text.trim().isNotEmpty
        ? ctrl.seoDescCtrl.text.trim()
        : (pageSubtitle.trim().isNotEmpty
            ? pageSubtitle.replaceAll('{institute_name}', instituteName)
            : 'SEO meta description preview appears here in Google Search & Bing results.');
    final effPath = pageSlug == 'home' || pageSlug.isEmpty ? '' : pageSlug;
    final displayUrl = effPath.isEmpty ? instituteName.toLowerCase().replaceAll(' ', '') : '${instituteName.toLowerCase().replaceAll(' ', '')} › $effPath';

    final ogTitle = ctrl.ogTitleCtrl.text.trim().isNotEmpty ? ctrl.ogTitleCtrl.text.trim() : effTitle;
    final ogDesc = ctrl.ogDescCtrl.text.trim().isNotEmpty ? ctrl.ogDescCtrl.text.trim() : effDesc;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 1. Google / Bing SERP Preview Card
        CMSSectionCard(
          title: 'Live Google SERP Preview',
          icon: Icons.public_rounded,
          trailing: SegmentedButton<bool>(
            segments: const [
              ButtonSegment(value: false, icon: Icon(Icons.desktop_windows_rounded, size: 14), label: Text('Desktop', style: TextStyle(fontSize: 11))),
              ButtonSegment(value: true, icon: Icon(Icons.phone_iphone_rounded, size: 14), label: Text('Mobile', style: TextStyle(fontSize: 11))),
            ],
            selected: {serpMobile},
            onSelectionChanged: (s) => onToggleSerpDevice(s.first),
          ),
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              width: serpMobile ? 340 : double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFFDDE6F2)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      WebsiteMediaImage(url: logoUrl, fallbackAsset: 'brand_crest_logo.png', width: 22, height: 22, borderRadius: BorderRadius.circular(6)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(instituteName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF1F2937))),
                            Text('https://$displayUrl', maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: Color(0xFF006621))),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    effTitle,
                    maxLines: serpMobile ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: Color(0xFF1A0DAB)),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    effDesc,
                    maxLines: serpMobile ? 3 : 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, color: Color(0xFF4D5156), height: 1.4),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 2. Social Share Card Preview
        CMSSectionCard(
          title: 'Social Share / Open Graph Card',
          icon: Icons.share_outlined,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFDDE6F2)),
            ),
            clipBehavior: Clip.antiAlias,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                WebsiteMediaImage(
                  url: ctrl.ogImgCtrl.text.trim(),
                  fallbackAsset: 'subpage_hero_campus.png',
                  height: 118,
                  width: double.infinity,
                  fit: BoxFit.cover,
                ),
                Padding(
                  padding: const EdgeInsets.all(11),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(instituteName.toUpperCase(), style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: Color(0xFF64748B), letterSpacing: 0.6)),
                      const SizedBox(height: 2),
                      Text(ogTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF0F172A))),
                      const SizedBox(height: 2),
                      Text(ogDesc, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: Color(0xFF475569))),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),

        // 3. 8-Point SEO Audit Checklist
        CMSSectionCard(
          title: 'Real-Time SEO Readiness (${eval.score}/100)',
          icon: Icons.fact_check_outlined,
          child: Column(
            children: [
              for (final c in eval.checks)
                Padding(
                  padding: const EdgeInsets.only(bottom: 7),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: Icon(
                          c.$2 ? Icons.check_circle_rounded : Icons.info_outline_rounded,
                          size: 16,
                          color: c.$2 ? CmsColors.emerald : CmsColors.amber,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(c.$1, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.heading)),
                            Text(c.$3, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 11, color: ct.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
