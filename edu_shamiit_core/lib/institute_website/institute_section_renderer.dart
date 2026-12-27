import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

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
    final t = sec.sectionType.toLowerCase().trim();
    switch (t) {
      case 'split_hero':
      case 'hero_split_carousel':
      case 'hero':
        return _SplitHeroSection(bundle: bundle, section: sec);
      case 'quick_strip':
      case 'quick_cards_4':
      case 'quick_links':
        return _QuickStripSection(bundle: bundle, section: sec);
      case 'image_text':
      case 'about_split':
      case 'legacy_split':
        return _AboutLegacyImageTextSection(bundle: bundle, section: sec);
      case 'programme_cards':
      case 'academic_stages':
      case 'programmes_5col':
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
        return _CtaBannerSection(bundle: bundle, section: sec);
      case 'facilities_showcase':
        return _FacilitiesShowcaseSection(bundle: bundle, section: sec);
      case 'faq_accordion':
        return _FaqAccordionSection(bundle: bundle, section: sec);
      case 'rich_text':
      case 'custom_html_sandbox':
        return _RichTextSection(section: sec);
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

    final eyebrow = (cur['eyebrow'] ?? cfg['badge_text'] ?? 'A Premier School for Holistic Education').toString();
    final headline = (cur['headline'] ?? cur['title'] ?? widget.bundle.displayBrandName).toString();
    final subtitle = (cur['subtitle'] ?? widget.bundle.displayTagline).toString();
    final heroImage = (cur['image_url'] ?? cfg['hero_image_url'] ?? '/api/v1/public/media-asset/home_hero_students.png').toString();
    final primaryCtaLabel = (cur['primary_cta_label'] ?? 'Apply for Admission').toString();
    final primaryCtaRoute = (cur['primary_cta_route'] ?? '/admissions/apply').toString();
    final secondaryCtaLabel = (cur['secondary_cta_label'] ?? 'Explore Our School').toString();
    final secondaryCtaRoute = (cur['secondary_cta_route'] ?? '/about').toString();
    final highlights = (cfg['highlights'] as List? ?? cfg['stats'] as List? ?? const [])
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
            child: LayoutBuilder(
              builder: (context, c) {
                final twoCol = c.maxWidth >= 900;

                final leftColumn = Padding(
                  padding: EdgeInsets.fromLTRB(w > 1320 ? 40 : 20, 36, twoCol ? 28 : 20, 38),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
            child: LayoutBuilder(
              builder: (context, c) {
                final left = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    WebsiteSectionHeading(
                      eyebrow: (cfg['eyebrow'] ?? 'About Our School').toString(),
                      title: (cfg['title'] ?? section.title).toString(),
                    ),
                    if ((cfg['body'] ?? '').toString().isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Text(cfg['body'].toString(), style: const TextStyle(fontSize: 14, color: WebsiteColors.textMuted, height: 1.6)),
                    ],
                    if (bullets.isNotEmpty) ...[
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
                    const SizedBox(height: 18),
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [primary, primaryDark]),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: ElevatedButton.icon(
                        onPressed: () => context.go((cfg['cta_route'] ?? '/about').toString()),
                        icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                        label: Text((cfg['cta_label'] ?? 'Know More About Us').toString()),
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

                if (c.maxWidth >= 960) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(flex: 4, child: left),
                      const SizedBox(width: 26),
                      Expanded(flex: 4, child: middleImg),
                      const SizedBox(width: 22),
                      Expanded(flex: 3, child: rightKpis),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    left,
                    const SizedBox(height: 20),
                    middleImg,
                    if (stats.isNotEmpty) ...[const SizedBox(height: 18), rightKpis],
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
    final stages = (cfg['stages'] as List? ?? cfg['programmes'] as List? ?? bundle.feedList('programmes'))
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
                  eyebrow: (cfg['eyebrow'] ?? 'Academics').toString(),
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                ),
                const SizedBox(height: 24),
                WebsiteResponsiveGrid(
                  itemCount: stages.length,
                  desktopCols: 5,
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
    final events = bundle.feedList('events');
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
                  eyebrow: 'Events Calendar',
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: OutlinedButton.icon(
                    onPressed: () => context.go('/campus-life/events'),
                    icon: const Icon(Icons.arrow_forward_rounded, size: 16),
                    label: const Text('View Full Calendar'),
                  ),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: events.take(6).length,
                  desktopCols: 3,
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
    final news = bundle.feedList('news');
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
                  eyebrow: 'Campus News',
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: OutlinedButton(onPressed: () => context.go('/news-events'), child: const Text('All News & Notices')),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: news.take(3).length,
                  desktopCols: 3,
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
                                  Text((n['summary'] ?? n['excerpt'] ?? '').toString(), maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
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
    final albums = bundle.feedList('gallery');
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
                  eyebrow: 'Campus Life Gallery',
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  trailing: OutlinedButton(onPressed: () => context.go('/campus-life/gallery'), child: const Text('Explore Full Gallery')),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: albums.take(6).length,
                  desktopCols: 3,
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
    final items = bundle.feedList('testimonials');
    if (items.isEmpty) return const SizedBox.shrink();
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
              children: [
                WebsiteSectionHeading(
                  eyebrow: 'Community Voices',
                  title: (cfg['title'] ?? section.title).toString(),
                  subtitle: (cfg['subtitle'] ?? section.subtitle).toString(),
                  textAlign: TextAlign.center,
                ),
                const SizedBox(height: 24),
                WebsiteResponsiveGrid(
                  itemCount: items.take(3).length,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 900,
                  tabletBreakpoint: 580,
                  spacing: 16,
                  runSpacing: 16,
                  itemBuilder: (_, idx) {
                    final t = items[idx];
                    return Container(
                      padding: const EdgeInsets.all(20),
                      decoration: BoxDecoration(
                        color: WebsiteColors.pageBg,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: WebsiteColors.border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: List.generate(5, (_) => const Icon(Icons.star_rounded, size: 17, color: WebsiteColors.amber))),
                              const SizedBox(height: 10),
                              Text(
                                '“${t['summary'] ?? t['body_md'] ?? t['quote'] ?? ''}”',
                                style: const TextStyle(fontSize: 13.5, fontStyle: FontStyle.italic, color: WebsiteColors.textDark, height: 1.5),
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
                                    Text((t['author_name'] ?? t['title'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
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
                  colors: [bundle.theme.primaryDark, bundle.theme.primary],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: LayoutBuilder(
                builder: (context, c) {
                  final textCol = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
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
                      ElevatedButton(
                        onPressed: () => context.go((cfg['primary_route'] ?? '/admissions/apply').toString()),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: WebsiteColors.amber,
                          foregroundColor: WebsiteColors.navyDark,
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 15),
                          shape: const StadiumBorder(),
                        ),
                        child: Text((cfg['primary_label'] ?? 'Apply Online Now').toString(), style: const TextStyle(fontWeight: FontWeight.w800)),
                      ),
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

                  if (c.maxWidth >= 780) {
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
    final items = bundle.feedList('facilities');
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
                  eyebrow: 'Infrastructure',
                  title: section.title,
                  subtitle: section.subtitle,
                  trailing: OutlinedButton(onPressed: () => context.go('/facilities'), child: const Text('All Facilities')),
                ),
                const SizedBox(height: 22),
                WebsiteResponsiveGrid(
                  itemCount: items.take(4).length,
                  desktopCols: 4,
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
                                  Text((f['summary'] ?? f['description'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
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
                            Text((c['body'] ?? c['subtitle']).toString(), style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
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
                  Text(text.replaceAll(RegExp(r'<[^>]*>'), ''), style: const TextStyle(fontSize: 14.5, color: WebsiteColors.textDark, height: 1.6)),
                ],
              ),
            ),
          ),
        ),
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
