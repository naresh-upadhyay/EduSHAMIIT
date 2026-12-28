import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _AcadCard extends StatelessWidget {
  final Widget child;
  const _AcadCard({required this.child});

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

const _stagePastels = [
  (Color(0xFFF3F8FF), Color(0xFFDBEAFE), Color(0xFF1D63DC)),
  (Color(0xFFF0FDF4), Color(0xFFDCFCE7), Color(0xFF059669)),
  (Color(0xFFF5F3FF), Color(0xFFEDE9FE), Color(0xFF7C3AED)),
  (Color(0xFFFFFBEB), Color(0xFFFEF3C7), Color(0xFFD97706)),
];

/// 1. Academic Overview (`/academics`)
class InstituteAcademicsOverviewScreen extends ConsumerWidget {
  const InstituteAcademicsOverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('academics')).valueOrNull;
    final primarySec = pageMeta?.sections.firstOrNull;
    final secCfg = primarySec?.config ?? const <String, dynamic>{};
    final acad = ref.watch(instituteAcademicsProvider).valueOrNull ?? const {};
    final grades = (acad['grades'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final programmes = (acad['programmes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final stageList = grades.isNotEmpty ? grades : programmes.take(4).toList();
    final meta = pageMeta?.metadata ?? const {};
    final introHeading = (secCfg['title'] ?? meta['intro_title'] ?? 'Academic Overview').toString();
    final introBody = (secCfg['body'] ?? secCfg['description'] ?? meta['intro_body'] ?? '').toString();
    final introImg = (secCfg['image_url'] ?? meta['intro_image'] ?? '/api/v1/public/media-asset/acad_overview_students.png').toString();
    final highlights = (secCfg['highlights'] as List? ?? meta['highlights'] as List? ?? const []).map<Map<String, dynamic>>((e) {
      if (e is Map) return Map<String, dynamic>.from(e);
      return {'title': e.toString()};
    }).toList();

    return InstituteSubpageFrame(
      slug: 'academics',
      fallbackTitle: 'Academics',
      fallbackSubtitle: 'A comprehensive and future-ready academic programme for holistic development and lifelong learning.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics'),
      ],
      sidebarGroupLabel: 'Academics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AcadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(introHeading, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 10),
                        Text(introBody, style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textDark, height: 1.62)),
                      ],
                    );
                    final img = ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: WebsiteMediaImage(
                        url: introImg,
                        height: 185,
                        width: double.infinity,
                      ),
                    );
                    if (maxW >= 560) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(flex: 6, child: txt),
                          const SizedBox(width: 20),
                          Expanded(flex: 5, child: img),
                        ],
                      );
                    }
                    return Column(children: [txt, const SizedBox(height: 14), img]);
                  },
                ),
                const Divider(height: 28, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.menu_book_rounded, color: WebsiteColors.primaryBlue, size: 20),
                    SizedBox(width: 8),
                    Expanded(child: Text('Our Learning Programmes', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 14),
                WebsiteResponsiveGrid(
                  itemCount: stageList.take(4).length,
                  desktopCols: 4,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 380,
                  spacing: 12,
                  runSpacing: 12,
                  itemBuilder: (_, idx) {
                    final st = stageList[idx];
                    final pal = _stagePastels[idx % _stagePastels.length];
                    return InkWell(
                      onTap: () => context.go('/academics/grades'),
                      borderRadius: BorderRadius.circular(12),
                      child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(12), border: Border.all(color: pal.$2)),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(resolveWebsiteIcon(st['icon_name']?.toString(), fallback: Icons.eco_rounded), color: pal.$3, size: 26),
                            const SizedBox(height: 10),
                            Text((st['name'] ?? '').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            Text((st['age_group'] ?? st['academic_level'] ?? '').toString().replaceAll('(', '').replaceAll(')', ''), style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: pal.$3)),
                            const SizedBox(height: 6),
                            Text((st['summary'] ?? '').toString(), style: const TextStyle(fontSize: 11.8, color: WebsiteColors.textMuted, height: 1.4)),
                          ],
                        ),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (highlights.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AcadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.workspace_premium_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      SizedBox(width: 8),
                      Expanded(child: Text('Academic Highlights', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const Divider(height: 22, color: WebsiteColors.border),
                  WebsiteResponsiveGrid(
                    itemCount: highlights.length,
                    desktopCols: highlights.length.clamp(1, 5),
                    tabletCols: 3,
                    mobileCols: 2,
                    desktopBreakpoint: 600,
                    tabletBreakpoint: 420,
                    spacing: 10,
                    runSpacing: 12,
                    itemBuilder: (_, idx) {
                      const defaultIcons = [Icons.emoji_events_outlined, Icons.laptop_mac_rounded, Icons.groups_outlined, Icons.eco_outlined, Icons.track_changes_rounded];
                      final h = highlights[idx];
                      final fg = parseWebsiteHexColor(h['color']?.toString(), WebsiteColors.primaryBlue);
                      final iconData = (h['icon'] ?? '').toString().isNotEmpty
                          ? resolveWebsiteIcon(h['icon']?.toString(), fallback: defaultIcons[idx % defaultIcons.length])
                          : defaultIcons[idx % defaultIcons.length];
                      return Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(iconData, color: fg, size: 24),
                          const SizedBox(height: 6),
                          Text((h['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                        ],
                      );
                    },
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

/// 2. Curriculum & Programmes (`/academics/programmes`)
class InstituteProgrammesScreen extends ConsumerStatefulWidget {
  const InstituteProgrammesScreen({super.key});

  @override
  ConsumerState<InstituteProgrammesScreen> createState() => _InstituteProgrammesScreenState();
}

class _InstituteProgrammesScreenState extends ConsumerState<InstituteProgrammesScreen> {
  int _areaIdx = 0;

  @override
  Widget build(BuildContext context) {
    final pageMeta = ref.watch(institutePageDetailProvider('academics/programmes')).valueOrNull;
    final primarySec = pageMeta?.sections.firstOrNull;
    final secCfg = primarySec?.config ?? const <String, dynamic>{};
    final acad = ref.watch(instituteAcademicsProvider).valueOrNull ?? const {};
    final grades = (acad['grades'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final meta = pageMeta?.metadata ?? const {};
    final areas = (secCfg['curriculum_areas'] as List? ?? meta['curriculum_areas'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final currHeading = (secCfg['title'] ?? 'Our Curriculum').toString();
    final currBody = (secCfg['body'] ?? secCfg['description'] ?? meta['curriculum_intro'] ?? '').toString();
    final badgeTitle = (secCfg['badge_title'] ?? 'CBSE Affiliated School').toString();
    final affNo = (secCfg['affiliation_no'] ?? 'Affiliation No.: 2134567').toString();
    final clsRange = (secCfg['classes_range'] ?? 'Classes: I – XII').toString();

    return InstituteSubpageFrame(
      slug: 'academics/programmes',
      fallbackTitle: 'Curriculum & Programmes',
      fallbackSubtitle: 'A well-structured, CBSE-aligned curriculum with diverse learning programmes to ensure academic excellence.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Curriculum & Programmes'),
      ],
      sidebarGroupLabel: 'Academics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AcadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final intro = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(currHeading, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        Text(currBody, style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textDark, height: 1.55)),
                      ],
                    );
                    final cbsePill = Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if ((meta['cbse_logo'] ?? '').toString().isNotEmpty) ...[
                            WebsiteMediaImage(url: meta['cbse_logo'].toString(), width: 48, height: 48, fit: BoxFit.contain),
                            const SizedBox(width: 10),
                          ],
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(6)),
                                child: Text(badgeTitle, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF166534))),
                              ),
                              const SizedBox(height: 4),
                              Text(affNo, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                              Text(clsRange, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                            ],
                          ),
                        ],
                      ),
                    );
                    if (maxW >= 600) {
                      return Row(children: [Expanded(flex: 6, child: intro), const SizedBox(width: 16), cbsePill]);
                    }
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [intro, const SizedBox(height: 12), cbsePill]);
                  },
                ),
                const Divider(height: 28, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.menu_book_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Curriculum Framework', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 12),
                WebsiteResponsiveGrid(
                  itemCount: grades.take(4).length,
                  desktopCols: 4,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 380,
                  spacing: 10,
                  runSpacing: 10,
                  itemBuilder: (_, idx) {
                    final st = grades[idx];
                    final pal = _stagePastels[idx % _stagePastels.length];
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: pal.$1, borderRadius: BorderRadius.circular(12), border: Border.all(color: pal.$2)),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Row(
                            children: [
                              Icon(resolveWebsiteIcon(st['icon_name']?.toString(), fallback: Icons.school_rounded), color: pal.$3, size: 19),
                              const SizedBox(width: 6),
                              Expanded(child: Text((st['name'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                            ],
                          ),
                          Text((st['age_group'] ?? '').toString().replaceAll('(', '').replaceAll(')', ''), style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: pal.$3)),
                          const SizedBox(height: 5),
                          Text((st['teaching_methodology'] ?? st['summary'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (areas.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AcadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.layers_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Key Curriculum Areas', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            Text('A balanced and comprehensive approach to academic and co-scholastic learning.', style: TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (int i = 0; i < areas.length; i++)
                        InkWell(
                          onTap: () => setState(() => _areaIdx = i),
                          borderRadius: BorderRadius.circular(10),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                            decoration: BoxDecoration(
                              color: _areaIdx == i ? WebsiteColors.primaryBlue : Colors.white,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _areaIdx == i ? WebsiteColors.primaryBlue : WebsiteColors.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(resolveWebsiteIcon(areas[i]['icon']?.toString()), size: 16, color: _areaIdx == i ? Colors.white : WebsiteColors.primaryBlue),
                                const SizedBox(width: 7),
                                Text((areas[i]['label'] ?? areas[i]['title'] ?? '').toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _areaIdx == i ? Colors.white : WebsiteColors.navyDark)),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Builder(
                    builder: (_) {
                      final cur = areas[_areaIdx % areas.length];
                      final bullets = (cur['bullets'] as List? ?? const []).map((e) => e.toString()).toList();
                      return Builder(
                        builder: (context) {
                          final maxW = WebsiteAvailableWidth.of(context);
                          final img = ClipRRect(
                            borderRadius: BorderRadius.circular(12),
                            child: WebsiteMediaImage(
                              url: (cur['image'] ?? '/api/v1/public/media-asset/acad_curriculum_scholastic.png').toString(),
                              height: 205,
                              width: double.infinity,
                            ),
                          );
                          final detail = Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text((cur['title'] ?? '').toString(), style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                              const SizedBox(height: 6),
                              Text((cur['desc'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5)),
                              const SizedBox(height: 12),
                              for (final b in bullets)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 7),
                                  child: Row(
                                    children: [
                                      const Icon(Icons.check_circle_rounded, size: 16, color: WebsiteColors.emerald),
                                      const SizedBox(width: 8),
                                      Expanded(child: Text(b, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w500))),
                                    ],
                                  ),
                                ),
                            ],
                          );
                          if (maxW >= 560) {
                            return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 5, child: img), const SizedBox(width: 18), Expanded(flex: 6, child: detail)]);
                          }
                          return Column(children: [img, const SizedBox(height: 12), detail]);
                        },
                      );
                    },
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

/// 3. Grade-wise Learning (`/academics/grades`)
class InstituteGradesScreen extends ConsumerStatefulWidget {
  const InstituteGradesScreen({super.key});

  @override
  ConsumerState<InstituteGradesScreen> createState() => _InstituteGradesScreenState();
}

class _InstituteGradesScreenState extends ConsumerState<InstituteGradesScreen> {
  int _selectedStage = 0;

  @override
  Widget build(BuildContext context) {
    final acad = ref.watch(instituteAcademicsProvider).valueOrNull ?? const {};
    final grades = (acad['grades'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return InstituteSubpageFrame(
      slug: 'academics/grades',
      fallbackTitle: 'Grade-wise Learning',
      fallbackSubtitle: 'A stage-wise learning journey designed for the intellectual, social, emotional and physical growth of every learner.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Grade-wise Learning'),
      ],
      sidebarGroupLabel: 'Academics',
      child: grades.isEmpty
          ? const _AcadCard(child: Text('Loading grade stages...'))
          : Builder(
              builder: (_) {
                final cur = grades[_selectedStage % grades.length];
                final objectives = (cur['learning_objectives'] as List? ?? const []).map((e) => e.toString()).toList();
                final activities = (cur['activities'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _AcadCard(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Grade-wise Learning', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                          const SizedBox(height: 6),
                          const Text(
                            'Our grade-wise learning approach ensures age-appropriate, progressive and holistic development with a balanced focus on academics, co-scholastics and life skills.',
                            style: TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted),
                          ),
                          const SizedBox(height: 14),
                          WebsiteResponsiveGrid(
                            itemCount: grades.length,
                            desktopCols: grades.length.clamp(1, 4),
                            tabletCols: 2,
                            mobileCols: 2,
                            desktopBreakpoint: 560,
                            tabletBreakpoint: 360,
                            spacing: 10,
                            runSpacing: 10,
                            itemBuilder: (_, i) {
                              final active = _selectedStage == i;
                              return InkWell(
                                onTap: () => setState(() => _selectedStage = i),
                                borderRadius: BorderRadius.circular(11),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  decoration: BoxDecoration(
                                    gradient: active ? const LinearGradient(colors: [WebsiteColors.primaryBlue, Color(0xFF2563EB)]) : null,
                                    color: active ? null : WebsiteColors.pageBg,
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: active ? WebsiteColors.primaryBlue : WebsiteColors.border),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(resolveWebsiteIcon(grades[i]['icon_name']?.toString()), size: 20, color: active ? Colors.white : WebsiteColors.primaryBlue),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Column(
                                          mainAxisSize: MainAxisSize.min,
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text((grades[i]['name'] ?? '').toString(), style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: active ? Colors.white : WebsiteColors.navyDark)),
                                            Text((grades[i]['age_group'] ?? '').toString().replaceAll('(', '').replaceAll(')', ''), style: TextStyle(fontSize: 10.5, color: active ? Colors.white70 : WebsiteColors.textMuted)),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 18),
                          Builder(
                            builder: (context) {
                              final maxW = WebsiteAvailableWidth.of(context);
                              final photo = WebsiteMediaImage(url: (cur['image_url'] ?? '').toString(), height: 215, width: double.infinity, borderRadius: BorderRadius.circular(12));
                              final infoCol = Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('${cur['name']} ${cur['age_group'] ?? ''}', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  const SizedBox(height: 6),
                                  Text((cur['summary'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.5)),
                                  const SizedBox(height: 12),
                                  for (final obj in objectives)
                                    Padding(
                                      padding: const EdgeInsets.only(bottom: 6),
                                      child: Row(
                                        children: [
                                          const Icon(Icons.check_circle_rounded, size: 16, color: WebsiteColors.emerald),
                                          const SizedBox(width: 8),
                                          Expanded(child: Text(obj, style: const TextStyle(fontSize: 13))),
                                        ],
                                      ),
                                    ),
                                ],
                              );
                              if (maxW >= 560) {
                                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 5, child: photo), const SizedBox(width: 18), Expanded(flex: 6, child: infoCol)]);
                              }
                              return Column(children: [photo, const SizedBox(height: 14), infoCol]);
                            },
                          ),
                        ],
                      ),
                    ),
                    if (activities.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      _AcadCard(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Learning Focus at the ${cur['name']} Stage', style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 12),
                            WebsiteResponsiveGrid(
                              itemCount: activities.length,
                              desktopCols: activities.length <= 4 ? activities.length.clamp(1, 4) : 3,
                              tabletCols: 3,
                              mobileCols: 2,
                              desktopBreakpoint: 560,
                              tabletBreakpoint: 380,
                              spacing: 10,
                              runSpacing: 10,
                              itemBuilder: (_, idx) {
                                final act = activities[idx];
                                final fg = parseWebsiteHexColor(act['color']?.toString(), WebsiteColors.primaryBlue);
                                final bg = parseWebsiteHexColor(act['tint']?.toString(), WebsiteColors.softBlueBg);
                                return Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
                                  decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: fg.withValues(alpha: 0.2))),
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(resolveWebsiteIcon(act['icon']?.toString()), color: fg, size: 24),
                                      const SizedBox(height: 6),
                                      Text((act['title'] ?? '').toString().replaceAll('\n', ' '), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                                    ],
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
              },
            ),
    );
  }
}

/// 4. Assessment & Evaluation (`/academics/assessment`)
class InstituteAssessmentScreen extends ConsumerWidget {
  const InstituteAssessmentScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('academics/assessment')).valueOrNull;
    final meta = pageMeta?.metadata ?? const {};
    final approaches = (meta['approach'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final structure = (meta['structure'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return InstituteSubpageFrame(
      slug: 'academics/assessment',
      fallbackTitle: 'Assessment & Evaluation',
      fallbackSubtitle: 'A comprehensive and continuous assessment system that measures learning and tracks progress.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Assessment & Evaluation'),
      ],
      sidebarGroupLabel: 'Academics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AcadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Assessment & Evaluation', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        Text((meta['intro_body'] ?? '').toString(), style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textDark, height: 1.58)),
                      ],
                    );
                    final img = WebsiteMediaImage(
                      url: (meta['intro_image'] ?? '/api/v1/public/media-asset/acad_curriculum_scholastic.png').toString(),
                      height: 155,
                      width: double.infinity,
                      borderRadius: BorderRadius.circular(12),
                    );
                    if (maxW >= 560) {
                      return Row(children: [Expanded(flex: 6, child: txt), const SizedBox(width: 18), Expanded(flex: 4, child: img)]);
                    }
                    return Column(children: [txt, const SizedBox(height: 12), img]);
                  },
                ),
                if (approaches.isNotEmpty) ...[
                  const Divider(height: 28, color: WebsiteColors.border),
                  const Row(
                    children: [
                      Icon(Icons.track_changes_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Our Approach', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: approaches.length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 600,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final a = approaches[idx];
                      final fg = parseWebsiteHexColor(a['color']?.toString(), WebsiteColors.primaryBlue);
                      final bg = parseWebsiteHexColor(a['tint']?.toString(), WebsiteColors.softBlueBg);
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: fg.withValues(alpha: 0.18))),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(resolveWebsiteIcon(a['icon']?.toString()), color: fg, size: 24),
                            const SizedBox(height: 8),
                            Text((a['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 4),
                            Text((a['desc'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          if (structure.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AcadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.fact_check_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Assessment Structure (CBSE-aligned)', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Builder(
                    builder: (context) {
                      if (WebsiteAvailableWidth.of(context) >= 560) {
                        return Container(
                          decoration: BoxDecoration(borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                          clipBehavior: Clip.antiAlias,
                          child: Column(
                            children: [
                              Container(
                                color: WebsiteColors.pageBg,
                                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                child: const Row(
                                  children: [
                                    Expanded(flex: 3, child: Text('Grade Group', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                                    SizedBox(width: 12),
                                    Expanded(flex: 4, child: Text('Assessment Pattern', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                                    SizedBox(width: 12),
                                    Expanded(flex: 5, child: Text('Key Components', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5))),
                                  ],
                                ),
                              ),
                              for (int i = 0; i < structure.length; i++) ...[
                                const Divider(height: 1, color: WebsiteColors.border),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        flex: 3,
                                        child: Container(
                                          padding: const EdgeInsets.all(8),
                                          decoration: BoxDecoration(color: parseWebsiteHexColor(structure[i]['tint']?.toString(), WebsiteColors.softBlueBg), borderRadius: BorderRadius.circular(8)),
                                          child: Text((structure[i]['grade_group'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12, color: WebsiteColors.navyDark)),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        flex: 4,
                                        child: Text((structure[i]['pattern'] ?? '').toString(), style: const TextStyle(fontSize: 12.5)),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        flex: 5,
                                        child: Wrap(
                                          spacing: 6,
                                          runSpacing: 6,
                                          children: ((structure[i]['components'] as List?) ?? const [])
                                              .map((cmp) => Container(
                                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                                    decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(6)),
                                                    child: Text(cmp.toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                                                  ))
                                              .toList(),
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
                      return Column(
                        children: [
                          for (final row in structure)
                            Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((row['grade_group'] ?? '').toString().replaceAll('\n', ' '), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: WebsiteColors.navyDark)),
                                  const SizedBox(height: 4),
                                  Text((row['pattern'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: ((row['components'] as List?) ?? const [])
                                        .map((cmp) => Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                              decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(6)),
                                              child: Text(cmp.toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                                            ))
                                        .toList(),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      );
                    },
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

/// 5. Academic Calendar (`/academics/calendar`)
class InstituteCalendarScreen extends ConsumerStatefulWidget {
  const InstituteCalendarScreen({super.key});

  @override
  ConsumerState<InstituteCalendarScreen> createState() => _InstituteCalendarScreenState();
}

class _InstituteCalendarScreenState extends ConsumerState<InstituteCalendarScreen> {
  String? _selectedYear;
  int _monthIdx = 2; // 0=Jan..11=Dec, default March 2026
  static const _months = [
    'January 2026', 'February 2026', 'March 2026', 'April 2026',
    'May 2026', 'June 2026', 'July 2026', 'August 2026',
    'September 2026', 'October 2026', 'November 2026', 'December 2026',
  ];

  Widget _buildCalendarCard(
    BuildContext context,
    List<Map<String, dynamic>> events,
    WebsitePageSection? sec,
  ) {
    final cfg = sec?.config ?? const <String, dynamic>{};
    final yearsRaw = (cfg['years'] as List?)?.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList() ?? const [];
    final years = yearsRaw.isNotEmpty ? yearsRaw : const ['2025 – 2026', '2026 – 2027'];
    final defaultYear = (cfg['default_year'] ?? '').toString().trim();
    final activeYear = (_selectedYear != null && years.contains(_selectedYear))
        ? _selectedYear!
        : (years.contains(defaultYear) ? defaultYear : years.first);

    final headingPrefix = (sec?.title.isNotEmpty == true) ? sec!.title : 'Academic Calendar';
    final desc = (cfg['description'] ?? cfg['subtitle'] ?? sec?.subtitle ?? '').toString().trim();
    final effectiveDesc = desc.isNotEmpty
        ? desc
        : 'Plan your academic year with ease. View important dates for term schedules, examinations and holidays.';
    final dlLabel = (cfg['download_label'] ?? '').toString().trim().isNotEmpty
        ? cfg['download_label'].toString().trim()
        : 'Download Calendar (PDF)';
    final dlUrl = (cfg['download_url'] ?? '').toString().trim().isNotEmpty
        ? cfg['download_url'].toString().trim()
        : '/api/v1/public/documents/academic-calendar-2025-26.pdf';
    final keyEventsHeading = (cfg['key_events_heading'] ?? '').toString().trim().isNotEmpty
        ? cfg['key_events_heading'].toString().trim()
        : 'Key Events in';

    return _AcadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$headingPrefix ($activeYear)', style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                  const SizedBox(height: 4),
                  Text(effectiveDesc, style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
                ],
              ),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(9), border: Border.all(color: WebsiteColors.border)),
                    child: DropdownButtonHideUnderline(
                      child: DropdownButton<String>(
                        value: activeYear,
                        items: years.map((s) => DropdownMenuItem(value: s, child: Text(s, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)))).toList(),
                        onChanged: (v) => setState(() => _selectedYear = v),
                      ),
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => openWebsiteDocumentUrl(context, dlUrl),
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: Text(dlLabel),
                    style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          Builder(
            builder: (context) {
              final maxW = WebsiteAvailableWidth.of(context);
              final miniCal = Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                child: Column(
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_left_rounded, size: 20),
                          onPressed: () => setState(() => _monthIdx = (_monthIdx - 1 + _months.length) % _months.length),
                        ),
                        Expanded(
                          child: Text(
                            _months[_monthIdx],
                            textAlign: TextAlign.center,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: WebsiteColors.navyDark),
                          ),
                        ),
                        IconButton(
                          visualDensity: VisualDensity.compact,
                          icon: const Icon(Icons.chevron_right_rounded, size: 20),
                          onPressed: () => setState(() => _monthIdx = (_monthIdx + 1) % _months.length),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    GridView.count(
                      crossAxisCount: 7,
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      children: [
                        for (final h in const ['Sun', 'Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat'])
                          Center(child: Text(h, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.textMuted))),
                        for (int d = 1; d <= 31; d++)
                          Center(
                            child: Container(
                              width: 26,
                              height: 26,
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: d == 15 ? WebsiteColors.primaryBlue : (d == 24 ? const Color(0xFFEDE9FE) : (d == 27 ? const Color(0xFFDCFCE7) : Colors.transparent)),
                                shape: BoxShape.circle,
                              ),
                              child: Text('$d', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: d == 15 ? Colors.white : WebsiteColors.navyDark)),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              );

              final keyEventsList = Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.event_available_rounded, size: 18, color: WebsiteColors.primaryBlue),
                      const SizedBox(width: 7),
                      Expanded(child: Text('$keyEventsHeading ${_months[_monthIdx]}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  for (final ev in events.take(5))
                    Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(10), border: Border.all(color: WebsiteColors.border)),
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(8)),
                            child: Text((ev['event_date'] ?? '').toString(), style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue)),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text((ev['title'] ?? '').toString(), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
                                if ((ev['description'] ?? '').toString().isNotEmpty)
                                  Text(ev['description'].toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              );

              if (maxW >= 600) {
                return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 4, child: miniCal), const SizedBox(width: 16), Expanded(flex: 6, child: keyEventsList)]);
              }
              return Column(children: [miniCal, const SizedBox(height: 14), keyEventsList]);
            },
          ),
        ],
      ),
    );
  }

  Widget _buildYearAtGlanceCard(List<Map<String, dynamic>> yag, WebsitePageSection? sec) {
    final secItems = (sec?.config['items'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? const [];
    final items = secItems.isNotEmpty ? secItems : yag;
    if (items.isEmpty) return const SizedBox.shrink();
    final heading = (sec?.title.isNotEmpty == true) ? sec!.title : 'Year at a Glance – Major Academic Dates';
    return _AcadCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.date_range_rounded, color: WebsiteColors.primaryBlue, size: 19),
              const SizedBox(width: 8),
              Expanded(child: Text(heading, style: const TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const SizedBox(height: 16),
          WebsiteResponsiveGrid(
            itemCount: items.length,
            desktopCols: items.length.clamp(1, 5),
            tabletCols: 3,
            mobileCols: 2,
            desktopBreakpoint: 600,
            tabletBreakpoint: 380,
            spacing: 10,
            runSpacing: 10,
            itemBuilder: (_, idx) {
              final item = items[idx];
              final col = parseWebsiteHexColor(item['color']?.toString(), WebsiteColors.primaryBlue);
              return Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(resolveWebsiteIcon(item['icon']?.toString(), fallback: Icons.flag_rounded), color: col, size: 22),
                    const SizedBox(height: 6),
                    Text((item['date'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    const SizedBox(height: 2),
                    Text((item['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                  ],
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final events = ref.watch(instituteEventsProvider).valueOrNull ?? const [];
    final pageMeta = ref.watch(institutePageDetailProvider('academics/calendar')).valueOrNull;
    final yag = (pageMeta?.metadata['year_at_glance'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return InstituteSubpageFrame(
      slug: 'academics/calendar',
      fallbackTitle: 'Academic Calendar',
      fallbackSubtitle: 'A year at a glance — key academic dates, examinations, holidays and important school events.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Academic Calendar'),
      ],
      sidebarGroupLabel: 'Academics',
      sectionBuilders: {
        'academic_calendar': (sec) => _buildCalendarCard(context, events, sec),
        'year_at_glance': (sec) => _buildYearAtGlanceCard(yag, sec),
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _buildCalendarCard(context, events, null),
          if (yag.isNotEmpty) ...[
            const SizedBox(height: 16),
            _buildYearAtGlanceCard(yag, null),
          ],
        ],
      ),
    );
  }
}

/// 6. Teaching & Learning (`/academics/teaching-learning`)
class InstituteTeachingLearningScreen extends ConsumerWidget {
  const InstituteTeachingLearningScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('academics/teaching-learning')).valueOrNull;
    final items = ref.watch(instituteContentProvider('teaching_item')).valueOrNull ?? const [];
    final meta = pageMeta?.metadata ?? const {};

    final practices = items.where((e) => (e['category'] ?? '').toString() == 'practice').toList();
    final actions = items.where((e) => (e['category'] ?? '').toString() == 'action').toList();

    return InstituteSubpageFrame(
      slug: 'academics/teaching-learning',
      fallbackTitle: 'Teaching & Learning',
      fallbackSubtitle: 'Innovative, inclusive and learner-centered practices that make learning meaningful and future-ready.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Teaching & Learning'),
      ],
      sidebarGroupLabel: 'Academics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AcadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((meta['intro_title'] ?? 'Our Teaching & Learning Approach').toString(), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        Text((meta['intro_body'] ?? '').toString(), style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textDark, height: 1.58)),
                      ],
                    );
                    final img = WebsiteMediaImage(url: (meta['intro_image'] ?? '/api/v1/public/media-asset/acad_teaching_mentor.png').toString(), height: 160, width: double.infinity, borderRadius: BorderRadius.circular(12));
                    if (maxW >= 560) {
                      return Row(children: [Expanded(flex: 6, child: txt), const SizedBox(width: 18), Expanded(flex: 5, child: img)]);
                    }
                    return Column(children: [txt, const SizedBox(height: 12), img]);
                  },
                ),
                const Divider(height: 26, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.school_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Our Pedagogical Practices', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 12),
                WebsiteResponsiveGrid(
                  itemCount: practices.length,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 580,
                  tabletBreakpoint: 380,
                  spacing: 10,
                  runSpacing: 10,
                  itemBuilder: (_, idx) {
                    final p = practices[idx];
                    final pm = p['metadata'] is Map ? Map<String, dynamic>.from(p['metadata'] as Map) : const <String, dynamic>{};
                    final fg = parseWebsiteHexColor(pm['color']?.toString(), WebsiteColors.primaryBlue);
                    final bg = parseWebsiteHexColor(pm['tint']?.toString(), WebsiteColors.softBlueBg);
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: fg.withValues(alpha: 0.18))),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(resolveWebsiteIcon(pm['icon']?.toString()), color: fg, size: 22),
                          const SizedBox(height: 7),
                          Text((p['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 4),
                          Text((p['summary'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AcadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.groups_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Learning in Action', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: actions.length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 580,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final a = actions[idx];
                      return Container(
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WebsiteMediaImage(url: (a['image_url'] ?? '').toString(), height: 105, width: double.infinity),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text('${a['title'] ?? ''}\n(${a['subtitle'] ?? ''})', textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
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
        ],
      ),
    );
  }
}

/// 7. Student Support (`/academics/student-support`)
class InstituteStudentSupportScreen extends ConsumerWidget {
  const InstituteStudentSupportScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('academics/student-support')).valueOrNull;
    final items = ref.watch(instituteContentProvider('support_service')).valueOrNull ?? const [];
    final meta = pageMeta?.metadata ?? const {};

    final areas = items.where((e) => (e['category'] ?? '').toString() == 'area').toList();
    final actions = items.where((e) => (e['category'] ?? '').toString() == 'action').toList();

    return InstituteSubpageFrame(
      slug: 'academics/student-support',
      fallbackTitle: 'Student Support',
      fallbackSubtitle: 'A caring, inclusive and empowering support system nurturing academic, emotional and overall well-being.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Academics', '/academics'),
        WebsiteBreadcrumbItem('Student Support'),
      ],
      sidebarGroupLabel: 'Academics',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AcadCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final txt = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text((meta['intro_title'] ?? 'Our Student Support System').toString(), style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                        const SizedBox(height: 8),
                        Text((meta['intro_body'] ?? '').toString(), style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textDark, height: 1.58)),
                      ],
                    );
                    final img = WebsiteMediaImage(url: (meta['intro_image'] ?? '/api/v1/public/media-asset/acad_support_wellbeing.png').toString(), height: 155, width: double.infinity, borderRadius: BorderRadius.circular(12));
                    if (maxW >= 560) {
                      return Row(children: [Expanded(flex: 6, child: txt), const SizedBox(width: 18), Expanded(flex: 5, child: img)]);
                    }
                    return Column(children: [txt, const SizedBox(height: 12), img]);
                  },
                ),
                const Divider(height: 26, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.groups_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Areas of Student Support', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 12),
                WebsiteResponsiveGrid(
                  itemCount: areas.length,
                  desktopCols: 4,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 380,
                  spacing: 10,
                  runSpacing: 10,
                  itemBuilder: (_, idx) {
                    final s = areas[idx];
                    final sm = s['metadata'] is Map ? Map<String, dynamic>.from(s['metadata'] as Map) : const <String, dynamic>{};
                    final fg = parseWebsiteHexColor(sm['color']?.toString(), WebsiteColors.primaryBlue);
                    final bg = parseWebsiteHexColor(sm['tint']?.toString(), WebsiteColors.softBlueBg);
                    return Container(
                      padding: const EdgeInsets.all(11),
                      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(12), border: Border.all(color: fg.withValues(alpha: 0.18))),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(resolveWebsiteIcon(sm['icon']?.toString()), color: fg, size: 22),
                          const SizedBox(height: 6),
                          Text((s['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
                          const SizedBox(height: 3),
                          Text((s['summary'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
          if (actions.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AcadCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.volunteer_activism_rounded, color: WebsiteColors.primaryBlue, size: 19),
                      SizedBox(width: 8),
                      Expanded(child: Text('Support in Action', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  WebsiteResponsiveGrid(
                    itemCount: actions.length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 580,
                    tabletBreakpoint: 380,
                    spacing: 10,
                    runSpacing: 10,
                    itemBuilder: (_, idx) {
                      final a = actions[idx];
                      return Container(
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WebsiteMediaImage(url: (a['image_url'] ?? '').toString(), height: 104, width: double.infinity),
                            Padding(
                              padding: const EdgeInsets.all(8),
                              child: Text((a['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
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
        ],
      ),
    );
  }
}

/// Router dispatcher for `/academics/*` matching `app_router.dart`.
class InstituteAcademicsScreen extends StatelessWidget {
  final String subPage;
  const InstituteAcademicsScreen({super.key, this.subPage = 'overview'});

  @override
  Widget build(BuildContext context) {
    switch (subPage) {
      case 'programmes':
        return const InstituteProgrammesScreen();
      case 'grades':
        return const InstituteGradesScreen();
      case 'assessment':
        return const InstituteAssessmentScreen();
      case 'calendar':
        return const InstituteCalendarScreen();
      case 'teaching-learning':
        return const InstituteTeachingLearningScreen();
      case 'student-support':
        return const InstituteStudentSupportScreen();
      default:
        return const InstituteAcademicsOverviewScreen();
    }
  }
}
