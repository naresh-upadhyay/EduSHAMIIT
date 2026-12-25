import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';
import 'settings_tab_panels.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// Settings 5 — Result & Publication Rules, Report Card Content & Visibility Matrix
class RaResultPublicationSettingsPanel extends ConsumerStatefulWidget {
  const RaResultPublicationSettingsPanel({super.key});
  @override
  ConsumerState<RaResultPublicationSettingsPanel> createState() => _RaResultPublicationSettingsPanelState();
}

class _RaResultPublicationSettingsPanelState extends ConsumerState<RaResultPublicationSettingsPanel> {
  Map<String, dynamic> _map = {};
  bool _init = false;

  static const _defaults = <String, dynamic>{
    'percentage_precision': 2,
    'absent_handling': 'TREAT_AS_ZERO',
    'include_grace_in_aggregate': true,
    'generate_class_rank': true,
    'allow_scheduled_publication': true,
    'allow_partial_publication': true,
    'publish_only_approved': true,
    'require_lock_before_publish': true,
    'create_result_version': true,
    'enable_revision_after_publish': true,
    'maintain_version_history': true,
    'notify_students': true,
    'notify_parents': true,
    'show_class_rank': true,
    'default_template_name': 'Standard Institute Report Card',
    'rc_show_marks': true,
    'rc_show_grades': true,
    'rc_show_percentage': true,
    'rc_show_gpa': true,
    'rc_show_rank': true,
    'rc_show_attendance': true,
    'rc_show_remarks': true,
    'rc_show_qr': true,
    'rc_show_signature': true,
  };

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final opts = st.filterOptions;
    if (!_init) {
      final server = opts.settings['result_publication'] is Map ? Map<String, dynamic>.from(opts.settings['result_publication'] as Map) : <String, dynamic>{};
      _map = {..._defaults, ...server};
      _init = true;
    }

    final templates = st.reportTemplates.map((e) => '${e['template_name']}').toList();
    final defTpl = (_map['default_template_name'] ?? 'Standard Institute Report Card').toString();
    final tplItems = raSafeItems(templates.isNotEmpty ? templates : ['Standard Institute Report Card', 'CBSE Term Progress Card'], defTpl);
    final absHand = (_map['absent_handling'] ?? 'TREAT_AS_ZERO').toString();
    final roleVis = _map['role_visibility'] is Map
        ? Map<String, dynamic>.from(_map['role_visibility'] as Map)
        : <String, dynamic>{
            'STUDENT': {'summary': true, 'details': true, 'pdf': true, 'rank': true},
            'PARENT': {'summary': true, 'details': true, 'pdf': true, 'rank': true},
            'TEACHER': {'summary': true, 'details': true, 'pdf': true, 'rank': true},
          };

    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('Result Calculation, Report Card Content & Publication Control', style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700)),
              ElevatedButton.icon(
                onPressed: () {
                  _map['role_visibility'] = roleVis;
                  saveSettingsMap(context, ref, 'result_publication', _map);
                },
                icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                label: const Text('Save Changes', style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 6,
          rightFlex: 6,
          left: Column(
            children: [
              RaSectionCard(
                title: 'Calculation & Report Card Content',
                icon: Icons.menu_book_rounded,
                iconColor: RaPalette.primary,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AppSearchableDropdown<String>(
                      label: 'Absent Handling Policy',
                      value: absHand,
                      items: raSafeItems(['TREAT_AS_ZERO', 'EXCLUDE_EXEMPTED', 'MARK_ABSENT'], absHand),
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _map['absent_handling'] = v),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextFormField(
                            initialValue: '${_map['percentage_precision'] ?? 2}',
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(labelText: 'Decimal Precision', border: OutlineInputBorder(), isDense: true),
                            onChanged: (v) => _map['percentage_precision'] = int.tryParse(v) ?? 2,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Default Report Card Template',
                      value: defTpl,
                      items: tplItems,
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _map['default_template_name'] = v),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 12,
                      runSpacing: 4,
                      children: [
                        _chk('Subject Marks', 'rc_show_marks'),
                        _chk('Grades / GP', 'rc_show_grades'),
                        _chk('Percentage', 'rc_show_percentage'),
                        _chk('GPA / CGPA', 'rc_show_gpa'),
                        _chk('Class Rank', 'rc_show_rank'),
                        _chk('Attendance', 'rc_show_attendance'),
                        _chk('Teacher Remarks', 'rc_show_remarks'),
                        _chk('QR Verification', 'rc_show_qr'),
                        _chk('Principal Signature', 'rc_show_signature'),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title: 'Role Portal Result Visibility Matrix',
                icon: Icons.visibility_outlined,
                child: RaStyledTable(
                  isEmpty: false,
                  child: ResizableDataTable(
                    headingRowHeight: 38,
                    dataRowMinHeight: 40,
                    columns: const [
                      DataColumn(label: Text('Role')),
                      DataColumn(label: Text('Summary')),
                      DataColumn(label: Text('Subject Marks')),
                      DataColumn(label: Text('PDF Card')),
                      DataColumn(label: Text('Class Rank')),
                    ],
                    rows: ['STUDENT', 'PARENT', 'TEACHER'].map((role) {
                      final r = Map<String, dynamic>.from(roleVis[role] is Map ? roleVis[role] as Map : {'summary': true, 'details': true, 'pdf': true, 'rank': true});
                      return DataRow(cells: [
                        DataCell(Text(role, style: const TextStyle(fontWeight: FontWeight.w700))),
                        DataCell(Checkbox(value: r['summary'] == true, onChanged: (v) => setState(() => roleVis[role] = {...r, 'summary': v ?? false}))),
                        DataCell(Checkbox(value: r['details'] == true, onChanged: (v) => setState(() => roleVis[role] = {...r, 'details': v ?? false}))),
                        DataCell(Checkbox(value: r['pdf'] == true, onChanged: (v) => setState(() => roleVis[role] = {...r, 'pdf': v ?? false}))),
                        DataCell(Checkbox(value: r['rank'] == true, onChanged: (v) => setState(() => roleVis[role] = {...r, 'rank': v ?? false}))),
                      ]);
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
          right: Column(
            children: [
              RaPolicyToggleGrid(
                title: 'Publication & Revision Policies',
                icon: Icons.publish_rounded,
                map: _map,
                labels: const {
                  'allow_scheduled_publication': 'Allow scheduled result publication',
                  'allow_partial_publication': 'Allow partial class / section publication',
                  'publish_only_approved': 'Publish only moderated & approved results',
                  'require_lock_before_publish': 'Require gradebook lock before publication',
                  'create_result_version': 'Create immutable result version on publish (v1, v2...)',
                  'enable_revision_after_publish': 'Enable controlled post-publication revisions',
                  'maintain_version_history': 'Maintain complete version audit history',
                  'notify_students': 'Notify students immediately on publish',
                  'notify_parents': 'Notify parents immediately on publish',
                  'generate_class_rank': 'Compute & attach class rank during calculation',
                },
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 12),
              const RaWorkflowStepsCard(
                title: 'Publication Lifecycle Workflow',
                steps: ['Calculate & Verify', 'Freeze Gradebook', 'Final Approval', 'Batch Publication', 'Immutable Version Lock'],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _chk(String label, String key) {
    return SizedBox(
      width: 175,
      child: CheckboxListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: Text(label, style: const TextStyle(fontSize: 12)),
        value: _map[key] == true,
        onChanged: (v) => setState(() => _map[key] = v ?? false),
      ),
    );
  }
}

/// Settings 6 — Moderation & Approval Thresholds, SLA & Workflow
class RaModerationSettingsPanel extends ConsumerStatefulWidget {
  const RaModerationSettingsPanel({super.key});
  @override
  ConsumerState<RaModerationSettingsPanel> createState() => _RaModerationSettingsPanelState();
}

class _RaModerationSettingsPanelState extends ConsumerState<RaModerationSettingsPanel> {
  Map<String, dynamic> _map = {};
  bool _init = false;

  @override
  Widget build(BuildContext context) {
    final opts = ref.watch(resultsAssessmentProvider).filterOptions;
    if (!_init) {
      final server = opts.settings['moderation'] is Map ? Map<String, dynamic>.from(opts.settings['moderation'] as Map) : <String, dynamic>{};
      _map = {
        'auto_moderation_threshold_pct': 5,
        'approval_sla_hours': 48,
        'correction_time_limit_hours': 24,
        'mandatory_moderation_when': 'ALWAYS',
        'prevent_self_approval': true,
        'enforce_multi_level': true,
        'block_publication_until_approved': true,
        'require_stage_remarks': true,
        'allow_return_correction': true,
        'lock_after_approval': true,
        'maintain_audit_trail': true,
        ...server,
      };
      _init = true;
    }

    final when = (_map['mandatory_moderation_when'] ?? 'ALWAYS').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaSectionCard(
          title: 'Moderation Variance Thresholds & SLA Rules',
          icon: Icons.verified_user_rounded,
          trailing: ElevatedButton.icon(
            onPressed: () => saveSettingsMap(context, ref, 'moderation', _map),
            icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
            label: const Text('Save Changes', style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 260,
                child: AppSearchableDropdown<String>(
                  label: 'Trigger Rule',
                  value: when,
                  items: raSafeItems(['ALWAYS', 'SUMMATIVE_ONLY', 'HIGH_VARIANCE', 'ABOVE_FAIL_THRESHOLD'], when),
                  itemLabel: (v) => v,
                  onChanged: (v) => setState(() => _map['mandatory_moderation_when'] = v),
                ),
              ),
              SizedBox(
                width: 200,
                child: TextFormField(
                  initialValue: '${_map['auto_moderation_threshold_pct'] ?? 5}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Variance Threshold (%)', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _map['auto_moderation_threshold_pct'] = double.tryParse(v) ?? 5,
                ),
              ),
              SizedBox(
                width: 200,
                child: TextFormField(
                  initialValue: '${_map['approval_sla_hours'] ?? 48}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Approval SLA (Hours)', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _map['approval_sla_hours'] = int.tryParse(v) ?? 48,
                ),
              ),
              SizedBox(
                width: 220,
                child: TextFormField(
                  initialValue: '${_map['correction_time_limit_hours'] ?? 24}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Correction Window (Hours)', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _map['correction_time_limit_hours'] = int.tryParse(v) ?? 24,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const RaWorkflowStepsCard(
          title: 'Multi-Stage Maker-Checker Approval Workflow',
          steps: ['Teacher Evaluates & Submits', 'HOD / Coordinator Reviews', 'Principal / Controller Approves', 'Locked for Result Publication'],
        ),
        const SizedBox(height: 12),
        RaPolicyToggleGrid(
          title: 'Moderation Governance Switches',
          icon: Icons.gavel_rounded,
          map: _map,
          labels: const {
            'enable_auto_moderation': 'Enable automated class average / variance anomaly flags',
            'enforce_multi_level': 'Enforce multi-level approval chain before finalization',
            'prevent_self_approval': 'Prevent evaluators from approving their own marks (Maker-Checker)',
            'require_stage_remarks': 'Require mandatory reviewer remarks on Return or Reject',
            'block_publication_until_approved': 'Block result publication until all approvals pass',
            'allow_return_correction': 'Allow returning assessments to evaluator for correction',
            'lock_after_approval': 'Automatically lock marks once approved',
            'maintain_audit_trail': 'Record complete moderation history in Audit Explorer',
          },
          onChanged: () => setState(() {}),
        ),
      ],
    );
  }
}

/// Settings 7 — Revaluation & Appeal Fees, Eligibility Window & Rules
class RaRevaluationSettingsPanel extends ConsumerStatefulWidget {
  const RaRevaluationSettingsPanel({super.key});
  @override
  ConsumerState<RaRevaluationSettingsPanel> createState() => _RaRevaluationSettingsPanelState();
}

class _RaRevaluationSettingsPanelState extends ConsumerState<RaRevaluationSettingsPanel> {
  Map<String, dynamic> _map = {};
  bool _init = false;

  @override
  Widget build(BuildContext context) {
    final opts = ref.watch(resultsAssessmentProvider).filterOptions;
    if (!_init) {
      final server = opts.settings['revaluation'] is Map ? Map<String, dynamic>.from(opts.settings['revaluation'] as Map) : <String, dynamic>{};
      _map = {
        'revaluation_fee': 500,
        'rechecking_fee': 250,
        'appeal_fee': 300,
        'sla_working_days': 7,
        'window_start_days': 1,
        'window_end_days': 15,
        'max_subjects': 4,
        'max_requests_per_subject': 1,
        'max_marks_change_pct': 20,
        'eligible_for': 'ALL_PUBLISHED',
        'revaluation_method': 'BLIND_RECHECK',
        'enable_revaluation': true,
        'enable_appeal': true,
        'require_reason': true,
        'enable_fee_for_requests': true,
        'allow_fee_waiver': true,
        'require_hod_review': true,
        'require_principal_approval': true,
        'create_result_revision': true,
        'refund_on_marks_increase': true,
        ...server,
      };
      _init = true;
    }

    final eligibleFor = (_map['eligible_for'] ?? 'ALL_PUBLISHED').toString();
    final revalMethod = (_map['revaluation_method'] ?? 'BLIND_RECHECK').toString();
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text('Revaluation, Rechecking & Appeal Configuration', style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700)),
              ElevatedButton.icon(
                onPressed: () => saveSettingsMap(context, ref, 'revaluation', _map),
                icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                label: const Text('Save Changes', style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 6,
          rightFlex: 6,
          left: Column(
            children: [
              RaSectionCard(
                title: 'Fees & Fee Management Integration',
                icon: Icons.payments_outlined,
                iconColor: RaPalette.emerald,
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  children: [
                    _numField('Revaluation Fee (INR)', 'revaluation_fee'),
                    _numField('Rechecking Fee (INR)', 'rechecking_fee'),
                    _numField('Formal Appeal Fee (INR)', 'appeal_fee'),
                    _numField('Max Marks Delta %', 'max_marks_change_pct'),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              RaSectionCard(
                title: 'Eligibility Windows & Limits',
                icon: Icons.date_range_rounded,
                iconColor: RaPalette.primary,
                child: Column(
                  children: [
                    AppSearchableDropdown<String>(
                      label: 'Eligible Students',
                      value: eligibleFor,
                      items: raSafeItems(['ALL_PUBLISHED', 'FAILED_ONLY', 'BELOW_DISTINCTION'], eligibleFor),
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _map['eligible_for'] = v),
                    ),
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Revaluation Method',
                      value: revalMethod,
                      items: raSafeItems(['BLIND_RECHECK', 'SECOND_EXAMINER', 'ORIGINAL_EXAMINER'], revalMethod),
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _map['revaluation_method'] = v),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        _numField('Opens After (Days)', 'window_start_days', width: 155),
                        _numField('Closes After (Days)', 'window_end_days', width: 155),
                        _numField('SLA (Working Days)', 'sla_working_days', width: 155),
                        _numField('Max Subjects', 'max_subjects', width: 135),
                        _numField('Max Req / Subject', 'max_requests_per_subject', width: 155),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          right: Column(
            children: [
              RaPolicyToggleGrid(
                title: 'Decision, Fee Invoice & Revision Policies',
                icon: Icons.sync_problem_rounded,
                map: _map,
                labels: const {
                  'enable_revaluation': 'Enable student/parent revaluation requests',
                  'enable_appeal': 'Enable formal result appeals',
                  'require_reason': 'Require written reason & evidence option',
                  'enable_fee_for_requests': 'Auto-create Fee Invoice when request fee > 0',
                  'allow_fee_waiver': 'Allow admin/principal fee waiver override',
                  'require_hod_review': 'Require HOD / Coordinator first review',
                  'require_principal_approval': 'Require Principal final approval',
                  'create_result_revision': 'Generate new result revision (v2) upon approval',
                  'refund_on_marks_increase': 'Trigger refund / waiver when revised marks increase',
                },
                onChanged: () => setState(() {}),
              ),
              const SizedBox(height: 12),
              const RaWorkflowStepsCard(
                title: 'Revaluation & Revision Chain',
                steps: ['Student Request', 'Fee Payment Check', 'HOD / Examiner Recheck', 'Decision & Marks Update', 'New Result Version Published'],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _numField(String label, String key, {double width = 185}) {
    return SizedBox(
      width: width,
      child: TextFormField(
        initialValue: '${_map[key] ?? 0}',
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        onChanged: (v) => _map[key] = double.tryParse(v) ?? 0,
      ),
    );
  }
}

/// Settings 8 — Remedial & Improvement Programs + Cohort Management
class RaRemedialSettingsPanel extends ConsumerStatefulWidget {
  const RaRemedialSettingsPanel({super.key});
  @override
  ConsumerState<RaRemedialSettingsPanel> createState() => _RaRemedialSettingsPanelState();
}

class _RaRemedialSettingsPanelState extends ConsumerState<RaRemedialSettingsPanel> {
  Map<String, dynamic> _cfg = {};
  bool _init = false;
  String _progSortBy = 'title';
  bool _progSortAsc = true;
  String _assignSortBy = 'student_name';
  bool _assignSortAsc = true;

  Future<void> _programDialog([Map<String, dynamic>? existing]) async {
    final opts = ref.read(resultsAssessmentProvider).filterOptions;
    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final purposeCtrl = TextEditingController(text: existing?['purpose']?.toString() ?? '');
    final durCtrl = TextEditingController(text: '${existing?['duration_weeks'] ?? 4}');
    final sessCtrl = TextEditingController(text: '${existing?['sessions_per_week'] ?? 2}');
    String pType = (existing?['program_type'] ?? 'REMEDIAL').toString();
    String delivery = (existing?['delivery_mode'] ?? 'In-Person / On-Campus').toString();
    String status = (existing?['status'] ?? 'Active').toString();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(existing == null ? 'Create Remedial / Improvement Program' : 'Edit Program — ${existing['title']}'),
          content: SizedBox(
            width: math.min(460, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: titleCtrl, decoration: const InputDecoration(labelText: 'Program Title *', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Program Type',
                          value: pType,
                          items: raSafeItems(opts.remedialTypes.isNotEmpty ? opts.remedialTypes.map((e) => e.code).toList() : ['REMEDIAL', 'IMPROVEMENT', 'ENRICHMENT'], pType),
                          itemLabel: (v) => v,
                          onChanged: (v) => setD(() => pType = v ?? pType),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdown<String>(
                          label: 'Status',
                          value: status,
                          items: SystemLookupService.instance.cachedLabels('AGREEMENT_STATUS', platformMode: false, fallback: const ['Active', 'Draft', 'Archived']),
                          itemLabel: (v) => v,
                          onChanged: (v) => setD(() => status = v ?? status),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: purposeCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Purpose / Intervention Goals', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: durCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Duration (Weeks)', border: OutlineInputBorder(), isDense: true))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: sessCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sessions / Week', border: OutlineInputBorder(), isDense: true))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Delivery Mode',
                    value: delivery,
                    items: raSafeItems(['In-Person / On-Campus', 'Hybrid', 'Online Live'], delivery),
                    itemLabel: (v) => v,
                    onChanged: (v) => setD(() => delivery = v ?? delivery),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                await RaApiService.instance.upsertRemedialProgram({
                  if (existing != null) 'id': existing['id'],
                  'program_type': pType,
                  'title': titleCtrl.text.trim(),
                  'purpose': purposeCtrl.text.trim(),
                  'duration_weeks': int.tryParse(durCtrl.text) ?? 4,
                  'sessions_per_week': int.tryParse(sessCtrl.text) ?? 2,
                  'delivery_mode': delivery,
                  'status': status,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(7);
              },
              child: const Text('Save Program'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _updateAssignmentDialog(Map<String, dynamic> a) async {
    final impCtrl = TextEditingController(text: '${a['improved_marks'] ?? ''}');
    final sessCtrl = TextEditingController(text: '${a['sessions_attended'] ?? 0}');
    final remCtrl = TextEditingController(text: '${a['remarks'] ?? ''}');
    String status = (a['status'] ?? 'ASSIGNED').toString();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text('Update Remedial Progress — ${a['student_name']}'),
          content: SizedBox(
            width: math.min(420, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Subject: ${a['subject_name']} • Original: ${a['original_marks'] ?? '-'} / ${a['max_marks'] ?? 100}', style: RaFonts.inter(fontSize: 12)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: impCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Improved Marks', border: OutlineInputBorder(), isDense: true))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: sessCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Sessions Attended', border: OutlineInputBorder(), isDense: true))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Cohort Status',
                    value: status,
                    items: raSafeItems(['IDENTIFIED', 'ASSIGNED', 'IN_PROGRESS', 'COMPLETED', 'APPROVED'], status),
                    itemLabel: (v) => v,
                    onChanged: (v) => setD(() => status = v ?? status),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: remCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Progress / Outcome Remarks', border: OutlineInputBorder(), isDense: true)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await RaApiService.instance.upsertRemedialAssignment({
                  'id': a['id'],
                  'improved_marks': double.tryParse(impCtrl.text),
                  'sessions_attended': int.tryParse(sessCtrl.text) ?? 0,
                  'status': status,
                  'remarks': remCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(7);
              },
              child: const Text('Update Progress'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final opts = st.filterOptions;
    if (!_init) {
      final server = opts.settings['remedial'] is Map ? Map<String, dynamic>.from(opts.settings['remedial'] as Map) : <String, dynamic>{};
      _cfg = {
        'at_risk_threshold_pct': 40,
        'improvement_eligibility_pct': 55,
        'max_attempts_per_subject': 2,
        'score_policy': 'BEST_OF_ATTEMPTS',
        'grade_recalculation_mode': 'AUTO_RECOMPUTE',
        'remedial_duration_weeks': 4,
        'sessions_per_week': 2,
        'session_duration_minutes': 45,
        'delivery_mode': 'In-Person / On-Campus',
        'auto_identify_after_finalization': true,
        'include_failed_subjects': true,
        'allow_manual_addition': true,
        'maintain_both_history': true,
        'require_hod_approval': true,
        ...server,
      };
      _init = true;
    }

    final rem = st.remedialData;
    final progs = (rem['programs'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final assigns = (rem['assignments'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final activeProgs = progs.where((p) => p['status'] == 'Active').length;
    final completedCohort = assigns.where((a) => a['status'] == 'COMPLETED' || a['status'] == 'APPROVED').length;
    final scorePolicy = (_cfg['score_policy'] ?? 'BEST_OF_ATTEMPTS').toString();
    final calcMode = (_cfg['grade_recalculation_mode'] ?? 'AUTO_RECOMPUTE').toString();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Remedial Programs', value: '${progs.length}', icon: Icons.school_outlined, color: RaPalette.primary),
          RaKpiItem(label: 'Active Programs', value: '$activeProgs', icon: Icons.check_circle_outline, color: RaPalette.emerald),
          RaKpiItem(label: 'At-Risk Cohort', value: '${assigns.length}', icon: Icons.groups_outlined, color: RaPalette.amber),
          RaKpiItem(label: 'Upgraded / Approved', value: '$completedCohort', icon: Icons.trending_up_rounded, color: RaPalette.purple),
          RaKpiItem(label: 'At-Risk Threshold', value: '< ${_cfg['at_risk_threshold_pct'] ?? 40}%', icon: Icons.track_changes_rounded, color: RaPalette.rose),
        ]),
        const SizedBox(height: 12),

        RaSectionCard(
          title: 'Remedial Eligibility, Score Replacement & Schedule Policy',
          icon: Icons.trending_up_rounded,
          trailing: ElevatedButton.icon(
            onPressed: () => saveSettingsMap(context, ref, 'remedial', _cfg),
            icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
            label: const Text('Save Changes', style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 12,
                runSpacing: 10,
                children: [
                  _num('At-Risk Threshold (%)', 'at_risk_threshold_pct'),
                  _num('Improvement Eligibility (%)', 'improvement_eligibility_pct'),
                  _num('Max Attempts / Subject', 'max_attempts_per_subject'),
                  _num('Duration (Weeks)', 'remedial_duration_weeks'),
                  _num('Sessions / Week', 'sessions_per_week'),
                  _num('Session Mins', 'session_duration_minutes'),
                  SizedBox(
                    width: 250,
                    child: AppSearchableDropdown<String>(
                      label: 'Score Policy',
                      value: scorePolicy,
                      items: raSafeItems(['BEST_OF_ATTEMPTS', 'LATEST_ATTEMPT', 'AVERAGE_BOTH'], scorePolicy),
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _cfg['score_policy'] = v),
                    ),
                  ),
                  SizedBox(
                    width: 250,
                    child: AppSearchableDropdown<String>(
                      label: 'Grade Mode',
                      value: calcMode,
                      items: raSafeItems(['AUTO_RECOMPUTE', 'HOD_MANUAL_APPROVAL', 'CAP_AT_PASS_GRADE'], calcMode),
                      itemLabel: (v) => v,
                      onChanged: (v) => setState(() => _cfg['grade_recalculation_mode'] = v),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Auto-identify at-risk students after result calculation'), value: _cfg['auto_identify_after_finalization'] == true, onChanged: (v) => setState(() => _cfg['auto_identify_after_finalization'] = v)),
              SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Include all failed subjects automatically'), value: _cfg['include_failed_subjects'] == true, onChanged: (v) => setState(() => _cfg['include_failed_subjects'] = v)),
              SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Preserve both original and improvement score history'), value: _cfg['maintain_both_history'] == true, onChanged: (v) => setState(() => _cfg['maintain_both_history'] = v)),
              SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Require HOD approval before upgrading final grade'), value: _cfg['require_hod_approval'] == true, onChanged: (v) => setState(() => _cfg['require_hod_approval'] = v)),
            ],
          ),
        ),
        const SizedBox(height: 12),

        const RaWorkflowStepsCard(
          title: 'Remedial & Improvement Intervention Loop',
          steps: ['Auto-Identify At-Risk', 'Assign Remedial Program', 'Track Attendance & Sessions', 'Conduct Improvement Test', 'HOD Approve & Update Grade'],
        ),
        const SizedBox(height: 12),

        RaSectionCard(
          title: 'Program Definitions (${progs.length}) & At-Risk Cohort (${assigns.length})',
          icon: Icons.groups_rounded,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () async {
                  final thresh = double.tryParse('${_cfg['at_risk_threshold_pct'] ?? 60}') ?? 60;
                  final res = await RaApiService.instance.autoIdentifyAtRisk(threshold: thresh);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Identified ${res['identified_count'] ?? 0} at-risk entries (< $thresh%).')));
                  }
                  await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(7);
                },
                icon: const Icon(Icons.auto_fix_high_rounded, size: 16),
                label: const Text('Auto-Identify At-Risk'),
              ),
              ElevatedButton.icon(
                onPressed: () => _programDialog(),
                icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                label: const Text('Add Program', style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RaStyledTable(
                isEmpty: progs.isEmpty,
                emptyMessage: 'No remedial programs created yet.',
                child: ResizableDataTable(
                  headingRowHeight: 38,
                  dataRowMinHeight: 42,
                  sortColumnIndex: raSortColumnIndex(
                    const ['title', 'program_type', 'duration_weeks', 'purpose', 'status', null],
                    _progSortBy,
                  ),
                  sortAscending: _progSortAsc,
                  columns: [
                    DataColumn(
                      label: const Text('Program Title'),
                      onSort: (_, asc) => setState(() {
                        _progSortBy = 'title';
                        _progSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Type'),
                      onSort: (_, asc) => setState(() {
                        _progSortBy = 'program_type';
                        _progSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Schedule'),
                      onSort: (_, asc) => setState(() {
                        _progSortBy = 'duration_weeks';
                        _progSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Purpose'),
                      onSort: (_, asc) => setState(() {
                        _progSortBy = 'purpose';
                        _progSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Status'),
                      onSort: (_, asc) => setState(() {
                        _progSortBy = 'status';
                        _progSortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: raSortedItems(progs, (p) => p[_progSortBy] ?? '', _progSortAsc).map((p) {
                    return DataRow(cells: [
                      DataCell(Text('${p['title']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                      DataCell(RaStatusChip('${p['program_type']}')),
                      DataCell(Text('${p['duration_weeks'] ?? 4}w • ${p['sessions_per_week'] ?? 2}/wk')),
                      DataCell(SizedBox(width: 210, child: Text('${p['purpose'] ?? ''}', overflow: TextOverflow.ellipsis))),
                      DataCell(RaStatusChip('${p['status']}')),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _programDialog(p)),
                            IconButton(
                              tooltip: 'Toggle Status',
                              icon: const Icon(Icons.toggle_on_outlined, size: 19),
                              onPressed: () async {
                                await RaApiService.instance.upsertRemedialProgram({
                                  'id': p['id'],
                                  'status': p['status'] == 'Active' ? 'Draft' : 'Active',
                                });
                                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(7);
                              },
                            ),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 17, color: RaPalette.rose),
                              onPressed: () async {
                                await RaApiService.instance.deleteRemedialProgram(p['id'].toString());
                                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(7);
                              },
                            ),
                          ],
                        ),
                      ),
                    ]);
                  }).toList(),
                ),
              ),
              if (assigns.isNotEmpty) ...[
                const Divider(height: 22),
                Text('Assigned At-Risk & Improvement Students (${assigns.length})', style: const TextStyle(fontWeight: FontWeight.w700)),
                const SizedBox(height: 8),
                RaLocalPaginatedView<Map<String, dynamic>>(
                  items: raSortedItems(assigns, (a) => a[_assignSortBy] ?? '', _assignSortAsc),
                  builder: (pageRows) => RaStyledTable(
                    isEmpty: pageRows.isEmpty,
                    child: ResizableDataTable(
                      sortColumnIndex: raSortColumnIndex(
                        const ['student_name', 'subject_name', 'sessions_attended', 'original_marks', 'status', null],
                        _assignSortBy,
                      ),
                      sortAscending: _assignSortAsc,
                      columns: [
                        DataColumn(
                          label: const Text('Student'),
                          onSort: (_, asc) => setState(() {
                            _assignSortBy = 'student_name';
                            _assignSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Subject'),
                          onSort: (_, asc) => setState(() {
                            _assignSortBy = 'subject_name';
                            _assignSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Sessions'),
                          onSort: (_, asc) => setState(() {
                            _assignSortBy = 'sessions_attended';
                            _assignSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Original → Improved'),
                          onSort: (_, asc) => setState(() {
                            _assignSortBy = 'original_marks';
                            _assignSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Status'),
                          onSort: (_, asc) => setState(() {
                            _assignSortBy = 'status';
                            _assignSortAsc = asc;
                          }),
                        ),
                        const DataColumn(label: Text('Actions')),
                      ],
                      rows: pageRows.map((a) {
                        return DataRow(cells: [
                          DataCell(Text('${a['student_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                          DataCell(Text('${a['subject_name']}')),
                          DataCell(Text('${a['sessions_attended'] ?? 0} / ${a['sessions_total'] ?? 8}')),
                          DataCell(Text('${a['original_marks'] ?? '-'} → ${a['improved_marks'] ?? '-'}')),
                          DataCell(RaStatusChip('${a['status']}')),
                          DataCell(
                            TextButton(
                              onPressed: () => _updateAssignmentDialog(a),
                              child: const Text('Update Progress'),
                            ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _num(String label, String key) {
    return SizedBox(
      width: 175,
      child: TextFormField(
        initialValue: '${_cfg[key] ?? 0}',
        keyboardType: TextInputType.number,
        decoration: InputDecoration(labelText: label, border: const OutlineInputBorder(), isDense: true),
        onChanged: (v) => _cfg[key] = double.tryParse(v) ?? 0,
      ),
    );
  }
}
