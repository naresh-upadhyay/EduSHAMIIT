import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _FacCard extends StatelessWidget {
  final Widget child;
  const _FacCard({required this.child});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.03), blurRadius: 8, offset: const Offset(0, 2)),
        ],
      ),
      child: child,
    );
  }
}

/// All 11 Facilities screens with dynamic DB right-rail synthesis for each facility subpage.
class InstituteFacilitiesScreen extends ConsumerWidget {
  final String category;
  const InstituteFacilitiesScreen({super.key, this.category = 'overview'});

  String _slug() => category == 'overview' ? 'facilities' : 'facilities/${category.replaceAll('_', '-')}';
  String _routeForSlug(String slug) => '/facilities/${slug.replaceAll('_', '-')}';

  List<Map<String, dynamic>> _buildDynamicRightRail(Map<String, dynamic> fac, Map<String, dynamic> meta) {
    final cards = <Map<String, dynamic>>[];

    final highlights = (fac['highlights'] as List? ?? meta['outcomes'] as List? ?? meta['benefits'] as List? ?? meta['food_philosophy'] as List? ?? meta['policies'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    if (highlights.isNotEmpty) {
      cards.add({
        'type': 'checklist',
        'title': 'Key Benefits & Highlights',
        'items': highlights.take(5).toList(),
      });
    }

    final glance = (meta['glance'] as List? ?? meta['campus_stats'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    if (glance.isNotEmpty) {
      cards.add({
        'type': 'glance_grid',
        'title': '${fac['subtitle'] ?? 'Facility'} at a Glance',
        'items': glance,
      });
    }

    final timings = (meta['timings'] as List? ?? meta['safety_measures'] as List? ?? const []);
    if (timings.isNotEmpty) {
      cards.add({
        'type': 'checklist',
        'title': meta['timings'] != null ? 'Hours & Schedule' : 'Safety & Hygiene Standards',
        'items': timings.map((e) => e is Map ? '${e['label'] ?? e['title'] ?? ''}: ${e['value'] ?? e['desc'] ?? ''}' : e.toString()).take(5).toList(),
      });
    }

    final noteText = (meta['allergy_note'] ?? meta['tour_caption'] ?? fac['safety_notes'] ?? '').toString();
    if (noteText.isNotEmpty) {
      cards.add({
        'type': 'note_box',
        'title': meta['allergy_note'] != null ? 'Allergy & Dietary Support' : 'Campus Note',
        'body': noteText,
      });
    }

    return cards;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final list = ref.watch(instituteFacilitiesProvider(null)).valueOrNull ?? const [];
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull ??
        InstituteWebsiteBundle(
          institute: const InstituteInfo(id: '', name: '', code: ''),
          theme: const InstituteThemeConfig(),
          navigation: InstituteWebsiteBundle.fallbackStructuralNav,
        );
    final slug = _slug();

    if (category == 'overview') {
      final pageMeta = ref.watch(institutePageDetailProvider('facilities')).valueOrNull;
      final primarySec = pageMeta?.sections.firstOrNull;
      final secCfg = primarySec?.config ?? const <String, dynamic>{};
      final facTitle = (secCfg['title'] ?? 'World-Class Facilities${bundle.displayBrandName.isNotEmpty ? ' at ${bundle.displayBrandName}' : ''}').toString();
      final facSub = (secCfg['description'] ?? secCfg['subtitle'] ?? 'Our thoughtfully designed facilities create a safe, inclusive and stimulating environment supporting academics, creativity and fitness.').toString();
      final strip = list.where((f) => (f['image_url'] ?? '').toString().isNotEmpty).take(5).toList();
      return InstituteSubpageFrame(
        slug: 'facilities',
        fallbackTitle: 'Facilities',
        fallbackSubtitle: 'A safe, modern and well-equipped campus that provides the best environment for learning and growth.',
        breadcrumbs: const [
          WebsiteBreadcrumbItem('Home', '/'),
          WebsiteBreadcrumbItem('Facilities'),
        ],
        sidebarGroupLabel: 'Facilities',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _FacCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(facTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                  const SizedBox(height: 6),
                  Text(facSub, style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
                  const SizedBox(height: 16),
                  WebsiteResponsiveGrid(
                    itemCount: list.take(8).length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 700,
                    tabletBreakpoint: 420,
                    spacing: 12,
                    runSpacing: 12,
                    itemBuilder: (_, idx) {
                      final f = list[idx];
                      final meta = f['metadata'] is Map ? Map<String, dynamic>.from(f['metadata'] as Map) : const <String, dynamic>{};
                      final img = (meta['card_image'] ?? f['image_url'] ?? '').toString();
                      final s = (f['slug'] ?? '').toString();
                      return InkWell(
                        onTap: () => context.go(_routeForSlug(s)),
                        borderRadius: BorderRadius.circular(13),
                        child: Container(
                          decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(13), border: Border.all(color: WebsiteColors.border)),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              WebsiteMediaImage(url: img, height: 122, width: double.infinity),
                              Padding(
                                padding: const EdgeInsets.all(11),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((f['subtitle'] ?? f['title'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 4),
                                    Text((meta['card_summary'] ?? f['summary'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted, height: 1.4)),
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
            if (strip.isNotEmpty) ...[
              const SizedBox(height: 16),
              _FacCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(Icons.photo_library_rounded, color: WebsiteColors.primaryBlue, size: 19),
                        const SizedBox(width: 8),
                        const Expanded(child: Text('Campus Infrastructure Gallery', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                        TextButton(onPressed: () => context.go('/campus-life/gallery'), child: const Text('View Gallery →')),
                      ],
                    ),
                    const SizedBox(height: 10),
                    WebsiteResponsiveGrid(
                      itemCount: strip.length,
                      desktopCols: 5,
                      tabletCols: 3,
                      mobileCols: 2,
                      desktopBreakpoint: 580,
                      tabletBreakpoint: 380,
                      spacing: 8,
                      runSpacing: 8,
                      itemBuilder: (_, idx) => SizedBox(
                        height: 106,
                        child: WebsiteMediaImage(url: (strip[idx]['image_url'] ?? '').toString(), borderRadius: BorderRadius.circular(10)),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      );
    }

    final dbCat = category.replaceAll('_', '-');
    final matched = list.where((f) => (f['slug'] ?? '').toString() == dbCat || (f['category'] ?? '').toString() == dbCat);
    final fac = matched.isNotEmpty ? Map<String, dynamic>.from(matched.first) : <String, dynamic>{};
    final meta = fac['metadata'] is Map ? Map<String, dynamic>.from(fac['metadata'] as Map) : const <String, dynamic>{};
    final title = (fac['title'] ?? category.replaceAll('_', ' ').toUpperCase()).toString();
    final features = (meta['features'] as List? ?? meta['services'] as List? ?? meta['disciplines'] as List? ?? meta['labs_grid'] as List? ?? meta['collections'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final highlights = (fac['highlights'] as List? ?? meta['outcomes'] as List? ?? meta['benefits'] as List? ?? meta['food_philosophy'] as List? ?? const [])
        .map((e) => e.toString())
        .toList();
    final gallery = (fac['gallery_urls'] as List? ?? const []).map((e) => e.toString()).toList();
    final weeklyMenu = (meta['weekly_menu'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final railCards = _buildDynamicRightRail(fac, meta);

    return InstituteSubpageFrame(
      slug: slug,
      fallbackTitle: (fac['subtitle'] ?? title).toString(),
      fallbackSubtitle: (fac['summary'] ?? '').toString(),
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        const WebsiteBreadcrumbItem('Facilities', '/facilities'),
        WebsiteBreadcrumbItem((fac['subtitle'] ?? title).toString()),
      ],
      sidebarGroupLabel: 'Facilities',
      customRightRailTop: railCards.isNotEmpty ? WebsiteDynamicRightRail(cards: railCards, bundle: bundle) : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _FacCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(title, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        WebsiteFormattedText(
                          text: (fac['summary'] ?? '').toString(),
                          baseStyle: const TextStyle(fontSize: 13.8, color: WebsiteColors.textMuted, height: 1.58),
                        ),
                      ],
                    );
                    final img = (fac['image_url'] ?? '').toString().isNotEmpty
                        ? WebsiteMediaImage(url: fac['image_url'].toString(), height: 165, width: double.infinity, borderRadius: BorderRadius.circular(12))
                        : const SizedBox.shrink();
                    if ((fac['image_url'] ?? '').toString().isNotEmpty && maxW >= 560) {
                      return Row(children: [Expanded(flex: 6, child: txt), const SizedBox(width: 18), Expanded(flex: 5, child: img)]);
                    }
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [txt, if ((fac['image_url'] ?? '').toString().isNotEmpty) ...[const SizedBox(height: 12), img]]);
                  },
                ),
                if (features.isNotEmpty) ...[
                  const Divider(height: 26, color: WebsiteColors.border),
                  const Text('Key Features', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: features.length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 640,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final ft = features[idx];
                      final fg = parseWebsiteHexColor(ft['color']?.toString(), WebsiteColors.primaryBlue);
                      final bg = parseWebsiteHexColor(ft['tint']?.toString(), WebsiteColors.softBlueBg);
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: fg.withValues(alpha: 0.18))),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if ((ft['image_url'] ?? '').toString().isNotEmpty) ...[
                              WebsiteMediaImage(url: ft['image_url'].toString(), height: 64, width: double.infinity, borderRadius: BorderRadius.circular(8)),
                              const SizedBox(height: 8),
                            ] else ...[
                              Icon(resolveWebsiteIcon(ft['icon']?.toString()), color: fg, size: 24),
                              const SizedBox(height: 7),
                            ],
                            Text((ft['title'] ?? ft['name'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            if ((ft['desc'] ?? ft['description'] ?? '').toString().isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text((ft['desc'] ?? ft['description']).toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                            ],
                          ],
                        ),
                      );
                    },
                  ),
                ],
                if (highlights.isNotEmpty) ...[
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 14,
                    runSpacing: 8,
                    children: highlights
                        .map((h) => Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const Icon(Icons.check_circle_rounded, size: 15, color: WebsiteColors.emerald),
                                const SizedBox(width: 6),
                                Flexible(child: Text(h, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                              ],
                            ))
                        .toList(),
                  ),
                ],
              ],
            ),
          ),
          if (weeklyMenu.isNotEmpty) ...[
            const SizedBox(height: 16),
            _FacCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.restaurant_menu_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Sample Weekly Menu', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: weeklyMenu.length,
                    desktopCols: 5,
                    tabletCols: 3,
                    mobileCols: 2,
                    desktopBreakpoint: 600,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final d = weeklyMenu[idx];
                      return Container(
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: double.infinity,
                              color: WebsiteColors.softBlueBg,
                              padding: const EdgeInsets.symmetric(vertical: 5),
                              child: Text((d['day'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            ),
                            if ((d['image'] ?? d['image_url'] ?? '').toString().isNotEmpty)
                              WebsiteMediaImage(url: (d['image'] ?? d['image_url']).toString(), height: 82, width: double.infinity),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text((d['dish'] ?? d['items'] ?? d['menu'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: WebsiteColors.navyDark)),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ],
          if (gallery.isNotEmpty) ...[
            const SizedBox(height: 16),
            _FacCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.photo_library_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      const SizedBox(width: 8),
                      Expanded(child: Text('${fac['subtitle'] ?? 'Facility'} Gallery', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      TextButton(onPressed: () => context.go('/campus-life/gallery'), child: const Text('View All Photos →')),
                    ],
                  ),
                  const SizedBox(height: 10),
                  WebsiteResponsiveGrid(
                    itemCount: gallery.take(5).length,
                    desktopCols: 5,
                    tabletCols: 3,
                    mobileCols: 2,
                    desktopBreakpoint: 580,
                    tabletBreakpoint: 380,
                    spacing: 8,
                    runSpacing: 8,
                    itemBuilder: (_, idx) => SizedBox(
                      height: 106,
                      child: WebsiteMediaImage(url: gallery[idx], borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      ),
    );
  }
}
