import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _WhiteCard extends StatelessWidget {
  final Widget child;
  final Color? color;
  final EdgeInsetsGeometry padding;
  const _WhiteCard({required this.child, this.color, this.padding = const EdgeInsets.all(20)});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: color ?? Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: WebsiteColors.border),
        boxShadow: [
          BoxShadow(
            color: WebsiteColors.navyDark.withValues(alpha: 0.035),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: child,
    );
  }
}

/// 1. About Us Overview (`/about`)
class InstituteAboutOverviewScreen extends ConsumerWidget {
  const InstituteAboutOverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('about')).valueOrNull;
    final milestones = ref.watch(instituteContentProvider('timeline')).valueOrNull ?? const [];
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
    final meta = pageMeta?.metadata ?? const {};
    final primarySec = pageMeta?.sections.where((s) => s.sectionType == 'about_overview').firstOrNull;
    final secCfg = primarySec?.config ?? const <String, dynamic>{};

    final kpis = (secCfg['kpis'] as List? ?? meta['kpis'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final mission = (secCfg['mission'] as List? ?? meta['mission'] as List? ?? const []).map((e) => e.toString()).toList();
    final values = (secCfg['values'] as List? ?? meta['values'] as List? ?? const []).map((e) => e.toString()).toList();
    final primary = bundle?.theme.primary ?? WebsiteColors.primaryBlue;
    final primaryDark = bundle?.theme.primaryDark ?? WebsiteColors.navyDark;
    String loc(String raw) => bundle != null ? bundle.localizeText(raw) : raw;
    final introTitle = loc((secCfg['title'] ?? meta['intro_title'] ?? (bundle?.displayBrandName.isNotEmpty == true ? 'About ${bundle!.displayBrandName}' : 'About Our School')).toString());
    final introBody = loc((secCfg['body'] ?? secCfg['description'] ?? meta['intro_body'] ?? '').toString());
    final introImage = (secCfg['image_url'] ?? meta['intro_image'] ?? '/api/v1/public/media-asset/about_students_globe.png').toString();
    final tlHeading = loc((secCfg['timeline_heading'] ?? 'Our Journey').toString());
    final tlSub = loc((secCfg['timeline_subtitle'] ?? 'A legacy of learning, growth and continuous evolution.').toString());

    return InstituteSubpageFrame(
      slug: 'about',
      fallbackTitle: 'About Us',
      fallbackSubtitle: 'Know more about our vision, mission, values and journey.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us'),
      ],
      sidebarGroupLabel: 'About Us',
      fullWidthBottom: milestones.isEmpty
          ? null
          : _WhiteCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 36,
                        height: 36,
                        decoration: BoxDecoration(color: const Color(0xFFE7F0FE), borderRadius: BorderRadius.circular(10)),
                        child: Icon(Icons.flag_rounded, color: primary, size: 19),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(tlHeading, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            Text(tlSub, style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Builder(
                    builder: (context) {
                      final maxW = WebsiteAvailableWidth.of(context);
                      if (maxW < 680) {
                        return Column(
                          children: milestones
                              .map((m) => ListTile(
                                    dense: true,
                                    leading: CircleAvatar(
                                      backgroundColor: primary,
                                      radius: 20,
                                      child: Text((m['category'] ?? '').toString(), style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white)),
                                    ),
                                    title: Text((m['summary'] ?? m['title'] ?? '').toString(), style: const TextStyle(fontSize: 12.5)),
                                  ))
                              .toList(),
                        );
                      }
                      return Stack(
                        children: [
                          Positioned(
                            top: 8,
                            left: 48,
                            right: 48,
                            child: Container(height: 2.5, color: const Color(0xFFBFDBFE)),
                          ),
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: milestones.map((m) {
                              return Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  child: Column(
                                    children: [
                                      Container(
                                        width: 18,
                                        height: 18,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          shape: BoxShape.circle,
                                          border: Border.all(color: primary, width: 3.5),
                                        ),
                                      ),
                                      const SizedBox(height: 8),
                                      Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 3),
                                        decoration: BoxDecoration(color: primary, borderRadius: BorderRadius.circular(999)),
                                        child: Text((m['category'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontSize: 11.5, fontWeight: FontWeight.w800)),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        (m['summary'] ?? m['title'] ?? '').toString(),
                                        textAlign: TextAlign.center,
                                        style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted, height: 1.35),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _WhiteCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final textPart = Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          introTitle,
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: primaryDark),
                        ),
                        const SizedBox(height: 10),
                        WebsiteFormattedText(
                          text: introBody,
                          bundle: bundle,
                          baseStyle: const TextStyle(fontSize: 14, color: WebsiteColors.textDark, height: 1.65),
                        ),
                      ],
                    );
                    final imgPart = ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: WebsiteMediaImage(
                        url: introImage,
                        height: 185,
                        width: double.infinity,
                      ),
                    );
                    if (maxW >= 560) {
                      return Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(flex: 6, child: textPart),
                          const SizedBox(width: 20),
                          Expanded(flex: 5, child: imgPart),
                        ],
                      );
                    }
                    return Column(children: [textPart, const SizedBox(height: 14), imgPart]);
                  },
                ),
                if (kpis.isNotEmpty) ...[
                  const SizedBox(height: 18),
                  WebsiteResponsiveGrid(
                    itemCount: kpis.length,
                    desktopCols: 4,
                    tabletCols: 2,
                    mobileCols: 2,
                    desktopBreakpoint: 580,
                    tabletBreakpoint: 320,
                    spacing: 12,
                    runSpacing: 12,
                    itemBuilder: (_, idx) {
                      final k = kpis[idx];
                      final col = parseWebsiteHexColor(k['color']?.toString(), primary);
                      return Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                        decoration: BoxDecoration(
                          color: WebsiteColors.pageBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: WebsiteColors.border),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 36,
                              height: 36,
                              decoration: BoxDecoration(color: col.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                              child: Icon(resolveWebsiteIcon(k['icon']?.toString()), color: col, size: 19),
                            ),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((k['value'] ?? '').toString(), style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w900, color: primaryDark)),
                                  Text((k['label'] ?? '').toString(), maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11, color: WebsiteColors.textMuted)),
                                ],
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final maxW = WebsiteAvailableWidth.of(context);
              final visionBox = _WhiteCard(
                color: const Color(0xFFF3F7FF),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(color: const Color(0xFFDBEAFE), borderRadius: BorderRadius.circular(8)),
                          child: Icon(Icons.adjust_rounded, size: 17, color: primary),
                        ),
                        const SizedBox(width: 8),
                        Text('Our Vision', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: primaryDark)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    WebsiteFormattedText(
                      text: (meta['vision'] ?? '').toString(),
                      bundle: bundle,
                      baseStyle: const TextStyle(fontSize: 13.5, color: WebsiteColors.textDark, height: 1.55),
                    ),
                  ],
                ),
              );

              final missionBox = _WhiteCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(color: const Color(0xFFEDE9FE), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.flag_rounded, size: 17, color: Color(0xFF7C3AED)),
                        ),
                        const SizedBox(width: 8),
                        Text('Our Mission', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: primaryDark)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    for (final m in mission)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Padding(padding: EdgeInsets.only(top: 5), child: Icon(Icons.circle, size: 6, color: Color(0xFF7C3AED))),
                            const SizedBox(width: 8),
                            Expanded(child: Text(m, style: const TextStyle(fontSize: 13, color: WebsiteColors.textDark, height: 1.45))),
                          ],
                        ),
                      ),
                  ],
                ),
              );

              final valuesBox = _WhiteCard(
                color: const Color(0xFFFFFBEB),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(color: const Color(0xFFFEF3C7), borderRadius: BorderRadius.circular(8)),
                          child: const Icon(Icons.diamond_outlined, size: 17, color: Color(0xFFD97706)),
                        ),
                        const SizedBox(width: 8),
                        Text('Our Values', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: primaryDark)),
                      ],
                    ),
                    const SizedBox(height: 10),
                    for (final v in values)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 7),
                        child: Row(
                          children: [
                            const Icon(Icons.check_circle_rounded, size: 16, color: WebsiteColors.amber),
                            const SizedBox(width: 8),
                            Expanded(child: Text(v, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: WebsiteColors.textDark))),
                          ],
                        ),
                      ),
                  ],
                ),
              );

              if (maxW >= 660) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: visionBox),
                    const SizedBox(width: 12),
                    Expanded(flex: 4, child: missionBox),
                    const SizedBox(width: 12),
                    Expanded(flex: 3, child: valuesBox),
                  ],
                );
              }
              return Column(children: [visionBox, const SizedBox(height: 12), missionBox, const SizedBox(height: 12), valuesBox]);
            },
          ),
        ],
      ),
    );
  }
}

/// 2. Principal's Message (`/about/principal-message`)
class InstitutePrincipalMessageScreen extends ConsumerWidget {
  const InstitutePrincipalMessageScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(instituteContentProvider('principal_message')).valueOrNull ?? const [];
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
    final pageMeta = ref.watch(institutePageDetailProvider('about/principal-message')).valueOrNull;
    final pmSec = pageMeta?.sections.where((s) => s.sectionType == 'principal_message_view').firstOrNull;
    final secCfg = pmSec?.config ?? const <String, dynamic>{};

    final msg = items.isNotEmpty ? items.first : const <String, dynamic>{};
    final meta = msg['metadata'] is Map ? Map<String, dynamic>.from(msg['metadata'] as Map) : const <String, dynamic>{};
    String loc(String raw) => bundle != null ? bundle.localizeText(raw) : raw;

    final resolvedTitle = loc(
      (secCfg['title']?.toString().trim().isNotEmpty == true ? secCfg['title'] : (msg['title'] ?? 'Message from the Principal')).toString(),
    );
    final resolvedAuthor = loc(
      (secCfg['author_name']?.toString().trim().isNotEmpty == true ? secCfg['author_name'] : (msg['author_name'] ?? 'Principal')).toString(),
    );
    final resolvedRole = loc(
      (secCfg['role']?.toString().trim().isNotEmpty == true ? secCfg['role'] : (msg['subtitle'] ?? 'Principal')).toString(),
    );
    final resolvedBody = (secCfg['body']?.toString().trim().isNotEmpty == true
            ? secCfg['body']
            : (msg['body_md'] ?? msg['summary'] ?? ''))
        .toString();
    final resolvedImage = (secCfg['image_url']?.toString().trim().isNotEmpty == true
            ? secCfg['image_url']
            : (msg['image_url'] ?? '/api/v1/public/media-asset/principal_ritu_sharma.png'))
        .toString();
    final signatureUrl = (secCfg['signature_url']?.toString().trim().isNotEmpty == true
            ? secCfg['signature_url']
            : (meta['signature_url'] ?? ''))
        .toString();

    final messageCard = _WhiteCard(
      child: Builder(
        builder: (context) {
          final maxW = WebsiteAvailableWidth.of(context);
          final photoCard = Column(
            children: [
              ClipRRect(
                borderRadius: const BorderRadius.vertical(top: Radius.circular(14)),
                child: WebsiteMediaImage(
                  url: resolvedImage,
                  fallbackAsset: 'principal_ritu_sharma.png',
                  width: double.infinity,
                  height: 270,
                ),
              ),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: const BoxDecoration(
                  color: Color(0xFFEEF4FF),
                  borderRadius: BorderRadius.vertical(bottom: Radius.circular(14)),
                ),
                child: Column(
                  children: [
                    Text(resolvedAuthor, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                    Text(resolvedRole, style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                  ],
                ),
              ),
            ],
          );

          final letterBody = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(resolvedTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
              const SizedBox(height: 6),
              Container(width: 44, height: 3, decoration: BoxDecoration(color: WebsiteColors.primaryBlue, borderRadius: BorderRadius.circular(999))),
              const SizedBox(height: 16),
              WebsiteFormattedText(
                text: resolvedBody,
                bundle: bundle,
                baseStyle: const TextStyle(fontSize: 14, color: WebsiteColors.textDark, height: 1.72),
              ),
              const SizedBox(height: 20),
              if (signatureUrl.isNotEmpty)
                WebsiteMediaImage(url: signatureUrl, width: 140, height: 46, fit: BoxFit.contain),
              const SizedBox(height: 4),
              Text(resolvedAuthor, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
              Text(resolvedRole, style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
            ],
          );

          if (maxW >= 600) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 225, child: photoCard),
                const SizedBox(width: 24),
                Expanded(child: letterBody),
              ],
            );
          }
          return Column(children: [photoCard, const SizedBox(height: 18), letterBody]);
        },
      ),
    );

    return InstituteSubpageFrame(
      slug: 'about/principal-message',
      fallbackTitle: 'Message from Principal',
      fallbackSubtitle: 'A personal message from our Principal to students, parents and the school community.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us', '/about'),
        WebsiteBreadcrumbItem("Principal's Message"),
      ],
      sidebarGroupLabel: 'About Us',
      sectionBuilders: {'principal_message_view': (_) => messageCard},
      child: messageCard,
    );
  }
}

/// 3. Leadership & Management (`/about/leadership`)
class InstituteLeadershipScreen extends ConsumerWidget {
  const InstituteLeadershipScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(instituteContentProvider('leadership')).valueOrNull ?? const [];
    final pageMeta = ref.watch(institutePageDetailProvider('about/leadership')).valueOrNull;
    final meta = pageMeta?.metadata ?? const {};

    List<Map<String, dynamic>> byGroup(String g) => items.where((e) {
          final m = e['metadata'] is Map ? e['metadata'] as Map : const {};
          return (m['group'] ?? '').toString() == g;
        }).toList();

    final topLeaders = byGroup('our_leadership');
    final executives = byGroup('executive');
    final smc = byGroup('smc');

    return InstituteSubpageFrame(
      slug: 'about/leadership',
      fallbackTitle: 'Leadership & Management',
      fallbackSubtitle: 'A dedicated team of visionary leaders guiding excellence and holistic development.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us', '/about'),
        WebsiteBreadcrumbItem('Leadership & Management'),
      ],
      sidebarGroupLabel: 'About Us',
      showRightRail: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (topLeaders.isNotEmpty) ...[
            const Text('Our Leadership', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 14),
            WebsiteResponsiveGrid(
              itemCount: topLeaders.length,
              desktopCols: 3,
              tabletCols: 2,
              mobileCols: 1,
              desktopBreakpoint: 820,
              tabletBreakpoint: 520,
              spacing: 14,
              runSpacing: 14,
              itemBuilder: (_, idx) {
                final l = topLeaders[idx];
                return _WhiteCard(
                  padding: const EdgeInsets.all(14),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      WebsiteMediaImage(url: (l['image_url'] ?? '').toString(), width: 88, height: 108, borderRadius: BorderRadius.circular(11)),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text((l['title'] ?? '').toString(), style: const TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 4),
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                              decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(6)),
                              child: Text((l['subtitle'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                            ),
                            const SizedBox(height: 6),
                            WebsiteFormattedText(
                              text: (l['summary'] ?? '').toString(),
                              baseStyle: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted, height: 1.4),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 24),
          ],
          if (executives.isNotEmpty) ...[
            _WhiteCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.school_rounded, color: WebsiteColors.primaryBlue),
                      SizedBox(width: 8),
                      Expanded(child: Text('School Leadership Team', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const SizedBox(height: 14),
                  WebsiteResponsiveGrid(
                    itemCount: executives.length,
                    desktopCols: 2,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 820,
                    tabletBreakpoint: 540,
                    spacing: 12,
                    runSpacing: 12,
                    itemBuilder: (_, idx) {
                      final l = executives[idx];
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            WebsiteMediaImage(url: (l['image_url'] ?? '').toString(), width: 62, height: 74, borderRadius: BorderRadius.circular(9)),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((l['title'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                                  Text((l['subtitle'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: WebsiteColors.primaryBlue)),
                                  if ((l['summary'] ?? '').toString().isNotEmpty) ...[
                                    const SizedBox(height: 4),
                                    Text(l['summary'].toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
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
            const SizedBox(height: 22),
          ],
          if (smc.isNotEmpty) ...[
            const Text('School Management Committee', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 4),
            const Text('The School Management Committee (SMC) provides strategic direction, policy guidance and oversight.', style: TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
            const SizedBox(height: 14),
            WebsiteResponsiveGrid(
              itemCount: smc.length,
              desktopCols: 4,
              tabletCols: 2,
              mobileCols: 1,
              desktopBreakpoint: 860,
              tabletBreakpoint: 520,
              spacing: 12,
              runSpacing: 12,
              itemBuilder: (_, idx) {
                final l = smc[idx];
                return Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
                  child: Row(
                    children: [
                      WebsiteMediaImage(url: (l['image_url'] ?? '').toString(), width: 52, height: 52, borderRadius: BorderRadius.circular(10)),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text((l['title'] ?? '').toString(), style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800)),
                            Text((l['subtitle'] ?? '').toString(), style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                          ],
                        ),
                      ),
                    ],
                  ),
                );
              },
            ),
            const SizedBox(height: 20),
          ],
          if ((meta['governance_philosophy'] ?? '').toString().isNotEmpty)
            _WhiteCard(
              color: const Color(0xFFF3F7FF),
              child: Builder(
                builder: (context) => WebsiteAvailableWidth.of(context) >= 560
                    ? Row(
                        children: [
                          const Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 22),
                          const SizedBox(width: 12),
                          const Text('Our Governance Philosophy', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          const SizedBox(width: 16),
                          Expanded(child: Text(meta['governance_philosophy'].toString(), style: const TextStyle(fontSize: 13, color: WebsiteColors.textDark, height: 1.5))),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('Our Governance Philosophy', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          const SizedBox(height: 6),
                          Text(meta['governance_philosophy'].toString(), style: const TextStyle(fontSize: 13, color: WebsiteColors.textDark, height: 1.5)),
                        ],
                      ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 4. Our Journey (`/about/journey`)
class InstituteJourneyScreen extends ConsumerWidget {
  const InstituteJourneyScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final milestones = ref.watch(instituteContentProvider('timeline')).valueOrNull ?? const [];
    final pageMeta = ref.watch(institutePageDetailProvider('about/journey')).valueOrNull;
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
    final instName = (bundle?.institute.name.trim().isNotEmpty ?? false) ? bundle!.institute.name : 'Our School';
    final meta = pageMeta?.metadata ?? const {};

    return InstituteSubpageFrame(
      slug: 'about/journey',
      fallbackTitle: 'Our Journey',
      fallbackSubtitle: 'A timeline of our growth, milestones and enduring commitment to quality education.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us', '/about'),
        WebsiteBreadcrumbItem('Our Journey'),
      ],
      sidebarGroupLabel: 'About Us',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text((meta['intro_title'] ?? 'The $instName Journey').toString(), style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
          const SizedBox(height: 8),
          Text((meta['intro_body'] ?? '').toString(), style: const TextStyle(fontSize: 14, color: WebsiteColors.textMuted, height: 1.6)),
          const SizedBox(height: 18),
          Builder(
            builder: (context) {
              final maxW = WebsiteAvailableWidth.of(context);
              if (maxW < 740) {
                return Column(
                  children: milestones
                      .map((m) => Padding(
                            padding: const EdgeInsets.only(bottom: 12),
                            child: _WhiteCard(
                              child: Row(
                                children: [
                                  WebsiteMediaImage(url: (m['image_url'] ?? '').toString(), width: 88, height: 68, borderRadius: BorderRadius.circular(10)),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text('${m['category']} • ${m['title']}', style: const TextStyle(fontWeight: FontWeight.w800)),
                                        Text((m['summary'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ))
                      .toList(),
                );
              }

              return Stack(
                children: [
                  Positioned(
                    left: 30,
                    right: 20,
                    bottom: 8,
                    height: 90,
                    child: CustomPaint(painter: _RisingCurvePainter()),
                  ),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      for (int i = 0; i < milestones.length; i++)
                        Expanded(
                          child: Padding(
                            padding: EdgeInsets.only(left: i == 0 ? 0 : 8, bottom: 26.0 + (i * 18.0)),
                            child: Container(
                              decoration: BoxDecoration(
                                color: Colors.white,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: WebsiteColors.border),
                                boxShadow: [BoxShadow(color: WebsiteColors.navyDark.withValues(alpha: 0.05), blurRadius: 8, offset: const Offset(0, 3))],
                              ),
                              padding: const EdgeInsets.all(8),
                              child: Column(
                                children: [
                                  WebsiteMediaImage(url: (milestones[i]['image_url'] ?? '').toString(), height: 64, width: double.infinity, borderRadius: BorderRadius.circular(8)),
                                  const SizedBox(height: 8),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                                    decoration: BoxDecoration(color: WebsiteColors.primaryBlue, borderRadius: BorderRadius.circular(999)),
                                    child: Text((milestones[i]['category'] ?? '').toString(), style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                                  ),
                                  const SizedBox(height: 6),
                                  Text((milestones[i]['title'] ?? '').toString(), textAlign: TextAlign.center, maxLines: 2, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  const SizedBox(height: 4),
                                  Text((milestones[i]['summary'] ?? '').toString(), textAlign: TextAlign.center, maxLines: 4, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 10.5, color: WebsiteColors.textMuted, height: 1.35)),
                                ],
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 16),
          _WhiteCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.compare_rounded, color: WebsiteColors.primaryBlue, size: 20),
                    SizedBox(width: 8),
                    Flexible(child: Text('From Then to Now', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    SizedBox(width: 12),
                    Expanded(child: Text('|  A glimpse of our transformation over the years.', overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted))),
                  ],
                ),
                const SizedBox(height: 14),
                Builder(
                  builder: (context) {
                    final maxW = WebsiteAvailableWidth.of(context);
                    final thenCard = _thenNowTile((meta['then_label'] ?? '2000 – Our First Campus').toString(), (meta['then_image'] ?? '/api/v1/public/media-asset/home_about_campus.png').toString());
                    final nowCard = _thenNowTile((meta['now_label'] ?? '2025 – Our Campus Today').toString(), (meta['now_image'] ?? '/api/v1/public/media-asset/home_hero_students.png').toString());
                    if (maxW >= 560) {
                      return Row(
                        children: [
                          Expanded(child: thenCard),
                          const Padding(
                            padding: EdgeInsets.symmetric(horizontal: 10),
                            child: CircleAvatar(backgroundColor: WebsiteColors.primaryBlue, radius: 18, child: Icon(Icons.arrow_forward_rounded, color: Colors.white, size: 20)),
                          ),
                          Expanded(child: nowCard),
                        ],
                      );
                    }
                    return Column(children: [thenCard, const SizedBox(height: 12), nowCard]);
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _thenNowTile(String label, String imageUrl) {
    return Stack(
      children: [
        WebsiteMediaImage(url: imageUrl, height: 155, width: double.infinity, borderRadius: BorderRadius.circular(12)),
        Positioned(
          left: 12,
          bottom: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.94), borderRadius: BorderRadius.circular(999)),
            child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
          ),
        ),
      ],
    );
  }
}

class _RisingCurvePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Path()
      ..moveTo(0, size.height * 0.9)
      ..quadraticBezierTo(size.width * 0.55, size.height * 0.72, size.width, size.height * 0.12);
    final fill = Path.from(p)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(
      fill,
      Paint()
        ..shader = LinearGradient(
          colors: [const Color(0xFFDBEAFE).withValues(alpha: 0.1), const Color(0xFF93C5FD).withValues(alpha: 0.35)],
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
        ).createShader(Rect.fromLTWH(0, 0, size.width, size.height)),
    );
    canvas.drawPath(p, Paint()..color = WebsiteColors.primaryBlue..style = PaintingStyle.stroke..strokeWidth = 3);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// 5. Accreditations & Affiliations (`/about/accreditations`) — ZERO overflow!
class InstituteAccreditationsScreen extends ConsumerWidget {
  const InstituteAccreditationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final items = ref.watch(instituteContentProvider('accreditation')).valueOrNull ?? const [];
    final pageMeta = ref.watch(institutePageDetailProvider('about/accreditations')).valueOrNull;

    final affiliations = items.where((e) => (e['category'] ?? '').toString() == 'affiliation').toList();
    final recognitions = items.where((e) => (e['category'] ?? '').toString() != 'affiliation').toList();

    return InstituteSubpageFrame(
      slug: 'about/accreditations',
      fallbackTitle: 'Accreditations & Affiliations',
      fallbackSubtitle: 'Recognitions and affiliations that uphold our commitment to quality and standards.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us', '/about'),
        WebsiteBreadcrumbItem('Accreditations & Affiliations'),
      ],
      sidebarGroupLabel: 'About Us',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text('Our Accreditations & Affiliations', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
          if ((pageMeta?.metadata['intro'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(pageMeta!.metadata['intro'].toString(), style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textMuted, height: 1.55)),
          ],
          const SizedBox(height: 16),
          if (affiliations.isNotEmpty) ...[
            _WhiteCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.account_balance_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      SizedBox(width: 8),
                      Expanded(child: Text('Affiliations', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const Divider(height: 22, color: WebsiteColors.border),
                  for (final af in affiliations)
                    Builder(
                      builder: (context) {
                        final maxW = WebsiteAvailableWidth.of(context);
                        final badge = af['metadata'] is Map ? (af['metadata']['badge'] ?? 'CBSE Affiliated School').toString() : 'Affiliated';
                        final leftSeal = Row(
                          children: [
                            WebsiteMediaImage(url: (af['image_url'] ?? '').toString(), width: 78, height: 78, fit: BoxFit.contain),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text((af['title'] ?? '').toString(), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  const SizedBox(height: 4),
                                  Text((af['subtitle'] ?? '').toString(), style: const TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
                                ],
                              ),
                            ),
                          ],
                        );
                        final rightBadge = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 4),
                              decoration: BoxDecoration(color: const Color(0xFFDCFCE7), borderRadius: BorderRadius.circular(999)),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.check_circle_rounded, size: 14, color: WebsiteColors.emerald),
                                  const SizedBox(width: 5),
                                  Flexible(child: Text(badge, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Color(0xFF166534)))),
                                ],
                              ),
                            ),
                            const SizedBox(height: 8),
                            Text((af['summary'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted, height: 1.45)),
                          ],
                        );
                        if (maxW >= 540) {
                          return Row(
                            children: [
                              Expanded(flex: 6, child: leftSeal),
                              Container(width: 1, height: 76, color: WebsiteColors.border, margin: const EdgeInsets.symmetric(horizontal: 16)),
                              Expanded(flex: 5, child: rightBadge),
                            ],
                          );
                        }
                        return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [leftSeal, const SizedBox(height: 12), rightBadge]);
                      },
                    ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],
          if (recognitions.isNotEmpty)
            _WhiteCard(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(Icons.workspace_premium_rounded, color: WebsiteColors.primaryBlue, size: 20),
                      SizedBox(width: 8),
                      Expanded(child: Text('Accreditations & Recognitions', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                    ],
                  ),
                  const Divider(height: 22, color: WebsiteColors.border),
                  WebsiteResponsiveGrid(
                    itemCount: recognitions.length,
                    desktopCols: 3,
                    tabletCols: 2,
                    mobileCols: 1,
                    desktopBreakpoint: 580,
                    tabletBreakpoint: 380,
                    spacing: 14,
                    runSpacing: 14,
                    itemBuilder: (_, idx) {
                      final r = recognitions[idx];
                      return Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color: WebsiteColors.pageBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: WebsiteColors.border),
                        ),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            WebsiteMediaImage(url: (r['image_url'] ?? '').toString(), width: 84, height: 64, fit: BoxFit.contain),
                            const SizedBox(height: 12),
                            Text((r['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            const SizedBox(height: 6),
                            Text((r['summary'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted, height: 1.45)),
                          ],
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// 6. Policies (`/about/policies`) — fixes duplicate directory titles + responsive mobile layout
class InstitutePoliciesScreen extends ConsumerStatefulWidget {
  const InstitutePoliciesScreen({super.key});

  @override
  ConsumerState<InstitutePoliciesScreen> createState() => _InstitutePoliciesScreenState();
}

class _InstitutePoliciesScreenState extends ConsumerState<InstitutePoliciesScreen> {
  bool _directoryView = false;

  @override
  Widget build(BuildContext context) {
    final pageMeta = ref.watch(institutePageDetailProvider('about/policies')).valueOrNull;
    final primarySec = pageMeta?.sections.where((s) => s.sectionType == 'policies_directory').firstOrNull;
    final dirHeading = (primarySec?.title.isNotEmpty == true) ? primarySec!.title : 'School Policies';
    final dirSubtitle = (primarySec?.config['subtitle'] ?? primarySec?.subtitle ?? 'Our policies ensure a safe, inclusive, and high-quality learning environment.').toString();
    final policies = ref.watch(instituteContentProvider('policy')).valueOrNull ?? const [];
    final directoryGroups = policies.where((p) {
      final m = p['metadata'] is Map ? p['metadata'] as Map : const {};
      return (m['group'] ?? '').toString().isNotEmpty && (m['sub_items'] as List? ?? const []).isNotEmpty;
    }).toList();

    return InstituteSubpageFrame(
      slug: 'about/policies',
      fallbackTitle: 'Our Policies',
      fallbackSubtitle: 'Key policies and guidelines that govern the functioning of our school.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('About Us', '/about'),
        WebsiteBreadcrumbItem('Policies'),
      ],
      sidebarGroupLabel: 'About Us',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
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
                  Text(dirHeading, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                  Text(dirSubtitle, style: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
                ],
              ),
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text('PDF List', softWrap: false, maxLines: 1),
                    ),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Text('Directory', softWrap: false, maxLines: 1),
                    ),
                  ),
                ],
                selected: {_directoryView},
                onSelectionChanged: (s) => setState(() => _directoryView = s.first),
              ),
            ],
          ),
          const SizedBox(height: 16),
          if (!_directoryView)
            for (final p in policies)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Builder(
                  builder: (_) {
                    final meta = p['metadata'] is Map ? Map<String, dynamic>.from(p['metadata'] as Map) : const <String, dynamic>{};
                    final color = parseWebsiteHexColor(meta['color']?.toString(), WebsiteColors.primaryBlue);
                    final docSlug = (p['slug'] ?? '').toString().trim().isNotEmpty
                        ? p['slug'].toString().trim()
                        : (p['title'] ?? 'policy').toString().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
                    final docUrl = (p['document_url'] ?? '').toString().isNotEmpty
                        ? p['document_url'].toString()
                        : '/api/v1/public/documents/$docSlug.pdf';
                    return Builder(
                      builder: (context) {
                        final maxW = WebsiteAvailableWidth.of(context);
                        final btn = OutlinedButton.icon(
                          onPressed: () => openWebsiteDocumentUrl(context, docUrl),
                          icon: const Icon(Icons.download_rounded, size: 15),
                          label: Text(maxW < 520 ? 'Download PDF (${meta['file_size'] ?? '0.8 MB'})' : 'Download PDF'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: WebsiteColors.primaryBlue,
                            side: const BorderSide(color: WebsiteColors.border),
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(9)),
                          ),
                        );
                        return Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: WebsiteColors.border),
                          ),
                          child: maxW >= 520
                              ? Row(
                                  children: [
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(11)),
                                      child: Icon(resolveWebsiteIcon(meta['icon']?.toString(), fallback: Icons.policy_rounded), color: color, size: 22),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text((p['title'] ?? '').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                          const SizedBox(height: 2),
                                          WebsiteFormattedText(
                                            text: (p['summary'] ?? '').toString(),
                                            baseStyle: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Text(
                                      ((meta['file_size'] ?? '0.8 MB').toString().toUpperCase().startsWith('PDF'))
                                          ? meta['file_size'].toString()
                                          : 'PDF • ${meta['file_size'] ?? '0.8 MB'}',
                                      style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted),
                                    ),
                                    const SizedBox(width: 12),
                                    btn,
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          width: 40,
                                          height: 40,
                                          decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10)),
                                          child: Icon(resolveWebsiteIcon(meta['icon']?.toString(), fallback: Icons.policy_rounded), color: color, size: 20),
                                        ),
                                        const SizedBox(width: 12),
                                        Expanded(child: Text((p['title'] ?? '').toString(), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    WebsiteFormattedText(
                                      text: (p['summary'] ?? '').toString(),
                                      baseStyle: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted),
                                    ),
                                    const SizedBox(height: 10),
                                    btn,
                                  ],
                                ),
                        );
                      },
                    );
                  },
                ),
              )
          else
            WebsiteResponsiveGrid(
              itemCount: directoryGroups.length,
              desktopCols: 2,
              tabletCols: 2,
              mobileCols: 1,
              desktopBreakpoint: 580,
              tabletBreakpoint: 520,
              spacing: 14,
              runSpacing: 14,
              itemBuilder: (_, idx) {
                final p = directoryGroups[idx];
                final meta = Map<String, dynamic>.from(p['metadata'] as Map);
                final groupTitle = (meta['group'] ?? p['category'] ?? p['title'] ?? '').toString();
                final color = parseWebsiteHexColor(meta['color']?.toString(), WebsiteColors.primaryBlue);
                final subItems = (meta['sub_items'] as List? ?? const []).map((e) => e.toString()).toList();
                final docSlug = (p['slug'] ?? '').toString().trim().isNotEmpty
                    ? p['slug'].toString().trim()
                    : groupTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '-');
                final docUrl = (p['document_url'] ?? '').toString().isNotEmpty
                    ? p['document_url'].toString()
                    : '/api/v1/public/documents/$docSlug.pdf';
                return _WhiteCard(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(color: color.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(9)),
                        child: Row(
                          children: [
                            Icon(resolveWebsiteIcon(meta['icon']?.toString()), size: 17, color: color),
                            const SizedBox(width: 8),
                            Expanded(child: Text(groupTitle, style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: color))),
                          ],
                        ),
                      ),
                      const SizedBox(height: 10),
                      for (final sub in subItems)
                        InkWell(
                          onTap: () => openWebsiteDocumentUrl(context, docUrl),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 5),
                            child: Row(
                              children: [
                                Icon(Icons.article_outlined, size: 15, color: color),
                                const SizedBox(width: 7),
                                Expanded(child: Text(sub, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                                const Icon(Icons.chevron_right_rounded, size: 16, color: WebsiteColors.textMuted),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                );
              },
            ),
        ],
      ),
    );
  }
}

/// Router dispatcher for `/about/*` matching `app_router.dart`.
class InstituteAboutScreen extends StatelessWidget {
  final String subPage;
  const InstituteAboutScreen({super.key, this.subPage = 'overview'});

  @override
  Widget build(BuildContext context) {
    switch (subPage) {
      case 'principal-message':
        return const InstitutePrincipalMessageScreen();
      case 'leadership':
        return const InstituteLeadershipScreen();
      case 'journey':
        return const InstituteJourneyScreen();
      case 'accreditations':
        return const InstituteAccreditationsScreen();
      case 'policies':
        return const InstitutePoliciesScreen();
      default:
        return const InstituteAboutOverviewScreen();
    }
  }
}
