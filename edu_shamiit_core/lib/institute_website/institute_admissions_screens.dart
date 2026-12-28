import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../services/api_service.dart';
import '../services/tenant_domain_service.dart';
import 'institute_website_models.dart';
import 'institute_website_provider.dart';
import 'institute_website_shell.dart';

class _AdmCard extends StatelessWidget {
  final Widget child;
  const _AdmCard({required this.child});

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

const _pillTints = [
  Color(0xFFE0ECFF),
  Color(0xFFDCFCE7),
  Color(0xFFEDE9FE),
  Color(0xFFFEF3C7),
];

/// 1. Admissions Overview (`/admissions`)
class InstituteAdmissionsOverviewScreen extends ConsumerWidget {
  const InstituteAdmissionsOverviewScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final pageMeta = ref.watch(institutePageDetailProvider('admissions')).valueOrNull;
    final primarySec = pageMeta?.sections.firstOrNull;
    final secCfg = primarySec?.config ?? const <String, dynamic>{};
    final adm = ref.watch(instituteAdmissionsProvider).valueOrNull ?? const {};
    final programmes = (adm['programmes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    final overviewTitle = (secCfg['title'] ?? 'Admission Overview').toString();
    final overviewDesc = (secCfg['description'] ?? secCfg['body'] ?? 'We offer admissions from Classes I to XII, welcoming learners who are curious, motivated and ready to grow in a safe, inclusive and future-ready environment.').toString();
    final sessionLabel = (secCfg['session_label'] ?? '2026 – 2027').toString();
    final modeLabel = (secCfg['mode_label'] ?? 'Online & Offline').toString();
    final ageLabel = (secCfg['age_label'] ?? 'As per CBSE guidelines').toString();
    final docsLabel = (secCfg['docs_label'] ?? 'Birth Certificate, Report Card, Photos').toString();

    const badges = [
      (Icons.verified_outlined, 'CBSE-Affiliated School', Color(0xFF1D63DC)),
      (Icons.groups_rounded, 'Holistic Development', Color(0xFF7C3AED)),
      (Icons.eco_rounded, 'Safe & Inclusive Campus', Color(0xFF16A34A)),
      (Icons.laptop_mac_rounded, 'Modern Facilities', Color(0xFF2563EB)),
      (Icons.emoji_events_rounded, 'Experienced Faculty', Color(0xFFD97706)),
      (Icons.favorite_rounded, 'Strong Value System', Color(0xFFE11D48)),
    ];

    return InstituteSubpageFrame(
      slug: 'admissions',
      fallbackTitle: 'Admissions',
      fallbackSubtitle: 'Join a nurturing environment that fosters academic excellence, character and holistic development.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _AdmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(overviewTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
                const SizedBox(height: 8),
                Text(
                  overviewDesc,
                  style: const TextStyle(fontSize: 13.8, color: WebsiteColors.textMuted, height: 1.55),
                ),
                const SizedBox(height: 16),
                WebsiteResponsiveGrid(
                  itemCount: badges.length,
                  desktopCols: 6,
                  tabletCols: 3,
                  mobileCols: 2,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 380,
                  spacing: 8,
                  runSpacing: 8,
                  itemBuilder: (_, idx) {
                    final b = badges[idx];
                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(b.$1, color: b.$3, size: 22),
                          const SizedBox(height: 6),
                          Text(b.$2, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
                        ],
                      ),
                    );
                  },
                ),
                const Divider(height: 28, color: WebsiteColors.border),
                const Row(
                  children: [
                    Icon(Icons.groups_rounded, color: WebsiteColors.primaryBlue, size: 20),
                    SizedBox(width: 8),
                    Expanded(child: Text('Admissions at a Glance', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 14),
                const _FiveStepAdmissionStrip(),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Builder(
            builder: (context) {
              final maxW = WebsiteAvailableWidth.of(context);
              final classesBox = _AdmCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.layers_rounded, color: WebsiteColors.primaryBlue, size: 19),
                        SizedBox(width: 8),
                        Expanded(child: Text('Classes Open for Admission', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                      ],
                    ),
                    const SizedBox(height: 12),
                    for (int i = 0; i < programmes.length; i++)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Row(
                          children: [
                            Container(
                              width: 116,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(color: _pillTints[i % _pillTints.length], borderRadius: BorderRadius.circular(8)),
                              child: Text((programmes[i]['name'] ?? '').toString(), style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(child: Text((programmes[i]['academic_level'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600))),
                          ],
                        ),
                      ),
                  ],
                ),
              );

              final keyInfoBox = _AdmCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Row(
                      children: [
                        Icon(Icons.info_outline_rounded, color: WebsiteColors.primaryBlue, size: 19),
                        SizedBox(width: 8),
                        Text('Key Information', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _KeyInfoRow(Icons.calendar_month_rounded, 'Academic Session', sessionLabel),
                    _KeyInfoRow(Icons.computer_rounded, 'Admission Mode', modeLabel),
                    _KeyInfoRow(Icons.cake_outlined, 'Age Criteria', ageLabel),
                    _KeyInfoRow(Icons.description_outlined, 'Documents Required', docsLabel),
                  ],
                ),
              );

              if (maxW >= 600) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: classesBox),
                    const SizedBox(width: 14),
                    Expanded(child: keyInfoBox),
                  ],
                );
              }
              return Column(children: [classesBox, const SizedBox(height: 14), keyInfoBox]);
            },
          ),
        ],
      ),
    );
  }
}

class _KeyInfoRow extends StatelessWidget {
  final IconData icon;
  final String label;
  final String val;
  const _KeyInfoRow(this.icon, this.label, this.val);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: WebsiteColors.primaryBlue),
          const SizedBox(width: 8),
          SizedBox(width: 106, child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700))),
          Expanded(child: Text(': $val', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted))),
        ],
      ),
    );
  }
}

class _FiveStepAdmissionStrip extends StatelessWidget {
  const _FiveStepAdmissionStrip();

  @override
  Widget build(BuildContext context) {
    const steps = [
      ('1', Icons.laptop_mac_rounded, 'Enquiry & Registration'),
      ('2', Icons.upload_file_rounded, 'Submit Application'),
      ('3', Icons.groups_rounded, 'Interaction / Assessment'),
      ('4', Icons.verified_rounded, 'Admission Confirmation'),
      ('5', Icons.currency_rupee_rounded, 'Fee Payment & Enrolment'),
    ];
    return WebsiteResponsiveGrid(
      itemCount: steps.length,
      desktopCols: 5,
      tabletCols: 3,
      mobileCols: 2,
      desktopBreakpoint: 560,
      tabletBreakpoint: 380,
      spacing: 8,
      runSpacing: 8,
      itemBuilder: (_, idx) {
        final st = steps[idx];
        return Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(color: const Color(0xFFF3F8FF), borderRadius: BorderRadius.circular(11), border: Border.all(color: const Color(0xFFBFDBFE))),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  CircleAvatar(radius: 9, backgroundColor: WebsiteColors.primaryBlue, child: Text(st.$1, style: const TextStyle(fontSize: 10, color: Colors.white, fontWeight: FontWeight.w800))),
                  const SizedBox(width: 6),
                  Icon(st.$2, size: 20, color: WebsiteColors.primaryBlue),
                ],
              ),
              const SizedBox(height: 6),
              Text(st.$3, textAlign: TextAlign.center, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark)),
            ],
          ),
        );
      },
    );
  }
}

/// 2. Admission Process (`/admissions/process`)
class InstituteAdmissionProcessScreen extends ConsumerWidget {
  const InstituteAdmissionProcessScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    const details = [
      ('1', Icons.laptop_mac_rounded, 'Enquiry & Registration', 'Get details about admissions, seat availability and schedule. Register online or visit our admissions office.'),
      ('2', Icons.upload_file_rounded, 'Submit Application', 'Fill out the 7-step online application form with accurate student/parent details and upload required documents.'),
      ('3', Icons.groups_rounded, 'Interaction / Assessment', 'Applicants are invited for an age-appropriate friendly interaction or academic readiness check.'),
      ('4', Icons.verified_rounded, 'Admission Confirmation', 'On selection, families receive an admission offer notification along with enrollment deadlines.'),
      ('5', Icons.currency_rupee_rounded, 'Fee Payment & Enrolment', 'Complete admission fee payment online securely to lock the seat and receive confirmation.'),
    ];

    return InstituteSubpageFrame(
      slug: 'admissions/process',
      fallbackTitle: 'Admission Process',
      fallbackSubtitle: 'A simple, transparent and structured admission process to ensure a smooth experience for parents.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Admission Process'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Admission Process', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 6),
            const Text('Follow these simple steps to apply for admission. Our process is transparent and parent-friendly.', style: TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
            const SizedBox(height: 16),
            const _FiveStepAdmissionStrip(),
            const Divider(height: 28, color: WebsiteColors.border),
            const Row(
              children: [
                Icon(Icons.fact_check_rounded, color: WebsiteColors.primaryBlue, size: 19),
                SizedBox(width: 8),
                Expanded(child: Text('Step-by-Step Details', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
              ],
            ),
            const SizedBox(height: 12),
            for (final d in details)
              Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    CircleAvatar(radius: 13, backgroundColor: WebsiteColors.softBlueBg, child: Text(d.$1, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue))),
                    const SizedBox(width: 10),
                    Icon(d.$2, size: 22, color: WebsiteColors.primaryBlue),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(d.$3, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          const SizedBox(height: 2),
                          Text(d.$4, style: const TextStyle(fontSize: 12.8, color: WebsiteColors.textMuted, height: 1.45)),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                ElevatedButton.icon(
                  onPressed: () => context.go('/admissions/apply'),
                  icon: const Icon(Icons.send_rounded, size: 16),
                  label: const Text('Apply Now'),
                  style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
                ),
                OutlinedButton.icon(
                  onPressed: () => openWebsiteDocumentUrl(context, '/api/v1/public/documents/admission-application-form.pdf'),
                  icon: const Icon(Icons.download_rounded, size: 16),
                  label: const Text('Download Application Form (PDF)'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 3. Eligibility Criteria (`/admissions/eligibility`)
class InstituteEligibilityScreen extends ConsumerWidget {
  const InstituteEligibilityScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final adm = ref.watch(instituteAdmissionsProvider).valueOrNull ?? const {};
    final programmes = (adm['programmes'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    return InstituteSubpageFrame(
      slug: 'admissions/eligibility',
      fallbackTitle: 'Eligibility Criteria',
      fallbackSubtitle: 'Class-wise age criteria and other eligibility requirements for admission.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Eligibility Criteria'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Eligibility Criteria', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 6),
            const Text('The eligibility criteria for admission to various classes follow CBSE & NEP norms.', style: TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
            const SizedBox(height: 16),
            const Row(
              children: [
                Icon(Icons.groups_rounded, color: WebsiteColors.primaryBlue, size: 19),
                SizedBox(width: 8),
                Expanded(child: Text('Class-wise Eligibility & Age Criteria', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
              ],
            ),
            const SizedBox(height: 12),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(WebsiteColors.pageBg),
                dataRowMaxHeight: double.infinity,
                columns: const [
                  DataColumn(label: Text('Stage / Class', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Age Range', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Eligibility & Requirements', style: TextStyle(fontWeight: FontWeight.w800))),
                ],
                rows: [
                  for (int i = 0; i < programmes.length; i++)
                    DataRow(
                      cells: [
                        DataCell(
                          Container(
                            margin: const EdgeInsets.symmetric(vertical: 6),
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(color: _pillTints[i % _pillTints.length], borderRadius: BorderRadius.circular(7)),
                            child: Text('${programmes[i]['name']}\n(${programmes[i]['academic_level'] ?? ''})', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          ),
                        ),
                        DataCell(Text(programmes[i]['min_age_years'] != null ? '${programmes[i]['min_age_years']}+ yrs' : 'As per CBSE', style: const TextStyle(fontWeight: FontWeight.w700))),
                        DataCell(SizedBox(width: 240, child: Text((programmes[i]['eligibility'] ?? '').toString(), style: const TextStyle(fontSize: 12.5)))),
                      ],
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 4. Fee Structure (`/admissions/fees`)
class InstituteFeesScreen extends ConsumerStatefulWidget {
  const InstituteFeesScreen({super.key});

  @override
  ConsumerState<InstituteFeesScreen> createState() => _InstituteFeesScreenState();
}

class _InstituteFeesScreenState extends ConsumerState<InstituteFeesScreen> {
  bool _seniorSecondary = false;

  @override
  Widget build(BuildContext context) {
    final adm = ref.watch(instituteAdmissionsProvider).valueOrNull ?? const {};
    final allFees = (adm['fee_structure'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();

    final grouped = <String, Map<String, dynamic>>{};
    for (final f in allFees) {
      final grade = (f['class_grade'] ?? 'General').toString();
      final isSenior = grade.contains('XI') || grade.contains('XII');
      if (isSenior != _seniorSecondary) continue;
      grouped.putIfAbsent(grade, () => {'class_grade': grade});
      grouped[grade]![(f['fee_type'] ?? '').toString()] = double.tryParse('${f['amount'] ?? 0}') ?? 0.0;
    }
    final rows = grouped.values.toList();

    return InstituteSubpageFrame(
      slug: 'admissions/fees',
      fallbackTitle: 'Fee Structure',
      fallbackSubtitle: 'A transparent and comprehensive fee structure for academic session 2025 – 2026.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Fee Structure'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Fee Structure (Academic Session 2025 – 2026)', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 6),
            const Text('Designed to support high-quality education, modern facilities and holistic student growth.', style: TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted)),
            const SizedBox(height: 16),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                ChoiceChip(
                  avatar: const Icon(Icons.school_outlined, size: 16),
                  label: const Text('Annual Fee (Class I – X)'),
                  selected: !_seniorSecondary,
                  onSelected: (_) => setState(() => _seniorSecondary = false),
                ),
                ChoiceChip(
                  avatar: const Icon(Icons.workspace_premium_outlined, size: 16),
                  label: const Text('Senior Secondary Fee (Class XI – XII)'),
                  selected: _seniorSecondary,
                  onSelected: (_) => setState(() => _seniorSecondary = true),
                ),
              ],
            ),
            const SizedBox(height: 16),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(WebsiteColors.pageBg),
                columns: const [
                  DataColumn(label: Text('Class', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Admission (One-time)', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Annual Charges', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Tuition (Per Qtr)', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Total (Approx / Yr)', style: TextStyle(fontWeight: FontWeight.w800))),
                ],
                rows: List.generate(rows.length, (i) {
                  final r = rows[i];
                  final admFee = (r['admission'] as double?) ?? 0;
                  final annFee = (r['annual'] as double?) ?? 0;
                  final tutFee = (r['tuition'] as double?) ?? 0;
                  final totalYr = admFee + annFee + (tutFee * 4);
                  return DataRow(
                    cells: [
                      DataCell(
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(color: _pillTints[i % _pillTints.length], borderRadius: BorderRadius.circular(7)),
                          child: Text('${r['class_grade']}', style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                        ),
                      ),
                      DataCell(Text('₹ ${admFee.toStringAsFixed(0)}')),
                      DataCell(Text('₹ ${annFee.toStringAsFixed(0)}')),
                      DataCell(Text('₹ ${tutFee.toStringAsFixed(0)}')),
                      DataCell(Text('₹ ${totalYr.toStringAsFixed(0)}', style: const TextStyle(fontWeight: FontWeight.w800, color: WebsiteColors.primaryBlue))),
                    ],
                  );
                }),
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                ElevatedButton.icon(
                  onPressed: () => context.go('/admissions/pay'),
                  icon: const Icon(Icons.credit_card_rounded, size: 17),
                  label: const Text('Pay Fees Online'),
                  style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14)),
                ),
                OutlinedButton.icon(
                  onPressed: () => openWebsiteDocumentUrl(context, '/api/v1/public/documents/fee-structure-2025-26.pdf'),
                  icon: const Icon(Icons.download_rounded, size: 17),
                  label: const Text('Download Fee Structure (PDF)'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// 5. Important Dates (`/admissions/important-dates`)
class InstituteImportantDatesScreen extends ConsumerWidget {
  const InstituteImportantDatesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final dates = ref.watch(instituteContentProvider('important_date')).valueOrNull ?? const [];

    return InstituteSubpageFrame(
      slug: 'admissions/important-dates',
      fallbackTitle: 'Important Dates',
      fallbackSubtitle: 'Stay updated with key admission timelines, interaction windows and result announcements.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Important Dates'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Important Dates (Academic Session 2025 – 2026)', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 14),
            if (dates.isNotEmpty)
              WebsiteResponsiveGrid(
                itemCount: dates.take(5).length,
                desktopCols: dates.take(5).length.clamp(1, 5),
                tabletCols: 3,
                mobileCols: 2,
                desktopBreakpoint: 560,
                tabletBreakpoint: 380,
                spacing: 8,
                runSpacing: 8,
                itemBuilder: (_, idx) {
                  final d = dates[idx];
                  final m = d['metadata'] is Map ? Map<String, dynamic>.from(d['metadata'] as Map) : const <String, dynamic>{};
                  final col = parseWebsiteHexColor(m['color']?.toString(), WebsiteColors.primaryBlue);
                  final tint = parseWebsiteHexColor(m['tint']?.toString(), WebsiteColors.softBlueBg);
                  return Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: tint, borderRadius: BorderRadius.circular(11), border: Border.all(color: col.withValues(alpha: 0.2))),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(resolveWebsiteIcon(m['icon']?.toString(), fallback: Icons.event_rounded), color: col, size: 20),
                        const SizedBox(height: 5),
                        Text((d['title'] ?? '').toString(), textAlign: TextAlign.center, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                        const SizedBox(height: 2),
                        Text((m['date_label'] ?? '').toString(), textAlign: TextAlign.center, style: TextStyle(fontSize: 10.5, color: col, fontWeight: FontWeight.w700)),
                      ],
                    ),
                  );
                },
              ),
            const Divider(height: 28, color: WebsiteColors.border),
            const Text('Detailed Schedule', style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
            const SizedBox(height: 10),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowColor: WidgetStateProperty.all(WebsiteColors.pageBg),
                dataRowMaxHeight: double.infinity,
                columns: const [
                  DataColumn(label: Text('Event', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Date / Duration', style: TextStyle(fontWeight: FontWeight.w800))),
                  DataColumn(label: Text('Details', style: TextStyle(fontWeight: FontWeight.w800))),
                ],
                rows: dates.map((d) {
                  final m = d['metadata'] is Map ? Map<String, dynamic>.from(d['metadata'] as Map) : const <String, dynamic>{};
                  return DataRow(
                    cells: [
                      DataCell(
                        Container(
                          margin: const EdgeInsets.symmetric(vertical: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(color: parseWebsiteHexColor(m['tint']?.toString(), WebsiteColors.softBlueBg), borderRadius: BorderRadius.circular(7)),
                          child: Text((d['title'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12.5)),
                        ),
                      ),
                      DataCell(Text((m['date_label'] ?? '').toString(), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                      DataCell(SizedBox(width: 240, child: Text((d['summary'] ?? '').toString(), style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)))),
                    ],
                  );
                }).toList(),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 6. Download Forms (`/admissions/downloads`)
class InstituteDownloadsScreen extends ConsumerStatefulWidget {
  const InstituteDownloadsScreen({super.key});

  @override
  ConsumerState<InstituteDownloadsScreen> createState() => _InstituteDownloadsScreenState();
}

class _InstituteDownloadsScreenState extends ConsumerState<InstituteDownloadsScreen> {
  String _session = 'All';
  String _category = 'All';

  @override
  Widget build(BuildContext context) {
    final docs = ref.watch(instituteContentProvider('download')).valueOrNull ?? const [];
    final categories = <String>['All', ...{for (final d in docs) (d['category'] ?? 'General').toString()}];
    final filtered = docs.where((d) {
      final m = d['metadata'] is Map ? d['metadata'] as Map : const {};
      final sesOk = _session == 'All' || (m['session'] ?? '').toString() == _session;
      final catOk = _category == 'All' || (d['category'] ?? '').toString() == _category;
      return sesOk && catOk;
    }).toList();

    return InstituteSubpageFrame(
      slug: 'admissions/downloads',
      fallbackTitle: 'Download Forms',
      fallbackSubtitle: 'Access and download admission-related forms, prospectus and checklists.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Download Forms'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Download Forms', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                SizedBox(
                  width: 195,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _session,
                    items: const ['All', '2025 – 2026', '2026 – 2027']
                        .map((s) => DropdownMenuItem(value: s, child: Text('Session: $s', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))))
                        .toList(),
                    onChanged: (v) => setState(() => _session = v ?? 'All'),
                  ),
                ),
                SizedBox(
                  width: 215,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: _category,
                    items: categories
                        .map((c) => DropdownMenuItem(value: c, child: Text('Category: $c', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13))))
                        .toList(),
                    onChanged: (v) => setState(() => _category = v ?? 'All'),
                  ),
                ),
                ElevatedButton.icon(
                  onPressed: () => setState(() {
                    _session = 'All';
                    _category = 'All';
                  }),
                  icon: const Icon(Icons.refresh_rounded, size: 16),
                  label: const Text('Reset'),
                  style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white),
                ),
              ],
            ),
            const SizedBox(height: 14),
            for (final d in filtered)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Builder(
                  builder: (_) {
                    final meta = d['metadata'] is Map ? Map<String, dynamic>.from(d['metadata'] as Map) : const <String, dynamic>{};
                    final fmt = (meta['format'] ?? 'PDF').toString();
                    final url = (d['document_url'] ?? '/api/v1/public/documents/${d['slug']}.pdf').toString();
                    return Builder(
                      builder: (context) {
                        final maxW = WebsiteAvailableWidth.of(context);
                        final btn = OutlinedButton.icon(
                          onPressed: () => openWebsiteDocumentUrl(context, url),
                          icon: const Icon(Icons.download_rounded, size: 15),
                          label: Text('Download ($fmt)'),
                        );
                        return Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                          child: maxW >= 540
                              ? Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
                                      decoration: BoxDecoration(color: fmt == 'DOC' ? const Color(0xFFDBEAFE) : const Color(0xFFFEE2E2), borderRadius: BorderRadius.circular(6)),
                                      child: Text(fmt, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: fmt == 'DOC' ? WebsiteColors.primaryBlue : const Color(0xFFDC2626))),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text((d['title'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                          Text((d['summary'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    btn,
                                  ],
                                )
                              : Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text((d['title'] ?? '').toString(), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                    const SizedBox(height: 3),
                                    Text((d['summary'] ?? '').toString(), style: const TextStyle(fontSize: 12, color: WebsiteColors.textMuted)),
                                    const SizedBox(height: 8),
                                    btn,
                                  ],
                                ),
                        );
                      },
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 7. Admissions FAQs (`/admissions/faqs`)
class InstituteFaqsScreen extends ConsumerStatefulWidget {
  const InstituteFaqsScreen({super.key});

  @override
  ConsumerState<InstituteFaqsScreen> createState() => _InstituteFaqsScreenState();
}

class _InstituteFaqsScreenState extends ConsumerState<InstituteFaqsScreen> {
  String _search = '';
  String _cat = 'All';
  int _page = 1;
  static const _pageSize = 8;

  @override
  Widget build(BuildContext context) {
    final faqs = ref.watch(instituteContentProvider('faq')).valueOrNull ?? const [];
    final counts = <String, int>{};
    for (final f in faqs) {
      final c = (f['category'] ?? 'General').toString();
      counts[c] = (counts[c] ?? 0) + 1;
    }
    final categories = <String>['All', ...counts.keys];
    final filtered = faqs.where((f) {
      final catOk = _cat == 'All' || (f['category'] ?? '').toString() == _cat;
      final q = _search.trim().toLowerCase();
      final qOk = q.isEmpty || (f['title'] ?? '').toString().toLowerCase().contains(q) || (f['summary'] ?? f['body_md'] ?? '').toString().toLowerCase().contains(q);
      return catOk && qOk;
    }).toList();
    final totalPages = (filtered.length / _pageSize).ceil().clamp(1, 99);
    final safePage = _page.clamp(1, totalPages);
    final startIdx = (safePage - 1) * _pageSize;
    final visible = filtered.skip(startIdx).take(_pageSize).toList();

    return InstituteSubpageFrame(
      slug: 'admissions/faqs',
      fallbackTitle: 'Admissions FAQs',
      fallbackSubtitle: 'Find answers to commonly asked questions about admissions.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('FAQs'),
      ],
      sidebarGroupLabel: 'Admissions',
      child: _AdmCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text('Frequently Asked Questions (Admissions)', style: TextStyle(fontSize: 21, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
            const SizedBox(height: 12),
            TextField(
              decoration: InputDecoration(
                hintText: 'Search questions...',
                prefixIcon: const Icon(Icons.search_rounded),
                filled: true,
                fillColor: WebsiteColors.pageBg,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(11), borderSide: const BorderSide(color: WebsiteColors.border)),
              ),
              onChanged: (v) => setState(() {
                _search = v;
                _page = 1;
              }),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final c in categories)
                  ChoiceChip(
                    label: Text(c == 'All' ? 'All (${faqs.length})' : '$c (${counts[c] ?? 0})'),
                    selected: _cat == c,
                    onSelected: (_) => setState(() {
                      _cat = c;
                      _page = 1;
                    }),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            for (final f in visible)
              Container(
                key: ValueKey('faq_${f['id'] ?? f['title']}'),
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                child: ExpansionTile(
                  key: ValueKey('faq_tile_${f['id'] ?? f['title']}'),
                  title: WebsiteFormattedText(
                    text: (f['title'] ?? '').toString(),
                    baseStyle: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WebsiteColors.navyDark),
                  ),
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                      child: Align(
                        alignment: Alignment.centerLeft,
                        child: WebsiteFormattedText(
                          text: (f['body_md'] ?? f['summary'] ?? '').toString(),
                          baseStyle: const TextStyle(fontSize: 13.5, color: WebsiteColors.textMuted, height: 1.55),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            if (filtered.length > _pageSize) ...[
              const SizedBox(height: 10),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  Text('Showing ${startIdx + 1} – ${startIdx + visible.length} of ${filtered.length} questions', style: const TextStyle(fontSize: 12.5, color: WebsiteColors.textMuted)),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: safePage > 1 ? () => setState(() => _page = safePage - 1) : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      for (int p = 1; p <= totalPages; p++)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 2),
                          child: SizedBox(
                            width: 32,
                            height: 32,
                            child: TextButton(
                              onPressed: () => setState(() => _page = p),
                              style: TextButton.styleFrom(
                                padding: EdgeInsets.zero,
                                minimumSize: const Size(32, 32),
                                backgroundColor: p == safePage ? WebsiteColors.primaryBlue : WebsiteColors.pageBg,
                                foregroundColor: p == safePage ? Colors.white : WebsiteColors.navyDark,
                                side: BorderSide(color: p == safePage ? WebsiteColors.primaryBlue : WebsiteColors.border),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                              ),
                              child: Text('$p', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                            ),
                          ),
                        ),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: safePage < totalPages ? () => setState(() => _page = safePage + 1) : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// 8. Contact Admissions (`/admissions/contact`)
class InstituteAdmissionsContactScreen extends ConsumerStatefulWidget {
  const InstituteAdmissionsContactScreen({super.key});

  @override
  ConsumerState<InstituteAdmissionsContactScreen> createState() => _InstituteAdmissionsContactScreenState();
}

class _InstituteAdmissionsContactScreenState extends ConsumerState<InstituteAdmissionsContactScreen> {
  final _nameCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _childCtrl = TextEditingController();
  String _classSel = 'Class I';
  String _sessionSel = '2026 – 2027';
  final _msgCtrl = TextEditingController();
  bool _sending = false;
  String? _status;

  @override
  void dispose() {
    for (final c in [_nameCtrl, _phoneCtrl, _emailCtrl, _childCtrl, _msgCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_nameCtrl.text.trim().isEmpty || _phoneCtrl.text.trim().isEmpty) {
      setState(() => _status = 'Please enter parent name and mobile number.');
      return;
    }
    setState(() {
      _sending = true;
      _status = null;
    });
    try {
      final host = TenantDomainService.instance.activeHost;
      await ApiService().post(
        '/v1/public/forms/admission-enquiry${host.isNotEmpty ? '?host=$host' : ''}/submit',
        {
          'parent_name': _nameCtrl.text.trim(),
          'phone': _phoneCtrl.text.trim(),
          'email': _emailCtrl.text.trim(),
          'child_name': _childCtrl.text.trim(),
          'grade_applying': _classSel,
          'session': _sessionSel,
          'message': _msgCtrl.text.trim(),
        },
      );
      if (mounted) {
        for (final c in [_nameCtrl, _phoneCtrl, _emailCtrl, _childCtrl, _msgCtrl]) {
          c.clear();
        }
        setState(() => _status = 'Enquiry submitted! Our admissions team will reach out within 1 working day.');
      }
    } catch (e) {
      if (mounted) setState(() => _status = 'Unable to submit enquiry right now. Please check your connection and try again.');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final contact = ref.watch(instituteContactProvider).valueOrNull ?? const {};
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull;
    final instName = (contact['institute_name'] ?? bundle?.displayBrandName ?? 'Institute Campus').toString();
    final admPhone = (contact['admissions_phone'] ?? contact['phone'] ?? bundle?.institute.phone ?? '').toString();
    final admEmail = (contact['admissions_email'] ?? contact['email'] ?? bundle?.institute.email ?? '').toString();
    final admAddr = (contact['address'] ?? bundle?.institute.address ?? '').toString();
    final screenWidth = MediaQuery.sizeOf(context).width;

    final leftInfo = _AdmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('Contact the Admissions Office', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: WebsiteColors.navyDark)),
          const SizedBox(height: 6),
          const Text('We are here to assist you with admission enquiries, application guidance, documentation and related information.', style: TextStyle(fontSize: 13, color: WebsiteColors.textMuted)),
          const SizedBox(height: 14),
          WebsiteResponsiveGrid(
            itemCount: 4,
            desktopCols: 2,
            tabletCols: 2,
            mobileCols: 1,
            desktopBreakpoint: 460,
            tabletBreakpoint: 360,
            spacing: 10,
            runSpacing: 10,
            itemBuilder: (_, idx) {
              final tiles = [
                (Icons.phone_rounded, 'Phone', admPhone.isNotEmpty ? admPhone : 'Contact campus desk', 'Monday – Saturday, 9:00 AM – 5:00 PM'),
                (Icons.mail_rounded, 'Email', admEmail.isNotEmpty ? admEmail : 'admissions@institute.edu', 'We usually respond within one working day'),
                (Icons.location_on_rounded, 'Visit the Admissions Office', instName, admAddr),
                (Icons.schedule_rounded, 'Office Hours', _formatWorkingHours(contact['working_hours']), 'Sunday: Closed'),
              ];
              final t = tiles[idx];
              return _contactMiniTile(t.$1, t.$2, t.$3, helper: t.$4);
            },
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: const Color(0xFFF8FAFC), borderRadius: BorderRadius.circular(12), border: Border.all(color: WebsiteColors.border)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.location_on_outlined, size: 18, color: WebsiteColors.primaryBlue),
                    SizedBox(width: 6),
                    Text('Find Us on Map', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      flex: 5,
                      child: SizedBox(
                        height: 132,
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(10),
                          child: DecoratedBox(
                            decoration: BoxDecoration(border: Border.all(color: WebsiteColors.border)),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                CustomPaint(painter: _AdmStreetMapPainter()),
                                Center(
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                    decoration: BoxDecoration(
                                      color: Colors.white.withValues(alpha: 0.94),
                                      borderRadius: BorderRadius.circular(8),
                                      boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 5)],
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.location_pin, size: 20, color: Color(0xFFDC2626)),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(instName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 4,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => openWebsiteDocumentUrl(context, 'https://maps.google.com/?q=${Uri.encodeComponent(admAddr.isNotEmpty ? admAddr : instName)}'),
                            icon: const Icon(Icons.directions_rounded, size: 15),
                            label: const Text('Get Directions', style: TextStyle(fontSize: 12)),
                          ),
                          const SizedBox(height: 10),
                          const Text('Address', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                          Text(admAddr.isNotEmpty ? admAddr : instName, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    final formBox = _AdmCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.mail_outline_rounded, color: WebsiteColors.primaryBlue, size: 20),
              SizedBox(width: 8),
              Expanded(child: Text('Send an Enquiry', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
            ],
          ),
          const SizedBox(height: 4),
          const Text('Have a question or need assistance? Fill in the form below, and our Admissions Team will get back to you soon.', style: TextStyle(fontSize: 12.2, color: WebsiteColors.textMuted)),
          const SizedBox(height: 14),
          WebsiteFormPair(
            left: WebsiteLabeledField(
              label: "Parent's Name",
              required: true,
              child: TextField(controller: _nameCtrl, decoration: const InputDecoration(hintText: 'Enter your name')),
            ),
            right: WebsiteLabeledField(
              label: 'Phone Number',
              required: true,
              child: TextField(controller: _phoneCtrl, decoration: const InputDecoration(hintText: 'Enter 10-digit mobile number')),
            ),
          ),
          const SizedBox(height: 12),
          WebsiteFormPair(
            left: WebsiteLabeledField(
              label: 'Email Address',
              required: true,
              child: TextField(controller: _emailCtrl, decoration: const InputDecoration(hintText: 'Enter your email')),
            ),
            right: WebsiteLabeledField(
              label: "Child's Name",
              child: TextField(controller: _childCtrl, decoration: const InputDecoration(hintText: "Enter child's name")),
            ),
          ),
          const SizedBox(height: 12),
          WebsiteFormPair(
            left: WebsiteLabeledField(
              label: 'Class Seeking Admission',
              required: true,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _classSel,
                items: const ['Nursery', 'LKG', 'UKG', 'Class I', 'Class V', 'Class VI', 'Class IX', 'Class XI'].map((g) => DropdownMenuItem(value: g, child: Text(g))).toList(),
                onChanged: (v) => setState(() => _classSel = v ?? 'Class I'),
              ),
            ),
            right: WebsiteLabeledField(
              label: 'Academic Session',
              required: true,
              child: DropdownButtonFormField<String>(
                isExpanded: true,
                initialValue: _sessionSel,
                items: const ['2025 – 2026', '2026 – 2027'].map((s) => DropdownMenuItem(value: s, child: Text(s))).toList(),
                onChanged: (v) => setState(() => _sessionSel = v ?? '2026 – 2027'),
              ),
            ),
          ),
          const SizedBox(height: 12),
          WebsiteLabeledField(
            label: 'Your Query',
            required: true,
            child: TextField(controller: _msgCtrl, maxLines: 3, decoration: const InputDecoration(hintText: 'Type your question or message here...')),
          ),
          const SizedBox(height: 14),
          if (_status != null)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(_status!, style: const TextStyle(color: WebsiteColors.emerald, fontWeight: FontWeight.w700)),
            ),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: _sending ? null : _submit,
              icon: const Icon(Icons.send_rounded, size: 16),
              label: Text(_sending ? 'Submitting...' : 'Submit Enquiry'),
              style: ElevatedButton.styleFrom(backgroundColor: WebsiteColors.primaryBlue, foregroundColor: Colors.white, padding: const EdgeInsets.symmetric(vertical: 15)),
            ),
          ),
        ],
      ),
    );

    return InstituteSubpageFrame(
      slug: 'admissions/contact',
      fallbackTitle: 'Contact Admissions',
      fallbackSubtitle: 'Get in touch with our Admissions Team for inquiries, guidance and support.',
      breadcrumbs: const [
        WebsiteBreadcrumbItem('Home', '/'),
        WebsiteBreadcrumbItem('Admissions', '/admissions'),
        WebsiteBreadcrumbItem('Contact Admissions'),
      ],
      sidebarGroupLabel: 'Admissions',
      showRightRail: false,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (screenWidth >= 980)
            Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(flex: 5, child: leftInfo), const SizedBox(width: 18), Expanded(flex: 5, child: formBox)])
          else ...[
            leftInfo,
            const SizedBox(height: 16),
            formBox,
          ],
          const SizedBox(height: 16),
          _AdmCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Icon(Icons.groups_rounded, color: WebsiteColors.primaryBlue, size: 19),
                    SizedBox(width: 8),
                    Expanded(child: Text('Other Ways to Connect', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark))),
                  ],
                ),
                const SizedBox(height: 12),
                WebsiteResponsiveGrid(
                  itemCount: 3,
                  desktopCols: 3,
                  tabletCols: 2,
                  mobileCols: 1,
                  desktopBreakpoint: 600,
                  tabletBreakpoint: 380,
                  spacing: 12,
                  runSpacing: 10,
                  itemBuilder: (_, idx) {
                    final ways = [
                      (Icons.event_available_rounded, WebsiteColors.primaryBlue, 'Book a School Visit', 'Schedule a campus tour', () => context.go('/contact')),
                      (Icons.chat_rounded, WebsiteColors.emerald, 'Chat on WhatsApp', 'Get quick answers', () => context.go('/admissions/faqs')),
                      (Icons.description_outlined, const Color(0xFF2563EB), 'Request a Prospectus', 'Download admission pack', () => openWebsiteDocumentUrl(context, '/api/v1/public/documents/admission-prospectus.pdf')),
                    ];
                    final w = ways[idx];
                    return InkWell(
                      onTap: w.$5,
                      borderRadius: BorderRadius.circular(11),
                      child: Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
                        child: Row(
                          children: [
                            CircleAvatar(radius: 17, backgroundColor: w.$2.withValues(alpha: 0.12), child: Icon(w.$1, color: w.$2, size: 18)),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(w.$3, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                                  Text(w.$4, style: const TextStyle(fontSize: 11.5, color: WebsiteColors.textMuted)),
                                ],
                              ),
                            ),
                            const Icon(Icons.chevron_right_rounded, size: 18, color: WebsiteColors.textMuted),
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
      ),
    );
  }

  String _formatWorkingHours(dynamic raw) {
    if (raw is List && raw.isNotEmpty) {
      return raw
          .whereType<Map>()
          .where((m) => m['is_closed'] != true)
          .map((m) => '${m['day'] ?? ''}: ${m['hours'] ?? ''}')
          .join('\n');
    }
    if (raw is Map && raw.isNotEmpty) {
      return raw.entries.map((e) => '${e.key}: ${e.value}').join('\n');
    }
    final s = (raw ?? '').toString().trim();
    return s.isNotEmpty ? s : 'Mon – Sat: 9:00 AM – 5:00 PM';
  }

  Widget _contactMiniTile(IconData icon, String title, String value, {String? helper}) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: WebsiteColors.pageBg, borderRadius: BorderRadius.circular(11), border: Border.all(color: WebsiteColors.border)),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(color: WebsiteColors.softBlueBg, borderRadius: BorderRadius.circular(8)),
            child: Icon(icon, size: 17, color: WebsiteColors.primaryBlue),
          ),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: WebsiteColors.navyDark)),
                const SizedBox(height: 2),
                Text(value, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: WebsiteColors.textDark)),
                if (helper != null && helper.trim().isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(helper, style: const TextStyle(fontSize: 10.5, color: WebsiteColors.textMuted)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _AdmStreetMapPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width, size.height), Paint()..color = const Color(0xFFF3F6F1));
    final parkPaint = Paint()..color = const Color(0xFFDDF3D5);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.08, size.height * 0.14, size.width * 0.28, size.height * 0.28), const Radius.circular(8)), parkPaint);
    canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromLTWH(size.width * 0.62, size.height * 0.56, size.width * 0.26, size.height * 0.26), const Radius.circular(8)), parkPaint);

    final roadPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(0, size.height * 0.5), Offset(size.width, size.height * 0.44), roadPaint);
    canvas.drawLine(Offset(size.width * 0.36, 0), Offset(size.width * 0.42, size.height), roadPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

/// Router dispatcher for `/admissions/*` matching `app_router.dart`.
class InstituteAdmissionsScreen extends StatelessWidget {
  final String subPage;
  const InstituteAdmissionsScreen({super.key, this.subPage = 'overview'});

  @override
  Widget build(BuildContext context) {
    switch (subPage) {
      case 'process':
        return const InstituteAdmissionProcessScreen();
      case 'eligibility':
        return const InstituteEligibilityScreen();
      case 'fees':
        return const InstituteFeesScreen();
      case 'important-dates':
        return const InstituteImportantDatesScreen();
      case 'downloads':
        return const InstituteDownloadsScreen();
      case 'faqs':
        return const InstituteFaqsScreen();
      case 'contact':
        return const InstituteAdmissionsContactScreen();
      default:
        return const InstituteAdmissionsOverviewScreen();
    }
  }
}
