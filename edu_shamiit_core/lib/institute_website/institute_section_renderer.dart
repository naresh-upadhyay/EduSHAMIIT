import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_website_models.dart';
import 'institute_website_shell.dart';

/// Renders all DB-driven homepage & CMS sections pixel-faithfully across mobile,
/// tablet, and desktop viewports with zero hardcoded institution strings.
class InstituteSectionRenderer extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final List<WebsitePageSection> sections;

  const InstituteSectionRenderer({
    super.key,
    required this.bundle,
    required this.sections,
  });

  @override
  Widget build(BuildContext context) {
    if (sections.isEmpty) {
      return _EmptyHomepageFallback(bundle: bundle);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: sections.map((sec) => _buildSection(context, sec)).toList(),
    );
  }

  Widget _buildSection(BuildContext context, WebsitePageSection sec) {
    final w = MediaQuery.of(context).size.width;
    if (sec.styleConfig['hide_mobile'] == true && w < 768) return const SizedBox.shrink();
    if (sec.styleConfig['hide_tablet'] == true && w >= 768 && w < 1024) return const SizedBox.shrink();
    if (sec.styleConfig['hide_desktop'] == true && w >= 1024) return const SizedBox.shrink();

    final rawChild = _resolveSectionWidget(context, sec);
    final bgHex = (sec.styleConfig['background_color'] ?? '').toString().trim();
    final padY = double.tryParse((sec.styleConfig['padding_y'] ?? '').toString());
    final padX = double.tryParse((sec.styleConfig['padding_x'] ?? '').toString());
    final marginY = double.tryParse((sec.styleConfig['margin_y'] ?? '').toString());
    final widthMode = (sec.styleConfig['width_mode'] ?? '').toString();
    final boxed = widthMode == 'boxed' || widthMode == 'narrow';
    final borderRadius = double.tryParse((sec.styleConfig['border_radius'] ?? '').toString());
    final showBorder = sec.styleConfig['border_enabled'] == true;
    final borderColorHex = (sec.styleConfig['border_color'] ?? '').toString().trim();
    final bgImg = (sec.styleConfig['background_image'] ?? '').toString().trim();

    if (bgHex.isEmpty && padY == null && padX == null && marginY == null && !boxed && !showBorder && bgImg.isEmpty) {
      return rawChild;
    }

    final bgColor = bgHex.isNotEmpty ? parseWebsiteHexColor(bgHex, Colors.transparent) : null;
    Widget wrapped = rawChild;
    if (boxed) {
      wrapped = Center(
        child: ConstrainedBox(
          constraints: BoxConstraints(maxWidth: widthMode == 'narrow' ? 960 : 1280),
          child: wrapped,
        ),
      );
    }
    if (bgColor != null || padY != null || padX != null || showBorder || bgImg.isNotEmpty || (borderRadius != null && borderRadius > 0)) {
      final radius = (borderRadius ?? 0).clamp(0.0, 32.0);
      wrapped = Container(
        width: double.infinity,
        margin: marginY != null ? EdgeInsets.symmetric(vertical: marginY.clamp(0.0, 80.0)) : null,
        padding: (padY != null || padX != null)
            ? EdgeInsets.symmetric(
                horizontal: (padX ?? 0).clamp(0.0, 72.0),
                vertical: (padY ?? 0).clamp(0.0, 120.0),
              )
            : null,
        decoration: BoxDecoration(
          color: bgColor,
          borderRadius: radius > 0 ? BorderRadius.circular(radius) : null,
          border: showBorder
              ? Border.all(
                  color: borderColorHex.isNotEmpty
                      ? parseWebsiteHexColor(borderColorHex, WebsiteColors.border)
                      : WebsiteColors.border,
                )
              : null,
        ),
        child: wrapped,
      );
    } else if (marginY != null) {
      wrapped = Padding(
        padding: EdgeInsets.symmetric(vertical: marginY.clamp(0.0, 80.0)),
        child: wrapped,
      );
    }
    return wrapped;
  }

  Widget _resolveSectionWidget(BuildContext context, WebsitePageSection sec) {
    final t = sec.sectionType.toLowerCase().trim();
    switch (t) {
      case 'split_hero':
      case 'hero_split_carousel':
      case 'hero':
      case 'hero_full':
      case 'hero_overlay':
        return _SplitHeroSection(bundle: bundle, section: sec);
      case 'quick_strip':
      case 'quick_cards_4':
      case 'quick_links':
        return _QuickStripSection(bundle: bundle, section: sec);
      case 'image_text':
      case 'about_split':
      case 'legacy_split':
      case 'text_image':
      case 'principal_message':
        return _AboutLegacyImageTextSection(bundle: bundle, section: sec);
      case 'programme_cards':
      case 'academic_stages':
      case 'programmes_5col':
      case 'grade_cards':
        return _ProgrammeStagesSection(bundle: bundle, section: sec);
      case 'event_cards':
      case 'events':
        return _EventsCardsSection(bundle: bundle, section: sec);
      case 'news_cards':
      case 'news_events_split':
      case 'news':
        return _NewsCardsSection(bundle: bundle, section: sec);
      case 'gallery_grid':
      case 'gallery_preview':
      case 'image_gallery':
        return _GalleryGridSection(bundle: bundle, section: sec);
      case 'testimonial_slider':
      case 'testimonials':
        return _TestimonialsSection(bundle: bundle, section: sec);
      case 'cta_banner':
      case 'campus_visit_cta':
        return _CtaBannerSection(bundle: bundle, section: sec);
      case 'facilities_showcase':
      case 'facilities_grid':
        return _FacilitiesShowcaseSection(bundle: bundle, section: sec);
      case 'faq_accordion':
        return _FaqAccordionSection(bundle: bundle, section: sec);
      case 'rich_text':
      case 'custom_html_sandbox':
        return _RichTextSection(section: sec);
      case 'heading_block':
        return _HeadingBlockSection(section: sec);
      case 'image_block':
      case 'video_block':
        return _MediaEmbedSection(section: sec, isVideo: t == 'video_block');
      case 'divider_block':
        return _DividerSpacerSection(section: sec, isSpacer: false);
      case 'spacer_block':
        return _DividerSpacerSection(section: sec, isSpacer: true);
      case 'button_cta':
        return _ButtonCtaSection(bundle: bundle, section: sec);
      case 'quote_block':
        return _QuoteBlockSection(bundle: bundle, section: sec);
      case 'two_col_content':
      case 'three_col_content':
      case 'feature_cards':
      case 'icon_grid':
      case 'vision_mission':
        return _MultiColumnFeatureSection(bundle: bundle, section: sec, cols: t == 'two_col_content' || t == 'vision_mission' ? 2 : 3);
      case 'stats_counter':
        return _StatsCounterSection(bundle: bundle, section: sec);
      case 'timeline':
        return _TimelineSection(bundle: bundle, section: sec);
      case 'leadership_grid':
      case 'achievements_grid':
      case 'accreditation_grid':
      case 'student_support':
      case 'sports_grid':
      case 'clubs_grid':
      case 'activities_grid':
      case 'student_life_grid':
      case 'announcements_list':
      case 'downloads_list':
        return _DynamicFeedSection(bundle: bundle, section: sec, feedType: t);
      case 'contact_info_block':
        return _ContactInfoSection(bundle: bundle, section: sec);
      case 'enquiry_form':
        return _LiveDynamicFormSection(bundle: bundle, section: sec);
      case 'newsletter_box':
        return _NewsletterBoxSection(bundle: bundle, section: sec);
      case 'academic_calendar':
      case 'year_at_glance':
      case 'curriculum_framework':
      case 'grade_explorer':
      case 'assessment_overview':
      case 'teaching_methodology':
      case 'student_support_grid':
      case 'about_overview':
      case 'principal_message_view':
      case 'leadership_team':
      case 'journey_timeline':
      case 'accreditations_showcase':
      case 'policies_directory':
      case 'admission_overview':
      case 'admission_process':
      case 'eligibility_criteria':
      case 'fee_structure_matrix':
      case 'important_dates_list':
      case 'downloads_repository':
      case 'faq_directory':
      case 'admissions_contact_card':
      case 'campus_life_explorer':
      case 'facilities_explorer':
      case 'news_events_explorer':
      case 'contact_map_section':
        return _SubpageModulePreviewCard(bundle: bundle, section: sec);
      default:
        return _GenericCardGridSection(bundle: bundle, section: sec);
    }
  }
}

class _EmptyHomepageFallback extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  const _EmptyHomepageFallback({required this.bundle});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 64),
      color: Colors.white,
      child: Center(
        child: Column(
          children: [
            WebsiteMediaImage(
              url: bundle.displayLogoUrl,
              fallbackAsset: 'brand_crest_logo.png',
              width: 72,
              height: 72,
            ),
            const SizedBox(height: 16),
            Text(
              bundle.displayBrandName.isNotEmpty ? bundle.displayBrandName : 'Welcome',
              style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: bundle.theme.primaryDark),
            ),
            const SizedBox(height: 8),
            Text(bundle.displayTagline, style: const TextStyle(color: WebsiteColors.textMuted)),
            const SizedBox(height: 24),
            ElevatedButton(
              onPressed: () => context.go('/admissions/apply'),
              style: ElevatedButton.styleFrom(backgroundColor: bundle.theme.primary, foregroundColor: Colors.white),
              child: const Text('Apply for Admission'),
            ),
          ],
        ),
      ),
    );
  }
}

/// 1. Split Curved-Arch Hero (`split_hero`)
class _SplitHeroSection extends StatefulWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _SplitHeroSection({required this.bundle, required this.section});

  @override
  State<_SplitHeroSection> createState() => _SplitHeroSectionState();
}

class _SplitHeroSectionState extends State<_SplitHeroSection> {
  int _slideIdx = 0;

  @override
  Widget build(BuildContext context) {
    final cfg = widget.section.config;
    final primary = widget.bundle.theme.primary;
    final primaryDark = widget.bundle.theme.primaryDark;
    final w = MediaQuery.of(context).size.width;

    final slides = (cfg['slides'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final cur = slides.isNotEmpty ? slides[_slideIdx % slides.length] : const <String, dynamic>{};

    final eyebrow = cfg['hide_eyebrow'] == true
        ? ''
        : (cur['eyebrow'] ?? cfg['eyebrow'] ?? cfg['badge_text'] ?? 'A Premier School for Holistic Education').toString();
    final headline = (cur['headline'] ?? cur['title'] ?? cfg['title'] ?? widget.bundle.displayBrandName).toString();
    final subtitle = (cur['subtitle'] ?? cfg['subtitle'] ?? widget.bundle.displayTagline).toString();
    final heroImage = (cur['image_url'] ?? cfg['image_url'] ?? cfg['hero_image_url'] ?? '/api/v1/public/media-asset/home_hero_students.png').toString();
    final primaryCtaLabel = (cur['primary_cta_label'] ?? cur['primary_label'] ?? cfg['primary_label'] ?? 'Apply for Admission').toString();
    final primaryCtaRoute = (cur['primary_cta_route'] ?? cur['primary_route'] ?? cfg['primary_route'] ?? '/admissions/apply').toString();
    final secondaryCtaLabel = (cur['secondary_cta_label'] ?? cur['secondary_label'] ?? cfg['secondary_label'] ?? 'Explore Our School').toString();
    final secondaryCtaRoute = (cur['secondary_cta_route'] ?? cur['secondary_route'] ?? cfg['secondary_route'] ?? '/about').toString();
    final highlights = cfg['hide_highlights'] == true
        ? const <Map<String, dynamic>>[]
        : (cfg['highlights'] as List? ?? cfg['stats'] as List? ?? const [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

    return Container(
      width: double.infinity,
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          colors: [Color(0xFFD6E6FC), Color(0xFFEAF2FE), Color(0xFFF6F9FF)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Builder(
              builder: (context) {
                final twoCol = WebsiteAvailableWidth.of(context) >= 900;

                final leftColumn = Padding(
                  padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 20, 36, twoCol ? 28 : 20, 38),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (eyebrow.trim().isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.85),
                            borderRadius: BorderRadius.circular(999),
                            border: Border.all(color: primary.withValues(alpha: 0.2)),
                          ),
                          child: Text(
                            eyebrow,
                            style: TextStyle(color: primaryDark, fontSize: 12.5, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                      Text(
                        headline,
                        style: TextStyle(
                          fontSize: twoCol ? 42 : 30,
                          fontWeight: FontWeight.w900,
                          color: WebsiteColors.navyDark,
                          height: 1.12,
                          letterSpacing: -0.6,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Text(
                        subtitle,
                        style: const TextStyle(fontSize: 15, color: Color(0xFF334155), height: 1.55),
                      ),
                      const SizedBox(height: 24),
                      Wrap(
                        spacing: 12,
                        runSpacing: 10,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [primary, primaryDark]),
                              borderRadius: BorderRadius.circular(10),
                              boxShadow: [
                                BoxShadow(color: primary.withValues(alpha: 0.3), blurRadius: 12, offset: const Offset(0, 4)),
                              ],
                            ),
                            child: ElevatedButton.icon(
                              onPressed: () => context.go(primaryCtaRoute),
                              icon: const Icon(Icons.arrow_forward_rounded, size: 17),
                              label: Text(primaryCtaLabel),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: Colors.transparent,
                                shadowColor: Colors.transparent,
                                foregroundColor: Colors.white,
                                padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                                textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                              ),
                            ),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => context.go(secondaryCtaRoute),
                            icon: Icon(Icons.play_circle_filled_rounded, size: 19, color: primary),
                            label: Text(secondaryCtaLabel),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: WebsiteColors.navyDark,
                              backgroundColor: Colors.white.withValues(alpha: 0.92),
                              side: const BorderSide(color: Color(0xFFCBD5E1)),
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 15),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                              textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                            ),
                          ),
                        ],
                      ),
                      if (highlights.isNotEmpty) ...[
                        const SizedBox(height: 24),
                        WebsiteResponsiveGrid(
                          itemCount: highlights.length,
                          desktopCols: highlights.length.clamp(1, 4),
                          tabletCols: 4,
                          mobileCols: 2,
                          desktopBreakpoint: 560,
                          tabletBreakpoint: 420,
                          spacing: 14,
                          runSpacing: 12,
                          itemBuilder: (_, idx) {
                            final h = highlights[idx];
                            return Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 42,
                                  height: 42,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.88),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: const Color(0xFFBFDBFE)),
                                  ),
                                  child: Icon(resolveWebsiteIcon(h['icon']?.toString()), color: primary, size: 22),
                                ),
                                const SizedBox(height: 7),
                                Text(
                                  (h['title'] ?? h['label'] ?? '').toString(),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark, height: 1.25),
                                ),
                              ],
                            );
                          },
                        ),
                      ],
                    ],
                  ),
                );

                final rightArchPhoto = SizedBox(
                  height: twoCol ? 425 : 275,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned.fill(
                        left: twoCol ? 8 : 16,
                        top: 10,
                        right: twoCol ? 16 : 16,
                        bottom: 0,
                        child: Container(
                          decoration: const BoxDecoration(
                            color: Color(0xFF60A5FA),
                            borderRadius: BorderRadius.only(
                              topLeft: Radius.circular(320),
                              bottomLeft: Radius.circular(220),
                            ),
                          ),
                          padding: const EdgeInsets.only(left: 10, top: 8),
                          child: ClipRRect(
                            borderRadius: const BorderRadius.only(
                              topLeft: Radius.circular(310),
                              bottomLeft: Radius.circular(210),
                            ),
                            child: WebsiteMediaImage(
                              url: heroImage,
                              fallbackAsset: 'home_hero_students.png',
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                      ),
                      if (slides.length > 1)
                        Positioned(
                          right: 12,
                          bottom: 8,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              color: primaryDark.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(999),
                              boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                InkWell(
                                  onTap: () => setState(() => _slideIdx = (_slideIdx - 1 + slides.length) % slides.length),
                                  child: const Icon(Icons.chevron_left_rounded, size: 18, color: Colors.white),
                                ),
                                const SizedBox(width: 6),
                                for (int i = 0; i < slides.length; i++)
                                  GestureDetector(
                                    onTap: () => setState(() => _slideIdx = i),
                                    child: Container(
                                      width: i == _slideIdx ? 18 : 7,
                                      height: 7,
                                      margin: const EdgeInsets.symmetric(horizontal: 3),
                                      decoration: BoxDecoration(
                                        color: i == _slideIdx ? Colors.white : Colors.white54,
                                        borderRadius: BorderRadius.circular(999),
                                      ),
                                    ),
                                  ),
                                const SizedBox(width: 6),
                                InkWell(
                                  onTap: () => setState(() => _slideIdx = (_slideIdx + 1) % slides.length),
                                  child: const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );

                if (twoCol) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 5, child: leftColumn),
                      Expanded(flex: 6, child: rightArchPhoto),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    rightArchPhoto,
                    leftColumn,
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 2. 4-Card Quick Access Strip (`quick_strip`) — zero `color` + `decoration` collision
class _QuickStripSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _QuickStripSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final items = (section.config['items'] as List? ?? section.config['cards'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (items.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.of(context).size.width;

    return Container(
      width: double.infinity,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 22),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(bottom: BorderSide(color: WebsiteColors.border)),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: WebsiteResponsiveGrid(
              itemCount: items.length,
              desktopCols: 4,
              tabletCols: 2,
              mobileCols: 1,
              desktopBreakpoint: 960,
              tabletBreakpoint: 540,
              spacing: 16,
              runSpacing: 12,
              itemBuilder: (_, idx) {
                final card = items[idx];
                final tint = parseWebsiteHexColor(card['tint']?.toString(), Colors.white);
                final iconBg = parseWebsiteHexColor(card['icon_bg']?.toString(), const Color(0xFFEFF6FF));
                final iconFg = parseWebsiteHexColor(card['icon_fg']?.toString(), bundle.theme.primary);
                final ctaLabel = (card['cta'] ?? 'Learn More').toString();

                return InkWell(
                  onTap: () => context.go((card['route'] ?? '/').toString()),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                    decoration: BoxDecoration(
                      color: tint,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: WebsiteColors.border),
                      boxShadow: [
                        BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2)),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(11)),
                          child: Icon(resolveWebsiteIcon(card['icon']?.toString()), color: iconFg, size: 22),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((card['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                              const SizedBox(height: 2),
                              Text((card['subtitle'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                              const SizedBox(height: 5),
                              Row(
                                children: [
                                  Flexible(child: Text(ctaLabel, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: bundle.theme.primary))),
                                  const SizedBox(width: 3),
                                  Icon(Icons.arrow_forward_rounded, size: 13, color: bundle.theme.primary),
                                ],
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
          ),
        ),
      ),
    );
  }
}

/// 3. About Our School (`image_text`)
class _AboutLegacyImageTextSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _AboutLegacyImageTextSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final w = MediaQuery.of(context).size.width;
    final stats = (cfg['stats'] as List? ?? cfg['metrics'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final bullets = (cfg['bullets'] as List? ?? const []).map((e) => e.toString()).toList();
    final primary = bundle.theme.primary;
    final primaryDark = bundle.theme.primaryDark;

    return Container(
      width: double.infinity,
      color: WebsiteColors.pageBg,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Builder(
              builder: (context) {
                final maxW = WebsiteAvailableWidth.of(context);
                final left = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WebsiteSectionHeading(
                      eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'About Our School').toString(),
                      title: (cfg['title'] ?? section.title).toString(),
                      subtitle: (cfg['subtitle'] ?? section.subtitle).toString().trim().isEmpty
                          ? null
                          : (cfg['subtitle'] ?? section.subtitle).toString(),
                    ),
                    if ((cfg['body'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(cfg['body'].toString(), style: const TextStyle(fontSize: 14, color: WebsiteColors.textMuted, height: 1.6)),
                    ],
                    if (cfg['hide_bullets'] != true && bullets.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      for (final b in bullets)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 7),
                          child: Row(
                            children: [
                              Icon(Icons.check_rounded, size: 17, color: primary),
                              const SizedBox(width: 8),
                              Expanded(child: Text(b, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: WebsiteColors.textDark))),
                            ],
                          ),
                        ),
                    ],
                    if (cfg['hide_primary_cta'] != true) ...[
                      const SizedBox(height: 18),
                      DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: [primary, primaryDark]),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: ElevatedButton.icon(
                          onPressed: () => context.go((cfg['primary_route'] ?? cfg['cta_route'] ?? '/about').toString()),
                          icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                          label: Text((cfg['primary_label'] ?? cfg['cta_label'] ?? 'Know More About Us').toString()),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.transparent,
                            shadowColor: Colors.transparent,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                          ),
                        ),
                      ),
                    ],
                  ],
                );

                final middleImg = Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(18),
                    boxShadow: [
                      BoxShadow(color: primaryDark.withValues(alpha: 0.1), blurRadius: 20, offset: const Offset(0, 8)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: SizedBox(
                      height: 300,
                      width: double.infinity,
                      child: WebsiteMediaImage(
                        url: (cfg['image_url'] ?? '/api/v1/public/media-asset/home_about_campus.png').toString(),
                        fallbackAsset: 'home_about_campus.png',
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                );

                final rightKpis = Column(
                  children: [
                    for (final m in stats)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 11),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: WebsiteColors.border),
                            boxShadow: [
                              BoxShadow(color: primaryDark.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 2)),
                            ],
                          ),
                          child: Row(
                            children: [
                              Container(
                                width: 42,
                                height: 42,
                                decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10)),
                                child: Icon(resolveWebsiteIcon(m['icon']?.toString(), fallback: Icons.star_rounded), color: primary, size: 21),
                              ),
                              const SizedBox(width: 14),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((m['value'] ?? '').toString(), style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                                    Text((m['label'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                  ],
                );

                final hideImg = cfg['hide_image'] == true;
                final hideStats = cfg['hide_stats'] == true || stats.isEmpty;

                if (maxW >= 960) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 4, child: left),
                      if (!hideImg) ...[
                        const SizedBox(width: 26),
                        Expanded(flex: 4, child: middleImg),
                      ],
                      if (!hideStats) ...[
                        const SizedBox(width: 22),
                        Expanded(flex: 3, child: rightKpis),
                      ],
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    left,
                    if (!hideImg) ...[const SizedBox(height: 20), middleImg],
                    if (!hideStats) ...[const SizedBox(height: 18), rightKpis],
                  ],
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

/// 4. 5 Pastel Stage Cards (`programme_cards`)
class _ProgrammeStagesSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _ProgrammeStagesSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final stages = (customItems.isNotEmpty
            ? customItems
            : (cfg['stages'] as List? ?? cfg['programmes'] as List? ?? bundle.feedList('programmes')))
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (stages.isEmpty) return const SizedBox.shrink();

    final w = MediaQuery.of(context).size.width;
    const cardStyles = [
      (Color(0xFFFFF5F6), Color(0xFFFCE7EA), Color(0xFFE11D48)),
      (Color(0xFFF4F8FF), Color(0xFFDCEAFE), Color(0xFF1D63DC)),
      (Color(0xFFF2FBF6), Color(0xFFD1FAE5), Color(0xFF059669)),
      (Color(0xFFF7F4FF), Color(0xFFEDE9FE), Color(0xFF7C3AED)),
      (Color(0xFFFFFBF0), Color(0xFFFEF3C7), Color(0xFFD97706)),
    ];

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Academics').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                ),
                const SizedBox(height: 24),
                WebsiteResponsiveGrid(
                  itemCount: stages.take(((cfg['limit'] as num?)?.toInt() ?? 10).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 5).clamp(1, 5),
                  tabletCols: 3,
                  mobileCols: 1,
                  desktopBreakpoint: 1040,
                  tabletBreakpoint: 620,
                  spacing: 14,
                  runSpacing: 14,
                  itemBuilder: (_, idx) {
                    final st = stages[idx];
                    final stStyle = cardStyles[idx % cardStyles.length];
                    return InkWell(
                      onTap: () => context.go('/academics/grades'),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        padding: const EdgeInsets.all(18),
                        decoration: BoxDecoration(
                          color: stStyle.$1,
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: stStyle.$2, width: 1.3),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(color: stStyle.$2, borderRadius: BorderRadius.circular(12)),
                              child: Icon(resolveWebsiteIcon(st['icon']?.toString(), fallback: Icons.school_rounded), color: stStyle.$3, size: 22),
                            ),
                            const SizedBox(height: 14),
                            Text((st['name'] ?? st['title'] ?? '').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            if ((st['academic_level'] ?? '').toString().isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text('(${st['academic_level']})', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark.withValues(alpha: 0.78))),
                            ],
                            const SizedBox(height: 8),
                            Text(
                              (st['summary'] ?? st['description'] ?? '').toString(),
                              style: const TextStyle(fontSize: 12.8, color: WebsiteColors.textMuted, height: 1.45),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 5. Upcoming Events (`event_cards`)
class _EventsCardsSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _EventsCardsSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final events = customItems.isNotEmpty ? customItems : bundle.feedList('events');
    if (events.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.of(context).size.width;

    return Container(
      width: double.infinity,
      color: WebsiteColors.pageBg,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Events Calendar').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: cfg['hide_cta'] == true
                      ? null
                      : OutlinedButton.icon(
                          onPressed: () => context.go((cfg['trailing_route'] ?? cfg['cta_route'] ?? '/campus-life/events').toString()),
                          icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                          label: Text((cfg['trailing_label'] ?? cfg['cta_label'] ?? 'View Full Calendar').toString()),
                        ),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: events.take(((cfg['limit'] as num?)?.toInt() ?? 6).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 3).clamp(1, 5),
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 960,
                  tabletBreakpoint: 580,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final ev = events[idx];
                    return Container(
                      padding: const EdgeInsets.all(16),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: WebsiteColors.border),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 72,
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(colors: [bundle.theme.primaryDark, bundle.theme.primary]),
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.event_rounded, size: 18, color: Colors.white70),
                                const SizedBox(height: 4),
                                Text(
                                  _formatCompactEventDate((ev['event_date'] ?? '').toString()),
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800, height: 1.2),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if ((ev['category'] ?? '').toString().isNotEmpty)
                                  Text(ev['category'].toString().toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: bundle.theme.primary)),
                                Text((ev['title'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                const SizedBox(height: 4),
                                Text((ev['description'] ?? ev['location'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 6. Latest News & Notices (`news_cards`)
class _NewsCardsSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _NewsCardsSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final news = customItems.isNotEmpty ? customItems : bundle.feedList('news');
    if (news.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.of(context).size.width;

    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Campus News').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: cfg['hide_cta'] == true
                      ? null
                      : OutlinedButton(
                          onPressed: () => context.go((cfg['trailing_route'] ?? cfg['cta_route'] ?? '/news-events').toString()),
                          child: Text((cfg['trailing_label'] ?? cfg['cta_label'] ?? 'All News & Notices').toString()),
                        ),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: news.take(((cfg['limit'] as num?)?.toInt() ?? 3).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 3).clamp(1, 5),
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 900,
                  tabletBreakpoint: 560,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final n = news[idx];
                    return InkWell(
                      onTap: () => context.go('/news-events'),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: WebsiteColors.border),
                          boxShadow: [
                            BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.04), blurRadius: 8, offset: const Offset(0, 3)),
                          ],
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WebsiteMediaImage(url: (n['image_url'] ?? n['featured_image_url'] ?? '').toString(), height: 155, width: double.infinity),
                            Padding(
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                                    decoration: BoxDecoration(color: const Color(0xFFE5EFFD), borderRadius: BorderRadius.circular(999)),
                                    child: Text((n['category'] ?? 'News').toString(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: bundle.theme.primary)),
                                  ),
                                  const SizedBox(height: 8),
                                  Text((n['title'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  const SizedBox(height: 5),
                                  WebsiteFormattedText(
                                    text: (n['summary'] ?? n['excerpt'] ?? '').toString(),
                                    bundle: bundle,
                                    maxLines: 3,
                                    baseStyle: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 7. Campus Gallery Grid (`gallery_grid`)
class _GalleryGridSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _GalleryGridSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final albums = customItems.isNotEmpty ? customItems : bundle.feedList('gallery');
    final w = MediaQuery.of(context).size.width;
    if (albums.isEmpty) return const SizedBox.shrink();

    return Container(
      width: double.infinity,
      color: WebsiteColors.pageBg,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Campus Life Gallery').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: cfg['hide_cta'] == true
                      ? null
                      : OutlinedButton(
                          onPressed: () => context.go((cfg['trailing_route'] ?? cfg['cta_route'] ?? '/campus-life/gallery').toString()),
                          child: Text((cfg['trailing_label'] ?? cfg['cta_label'] ?? 'Explore Full Gallery').toString()),
                        ),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: albums.take(((cfg['limit'] as num?)?.toInt() ?? 6).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 3).clamp(1, 5),
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 900,
                  tabletBreakpoint: 560,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final al = albums[idx];
                    return InkWell(
                      onTap: () => context.go('/campus-life/gallery'),
                      borderRadius: BorderRadius.circular(14),
                      child: SizedBox(
                        height: 205,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              WebsiteMediaImage(url: (al['cover_image_url'] ?? '').toString(), fit: BoxFit.cover),
                              Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    colors: [Colors.transparent, Colors.black87],
                                    begin: Alignment.center,
                                    end: Alignment.bottomCenter,
                                  ),
                                ),
                              ),
                              Positioned(
                                left: 14,
                                right: 14,
                                bottom: 12,
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((al['title'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w800)),
                                    if ((al['category'] ?? '').toString().isNotEmpty && (al['category'] ?? '').toString().toLowerCase() != (al['title'] ?? '').toString().toLowerCase())
                                      Text(al['category'].toString(), style: const TextStyle(color: Colors.white70, fontSize: 11.5)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 8. Testimonials (`testimonial_slider`)
class _TestimonialsSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _TestimonialsSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final items = customItems.isNotEmpty ? customItems : bundle.feedList('testimonials');
    if (items.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.of(context).size.width;

    final alignStr = (section.styleConfig['text_align'] ?? 'center').toString();
    final tAlign = alignStr == 'left'
        ? TextAlign.start
        : (alignStr == 'right' ? TextAlign.end : TextAlign.center);
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Community Voices').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  textAlign: tAlign,
                ),
                if ((cfg['description'] ?? '').toString().trim().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    cfg['description'].toString(),
                    textAlign: tAlign,
                    style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted),
                  ),
                ],
                const SizedBox(height: 24),
                WebsiteResponsiveGrid(
                  itemCount: items.take(((cfg['limit'] as num?)?.toInt() ?? 3).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 3).clamp(1, 5),
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 900,
                  tabletBreakpoint: 580,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final t = items[idx];
                    final starCount = ((t['rating'] as num?)?.toInt() ?? 5).clamp(1, 5);
                    final itemBadge = (t['badge'] ?? t['tag'] ?? t['category'] ?? '').toString().trim();
                    return Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: WebsiteColors.pageBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: WebsiteColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  for (int s = 0; s < starCount; s++)
                                    const Icon(Icons.star_rounded, size: 17, color: WebsiteColors.amber),
                                  if (itemBadge.isNotEmpty) ...[
                                    const Spacer(),
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(color: const Color(0xFFE5EFFD), borderRadius: BorderRadius.circular(999)),
                                      child: Text(itemBadge, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: bundle.theme.primary)),
                                    ),
                                  ],
                                ],
                              ),
                              const SizedBox(height: 10),
                              WebsiteFormattedText(
                                text: '“${t['summary'] ?? t['body_md'] ?? t['quote'] ?? t['description'] ?? ''}”',
                                baseStyle: const TextStyle(fontSize: 13.5, fontStyle: FontStyle.italic, color: WebsiteColors.textDark, height: 1.5),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Row(
                            children: [
                              WebsiteMediaImage(
                                url: (t['image_url'] ?? '').toString(),
                                fallbackAsset: 'student_ananya_avatar.png',
                                width: 40,
                                height: 40,
                                borderRadius: BorderRadius.circular(999),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((t['author_name'] ?? t['title'] ?? t['name'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                                    Text((t['subtitle'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 9. CTA Banner (`cta_banner`)
class _CtaBannerSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _CtaBannerSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final st = section.styleConfig;
    final gStart = (st['gradient_start'] ?? '').toString().trim();
    final gEnd = (st['gradient_end'] ?? '').toString().trim();
    final c1 = gStart.isNotEmpty ? parseWebsiteHexColor(gStart, bundle.theme.primaryDark) : bundle.theme.primaryDark;
    final c2 = gEnd.isNotEmpty ? parseWebsiteHexColor(gEnd, bundle.theme.primary) : bundle.theme.primary;
    final w = MediaQuery.of(context).size.width;
    return Container(
      width: double.infinity,
      color: Colors.white,
      padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 18, 12, w > 1320 ? 40 : 18, 42),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 30),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [c1, c2],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Builder(
                builder: (context) {
                  final maxW = WebsiteAvailableWidth.of(context);
                  final eyebrowText = cfg['hide_eyebrow'] == true ? '' : (cfg['eyebrow'] ?? '').toString().trim();
                  final textCol = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (eyebrowText.isNotEmpty) ...[
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: Colors.white24, borderRadius: BorderRadius.circular(999)),
                          child: Text(eyebrowText, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white)),
                        ),
                        const SizedBox(height: 8),
                      ],
                      Text(
                        (cfg['title'] ?? section.title).toString(),
                        style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: Colors.white),
                      ),
                      if ((cfg['subtitle'] ?? section.subtitle).toString().isNotEmpty) ...[
                        const SizedBox(height: 8),
                        Text((cfg['subtitle'] ?? section.subtitle).toString(), style: const TextStyle(fontSize: 14.5, color: Colors.white70)),
                      ],
                    ],
                  );
                  final buttons = Wrap(
                    spacing: 12,
                    runSpacing: 10,
                    children: [
                      if (cfg['hide_primary_cta'] != true)
                        ElevatedButton(
                          onPressed: () => context.go((cfg['primary_route'] ?? cfg['cta_route'] ?? '/admissions/apply').toString()),
                          style: ElevatedButton.styleFrom(
                            backgroundColor: WebsiteColors.amber,
                            foregroundColor: WebsiteColors.navyDark,
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          child: Text((cfg['primary_label'] ?? cfg['cta_label'] ?? 'Apply Online Now').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                        ),
                      if (cfg['hide_secondary_cta'] != true)
                        OutlinedButton(
                          onPressed: () => context.go((cfg['secondary_route'] ?? '/contact').toString()),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: Colors.white,
                            side: const BorderSide(color: Colors.white60),
                            padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                            shape: const StadiumBorder(),
                          ),
                          child: Text((cfg['secondary_label'] ?? 'Contact Admissions').toString()),
                        ),
                    ],
                  );

                  if (maxW >= 780) {
                    return Row(
                      children: [
                        Expanded(child: textCol),
                        const SizedBox(width: 24),
                        buttons,
                      ],
                    );
                  }
                  return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [textCol, const SizedBox(height: 18), buttons]);
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _FacilitiesShowcaseSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _FacilitiesShowcaseSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final customItems = (cfg['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final items = customItems.isNotEmpty ? customItems : bundle.feedList('facilities');
    if (items.isEmpty) return const SizedBox.shrink();
    final w = MediaQuery.of(context).size.width;

    return Container(
      width: double.infinity,
      color: WebsiteColors.pageBg,
      padding: EdgeInsets.symmetric(horizontal: w > 1320 ? 40 : 18, vertical: 46),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteSectionHeading(
                  eyebrow: cfg['hide_eyebrow'] == true ? null : (cfg['eyebrow'] ?? 'Infrastructure').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: cfg['hide_cta'] == true
                      ? null
                      : OutlinedButton(
                          onPressed: () => context.go((cfg['trailing_route'] ?? cfg['cta_route'] ?? '/facilities').toString()),
                          child: Text((cfg['trailing_label'] ?? cfg['cta_label'] ?? 'All Facilities').toString()),
                        ),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: items.take(((cfg['limit'] as num?)?.toInt() ?? 4).clamp(1, 24)).length,
                  desktopCols: ((cfg['columns'] as num?)?.toInt() ?? 4).clamp(1, 5),
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 960,
                  tabletBreakpoint: 580,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final f = items[idx];
                    return InkWell(
                      onTap: () => context.go('/facilities'),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WebsiteMediaImage(url: (f['image_url'] ?? '').toString(), height: 135, width: double.infinity),
                            Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((f['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                                  const SizedBox(height: 4),
                                  WebsiteFormattedText(
                                    text: (f['summary'] ?? f['description'] ?? '').toString(),
                                    bundle: bundle,
                                    maxLines: 2,
                                    baseStyle: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted),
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
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _FaqAccordionSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _FaqAccordionSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final faqs = (section.config['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (faqs.isEmpty) return const SizedBox.shrink();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 32),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 900),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(section.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800)),
                const SizedBox(height: 14),
                for (final f in faqs)
                  Card(
                    margin: const EdgeInsets.only(bottom: 10),
                    child: ExpansionTile(
                      title: Text((f['question'] ?? f['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700)),
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                          child: Text((f['answer'] ?? f['body'] ?? '').toString(), style: const TextStyle(color: WebsiteColors.textMuted)),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _GenericCardGridSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;

  const _GenericCardGridSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cards = (section.config['cards'] as List? ?? section.config['items'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (cards.isEmpty && section.title.isEmpty) return const SizedBox.shrink();

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 36),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (section.title.isNotEmpty) ...[
                  WebsiteSectionHeading(title: section.title, subtitle: section.subtitle),
                  const SizedBox(height: 20),
                ],
                WebsiteResponsiveGrid(
                  itemCount: cards.length,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final c = cards[idx];
                    return Container(
                      padding: const EdgeInsets.all(18),
                      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((c['title'] ?? '').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                          if ((c['body'] ?? c['subtitle'] ?? '').toString().isNotEmpty) ...[
                            const SizedBox(height: 6),
                            WebsiteFormattedText(
                              text: (c['body'] ?? c['subtitle']).toString(),
                              baseStyle: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted),
                            ),
                          ],
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _RichTextSection extends StatelessWidget {
  final WebsitePageSection section;
  const _RichTextSection({required this.section});

  @override
  Widget build(BuildContext context) {
    final text = (section.config['body'] ?? section.config['html'] ?? '').toString();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 28),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1100),
          child: SizedBox(
            width: double.infinity,
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (section.title.isNotEmpty) ...[
                    Text(section.title, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 10),
                  ],
                  WebsiteFormattedText(
                    text: text,
                    baseStyle: const TextStyle(fontSize: 14.5, color: WebsiteColors.textDark, height: 1.6),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HeadingBlockSection extends StatelessWidget {
  final WebsitePageSection section;
  const _HeadingBlockSection({required this.section});

  @override
  Widget build(BuildContext context) {
    final align = (section.config['align'] ?? 'left').toString();
    final ta = align == 'center' ? TextAlign.center : (align == 'right' ? TextAlign.right : TextAlign.left);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 20),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1180),
          child: SizedBox(
            width: double.infinity,
            child: Column(
              crossAxisAlignment: align == 'center'
                  ? CrossAxisAlignment.center
                  : (align == 'right' ? CrossAxisAlignment.end : CrossAxisAlignment.start),
              children: [
                if ((section.config['eyebrow'] ?? '').toString().isNotEmpty) ...[
                  Text(
                    section.config['eyebrow'].toString().toUpperCase(),
                    textAlign: ta,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue, letterSpacing: 0.8),
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  section.title.isNotEmpty ? section.title : (section.config['heading'] ?? '').toString(),
                  textAlign: ta,
                  style: const TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark),
                ),
                if (section.subtitle.isNotEmpty || (section.config['subheading'] ?? '').toString().isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(
                    section.subtitle.isNotEmpty ? section.subtitle : section.config['subheading'].toString(),
                    textAlign: ta,
                    style: const TextStyle(fontSize: 15, color: WebsiteColors.textMuted, height: 1.5),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaEmbedSection extends StatelessWidget {
  final WebsitePageSection section;
  final bool isVideo;
  const _MediaEmbedSection({required this.section, required this.isVideo});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final mediaUrl = (cfg['image_url'] ?? cfg['video_url'] ?? cfg['url'] ?? '').toString();
    final caption = (cfg['caption'] ?? section.subtitle).toString();
    final primaryLabel = (cfg['primary_label'] ?? '').toString().trim();
    final primaryRoute = (cfg['primary_route'] ?? '').toString().trim();
    final secondaryLabel = (cfg['secondary_label'] ?? '').toString().trim();
    final secondaryRoute = (cfg['secondary_route'] ?? '').toString().trim();
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (section.title.isNotEmpty) ...[
                Text(section.title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                const SizedBox(height: 12),
              ],
              if (isVideo)
                InkWell(
                  onTap: () => openWebsiteDocumentUrl(context, mediaUrl),
                  borderRadius: BorderRadius.circular(16),
                  child: Container(
                    height: 340,
                    width: double.infinity,
                    decoration: BoxDecoration(color: WebsiteColors.navyDark, borderRadius: BorderRadius.circular(16)),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        WebsiteMediaImage(url: (cfg['poster_url'] ?? '').toString(), height: 340, width: double.infinity),
                        Container(
                          width: 68,
                          height: 68,
                          decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                          child: const Icon(Icons.play_arrow_rounded, size: 38, color: WebsiteColors.primaryBlue),
                        ),
                      ],
                    ),
                  ),
                )
              else
                ClipRRect(
                  borderRadius: BorderRadius.circular(16),
                  child: WebsiteMediaImage(url: mediaUrl, height: 380, width: double.infinity),
                ),
              if (caption.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(caption, style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
              ],
              if (primaryLabel.isNotEmpty || secondaryLabel.isNotEmpty) ...[
                const SizedBox(height: 14),
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  children: [
                    if (primaryLabel.isNotEmpty)
                      ElevatedButton.icon(
                        onPressed: () {
                          final r = primaryRoute.isNotEmpty ? primaryRoute : '/admissions/apply';
                          if (r.startsWith('http://') || r.startsWith('https://')) {
                            openWebsiteDocumentUrl(context, r);
                          } else {
                            context.go(r.startsWith('/') ? r : '/$r');
                          }
                        },
                        style: ElevatedButton.styleFrom(
                          backgroundColor: WebsiteColors.primaryBlue,
                          foregroundColor: Colors.white,
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                        label: Text(primaryLabel, style: const TextStyle(fontWeight: FontWeight.w700)),
                      ),
                    if (secondaryLabel.isNotEmpty)
                      OutlinedButton(
                        onPressed: () {
                          final r = secondaryRoute.isNotEmpty ? secondaryRoute : '/contact';
                          if (r.startsWith('http://') || r.startsWith('https://')) {
                            openWebsiteDocumentUrl(context, r);
                          } else {
                            context.go(r.startsWith('/') ? r : '/$r');
                          }
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                        ),
                        child: Text(secondaryLabel, style: const TextStyle(fontWeight: FontWeight.w600)),
                      ),
                  ],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _DividerSpacerSection extends StatelessWidget {
  final WebsitePageSection section;
  final bool isSpacer;
  const _DividerSpacerSection({required this.section, required this.isSpacer});

  @override
  Widget build(BuildContext context) {
    final h = double.tryParse((section.config['height'] ?? (isSpacer ? 36 : 24)).toString()) ?? 24;
    if (isSpacer) return SizedBox(height: h.clamp(4, 160));
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 1180),
        child: Padding(
          padding: EdgeInsets.symmetric(horizontal: 24, vertical: (h / 2).clamp(4, 48)),
          child: const Divider(color: WebsiteColors.border, height: 1),
        ),
      ),
    );
  }
}

class _ButtonCtaSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _ButtonCtaSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final label = (section.config['cta_label'] ?? section.title).toString();
    final route = (section.config['cta_url'] ?? section.config['cta_route'] ?? '/admissions/apply').toString();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
      child: Center(
        child: ElevatedButton.icon(
          onPressed: () => route.startsWith('http') ? openWebsiteDocumentUrl(context, route) : context.go(route),
          style: ElevatedButton.styleFrom(
            backgroundColor: bundle.theme.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 15),
            shape: const StadiumBorder(),
          ),
          icon: const Icon(Icons.arrow_forward_rounded, size: 18),
          label: Text(label.isNotEmpty ? label : 'Learn More', style: const TextStyle(fontWeight: FontWeight.w700)),
        ),
      ),
    );
  }
}

class _QuoteBlockSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _QuoteBlockSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final quote = (section.config['quote'] ?? section.config['body'] ?? section.subtitle).toString();
    final author = (section.config['author'] ?? '').toString();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Container(
            padding: const EdgeInsets.all(26),
            decoration: BoxDecoration(
              color: WebsiteColors.softBlueBg,
              borderRadius: BorderRadius.circular(16),
              border: Border(left: BorderSide(color: bundle.theme.primary, width: 5)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                WebsiteFormattedText(
                  text: '“$quote”',
                  bundle: bundle,
                  baseStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark, height: 1.5),
                ),
                if (author.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  Text('— $author', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: bundle.theme.primary)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _MultiColumnFeatureSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  final int cols;
  const _MultiColumnFeatureSection({required this.bundle, required this.section, required this.cols});

  @override
  Widget build(BuildContext context) {
    final cards = (section.config['cards'] as List? ?? section.config['items'] as List? ?? section.config['columns'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (cards.isEmpty && section.title.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (section.title.isNotEmpty) ...[
                WebsiteSectionHeading(title: section.title, subtitle: section.subtitle),
                const SizedBox(height: 20),
              ],
              WebsiteResponsiveGrid(
                itemCount: cards.length,
                desktopCols: cols,
                tabletCols: 2,
                mobileCols: 1,
                spacing: 16,
                runSpacing: 16,
                itemBuilder: (_, idx) {
                  final c = cards[idx];
                  return Container(
                    padding: const EdgeInsets.all(20),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: WebsiteColors.border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        CircleAvatar(
                          radius: 20,
                          backgroundColor: bundle.theme.primary.withValues(alpha: 0.1),
                          child: Icon(resolveWebsiteIcon(c['icon']?.toString()), color: bundle.theme.primary, size: 20),
                        ),
                        const SizedBox(height: 12),
                        Text((c['title'] ?? '').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                        if ((c['body'] ?? c['description'] ?? c['subtitle'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text((c['body'] ?? c['description'] ?? c['subtitle']).toString(), style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5)),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsCounterSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _StatsCounterSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final items = (section.config['items'] as List? ?? section.config['stats'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      color: bundle.theme.primaryDark,
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 38),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: WebsiteResponsiveGrid(
            itemCount: items.length,
            desktopCols: items.length.clamp(2, 4),
            tabletCols: 2,
            mobileCols: 1,
            spacing: 16,
            runSpacing: 16,
            itemBuilder: (_, idx) {
              final s = items[idx];
              final val = '${s['prefix'] ?? ''}${s['value'] ?? s['number'] ?? '0'}${s['suffix'] ?? ''}';
              return Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(
                  children: [
                    Text(val, style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: Colors.white)),
                    const SizedBox(height: 6),
                    Text((s['label'] ?? s['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, color: Colors.white70, fontWeight: FontWeight.w600)),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _TimelineSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _TimelineSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final items = (section.config['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (items.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 960),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (section.title.isNotEmpty) ...[
                WebsiteSectionHeading(title: section.title, subtitle: section.subtitle),
                const SizedBox(height: 18),
              ],
              for (final item in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(color: bundle.theme.primary, borderRadius: BorderRadius.circular(999)),
                        child: Text((item['year'] ?? item['date'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((item['title'] ?? '').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                              if ((item['description'] ?? item['body'] ?? '').toString().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text((item['description'] ?? item['body']).toString(), style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
                              ],
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _DynamicFeedSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  final String feedType;
  const _DynamicFeedSection({required this.bundle, required this.section, required this.feedType});

  @override
  Widget build(BuildContext context) {
    final limit = int.tryParse((section.config['limit'] ?? 6).toString()) ?? 6;
    final String feedKey;
    switch (feedType) {
      case 'achievements_grid':
        feedKey = 'achievements';
        break;
      case 'announcements_list':
        feedKey = 'announcements';
        break;
      default:
        feedKey = section.config['feed_key']?.toString() ?? 'news';
    }
    final list = bundle.feedList(feedKey);
    if (list.isEmpty) {
      return _GenericCardGridSection(bundle: bundle, section: section);
    }
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1280),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (section.title.isNotEmpty) ...[
                WebsiteSectionHeading(title: section.title, subtitle: section.subtitle),
                const SizedBox(height: 20),
              ],
              WebsiteResponsiveGrid(
                itemCount: list.take(limit).length,
                desktopCols: 3,
                tabletCols: 2,
                mobileCols: 1,
                spacing: 16,
                runSpacing: 16,
                itemBuilder: (_, idx) {
                  final item = list[idx];
                  return Container(
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14), border: Border.all(color: WebsiteColors.border)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if ((item['image_url'] ?? '').toString().isNotEmpty) ...[
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: WebsiteMediaImage(url: item['image_url'].toString(), height: 140, width: double.infinity),
                          ),
                          const SizedBox(height: 12),
                        ],
                        Text((item['title'] ?? '').toString(), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                        if ((item['summary'] ?? item['description'] ?? '').toString().isNotEmpty) ...[
                          const SizedBox(height: 6),
                          WebsiteFormattedText(
                            text: (item['summary'] ?? item['description']).toString(),
                            bundle: bundle,
                            maxLines: 3,
                            baseStyle: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _ContactInfoSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _ContactInfoSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final info = bundle.institute;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 30),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 1120),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: WebsiteColors.border)),
            child: Wrap(
              spacing: 28,
              runSpacing: 16,
              children: [
                if (info.address.isNotEmpty) _infoTile(Icons.location_on_outlined, 'Campus Address', info.address, bundle.theme.primary),
                if (info.phone.isNotEmpty) _infoTile(Icons.phone_outlined, 'Phone', info.phone, bundle.theme.primary),
                if (info.email.isNotEmpty) _infoTile(Icons.mail_outline_rounded, 'Email', info.email, bundle.theme.primary),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _infoTile(IconData icon, String title, String val, Color primary) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          CircleAvatar(radius: 18, backgroundColor: primary.withValues(alpha: 0.1), child: Icon(icon, size: 18, color: primary)),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted)),
                const SizedBox(height: 2),
                Text(val, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveDynamicFormSection extends StatefulWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _LiveDynamicFormSection({required this.bundle, required this.section});

  @override
  State<_LiveDynamicFormSection> createState() => _LiveDynamicFormSectionState();
}

class _LiveDynamicFormSectionState extends State<_LiveDynamicFormSection> {
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();

  bool _loadingSchema = true;
  bool _submitting = false;
  bool _submitted = false;
  bool _hasError = false;
  String? _statusMsg;

  Map<String, dynamic>? _formDef;
  List<Map<String, dynamic>> _fields = [];
  final Map<String, TextEditingController> _textCtrls = {};
  final Map<String, dynamic> _values = {};
  int _activeStep = 1;

  @override
  void initState() {
    super.initState();
    _loadSchema();
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _msgCtrl.dispose();
    for (final c in _textCtrls.values) {
      c.dispose();
    }
    super.dispose();
  }

  String get _formSlug => (widget.section.config['form_slug'] ?? 'contact-enquiry').toString().trim();

  Future<void> _loadSchema() async {
    setState(() => _loadingSchema = true);
    try {
      final host = TenantDomainService.instance.activeHost;
      final res = await ApiService().get(
        '/v1/public/forms/$_formSlug',
        query: {if (host.isNotEmpty) 'host': host},
        useCache: false,
      );
      final data = res['data'];
      if (data is Map) {
        final fMap = Map<String, dynamic>.from(data);
        final rawFields = (fMap['fields'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        for (final f in rawFields) {
          final key = (f['field_key'] ?? '').toString();
          final defVal = f['default_value'];
          if (key.isNotEmpty) {
            if (defVal != null && defVal.toString().isNotEmpty) {
              _values[key] = defVal.toString();
            }
            _textCtrls.putIfAbsent(key, () => TextEditingController(text: (defVal ?? '').toString()));
          }
        }
        if (mounted) {
          setState(() {
            _formDef = fMap;
            _fields = rawFields;
            _loadingSchema = false;
          });
          return;
        }
      }
    } catch (_) {
      // Fallback to 4-field standard enquiry layout if custom slug isn't provisioned yet
    }
    if (mounted) setState(() => _loadingSchema = false);
  }

  bool _isFieldVisible(Map<String, dynamic> f) {
    final cond = f['conditional_logic'];
    if (cond is! Map || cond.isEmpty) return true;
    final refKey = (cond['field_key'] ?? '').toString().trim();
    if (refKey.isEmpty) return true;
    final op = (cond['operator'] ?? 'equals').toString().toLowerCase();
    final target = (cond['value'] ?? '').toString();
    final actual = (_values[refKey] ?? _textCtrls[refKey]?.text ?? '').toString();

    bool matched = false;
    if (op == 'equals') {
      matched = actual.toLowerCase() == target.toLowerCase();
    } else if (op == 'not_equals') {
      matched = actual.toLowerCase() != target.toLowerCase();
    } else if (op == 'contains') {
      matched = actual.toLowerCase().contains(target.toLowerCase());
    } else if (op == 'greater_than') {
      matched = (double.tryParse(actual) ?? 0) > (double.tryParse(target) ?? 0);
    } else if (op == 'less_than') {
      matched = (double.tryParse(actual) ?? 0) < (double.tryParse(target) ?? 0);
    }
    final action = (cond['action'] ?? 'show').toString().toLowerCase();
    return action == 'hide' ? !matched : matched;
  }

  String? _validateStep(int stepFilter, {bool checkAll = false}) {
    for (final f in _fields) {
      final fStep = (f['step_number'] as num?)?.toInt() ?? 1;
      if (!checkAll && fStep != stepFilter) continue;
      if (!_isFieldVisible(f)) continue;
      final fType = (f['field_type'] ?? 'text').toString();
      if (fType == 'heading' || fType == 'paragraph' || fType == 'divider') continue;

      final key = (f['field_key'] ?? '').toString();
      final label = (f['label'] ?? key).toString();
      final errCustom = (f['error_message'] ?? '').toString().trim();
      final req = f['is_required'] == true;
      final rawVal = _values.containsKey(key) ? _values[key] : _textCtrls[key]?.text;
      final strVal = rawVal is bool ? (rawVal ? 'true' : '') : (rawVal ?? '').toString().trim();

      if (req && (strVal.isEmpty || ((fType == 'consent' || fType == 'checkbox') && rawVal != true))) {
        return errCustom.isNotEmpty ? errCustom : '$label is required.';
      }
      if (strVal.isEmpty) continue;
      final minLen = (f['min_length'] as num?)?.toInt();
      final maxLen = (f['max_length'] as num?)?.toInt();
      if (minLen != null && strVal.length < minLen) {
        return errCustom.isNotEmpty ? errCustom : '$label must be at least $minLen characters.';
      }
      if (maxLen != null && strVal.length > maxLen) {
        return errCustom.isNotEmpty ? errCustom : '$label cannot exceed $maxLen characters.';
      }
      if (fType == 'email' && !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(strVal)) {
        return errCustom.isNotEmpty ? errCustom : 'Enter a valid email address for $label.';
      }
      if (fType == 'url' && !RegExp(r'^https?://[^\s]+').hasMatch(strVal)) {
        return errCustom.isNotEmpty ? errCustom : 'Enter a valid URL starting with http(s):// for $label.';
      }
      if (fType == 'number') {
        final numVal = num.tryParse(strVal);
        if (numVal == null) return errCustom.isNotEmpty ? errCustom : '$label must be a valid number.';
        final minV = (f['min_value'] as num?);
        final maxV = (f['max_value'] as num?);
        if (minV != null && numVal < minV) return errCustom.isNotEmpty ? errCustom : '$label must be at least $minV.';
        if (maxV != null && numVal > maxV) return errCustom.isNotEmpty ? errCustom : '$label cannot exceed $maxV.';
      }
    }
    return null;
  }

  Future<void> _submit() async {
    final host = TenantDomainService.instance.activeHost;
    final endpoint = '/v1/public/forms/$_formSlug/submit${host.isNotEmpty ? '?host=$host' : ''}';

    if (_fields.isNotEmpty) {
      final err = _validateStep(_activeStep, checkAll: true);
      if (err != null) {
        setState(() {
          _hasError = true;
          _statusMsg = err;
        });
        return;
      }
      final payload = <String, dynamic>{};
      for (final f in _fields) {
        final fType = (f['field_type'] ?? 'text').toString();
        if (fType == 'heading' || fType == 'paragraph' || fType == 'divider') continue;
        if (!_isFieldVisible(f)) continue;
        final key = (f['field_key'] ?? '').toString();
        if (_values.containsKey(key)) {
          payload[key] = _values[key];
        } else if (_textCtrls.containsKey(key)) {
          payload[key] = _textCtrls[key]!.text.trim();
        }
      }
      setState(() {
        _submitting = true;
        _hasError = false;
        _statusMsg = null;
      });
      try {
        final res = await ApiService().post(endpoint, payload);
        if (mounted) {
          setState(() {
            _submitted = true;
            _hasError = false;
            _statusMsg = (res['message'] ?? _formDef?['success_message'] ?? 'Thank you! Your submission has been received.').toString();
          });
          for (final c in _textCtrls.values) {
            c.clear();
          }
          _values.clear();
        }
      } catch (e) {
        if (mounted) {
          setState(() {
            _hasError = true;
            _statusMsg = e.toString().replaceFirst('Exception: ', '');
          });
        }
      } finally {
        if (mounted) setState(() => _submitting = false);
      }
      return;
    }

    if (_nameCtrl.text.trim().isEmpty || _emailCtrl.text.trim().isEmpty) {
      setState(() {
        _hasError = true;
        _statusMsg = 'Please enter both your name and email address.';
      });
      return;
    }
    setState(() {
      _submitting = true;
      _hasError = false;
      _statusMsg = null;
    });
    try {
      await ApiService().post(endpoint, {
        'full_name': _nameCtrl.text.trim(),
        'email': _emailCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'message': _msgCtrl.text.trim(),
      });
      if (mounted) {
        setState(() {
          _submitted = true;
          _hasError = false;
          _statusMsg = 'Thank you! Your enquiry has been submitted.';
        });
        _nameCtrl.clear();
        _emailCtrl.clear();
        _phoneCtrl.clear();
        _msgCtrl.clear();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _hasError = true;
          _statusMsg = 'Unable to submit right now: $e';
        });
      }
    } finally {
      if (mounted) setState(() => _submitting = false);
    }
  }

  Widget _buildSchemaField(Map<String, dynamic> f) {
    final fType = (f['field_type'] ?? 'text').toString();
    final key = (f['field_key'] ?? '').toString();
    final label = (f['label'] ?? key).toString();
    final hint = (f['placeholder'] ?? '').toString();
    final helpText = (f['help_text'] ?? '').toString();
    final req = f['is_required'] == true;
    final optsRaw = (f['options'] as List? ?? const []);
    final opts = optsRaw.map((o) {
      if (o is Map) {
        return ((o['value'] ?? o['label'] ?? '').toString(), (o['label'] ?? o['value'] ?? '').toString());
      }
      return (o.toString(), o.toString());
    }).where((e) => e.$1.isNotEmpty).toList();

    if (fType == 'heading') {
      return Padding(
        padding: const EdgeInsets.only(top: 6, bottom: 2),
        child: Text(label, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
      );
    }
    if (fType == 'paragraph') {
      return Text(hint.isNotEmpty ? hint : label, style: const TextStyle(fontSize: 13.5, height: 1.5, color: WebsiteColors.textMuted));
    }
    if (fType == 'divider') {
      return const Divider(height: 16, color: WebsiteColors.border);
    }
    if (fType == 'hidden') {
      return const SizedBox.shrink();
    }

    Widget control;
    if (fType == 'select') {
      final cur = _values[key]?.toString();
      control = DropdownButtonFormField<String>(
        initialValue: opts.any((o) => o.$1 == cur) ? cur : null,
        items: opts.map((o) => DropdownMenuItem(value: o.$1, child: Text(o.$2))).toList(),
        onChanged: (v) => setState(() => _values[key] = v),
        decoration: InputDecoration(hintText: hint.isNotEmpty ? hint : 'Select $label'),
      );
    } else if (fType == 'radio' || fType == 'yes_no') {
      final choices = fType == 'yes_no' && opts.isEmpty ? [('Yes', 'Yes'), ('No', 'No')] : opts;
      control = Wrap(
        spacing: 12,
        children: choices.map((o) {
          final selected = _values[key]?.toString() == o.$1;
          return ChoiceChip(
            label: Text(o.$2),
            selected: selected,
            onSelected: (_) => setState(() => _values[key] = o.$1),
          );
        }).toList(),
      );
    } else if (fType == 'multi_select') {
      final selSet = (_values[key] is List ? (_values[key] as List).map((e) => e.toString()).toSet() : <String>{});
      control = Wrap(
        spacing: 8,
        runSpacing: 6,
        children: opts.map((o) {
          final on = selSet.contains(o.$1);
          return FilterChip(
            label: Text(o.$2),
            selected: on,
            onSelected: (v) {
              setState(() {
                final next = Set<String>.from(selSet);
                if (v) {
                  next.add(o.$1);
                } else {
                  next.remove(o.$1);
                }
                _values[key] = next.toList();
              });
            },
          );
        }).toList(),
      );
    } else if (fType == 'checkbox' || fType == 'consent') {
      final checked = _values[key] == true;
      control = CheckboxListTile(
        contentPadding: EdgeInsets.zero,
        controlAffinity: ListTileControlAffinity.leading,
        value: checked,
        onChanged: (v) => setState(() => _values[key] = v == true),
        title: Text(hint.isNotEmpty ? hint : label, style: const TextStyle(fontSize: 13.5)),
      );
    } else {
      final ctrl = _textCtrls.putIfAbsent(key, () => TextEditingController());
      final lines = (fType == 'textarea' || fType == 'address') ? 3 : 1;
      control = TextField(
        controller: ctrl,
        maxLines: lines,
        keyboardType: fType == 'email'
            ? TextInputType.emailAddress
            : (fType == 'number' ? TextInputType.number : (fType == 'phone' ? TextInputType.phone : TextInputType.text)),
        onChanged: (v) => setState(() => _values[key] = v),
        decoration: InputDecoration(hintText: hint.isNotEmpty ? hint : 'Enter $label'),
      );
    }

    if (fType == 'checkbox' || fType == 'consent') {
      return Padding(padding: const EdgeInsets.only(bottom: 10), child: control);
    }

    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WebsiteLabeledField(label: label, required: req, child: control),
          if (helpText.isNotEmpty) ...[
            const SizedBox(height: 3),
            Text(helpText, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final formTitle = (_formDef?['title'] ?? (widget.section.title.isNotEmpty ? widget.section.title : 'Send an Enquiry')).toString();
    final formDesc = (_formDef?['description'] ?? '').toString();
    final submitLbl = (_formDef?['submit_label'] ?? 'Submit Enquiry').toString();
    final steps = _fields.map((f) => (f['step_number'] as num?)?.toInt() ?? 1).toSet().toList()..sort();
    final maxStep = steps.isNotEmpty ? steps.last : 1;
    final visibleFields = _fields.where((f) {
      final fStep = (f['step_number'] as num?)?.toInt() ?? 1;
      return (!(_formDef?['is_multi_step'] == true) || fStep == _activeStep) && _isFieldVisible(f);
    }).toList();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 760),
          child: Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16), border: Border.all(color: WebsiteColors.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(formTitle, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                if (formDesc.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(formDesc, style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
                ],
                if (_formDef?['is_multi_step'] == true && maxStep > 1) ...[
                  const SizedBox(height: 10),
                  Text('Step $_activeStep of $maxStep', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: widget.bundle.theme.primary)),
                ],
                const SizedBox(height: 14),
                if (_loadingSchema)
                  const Padding(padding: EdgeInsets.symmetric(vertical: 20), child: Center(child: CircularProgressIndicator()))
                else if (_submitted && _statusMsg != null) ...[
                  Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(color: const Color(0xFFF0FDF4), borderRadius: BorderRadius.circular(10), border: Border.all(color: const Color(0xFFBBF7D0))),
                    child: Text(_statusMsg!, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF166534))),
                  ),
                  const SizedBox(height: 12),
                  OutlinedButton(onPressed: () => setState(() => _submitted = false), child: const Text('Submit Another Response')),
                ] else if (_fields.isNotEmpty) ...[
                  ...visibleFields.map(_buildSchemaField),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      if (_formDef?['is_multi_step'] == true && _activeStep > 1) ...[
                        OutlinedButton(onPressed: () => setState(() => _activeStep -= 1), child: const Text('Previous')),
                        const SizedBox(width: 10),
                      ],
                      Expanded(
                        child: ElevatedButton(
                          onPressed: _submitting
                              ? null
                              : () {
                                  if (_formDef?['is_multi_step'] == true && _activeStep < maxStep) {
                                    final err = _validateStep(_activeStep);
                                    if (err != null) {
                                      setState(() {
                                        _hasError = true;
                                        _statusMsg = err;
                                      });
                                      return;
                                    }
                                    setState(() {
                                      _hasError = false;
                                      _statusMsg = null;
                                      _activeStep += 1;
                                    });
                                    return;
                                  }
                                  _submit();
                                },
                          style: ElevatedButton.styleFrom(backgroundColor: widget.bundle.theme.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                          child: _submitting
                              ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                              : Text(_formDef?['is_multi_step'] == true && _activeStep < maxStep ? 'Next Step' : submitLbl),
                        ),
                      ),
                    ],
                  ),
                ] else ...[
                  WebsiteLabeledField(
                    label: 'Full Name',
                    required: true,
                    child: TextField(controller: _nameCtrl, decoration: const InputDecoration(hintText: 'Enter your full name')),
                  ),
                  const SizedBox(height: 10),
                  WebsiteLabeledField(
                    label: 'Email Address',
                    required: true,
                    child: TextField(controller: _emailCtrl, decoration: const InputDecoration(hintText: 'Enter your email address')),
                  ),
                  const SizedBox(height: 10),
                  WebsiteLabeledField(
                    label: 'Phone Number',
                    child: TextField(controller: _phoneCtrl, decoration: const InputDecoration(hintText: 'Enter 10-digit mobile number')),
                  ),
                  const SizedBox(height: 10),
                  WebsiteLabeledField(
                    label: 'Message / Query',
                    required: true,
                    child: TextField(controller: _msgCtrl, maxLines: 3, decoration: const InputDecoration(hintText: 'Type your message or enquiry here...')),
                  ),
                  const SizedBox(height: 14),
                  ElevatedButton(
                    onPressed: _submitting ? null : _submit,
                    style: ElevatedButton.styleFrom(backgroundColor: widget.bundle.theme.primary, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 14)),
                    child: _submitting ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Text('Submit Enquiry'),
                  ),
                ],
                if (_statusMsg != null && !_submitted) ...[
                  const SizedBox(height: 10),
                  Text(_statusMsg!, style: TextStyle(fontWeight: FontWeight.w600, color: _hasError ? Colors.redAccent : widget.bundle.theme.primary)),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _NewsletterBoxSection extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _NewsletterBoxSection({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    return _CtaBannerSection(bundle: bundle, section: section);
  }
}

class _SubpageModulePreviewCard extends StatelessWidget {
  final InstituteWebsiteBundle bundle;
  final WebsitePageSection section;
  const _SubpageModulePreviewCard({required this.bundle, required this.section});

  @override
  Widget build(BuildContext context) {
    final cfg = section.config;
    final introTitle = (cfg['intro_title'] ?? cfg['heading'] ?? '').toString().trim();
    final desc = (cfg['intro_body'] ?? cfg['description'] ?? cfg['body'] ?? section.subtitle).toString().trim();
    final highlights = (cfg['highlights'] as List? ?? cfg['why_choose'] as List? ?? cfg['bullets'] as List? ?? const [])
        .map((e) => e is Map ? (e['title'] ?? e['label'] ?? e['name'] ?? '').toString() : e.toString())
        .where((s) => s.trim().isNotEmpty)
        .toList();

    var items = (cfg['items'] as List? ??
            cfg['cards'] as List? ??
            cfg['kpis'] as List? ??
            cfg['grades'] as List? ??
            cfg['stages'] as List? ??
            const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (items.isEmpty) {
      if (section.sectionType == 'curriculum_framework' || section.sectionType == 'grade_explorer') {
        items = bundle.feedList('programmes');
      } else if (section.sectionType == 'facilities_explorer') {
        items = bundle.feedList('facilities');
      } else if (section.sectionType == 'news_events_explorer') {
        items = bundle.feedList('events');
      } else if (section.sectionType == 'journey_timeline') {
        items = bundle.feedList('timeline');
      }
    }
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CircleAvatar(
                radius: 17,
                backgroundColor: bundle.theme.primary.withValues(alpha: 0.12),
                child: Icon(Icons.widgets_outlined, size: 18, color: bundle.theme.primary),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  section.title.isNotEmpty ? section.title : section.sectionType.replaceAll('_', ' ').toUpperCase(),
                  style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(999)),
                child: Text(section.sectionType, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: bundle.theme.primary)),
              ),
            ],
          ),
          if (introTitle.isNotEmpty) ...[
            const SizedBox(height: 10),
            Text(
              introTitle,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark),
            ),
          ],
          if (desc.isNotEmpty) ...[
            const SizedBox(height: 8),
            WebsiteFormattedText(
              text: desc,
              bundle: bundle,
              baseStyle: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5),
            ),
          ],
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final h in highlights.take(6))
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: WebsiteColors.softBlueBg,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: WebsiteColors.border),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check_circle_outline_rounded, size: 14, color: bundle.theme.primary),
                        const SizedBox(width: 6),
                        Text(h, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                      ],
                    ),
                  ),
              ],
            ),
          ],
          if ((cfg['years'] is List)) ...[
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                for (final y in (cfg['years'] as List))
                  Chip(label: Text(y.toString(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700))),
                if ((cfg['download_label'] ?? '').toString().isNotEmpty)
                  Chip(
                    avatar: const Icon(Icons.download_rounded, size: 15, color: Colors.white),
                    backgroundColor: bundle.theme.primary,
                    label: Text(cfg['download_label'].toString(), style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
                  ),
              ],
            ),
          ],
          if (items.isNotEmpty) ...[
            const SizedBox(height: 14),
            WebsiteResponsiveGrid(
              itemCount: items.take(6).length,
              desktopCols: 3,
              tabletCols: 2,
              mobileCols: 1,
              spacing: 12,
              runSpacing: 12,
              itemBuilder: (_, idx) {
                final it = items[idx];
                final cardTitle = (it['title'] ??
                        it['name'] ??
                        it['label'] ??
                        it['stage'] ??
                        it['year'] ??
                        section.title)
                    .toString()
                    .trim();
                final cardSub = (it['subtitle'] ??
                        it['board'] ??
                        it['level'] ??
                        it['category'] ??
                        it['date'] ??
                        it['event_date'] ??
                        it['value'] ??
                        it['age_group'] ??
                        it['description'] ??
                        '')
                    .toString()
                    .trim();
                final cardDesc = (it['description'] ?? it['summary'] ?? '').toString().trim();
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: WebsiteColors.pageBg,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: WebsiteColors.border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        cardTitle.isNotEmpty ? cardTitle : 'Program Item',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark),
                      ),
                      if (cardSub.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          cardSub,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: bundle.theme.primary),
                        ),
                      ],
                      if (cardDesc.isNotEmpty && cardDesc != cardSub) ...[
                        const SizedBox(height: 4),
                        Text(
                          cardDesc,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted),
                        ),
                      ],
                    ],
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

String _formatCompactEventDate(String raw) {
  final s = raw.trim();
  if (s.isEmpty) return 'TBD';
  final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(s);
  if (m != null) {
    const months = ['JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN', 'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC'];
    final mon = int.tryParse(m.group(2) ?? '1') ?? 1;
    final day = m.group(3) ?? '01';
    final monLabel = months[(mon - 1).clamp(0, 11)];
    return '$monLabel\n$day';
  }
  return s;
}
