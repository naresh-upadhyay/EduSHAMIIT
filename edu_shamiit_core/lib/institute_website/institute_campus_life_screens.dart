import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _CampusCard extends StatelessWidget {
  final Widget child;
  const _CampusCard({required this.child});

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

/// All 10 Campus Life pages across mobile, tablet, and desktop viewports.
class InstituteCampusLifeScreen extends ConsumerStatefulWidget {
  final String sectionType;
  const InstituteCampusLifeScreen({super.key, this.sectionType = 'overview'});

  @override
  ConsumerState<InstituteCampusLifeScreen> createState() => _InstituteCampusLifeScreenState();
}

class _InstituteCampusLifeScreenState extends ConsumerState<InstituteCampusLifeScreen> {
  String _sportsFilter = 'All';
  String _galleryCategory = 'All';

  String _slugForSection(String sec) {
    switch (sec) {
      case 'co_curricular':
        return 'campus-life/co-curricular';
      case 'sports':
        return 'campus-life/sports';
      case 'club':
        return 'campus-life/clubs';
      case 'arts_culture':
        return 'campus-life/arts-culture';
      case 'community_service':
        return 'campus-life/community-service';
      case 'trip':
        return 'campus-life/trips';
      case 'events':
        return 'campus-life/events';
      case 'gallery':
        return 'campus-life/gallery';
      case 'student_life':
        return 'campus-life/student-life';
      default:
        return 'campus-life';
    }
  }

  String _titleForSection(String sec) {
    switch (sec) {
      case 'co_curricular':
        return 'Co-curricular Activities';
      case 'sports':
        return 'Sports & Fitness';
      case 'club':
        return 'Clubs & Societies';
      case 'arts_culture':
        return 'Arts & Culture';
      case 'community_service':
        return 'Community Service';
      case 'trip':
        return 'Educational Trips';
      case 'events':
        return 'Events & Celebrations';
      case 'gallery':
        return 'Campus Gallery';
      case 'student_life':
        return 'Student Life';
      default:
        return 'Campus Life';
    }
  }

  @override
  Widget build(BuildContext context) {
    final slug = _slugForSection(widget.sectionType);
    final items = ref.watch(instituteCampusLifeProvider(null)).valueOrNull ?? const [];
    final galleries = ref.watch(instituteGalleriesProvider).valueOrNull ?? const [];
    final events = ref.watch(instituteEventsProvider).valueOrNull ?? const [];

    return InstituteSubpageFrame(
      slug: slug,
      fallbackTitle: _titleForSection(widget.sectionType),
      fallbackSubtitle: 'A vibrant, inclusive and engaging campus experience that goes beyond academics.',
      breadcrumbs: [
        const WebsiteBreadcrumbItem('Home', '/'),
        if (widget.sectionType == 'overview')
          const WebsiteBreadcrumbItem('Campus Life')
        else ...[
          const WebsiteBreadcrumbItem('Campus Life', '/campus-life'),
          WebsiteBreadcrumbItem(_titleForSection(widget.sectionType)),
        ],
      ],
      sidebarGroupLabel: 'Campus Life',
      child: _buildBody(context, items, galleries, events),
    );
  }

  Widget _buildBody(
    BuildContext context,
    List<Map<String, dynamic>> allItems,
    List<Map<String, dynamic>> galleries,
    List<Map<String, dynamic>> events,
  ) {
    if (widget.sectionType == 'overview') {
      const overviewLinks = [
        ('Co-curricular Activities', 'Platforms to discover and nurture diverse talents.', '/campus-life/co-curricular', 'palette', Color(0xFFF3E8FF), Color(0xFF7C3AED)),
        ('Sports & Fitness', 'A strong sports culture building fitness & teamwork.', '/campus-life/sports', 'sports', Color(0xFFECFDF5), Color(0xFF16A34A)),
        ('Clubs & Societies', 'Student-led clubs to explore interests and innovate.', '/campus-life/clubs', 'club', Color(0xFFEFF6FF), Color(0xFF1D63DC)),
        ('Arts & Culture', 'Creative space for music, dance, theatre & arts.', '/campus-life/arts-culture', 'palette', Color(0xFFFFFBEB), Color(0xFFD97706)),
        ('Community Service', 'Initiatives that build empathy and social care.', '/campus-life/community-service', 'volunteer', Color(0xFFFCE7F3), Color(0xFFDB2777)),
        ('Educational Trips', 'Enriching learning experiences beyond classrooms.', '/campus-life/trips', 'explore', Color(0xFFECFDF5), Color(0xFF059669)),
        ('Events & Celebrations', 'Year-round academic, cultural & school events.', '/campus-life/events', 'celebration', Color(0xFFEEF2FF), Color(0xFF4F46E5)),
        ('Student Life', 'Supportive, engaging environment for well-being.', '/campus-life/student-life', 'groups', Color(0xFFF3F8FF), Color(0xFF2563EB)),
        ('Birthday Celebrations', 'Celebrating our students on their special day.', '/campus-life/birthday', 'cake', Color(0xFFFDF2F8), Color(0xFFEC4899)),
      ];
      final strip = allItems.where((x) => (x['image_url'] ?? '').toString().isNotEmpty).take(5).toList();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CampusCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
                    final instName = (bundle?.institute.name.trim().isNotEmpty ?? false) ? bundle!.institute.name : 'Our School';
                    final pageMeta = ref.watch(institutePageDetailProvider(_slugForSection(widget.sectionType))).valueOrNull;
                    final meta = pageMeta?.metadata ?? const {};
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((meta['intro_title'] ?? 'Life at $instName').toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        Text(
                          (meta['intro_body'] ?? 'Campus life is a rich blend of learning, exploration, creativity and personal growth — providing diverse opportunities for every student to shine.').toString(),
                          style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textDark, height: 1.58),
                        ),
                      ],
                    );
                    final img = WebsiteMediaImage(
                      url: (meta['intro_image'] ?? '/api/v1/public/media-asset/life_hero_students.png').toString(),
                      fallbackAsset: 'life_hero_students.png',
                      height: 165,
                      width: double.infinity,
                      borderRadius: BorderRadius.circular(12),
                    );
                    if (maxW >= 560) {
                      return Row(children: [Expanded(flex: 6, child: txt), const SizedBox(width: 18), Expanded(flex: 5, child: img)]);
                    }
                    return Column(children: [txt, const SizedBox(height: 12), img]);
                  },
                ),
                const Divider(height: 26, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.layers_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Explore Campus Life', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 12),
                WebsiteResponsiveGrid(
                  itemCount: overviewLinks.length,
                  desktopCols: 4,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 360,
                  spacing: 10,
                  runSpacing: 10,
                  itemBuilder: (_, idx) {
                    final it = overviewLinks[idx];
                    return InkWell(
                      onTap: () => context.go(it.$3),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: it.$5, borderRadius: BorderRadius.circular(12), border: Border.all(color: it.$6.withValues(alpha: 0.18))),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(resolveWebsiteIcon(it.$4), color: it.$6, size: 24),
                            const SizedBox(height: 7),
                            Text(it.$1, textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 3),
                            Text(it.$2, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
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
            _CampusCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.photo_library_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      const SizedBox(width: 8),
                      const Expanded(child: Text('Campus Highlights', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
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
                      height: 112,
                      child: WebsiteMediaImage(url: (strip[idx]['image_url'] ?? '').toString(), borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ],
      );
    }

    if (widget.sectionType == 'gallery') {
      final cats = <String>['All', ...{for (final g in galleries) (g['category'] ?? 'General').toString()}];
      final visible = _galleryCategory == 'All' ? galleries : galleries.where((g) => (g['category'] ?? '').toString() == _galleryCategory).toList();
      final photos = <Map<String, dynamic>>[];
      for (final al in visible) {
        for (final m in (al['media'] as List? ?? const [])) {
          if (m is Map) photos.add({...Map<String, dynamic>.from(m), 'album': al['title']});
        }
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _CampusCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Campus Gallery Highlights', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: cats.map((c) => ChoiceChip(label: Text(c), selected: _galleryCategory == c, onSelected: (_) => setState(() => _galleryCategory = c))).toList(),
                ),
                const SizedBox(height: 14),
                WebsiteResponsiveGrid(
                  itemCount: visible.length,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 620,
                  tabletBreakpoint: 380,
                  spacing: 12,
                  runSpacing: 12,
                  itemBuilder: (_, idx) {
                    final al = visible[idx];
                    return Container(
                      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                      clipBehavior: Clip.antiAlias,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          WebsiteMediaImage(url: (al['cover_image_url'] ?? '').toString(), height: 128, width: double.infinity),
                          Padding(
                            padding: const EdgeInsets.all(10),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((al['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5)),
                                const SizedBox(height: 2),
                                Text('${al['media_count'] ?? 0} Photos • ${al['academic_session'] ?? ''}', style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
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
          if (photos.isNotEmpty) ...[
            const SizedBox(height: 16),
            _CampusCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Photo Highlights', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: photos.length,
                    desktopCols: 3,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 620,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final p = photos[idx];
                      return SizedBox(
                        height: 165,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(12),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              WebsiteMediaImage(url: (p['media_url'] ?? '').toString()),
                              Container(
                                alignment: Alignment.bottomLeft,
                                padding: const EdgeInsets.all(10),
                                decoration: const BoxDecoration(gradient: LinearGradient(colors: [Colors.transparent, Colors.black87], begin: Alignment.center, end: Alignment.bottomCenter)),
                                child: Text((p['caption'] ?? p['album'] ?? '').toString(), maxLines: 2, style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w700)),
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
          ],
        ],
      );
    }

    if (widget.sectionType == 'events') {
      return _CampusCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Events & Celebrations Calendar', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 14),
            for (final ev in events)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(color: WebsiteColors.navyDark, borderRadius: BorderRadius.circular(9)),
                      child: Text((ev['event_date'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 12)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text((ev['title'] ?? '').toString(), style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800)),
                          Text((ev['description'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      );
    }

    var filtered = allItems.where((it) => (it['section_type'] ?? '').toString() == widget.sectionType).toList();
    if (widget.sectionType == 'sports' && _sportsFilter != 'All') {
      filtered = filtered.where((it) {
        final tags = (it['metadata'] is Map ? (it['metadata']['tags'] as List? ?? const []) : const []).map((e) => e.toString().toLowerCase());
        return tags.any((t) => t.contains(_sportsFilter.toLowerCase()));
      }).toList();
    }

    final photosStrip = filtered.where((e) => (e['image_url'] ?? '').toString().isNotEmpty).take(4).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _CampusCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(_titleForSection(widget.sectionType), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
              if (widget.sectionType == 'sports') ...[
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: const ['All', 'Outdoor', 'Indoor', 'Individual', 'Team']
                      .map((f) => ChoiceChip(label: Text(f), selected: _sportsFilter == f, onSelected: (_) => setState(() => _sportsFilter = f)))
                      .toList(),
                ),
              ],
              const SizedBox(height: 14),
              WebsiteResponsiveGrid(
                itemCount: filtered.length,
                desktopCols: (widget.sectionType == 'sports' || widget.sectionType == 'student_life') ? 4 : 3,
                tabletCols: 2,
                mobileCols: (widget.sectionType == 'sports' || widget.sectionType == 'student_life') ? 2 : 1,
                desktopBreakpoint: 620,
                tabletBreakpoint: 360,
                spacing: 12,
                runSpacing: 12,
                itemBuilder: (_, idx) {
                  final it = filtered[idx];
                  final m = it['metadata'] is Map ? Map<String, dynamic>.from(it['metadata'] as Map) : const <String, dynamic>{};
                  final tint = parseWebsiteHexColor(m['tint']?.toString(), WebsiteColors.softBlueBg);
                  final col = parseWebsiteHexColor(m['color']?.toString(), WebsiteColors.primaryBlue);
                  final imgUrl = (it['image_url'] ?? '').toString().trim();
                  if (imgUrl.isEmpty || widget.sectionType == 'sports' || widget.sectionType == 'student_life') {
                    return Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: tint,
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(color: col.withValues(alpha: 0.18)),
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 44,
                            height: 44,
                            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12)),
                            child: Icon(resolveWebsiteIcon(m['icon']?.toString(), fallback: Icons.star_rounded), size: 23, color: col),
                          ),
                          const SizedBox(height: 9),
                          Text((it['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          if ((it['description'] ?? '').toString().isNotEmpty) ...[
                            const SizedBox(height: 4),
                            Text((it['description'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                          ],
                        ],
                      ),
                    );
                  }
                  return Container(
                    decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(13), border: Border.all(color: WebsiteColors.border)),
                    clipBehavior: Clip.antiAlias,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        WebsiteMediaImage(url: imgUrl, height: 124, width: double.infinity),
                        Padding(
                          padding: const EdgeInsets.all(11),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(resolveWebsiteIcon(m['icon']?.toString()), size: 16, color: col),
                                  const SizedBox(width: 6),
                                  Expanded(child: Text((it['title'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                                ],
                              ),
                              if ((it['description'] ?? '').toString().isNotEmpty) ...[
                                const SizedBox(height: 4),
                                Text((it['description'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                              ],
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
        if (photosStrip.isNotEmpty) ...[
          const SizedBox(height: 16),
          _CampusCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${_titleForSection(widget.sectionType)} in Action', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                const SizedBox(height: 10),
                WebsiteResponsiveGrid(
                  itemCount: photosStrip.length,
                  desktopCols: photosStrip.length.clamp(1, 4),
                  tabletCols: 2,
                  mobileCols: 2,
                  desktopBreakpoint: 580,
                  tabletBreakpoint: 360,
                  spacing: 10,
                  runSpacing: 10,
                  itemBuilder: (_, idx) => SizedBox(
                    height: 124,
                    child: WebsiteMediaImage(url: (photosStrip[idx]['image_url'] ?? '').toString(), borderRadius: BorderRadius.circular(10)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ],
    );
  }
}
