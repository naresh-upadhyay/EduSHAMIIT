import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/ra_models.dart';
import '../providers/ra_provider.dart';
import '../services/ra_api_service.dart';
import '../widgets/ra_shared_components.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// Shared helper to save any JSONB settings section cleanly.
Future<void> saveSettingsMap(
  BuildContext context,
  WidgetRef ref,
  String section,
  Map<String, dynamic> data,
) async {
  try {
    await RaApiService.instance.saveSettingsSection(section, data);
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Saved $section settings cleanly.'), backgroundColor: RaPalette.emerald),
      );
    }
    await ref.read(resultsAssessmentProvider.notifier).initialize(
          initialTab: 7,
          initialSettingsTab: ref.read(resultsAssessmentProvider).activeSettingsSubTab,
        );
  } catch (e) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: RaPalette.rose));
    }
  }
}

/// Safe dropdown item list helper ensuring the active value is always valid.
List<String> raSafeItems(List<String> base, String current) {
  final set = <String>{...base};
  if (current.trim().isNotEmpty) set.add(current);
  return set.toList();
}

/// Generic switch-policy panel used across Settings tabs to avoid duplicate toggle code.
class RaPolicyToggleGrid extends StatelessWidget {
  final String title;
  final IconData icon;
  final Map<String, dynamic> map;
  final Map<String, String> labels;
  final VoidCallback onChanged;
  final Widget? trailing;

  const RaPolicyToggleGrid({
    super.key,
    required this.title,
    required this.icon,
    required this.map,
    required this.labels,
    required this.onChanged,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return RaSectionCard(
      title: title,
      icon: icon,
      trailing: trailing,
      child: Column(
        children: labels.entries.map((e) {
          return SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: Text(e.value, style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w500)),
            value: map[e.key] == true,
            onChanged: (v) {
              map[e.key] = v;
              onChanged();
            },
          );
        }).toList(),
      ),
    );
  }
}

class RaQuickToggleCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final bool value;
  final ValueChanged<bool> onChanged;

  const RaQuickToggleCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.value,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = RaThemeColors.of(context);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: value ? color.withValues(alpha: 0.45) : t.border),
        boxShadow: [BoxShadow(color: color.withValues(alpha: 0.05), blurRadius: 10, offset: const Offset(0, 4))],
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: color),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700, color: t.textPrimary)),
                Text(subtitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: RaFonts.inter(fontSize: 10.5, color: t.textSecondary)),
              ],
            ),
          ),
          Switch(value: value, onChanged: onChanged, activeTrackColor: color, activeThumbColor: Colors.white),
        ],
      ),
    );
  }
}

/// Settings 1 — General Settings
class RaGeneralSettingsPanel extends ConsumerStatefulWidget {
  const RaGeneralSettingsPanel({super.key});
  @override
  ConsumerState<RaGeneralSettingsPanel> createState() => _RaGeneralSettingsPanelState();
}

class _RaGeneralSettingsPanelState extends ConsumerState<RaGeneralSettingsPanel> {
  late Map<String, dynamic> _cfg;
  bool _init = false;

  static const _defaults = <String, dynamic>{
    'module_enabled': true,
    'enable_evaluation_workflow': true,
    'enable_marks_locking': true,
    'enforce_moderation': true,
    'enable_result_publishing': true,
    'allow_revaluation': true,
    'marks_entry_mode': 'NUMERICAL',
    'calculation_method': 'WEIGHTED',
    'rounding_method': 'NEAREST',
    'decimal_places': 2,
    'absent_code': 'AB',
    'best_of_attempts': 2,
    'min_pass_percentage': 40.0,
    'allow_fractional_marks': true,
    'allow_grace_marks': true,
    'allow_zero_marks': true,
    'auto_grade_calculation': true,
    'include_formative': true,
    'include_summative': true,
    'include_practical': true,
    'include_project': true,
    'enforce_attendance_rule': false,
    'lock_after_publish': true,
    'require_lock_before_publish': true,
    'create_result_revision': true,
    'show_class_rank': true,
    'share_with_parents': true,
    'send_result_notification': true,
  };

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final opts = st.filterOptions;
    if (!_init) {
      final server = opts.settings['general'] is Map ? Map<String, dynamic>.from(opts.settings['general'] as Map) : <String, dynamic>{};
      _cfg = {..._defaults, ...server};
      _init = true;
    }

    final t = RaThemeColors.of(context);
    final width = MediaQuery.of(context).size.width;
    final quickCols = width >= 1220 ? 5 : (width >= 820 ? 3 : (width >= 540 ? 2 : 1));
    final policyCols = width >= 1180 ? 3 : (width >= 760 ? 2 : 1);

    final entryMode = (_cfg['marks_entry_mode'] ?? 'NUMERICAL').toString();
    final entryItems = raSafeItems(opts.marksEntryModes.isNotEmpty ? opts.marksEntryModes.map((e) => e.code).toList() : ['NUMERICAL', 'GRADE_ONLY'], entryMode);
    final calcMethod = (_cfg['calculation_method'] ?? 'WEIGHTED').toString();
    final calcItems = raSafeItems(opts.calculationMethods.isNotEmpty ? opts.calculationMethods.map((e) => e.code).toList() : ['WEIGHTED', 'TOTAL', 'AVERAGE', 'BEST_OF'], calcMethod);
    final roundMethod = (_cfg['rounding_method'] ?? 'NEAREST').toString();
    final roundItems = raSafeItems(opts.roundingMethods.isNotEmpty ? opts.roundingMethods.map((e) => e.code).toList() : ['NEAREST', 'UP', 'DOWN', 'TWO_DECIMALS'], roundMethod);

    final quickCards = [
      RaQuickToggleCard(
        title: 'Evaluation Workflow',
        subtitle: 'Multi-stage mark entry',
        icon: Icons.edit_note_rounded,
        color: RaPalette.primary,
        value: _cfg['enable_evaluation_workflow'] == true,
        onChanged: (v) => setState(() => _cfg['enable_evaluation_workflow'] = v),
      ),
      RaQuickToggleCard(
        title: 'Marks Locking',
        subtitle: 'Freeze submitted marks',
        icon: Icons.lock_outline_rounded,
        color: RaPalette.amber,
        value: _cfg['enable_marks_locking'] == true,
        onChanged: (v) => setState(() => _cfg['enable_marks_locking'] = v),
      ),
      RaQuickToggleCard(
        title: 'Moderation Required',
        subtitle: 'HOD / Coordinator check',
        icon: Icons.verified_user_outlined,
        color: RaPalette.indigo,
        value: _cfg['enforce_moderation'] == true,
        onChanged: (v) => setState(() => _cfg['enforce_moderation'] = v),
      ),
      RaQuickToggleCard(
        title: 'Result Publishing',
        subtitle: 'Release to portals & PDF',
        icon: Icons.publish_rounded,
        color: RaPalette.emerald,
        value: _cfg['enable_result_publishing'] == true,
        onChanged: (v) => setState(() => _cfg['enable_result_publishing'] = v),
      ),
      RaQuickToggleCard(
        title: 'Revaluation Allowed',
        subtitle: 'Recheck & formal appeal',
        icon: Icons.sync_problem_rounded,
        color: RaPalette.purple,
        value: _cfg['allow_revaluation'] == true,
        onChanged: (v) => setState(() => _cfg['allow_revaluation'] = v),
      ),
    ];

    final card1 = RaSectionCard(
      title: 'Assessment & Evaluation Policy',
      icon: Icons.tune_rounded,
      iconColor: RaPalette.primary,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSearchableDropdown<String>(
            label: 'Entry Mode',
            value: entryMode,
            items: entryItems,
            itemLabel: (c) => opts.marksEntryModes.firstWhere((e) => e.code == c, orElse: () => RaLookupOption(code: c, label: c)).label,
            onChanged: (v) => setState(() => _cfg['marks_entry_mode'] = v),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: '${_cfg['decimal_places'] ?? 2}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Decimal Places', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _cfg['decimal_places'] = int.tryParse(v) ?? 2,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  initialValue: '${_cfg['absent_code'] ?? 'AB'}',
                  decoration: const InputDecoration(labelText: 'Absent Code', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _cfg['absent_code'] = v.trim().isEmpty ? 'AB' : v.trim().toUpperCase(),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextFormField(
                  initialValue: '${_cfg['min_pass_percentage'] ?? 40}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Min Pass %', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _cfg['min_pass_percentage'] = double.tryParse(v) ?? 40.0,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextFormField(
                  initialValue: '${_cfg['best_of_attempts'] ?? 2}',
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Best of Attempts', border: OutlineInputBorder(), isDense: true),
                  onChanged: (v) => _cfg['best_of_attempts'] = int.tryParse(v) ?? 2,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Fractional Marks (0.5)'), value: _cfg['allow_fractional_marks'] == true, onChanged: (v) => setState(() => _cfg['allow_fractional_marks'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Grace Marks Allocation'), value: _cfg['allow_grace_marks'] == true, onChanged: (v) => setState(() => _cfg['allow_grace_marks'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Zero (0) Marks Entry'), value: _cfg['allow_zero_marks'] == true, onChanged: (v) => setState(() => _cfg['allow_zero_marks'] = v)),
        ],
      ),
    );

    final card2 = RaSectionCard(
      title: 'Result Calculation Engine',
      icon: Icons.calculate_rounded,
      iconColor: RaPalette.emerald,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AppSearchableDropdown<String>(
            label: 'Formula',
            value: calcMethod,
            items: calcItems,
            itemLabel: (c) => opts.calculationMethods.firstWhere((e) => e.code == c, orElse: () => RaLookupOption(code: c, label: c)).label,
            onChanged: (v) => setState(() => _cfg['calculation_method'] = v),
          ),
          const SizedBox(height: 10),
          AppSearchableDropdown<String>(
            label: 'Rounding Rule',
            value: roundMethod,
            items: roundItems,
            itemLabel: (c) => opts.roundingMethods.firstWhere((e) => e.code == c, orElse: () => RaLookupOption(code: c, label: c)).label,
            onChanged: (v) => setState(() => _cfg['rounding_method'] = v),
          ),
          const SizedBox(height: 10),
          Text('Include Assessment Categories in Final Result:', style: RaFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700, color: t.textSecondary)),
          CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Formative Assessments'), value: _cfg['include_formative'] == true, onChanged: (v) => setState(() => _cfg['include_formative'] = v ?? true)),
          CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Summative / Term Examinations'), value: _cfg['include_summative'] == true, onChanged: (v) => setState(() => _cfg['include_summative'] = v ?? true)),
          CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Practical / Lab Assessments'), value: _cfg['include_practical'] == true, onChanged: (v) => setState(() => _cfg['include_practical'] = v ?? true)),
          CheckboxListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Projects & Work Assignments'), value: _cfg['include_project'] == true, onChanged: (v) => setState(() => _cfg['include_project'] = v ?? true)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Auto-Calculate Grades & GPA'), value: _cfg['auto_grade_calculation'] == true, onChanged: (v) => setState(() => _cfg['auto_grade_calculation'] = v)),
        ],
      ),
    );

    final card3 = RaSectionCard(
      title: 'Result Publishing Policy',
      icon: Icons.rocket_launch_outlined,
      iconColor: RaPalette.purple,
      child: Column(
        children: [
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Enable Results & Assessment Module'), value: _cfg['module_enabled'] == true, onChanged: (v) => setState(() => _cfg['module_enabled'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Require Grade Lock Before Publish'), value: _cfg['require_lock_before_publish'] == true, onChanged: (v) => setState(() => _cfg['require_lock_before_publish'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Lock Marks Automatically on Publish'), value: _cfg['lock_after_publish'] == true, onChanged: (v) => setState(() => _cfg['lock_after_publish'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Create Immutable Result Versions'), value: _cfg['create_result_revision'] == true, onChanged: (v) => setState(() => _cfg['create_result_revision'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Display Class Rank on Report Cards'), value: _cfg['show_class_rank'] == true, onChanged: (v) => setState(() => _cfg['show_class_rank'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Share Published Results with Parents'), value: _cfg['share_with_parents'] == true, onChanged: (v) => setState(() => _cfg['share_with_parents'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Trigger Automated Publish Alerts'), value: _cfg['send_result_notification'] == true, onChanged: (v) => setState(() => _cfg['send_result_notification'] = v)),
          SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Enforce Min Attendance Criteria'), value: _cfg['enforce_attendance_rule'] == true, onChanged: (v) => setState(() => _cfg['enforce_attendance_rule'] = v)),
        ],
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Top Action Bar
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 12,
            runSpacing: 8,
            children: [
              Text(
                'General Rules, Calculation Defaults & Policy Governance',
                style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _cfg = Map<String, dynamic>.from(_defaults)),
                    icon: const Icon(Icons.restore_rounded, size: 16),
                    label: const Text('Reset to Default'),
                  ),
                  ElevatedButton.icon(
                    onPressed: () => saveSettingsMap(context, ref, 'general', _cfg),
                    icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
                    label: const Text('Save Changes', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w600)),
                    style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Quick Toggle Cards
        LayoutBuilder(
          builder: (_, constraints) {
            const gap = 10.0;
            final cardW = (constraints.maxWidth - gap * (quickCols - 1)) / quickCols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              children: quickCards.map((c) => SizedBox(width: cardW, child: c)).toList(),
            );
          },
        ),
        const SizedBox(height: 14),

        // 3 Policy Configuration Cards
        LayoutBuilder(
          builder: (_, constraints) {
            const gap = 12.0;
            final w = (constraints.maxWidth - gap * (policyCols - 1)) / policyCols;
            return Wrap(
              spacing: gap,
              runSpacing: gap,
              crossAxisAlignment: WrapCrossAlignment.start,
              children: [
                SizedBox(width: w, child: card1),
                SizedBox(width: w, child: card2),
                SizedBox(width: w, child: card3),
              ],
            );
          },
        ),
        const SizedBox(height: 14),

        // Workflow Preview
        RaWorkflowStepsCard(
          title: 'Active End-to-End Academic Governance Chain',
          steps: const [
            '1. Evaluation & Marks Entry',
            '2. HOD Moderation & Review',
            '3. Principal Final Approval',
            '4. Versioned Result Publication',
            '5. Revaluation & Remedial Loop',
          ],
          footerControls: [
            Chip(label: Text('${opts.gradingSchemes.length} Grading Schemes')),
            Chip(label: Text('${opts.assessmentTypes.length} Assessment Types')),
            ActionChip(
              avatar: const Icon(Icons.open_in_new_rounded, size: 15),
              label: const Text('Configure Assessment Types'),
              onPressed: () => ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(1),
            ),
            ActionChip(
              avatar: const Icon(Icons.balance_rounded, size: 15),
              label: const Text('Configure Weightage'),
              onPressed: () => ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(2),
            ),
          ],
        ),
      ],
    );
  }
}

/// Settings 2 — Assessment Types CRUD + Split Inline Rules Inspector
class RaAssessmentTypesPanel extends ConsumerStatefulWidget {
  const RaAssessmentTypesPanel({super.key});
  @override
  ConsumerState<RaAssessmentTypesPanel> createState() => _RaAssessmentTypesPanelState();
}

class _RaAssessmentTypesPanelState extends ConsumerState<RaAssessmentTypesPanel> {
  String _search = '';
  String _catFilter = 'ALL';
  String _statusFilter = 'ALL';
  String? _selectedId;
  String _typeSortBy = 'label';
  bool _typeSortAsc = true;

  // Inline Editor State
  final _nameCtrl = TextEditingController();
  final _codeCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _wtCtrl = TextEditingController(text: '10');
  String _category = 'Summative';
  String _appliesTo = 'EXAM';
  String _entryMode = 'NUMERICAL';
  String _calcMode = 'TOTAL';
  String _status = 'Active';
  bool _includeInFinal = true;
  bool _allClasses = true;
  bool _allSubjects = true;
  bool _allowMultiple = true;
  bool _includeGradeCalc = true;
  bool _showReportCard = true;
  bool _allowRemarks = true;
  bool _requireModeration = true;
  bool _allowRevaluation = false;
  bool _isSaving = false;

  @override
  void dispose() {
    _nameCtrl.dispose();
    _codeCtrl.dispose();
    _descCtrl.dispose();
    _wtCtrl.dispose();
    super.dispose();
  }

  void _loadEditor(Map<String, dynamic>? item) {
    setState(() {
      _selectedId = item?['id']?.toString();
      _nameCtrl.text = (item?['label'] ?? item?['type_name'] ?? '').toString();
      _codeCtrl.text = (item?['code'] ?? item?['type_code'] ?? '').toString();
      _descCtrl.text = (item?['description'] ?? '').toString();
      _wtCtrl.text = (item?['default_weightage'] ?? 10).toString();
      _category = (item?['category'] ?? 'Summative').toString();
      _appliesTo = (item?['applies_to'] ?? 'EXAM').toString().toUpperCase();
      _entryMode = (item?['marks_entry_mode'] ?? 'NUMERICAL').toString();
      _calcMode = (item?['calculation_mode'] ?? 'TOTAL').toString();
      _status = (item?['status'] ?? 'Active').toString();
      _includeInFinal = item?['include_in_final'] ?? true;
      _allClasses = item?['all_classes'] ?? true;
      _allSubjects = item?['all_subjects'] ?? true;
      _allowMultiple = item?['allow_multiple_instances'] ?? true;
      _includeGradeCalc = item?['include_in_grade_calculation'] ?? true;
      _showReportCard = item?['show_in_report_card'] ?? true;
      _allowRemarks = item?['allow_remarks'] ?? true;
      _requireModeration = item?['require_moderation'] ?? true;
      _allowRevaluation = item?['allow_revaluation'] ?? false;
    });
  }

  Future<void> _saveCurrent() async {
    if (_nameCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Assessment Type name is required.'), backgroundColor: RaPalette.rose));
      return;
    }
    setState(() => _isSaving = true);
    try {
      await RaApiService.instance.upsertAssessmentType({
        if (_selectedId != null) 'id': _selectedId,
        'type_name': _nameCtrl.text.trim(),
        'type_code': _codeCtrl.text.trim(),
        'category': _category,
        'applies_to': _appliesTo,
        'description': _descCtrl.text.trim(),
        'default_weightage': double.tryParse(_wtCtrl.text) ?? 10,
        'marks_entry_mode': _entryMode,
        'calculation_mode': _calcMode,
        'include_in_final': _includeInFinal,
        'all_classes': _allClasses,
        'all_subjects': _allSubjects,
        'allow_multiple_instances': _allowMultiple,
        'include_in_grade_calculation': _includeGradeCalc,
        'show_in_report_card': _showReportCard,
        'allow_remarks': _allowRemarks,
        'require_moderation': _requireModeration,
        'allow_revaluation': _allowRevaluation,
        'status': _status,
      });
      await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(1);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Saved assessment type configuration.'), backgroundColor: RaPalette.emerald));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(e.toString()), backgroundColor: RaPalette.rose));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final types = ref.watch(resultsAssessmentProvider).filterOptions.assessmentTypes;
    if (_selectedId == null && _nameCtrl.text.isEmpty && types.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedId == null && types.isNotEmpty) _loadEditor(types.first);
      });
    }

    final filtered = types.where((t) {
      final lbl = (t['label'] ?? '').toString().toLowerCase();
      final code = (t['code'] ?? '').toString().toLowerCase();
      final cat = (t['category'] ?? '').toString();
      final st = (t['status'] ?? 'Active').toString();
      if (_search.trim().isNotEmpty && !lbl.contains(_search.toLowerCase()) && !code.contains(_search.toLowerCase())) return false;
      if (_catFilter != 'ALL' && cat.toLowerCase() != _catFilter.toLowerCase()) return false;
      if (_statusFilter != 'ALL' && st.toLowerCase() != _statusFilter.toLowerCase()) return false;
      return true;
    }).toList();

    final activeCnt = types.where((e) => (e['status'] ?? 'Active') == 'Active').length;
    final summativeCnt = types.where((e) => (e['category'] ?? '').toString().toLowerCase() == 'summative').length;
    final formativeCnt = types.where((e) => (e['category'] ?? '').toString().toLowerCase() == 'formative').length;
    final totalWt = types.where((e) => (e['status'] ?? 'Active') == 'Active').fold<double>(0, (s, e) => s + (double.tryParse('${e['default_weightage'] ?? 0}') ?? 0));
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Types', value: '${types.length}', icon: Icons.category_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Active Types', value: '$activeCnt', icon: Icons.check_circle_outline, color: RaPalette.emerald),
          RaKpiItem(label: 'Summative', value: '$summativeCnt', icon: Icons.assignment_turned_in_outlined, color: RaPalette.purple),
          RaKpiItem(label: 'Formative', value: '$formativeCnt', icon: Icons.quiz_outlined, color: RaPalette.indigo),
          RaKpiItem(label: 'Default Weight Sum', value: '${totalWt.toStringAsFixed(0)}%', icon: Icons.balance_rounded, color: RaPalette.amber),
        ]),
        const SizedBox(height: 12),
        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 6,
          rightFlex: 6,
          left: RaSectionCard(
            title: 'Assessment Types (${filtered.length})',
            icon: Icons.category_rounded,
            trailing: ElevatedButton.icon(
              onPressed: () => _loadEditor(null),
              icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
              label: const Text('New Type', style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: 210,
                      child: TextField(
                        decoration: const InputDecoration(hintText: 'Search name or code...', prefixIcon: Icon(Icons.search, size: 17), border: OutlineInputBorder(), isDense: true),
                        onChanged: (v) => setState(() => _search = v),
                      ),
                    ),
                    ...['ALL', 'Summative', 'Formative', 'Practical', 'Co-Scholastic'].map((c) => ChoiceChip(
                          label: Text(c, style: const TextStyle(fontSize: 11.5)),
                          selected: _catFilter == c,
                          onSelected: (_) => setState(() => _catFilter = c),
                        )),
                    ...['Active', 'Inactive'].map((s) => FilterChip(
                          label: Text(s, style: const TextStyle(fontSize: 11.5)),
                          selected: _statusFilter == s,
                          onSelected: (sel) => setState(() => _statusFilter = sel ? s : 'ALL'),
                        )),
                  ],
                ),
                const SizedBox(height: 10),
                RaLocalPaginatedView<Map<String, dynamic>>(
                  items: raSortedItems(filtered, (t) => t[_typeSortBy] ?? '', _typeSortAsc),
                  builder: (pageRows) => RaStyledTable(
                    isEmpty: pageRows.isEmpty,
                    emptyMessage: 'No assessment types match the filter.',
                    child: ResizableDataTable(
                      showCheckboxColumn: false,
                      sortColumnIndex: raSortColumnIndex(
                        const ['label', 'code', 'category', 'default_weightage', 'status', null],
                        _typeSortBy,
                      ),
                      sortAscending: _typeSortAsc,
                      columns: [
                        DataColumn(
                          label: const Text('Name'),
                          onSort: (_, asc) => setState(() {
                            _typeSortBy = 'label';
                            _typeSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Code'),
                          onSort: (_, asc) => setState(() {
                            _typeSortBy = 'code';
                            _typeSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Category'),
                          onSort: (_, asc) => setState(() {
                            _typeSortBy = 'category';
                            _typeSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Wt %'),
                          onSort: (_, asc) => setState(() {
                            _typeSortBy = 'default_weightage';
                            _typeSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Status'),
                          onSort: (_, asc) => setState(() {
                            _typeSortBy = 'status';
                            _typeSortAsc = asc;
                          }),
                        ),
                        const DataColumn(label: Text('Actions')),
                      ],
                      rows: pageRows.map((t) {
                        final id = t['id']?.toString();
                        final isSel = id == _selectedId;
                        return DataRow(
                          selected: isSel,
                          onSelectChanged: (_) => _loadEditor(t),
                          cells: [
                            DataCell(Text('${t['label']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                            DataCell(Text('${t['code']}')),
                            DataCell(RaStatusChip('${t['category']}')),
                            DataCell(Text('${t['default_weightage']}%')),
                            DataCell(RaStatusChip('${t['status']}')),
                            DataCell(
                              Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(tooltip: 'Edit Rules', icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _loadEditor(t)),
                                  IconButton(
                                    tooltip: 'Duplicate Type',
                                    icon: const Icon(Icons.copy_rounded, size: 16, color: RaPalette.indigo),
                                    onPressed: () async {
                                      await RaApiService.instance.upsertAssessmentType({
                                        'type_name': '${t['label']} (Copy)',
                                        'type_code': '${t['code']}_COPY',
                                        'category': t['category'] ?? 'Summative',
                                        'applies_to': t['applies_to'] ?? 'EXAM',
                                        'default_weightage': t['default_weightage'] ?? 10,
                                        'marks_entry_mode': t['marks_entry_mode'] ?? 'NUMERICAL',
                                        'calculation_mode': t['calculation_mode'] ?? 'TOTAL',
                                        'status': 'Active',
                                      });
                                      await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(1);
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Delete Type',
                                    icon: const Icon(Icons.delete_outline, size: 17, color: RaPalette.rose),
                                    onPressed: () async {
                                      await RaApiService.instance.deleteAssessmentType(id!);
                                      if (_selectedId == id) _loadEditor(null);
                                      await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(1);
                                    },
                                  ),
                                ],
                              ),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ],
            ),
          ),
          right: RaSectionCard(
            title: _selectedId == null ? 'Create Assessment Type' : 'Configure: ${_nameCtrl.text}',
            icon: Icons.tune_rounded,
            iconColor: RaPalette.purple,
            trailing: ElevatedButton.icon(
              onPressed: _isSaving ? null : _saveCurrent,
              icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
              label: Text(_isSaving ? 'Saving...' : 'Save Type', style: const TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: TextField(controller: _nameCtrl, decoration: const InputDecoration(labelText: 'Type Name *', border: OutlineInputBorder(), isDense: true))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: _codeCtrl, decoration: const InputDecoration(labelText: 'Type Code', border: OutlineInputBorder(), isDense: true))),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(controller: _descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description / Guideline', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Category',
                        value: _category,
                        items: raSafeItems(['Summative', 'Formative', 'Practical', 'Co-Scholastic', 'Internal', 'Project'], _category),
                        itemLabel: (v) => v,
                        onChanged: (v) => setState(() => _category = v ?? _category),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: _wtCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Default Wt %', border: OutlineInputBorder(), isDense: true))),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Marks Entry Mode',
                        value: _entryMode,
                        items: raSafeItems(['NUMERICAL', 'GRADE', 'RUBRIC', 'PASS_FAIL'], _entryMode),
                        itemLabel: (v) => v,
                        onChanged: (v) => setState(() => _entryMode = v ?? _entryMode),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Calculation Mode',
                        value: _calcMode,
                        items: raSafeItems(['TOTAL', 'WEIGHTED', 'AVERAGE', 'BEST_OF'], _calcMode),
                        itemLabel: (v) => v,
                        onChanged: (v) => setState(() => _calcMode = v ?? _calcMode),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Module Scope',
                        value: const ['EXAM', 'WORK_ASSIGNMENT', 'BOTH'].contains(_appliesTo) ? _appliesTo : 'EXAM',
                        items: SystemLookupService.instance.cachedCodes('RA_TARGET_TYPE', platformMode: false, fallback: const ['EXAM', 'WORK_ASSIGNMENT', 'BOTH']),
                        itemLabel: (v) => v == 'WORK_ASSIGNMENT'
                            ? 'Work Assignment & Results'
                            : (v == 'BOTH' ? 'Both Exams & Work Assignments' : 'Exam Management & Results'),
                        onChanged: (v) => setState(() => _appliesTo = v ?? _appliesTo),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Status',
                        value: _status,
                        items: SystemLookupService.instance.cachedLabels('RECORD_STATUS', platformMode: false, fallback: const ['Active', 'Inactive']),
                        itemLabel: (v) => v,
                        onChanged: (v) => setState(() => _status = v ?? _status),
                      ),
                    ),
                  ],
                ),
                const Divider(height: 18),
                Text('Rules & Applicability Options', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Include in Final Result Calculation'), value: _includeInFinal, onChanged: (v) => setState(() => _includeInFinal = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Applicable to All Classes'), value: _allClasses, onChanged: (v) => setState(() => _allClasses = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Applicable to All Subjects'), value: _allSubjects, onChanged: (v) => setState(() => _allSubjects = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Multiple Assessments per Subject'), value: _allowMultiple, onChanged: (v) => setState(() => _allowMultiple = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Include in Grade Calculation'), value: _includeGradeCalc, onChanged: (v) => setState(() => _includeGradeCalc = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Show on Printed Report Card'), value: _showReportCard, onChanged: (v) => setState(() => _showReportCard = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Evaluator Remarks'), value: _allowRemarks, onChanged: (v) => setState(() => _allowRemarks = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Require Moderation Before Publish'), value: _requireModeration, onChanged: (v) => setState(() => _requireModeration = v)),
                SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Eligible for Revaluation / Appeal'), value: _allowRevaluation, onChanged: (v) => setState(() => _allowRevaluation = v)),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings 3 — Marking & Weightage
class RaWeightagePanel extends ConsumerStatefulWidget {
  const RaWeightagePanel({super.key});
  @override
  ConsumerState<RaWeightagePanel> createState() => _RaWeightagePanelState();
}

class _RaWeightagePanelState extends ConsumerState<RaWeightagePanel> {
  String _classFilter = 'All Classes';
  String _ruleSortBy = 'class_name';
  bool _ruleSortAsc = true;

  Future<void> _editRule([Map<String, dynamic>? r, bool asCopy = false]) async {
    final st = ref.read(resultsAssessmentProvider);
    final opts = st.filterOptions;
    final labelCtrl = TextEditingController(text: asCopy ? '${r?['assessment_label'] ?? ''} (Copy)' : (r?['assessment_label']?.toString() ?? ''));
    final wtCtrl = TextEditingController(text: (r?['weightage_pct'] ?? 10).toString());
    final maxCtrl = TextEditingController(text: (r?['max_marks'] ?? 100).toString());
    final passCtrl = TextEditingController(text: (r?['min_passing_pct'] ?? 40).toString());
    final graceCtrl = TextEditingController(text: (r?['grace_marks_cap'] ?? 5).toString());

    String typeCode = (r?['assessment_type_code'] ?? (opts.assessmentTypes.isNotEmpty ? opts.assessmentTypes.first['code'] : 'UNIT_TEST')).toString();
    String clsName = (r?['class_name'] ?? 'All Classes').toString();
    String secName = (r?['section_name'] ?? 'All').toString();
    String subName = (r?['subject_name'] ?? 'All Subjects').toString();
    String rounding = (r?['rounding_method'] ?? 'NEAREST').toString();
    String missingPolicy = (r?['missing_policy'] ?? 'EXCLUDE_EXEMPTED').toString();
    bool included = r?['is_included'] ?? true;

    final typeItems = raSafeItems(opts.assessmentTypes.map((e) => (e['code'] ?? '').toString()).where((e) => e.isNotEmpty).toList(), typeCode);
    final clsItems = raSafeItems(['All Classes', ...opts.classes.map((c) => c.label)], clsName);

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) {
          final secItems = raSafeItems(
            [
              'All',
              ...opts.sections
                  .where((s) => clsName == 'All Classes' || (s.extra ?? '').toLowerCase() == clsName.toLowerCase())
                  .map((s) => s.label)
                  .toSet(),
            ],
            secName,
          );
          if (!secItems.contains(secName)) secName = 'All';

          final subItems = raSafeItems(
            [
              'All Subjects',
              ...opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false),
            ],
            subName,
          );
          if (!subItems.contains(subName)) subName = 'All Subjects';

          return AlertDialog(
            insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
            title: Text(asCopy || r == null ? 'Add Weightage Rule' : 'Edit Weightage Rule'),
            content: SizedBox(
              width: math.min(520, MediaQuery.sizeOf(ctx).width - 80),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(controller: labelCtrl, decoration: const InputDecoration(labelText: 'Component Label *', border: OutlineInputBorder(), isDense: true)),
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Assessment Type',
                      value: typeCode,
                      items: typeItems,
                      itemLabel: (v) => (opts.assessmentTypes.firstWhere((e) => e['code'] == v, orElse: () => {'label': v})['label'] ?? v).toString(),
                      onChanged: (v) => setD(() => typeCode = v ?? typeCode),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Class Scope',
                            value: clsName,
                            items: clsItems,
                            itemLabel: (v) => v,
                            onChanged: (v) {
                              if (v == null) return;
                              setD(() {
                                clsName = v;
                                secName = 'All';
                                final nextSubs = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
                                if (subName != 'All Subjects' && !nextSubs.contains(subName)) {
                                  subName = 'All Subjects';
                                }
                              });
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Section Scope',
                            value: secName,
                            items: secItems,
                            itemLabel: (v) => v == 'All' ? 'All Sections' : v,
                            onChanged: (v) {
                              if (v == null) return;
                              setD(() {
                                secName = v;
                                final nextSubs = opts.subjectsFor(clsName, secName, academicYear: st.academicYear, includeAllOption: false);
                                if (subName != 'All Subjects' && !nextSubs.contains(subName)) {
                                  subName = 'All Subjects';
                                }
                              });
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    AppSearchableDropdown<String>(
                      label: 'Subject Scope (Cascading from Class & Section)',
                      value: subName,
                      items: subItems,
                      itemLabel: (v) => v,
                      onChanged: (v) => setD(() => subName = v ?? subName),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: wtCtrl,
                            keyboardType: TextInputType.number,
                            onChanged: (v) {
                              final parsed = double.tryParse(v);
                              if (parsed != null && parsed <= 0 && included) {
                                setD(() => included = false);
                              } else if (parsed != null && parsed > 0 && !included) {
                                setD(() => included = true);
                              }
                            },
                            decoration: const InputDecoration(labelText: 'Weightage % (0 = Exclude)', border: OutlineInputBorder(), isDense: true),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(child: TextField(controller: maxCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Max Marks', border: OutlineInputBorder(), isDense: true))),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(child: TextField(controller: passCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Min Passing %', border: OutlineInputBorder(), isDense: true))),
                        const SizedBox(width: 10),
                        Expanded(child: TextField(controller: graceCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Grace Cap', border: OutlineInputBorder(), isDense: true))),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Rounding Rule',
                            value: rounding,
                            items: raSafeItems(['NEAREST', 'UP', 'DOWN', 'TWO_DECIMALS'], rounding),
                            itemLabel: (v) => v,
                            onChanged: (v) => setD(() => rounding = v ?? rounding),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: AppSearchableDropdown<String>(
                            label: 'Missing Marks Policy',
                            value: missingPolicy,
                            items: raSafeItems(['EXCLUDE_EXEMPTED', 'TREAT_AS_ZERO', 'AVERAGE_OTHER', 'MARK_ABSENT'], missingPolicy),
                            itemLabel: (v) => v,
                            onChanged: (v) => setD(() => missingPolicy = v ?? missingPolicy),
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Include in Final Result Calculation'), value: included, onChanged: (v) => setD(() => included = v)),
                    Text(
                      'Setting Weightage to 0% or turning Include off excludes this assessment type from final results & marksheet for the selected Class > Section > Subject.',
                      style: RaFonts.inter(fontSize: 11, color: RaPalette.amber),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  final wtVal = double.tryParse(wtCtrl.text) ?? 10;
                  await RaApiService.instance.upsertWeightageRule({
                    if (r != null && !asCopy) 'id': r['id'],
                    'academic_year': ref.read(resultsAssessmentProvider).academicYear,
                    'class_name': clsName,
                    'section_name': secName,
                    'subject_name': subName,
                    'assessment_type_code': typeCode,
                    'assessment_label': labelCtrl.text.trim(),
                    'weightage_pct': wtVal,
                    'max_marks': double.tryParse(maxCtrl.text) ?? 100,
                    'min_passing_pct': double.tryParse(passCtrl.text) ?? 40,
                    'grace_marks_cap': double.tryParse(graceCtrl.text) ?? 5,
                    'rounding_method': rounding,
                    'missing_policy': missingPolicy,
                    'is_included': wtVal <= 0 ? false : included,
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(2);
                },
                child: const Text('Save Rule'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final rules = st.weightageRules;
    final filtered = _classFilter == 'All Classes' ? rules : rules.where((r) => '${r['class_name']}' == _classFilter || '${r['class_name']}' == 'All Classes').toList();
    final includedList = filtered.where((r) => r['is_included'] == true).toList();
    final totalIncluded = includedList.fold<double>(0, (s, r) => s + (double.tryParse('${r['weightage_pct'] ?? 0}') ?? 0));
    final balanced = (totalIncluded - 100.0).abs() < 0.01;
    final rem = (100.0 - totalIncluded).clamp(-100.0, 100.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Rules', value: '${rules.length}', icon: Icons.balance_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Included Active', value: '${includedList.length}', icon: Icons.check_circle_outline, color: RaPalette.emerald),
          RaKpiItem(label: 'Allocated Weight', value: '${totalIncluded.toStringAsFixed(0)}%', icon: Icons.pie_chart_rounded, color: balanced ? RaPalette.emerald : RaPalette.amber),
          RaKpiItem(label: 'Remaining to 100%', value: '${rem.toStringAsFixed(0)}%', icon: Icons.track_changes_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Validation', value: balanced ? 'Balanced' : 'Check Sum', icon: balanced ? Icons.verified_rounded : Icons.warning_amber_rounded, color: balanced ? RaPalette.emerald : RaPalette.rose),
        ]),
        const SizedBox(height: 12),
        RaSectionCard(
          title: 'Marking & Weightage Distribution (${totalIncluded.toStringAsFixed(0)}% / 100%)',
          icon: Icons.balance_rounded,
          iconColor: balanced ? RaPalette.emerald : RaPalette.amber,
          trailing: Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 235),
                child: AppSearchableDropdown<String>(
                  label: 'Class',
                  isExpanded: false,
                  value: _classFilter,
                  items: raSafeItems(['All Classes', ...st.filterOptions.classes.map((c) => c.label)], _classFilter),
                  itemLabel: (v) => v,
                  onChanged: (v) => setState(() => _classFilter = v ?? 'All Classes'),
                ),
              ),
              ElevatedButton.icon(
                onPressed: () => _editRule(),
                icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
                label: const Text('Add Weightage Rule', style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
              ),
            ],
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Proportional Visual Allocation Bar
              Container(
                padding: const EdgeInsets.all(12),
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(color: t.inputFill, borderRadius: BorderRadius.circular(10), border: Border.all(color: t.border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Cumulative Included Weightage', style: RaFonts.inter(fontSize: 12, fontWeight: FontWeight.w700)),
                        RaStatusChip(balanced ? 'BALANCED (100%)' : 'TOTAL: ${totalIncluded.toStringAsFixed(1)}%'),
                      ],
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(6),
                      child: LinearProgressIndicator(
                        value: (totalIncluded / 100.0).clamp(0.0, 1.0),
                        minHeight: 9,
                        color: balanced ? RaPalette.emerald : RaPalette.amber,
                        backgroundColor: t.border,
                      ),
                    ),
                  ],
                ),
              ),
              RaLocalPaginatedView<Map<String, dynamic>>(
                items: raSortedItems(filtered, (r) {
                  if (_ruleSortBy == 'is_included') return r['is_included'] == true ? 1 : 0;
                  return r[_ruleSortBy] ?? '';
                }, _ruleSortAsc),
                builder: (pageRules) => RaStyledTable(
                  isEmpty: pageRules.isEmpty,
                  emptyMessage: 'No weightage rules configured yet.',
                  child: ResizableDataTable(
                    sortColumnIndex: raSortColumnIndex(
                      const ['assessment_label', 'class_name', 'weightage_pct', 'max_marks', 'grace_marks_cap', 'missing_policy', 'is_included', null],
                      _ruleSortBy,
                    ),
                    sortAscending: _ruleSortAsc,
                    columns: [
                      DataColumn(
                        label: const Text('Component'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'assessment_label';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Class / Section / Subject'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'class_name';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Weight %'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'weightage_pct';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Max / Pass'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'max_marks';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Grace Cap'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'grace_marks_cap';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Missing Policy'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'missing_policy';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      DataColumn(
                        label: const Text('Included'),
                        onSort: (_, asc) => setState(() {
                          _ruleSortBy = 'is_included';
                          _ruleSortAsc = asc;
                        }),
                      ),
                      const DataColumn(label: Text('Actions')),
                    ],
                    rows: pageRules.map((r) {
                      final inc = r['is_included'] == true;
                      return DataRow(cells: [
                        DataCell(Text('${r['assessment_label']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                        DataCell(Text('${r['class_name']} • ${r['section_name'] ?? 'All'} • ${r['subject_name']}')),
                        DataCell(Text('${r['weightage_pct']}%', style: const TextStyle(color: RaPalette.primary, fontWeight: FontWeight.w700))),
                        DataCell(Text('${r['max_marks']} (Min ${r['min_passing_pct'] ?? 40}%)')),
                        DataCell(Text('${r['grace_marks_cap'] ?? 5}')),
                        DataCell(Text('${r['missing_policy'] ?? 'EXCLUDE'}')),
                        DataCell(
                          Switch(
                            value: inc,
                            onChanged: (v) async {
                              await RaApiService.instance.upsertWeightageRule({'id': r['id'], 'is_included': v});
                              await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(2);
                            },
                          ),
                        ),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _editRule(r)),
                              IconButton(icon: const Icon(Icons.copy_rounded, size: 16, color: RaPalette.indigo), onPressed: () => _editRule(r, true)),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 17, color: RaPalette.rose),
                                onPressed: () async {
                                  await RaApiService.instance.deleteWeightageRule(r['id'].toString());
                                  await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(2);
                                },
                              ),
                            ],
                          ),
                        ),
                      ]);
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// Settings 4 — Grading & Grade Rules (Full Grade Tier CRUD + Promotion Rules)
class RaGradingSchemesPanel extends ConsumerStatefulWidget {
  const RaGradingSchemesPanel({super.key});
  @override
  ConsumerState<RaGradingSchemesPanel> createState() => _RaGradingSchemesPanelState();
}

class _RaGradingSchemesPanelState extends ConsumerState<RaGradingSchemesPanel> {
  double _simObtained = 432;
  double _simTotal = 500;
  String? _selectedSchemeId;
  String _schemeSortBy = 'name';
  bool _schemeSortAsc = true;
  String _tierSortBy = 'max_percentage';
  bool _tierSortAsc = false;

  Future<void> _editSchemeDialog([Map<String, dynamic>? scheme, bool asCopy = false]) async {
    final nameCtrl = TextEditingController(text: asCopy ? '${scheme?['name'] ?? ''} (Copy)' : (scheme?['name']?.toString() ?? ''));
    final descCtrl = TextEditingController(text: scheme?['description']?.toString() ?? '');
    final passCtrl = TextEditingController(text: (scheme?['default_pass_percentage'] ?? 40).toString());
    String gradeType = (scheme?['grade_type'] ?? 'Letter Grade').toString();
    String gpScale = (scheme?['grade_point_scale'] ?? '10 Point (A+ = 10)').toString();
    bool isDefault = asCopy ? false : (scheme?['is_default'] == true);
    final details = (scheme?['details'] as List? ?? [
      {'grade': 'A+', 'min_percentage': 90, 'max_percentage': 100, 'grade_point': 10, 'remarks': 'Outstanding', 'is_passing': true, 'color_hex': '#10B981'},
      {'grade': 'A', 'min_percentage': 80, 'max_percentage': 89.9, 'grade_point': 9, 'remarks': 'Excellent', 'is_passing': true, 'color_hex': '#3B82F6'},
      {'grade': 'B+', 'min_percentage': 70, 'max_percentage': 79.9, 'grade_point': 8, 'remarks': 'Very Good', 'is_passing': true, 'color_hex': '#8B5CF6'},
      {'grade': 'C', 'min_percentage': 40, 'max_percentage': 69.9, 'grade_point': 6, 'remarks': 'Pass', 'is_passing': true, 'color_hex': '#F59E0B'},
      {'grade': 'F', 'min_percentage': 0, 'max_percentage': 39.9, 'grade_point': 0, 'remarks': 'Fail', 'is_passing': false, 'color_hex': '#EF4444'},
    ]).map((e) => Map<String, dynamic>.from(e as Map)).toList();

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(asCopy || scheme == null ? 'Create Grading Scheme' : 'Edit Grading Scheme'),
          content: SizedBox(
            width: math.min(560, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Scheme Name *', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: AppSearchableDropdown<String>(label: 'Grade Type', value: gradeType, items: raSafeItems(['Letter Grade', 'CGPA Point', 'Percentage Band', 'Descriptor'], gradeType), itemLabel: (v) => v, onChanged: (v) => setD(() => gradeType = v ?? gradeType))),
                      const SizedBox(width: 10),
                      Expanded(child: AppSearchableDropdown<String>(label: 'Point Scale', value: gpScale, items: raSafeItems(['10 Point (A+ = 10)', '4 Point (A = 4.0)', 'Percentage Only'], gpScale), itemLabel: (v) => v, onChanged: (v) => setD(() => gpScale = v ?? gpScale))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: passCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Pass %', border: OutlineInputBorder(), isDense: true))),
                      Expanded(child: SwitchListTile(title: const Text('Default Scheme'), value: isDefault, onChanged: (v) => setD(() => isDefault = v))),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('Grade Scale (${details.length} tiers)', style: const TextStyle(fontWeight: FontWeight.w700)),
                      TextButton.icon(
                        onPressed: () => setD(() => details.add({'grade': 'NEW', 'min_percentage': 50, 'max_percentage': 59.9, 'grade_point': 5, 'remarks': 'Satisfactory', 'is_passing': true, 'color_hex': '#6366F1'})),
                        icon: const Icon(Icons.add_rounded, size: 16),
                        label: const Text('Add Tier'),
                      ),
                    ],
                  ),
                  ...details.asMap().entries.map((entry) {
                    final idx = entry.key;
                    final d = entry.value;
                    return ListTile(
                      dense: true,
                      title: Text('${d['grade']}: ${d['min_percentage']}% - ${d['max_percentage']}% (GP ${d['grade_point']})'),
                      subtitle: Text('${d['remarks']} • ${d['is_passing'] == true ? 'Passing' : 'Failing'}'),
                      trailing: IconButton(
                        icon: const Icon(Icons.close_rounded, size: 16, color: RaPalette.rose),
                        onPressed: () => setD(() => details.removeAt(idx)),
                      ),
                    );
                  }),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                await RaApiService.instance.upsertGradingScheme({
                  if (scheme != null && !asCopy) 'id': scheme['id'],
                  'name': nameCtrl.text.trim(),
                  'description': descCtrl.text.trim(),
                  'grade_type': gradeType,
                  'grade_point_scale': gpScale,
                  'default_pass_percentage': double.tryParse(passCtrl.text) ?? 40,
                  'is_default': isDefault,
                  if (scheme?['rules_json'] != null) 'rules_json': scheme!['rules_json'],
                  if (scheme?['promotion_rules_json'] != null) 'promotion_rules_json': scheme!['promotion_rules_json'],
                  'details': details,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
              },
              child: const Text('Save Scheme'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _editTierDialog(Map<String, dynamic> scheme, [int? editIdx]) async {
    final details = (scheme['details'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
    final existing = editIdx != null ? details[editIdx] : null;
    final gradeCtrl = TextEditingController(text: existing?['grade']?.toString() ?? 'B');
    final minCtrl = TextEditingController(text: (existing?['min_percentage'] ?? 60).toString());
    final maxCtrl = TextEditingController(text: (existing?['max_percentage'] ?? 69.9).toString());
    final gpCtrl = TextEditingController(text: (existing?['grade_point'] ?? 7).toString());
    final remCtrl = TextEditingController(text: existing?['remarks']?.toString() ?? 'Good');
    bool isPassing = existing?['is_passing'] ?? true;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(editIdx == null ? 'Add Grade Tier' : 'Edit Grade Tier — ${existing?['grade']}'),
          content: SizedBox(
            width: math.min(420, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: gradeCtrl, decoration: const InputDecoration(labelText: 'Grade Label (e.g. A+, B) *', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: minCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Min %', border: OutlineInputBorder(), isDense: true))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: maxCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Max %', border: OutlineInputBorder(), isDense: true))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: gpCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Grade Pt', border: OutlineInputBorder(), isDense: true))),
                    ],
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: remCtrl, decoration: const InputDecoration(labelText: 'Descriptor / Remarks', border: OutlineInputBorder(), isDense: true)),
                  SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Passing Grade'), value: isPassing, onChanged: (v) => setD(() => isPassing = v)),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                final tier = {
                  'grade': gradeCtrl.text.trim(),
                  'min_percentage': double.tryParse(minCtrl.text) ?? 0,
                  'max_percentage': double.tryParse(maxCtrl.text) ?? 100,
                  'grade_point': double.tryParse(gpCtrl.text) ?? 0,
                  'remarks': remCtrl.text.trim(),
                  'is_passing': isPassing,
                  'color_hex': isPassing ? '#10B981' : '#EF4444',
                };
                if (editIdx != null) {
                  details[editIdx] = tier;
                } else {
                  details.add(tier);
                }
                await RaApiService.instance.upsertGradingScheme({
                  ...scheme,
                  'details': details,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
              },
              child: const Text('Save Tier'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _updateSchemeRule(Map<String, dynamic> scheme, String jsonKey, String prop, bool val) async {
    final block = Map<String, dynamic>.from(scheme[jsonKey] is Map ? scheme[jsonKey] as Map : {});
    block[prop] = val;
    await RaApiService.instance.upsertGradingScheme({
      ...scheme,
      jsonKey: block,
    });
    await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
  }

  @override
  Widget build(BuildContext context) {
    final schemes = ref.watch(resultsAssessmentProvider).gradingSchemes;
    final selectedScheme = schemes.where((s) => s['id']?.toString() == _selectedSchemeId).firstOrNull ??
        schemes.where((s) => s['is_default'] == true).firstOrNull ??
        (schemes.isNotEmpty ? schemes.first : null);

    final details = (selectedScheme?['details'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final simPct = _simTotal > 0 ? (_simObtained / _simTotal) * 100 : 0.0;
    final matchedGrade = details.where((d) {
      final mn = double.tryParse('${d['min_percentage']}') ?? 0;
      final mx = double.tryParse('${d['max_percentage']}') ?? 100;
      return simPct >= mn && simPct <= mx + 0.09;
    }).firstOrNull;

    final rulesJson = selectedScheme?['rules_json'] is Map ? Map<String, dynamic>.from(selectedScheme!['rules_json'] as Map) : <String, dynamic>{};
    final promoJson = selectedScheme?['promotion_rules_json'] is Map ? Map<String, dynamic>.from(selectedScheme!['promotion_rules_json'] as Map) : <String, dynamic>{};
    final donutSlices = details.map((d) {
      final span = ((double.tryParse('${d['max_percentage']}') ?? 0) - (double.tryParse('${d['min_percentage']}') ?? 0)).clamp(1.0, 100.0);
      return {'label': '${d['grade']}', 'count': span.round()};
    }).toList();
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Grading Schemes', value: '${schemes.length}', icon: Icons.grading_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Selected Scheme', value: '${selectedScheme?['name'] ?? 'None'}', icon: Icons.verified_outlined, color: RaPalette.purple),
          RaKpiItem(label: 'Grade Tiers', value: '${details.length}', icon: Icons.layers_outlined, color: RaPalette.emerald),
          RaKpiItem(label: 'Pass Threshold', value: '${selectedScheme?['default_pass_percentage'] ?? 40}%', icon: Icons.track_changes_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'Scale Type', value: '${selectedScheme?['grade_type'] ?? 'Letter'}', icon: Icons.stars_rounded, color: RaPalette.indigo),
        ]),
        const SizedBox(height: 12),

        RaSectionCard(
          title: 'Grading Schemes (${schemes.length})',
          icon: Icons.grading_rounded,
          trailing: ElevatedButton.icon(
            onPressed: () => _editSchemeDialog(),
            icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
            label: const Text('Create Scheme', style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
          ),
          child: RaLocalPaginatedView<Map<String, dynamic>>(
            items: raSortedItems(schemes, (s) {
              if (_schemeSortBy == 'tiers_count') return (s['details'] as List? ?? []).length;
              if (_schemeSortBy == 'is_default') return s['is_default'] == true ? 1 : 0;
              return s[_schemeSortBy] ?? '';
            }, _schemeSortAsc),
            builder: (pageSchemes) => RaStyledTable(
              isEmpty: pageSchemes.isEmpty,
              emptyMessage: 'No grading schemes configured yet.',
              child: ResizableDataTable(
                showCheckboxColumn: false,
                sortColumnIndex: raSortColumnIndex(
                  const ['name', 'grade_type', 'tiers_count', 'default_pass_percentage', 'status', 'is_default', null],
                  _schemeSortBy,
                ),
                sortAscending: _schemeSortAsc,
                columns: [
                  DataColumn(
                    label: const Text('Scheme Name'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'name';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Type'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'grade_type';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Tiers'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'tiers_count';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Pass %'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'default_pass_percentage';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Status'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'status';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  DataColumn(
                    label: const Text('Default'),
                    onSort: (_, asc) => setState(() {
                      _schemeSortBy = 'is_default';
                      _schemeSortAsc = asc;
                    }),
                  ),
                  const DataColumn(label: Text('Actions')),
                ],
                rows: pageSchemes.map((s) {
                  final sid = s['id'].toString();
                  final isSel = selectedScheme?['id']?.toString() == sid;
                  return DataRow(
                    selected: isSel,
                    onSelectChanged: (_) => setState(() => _selectedSchemeId = sid),
                    cells: [
                      DataCell(Text('${s['name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                      DataCell(Text('${s['grade_type']}')),
                      DataCell(Text('${(s['details'] as List? ?? []).length}')),
                      DataCell(Text('${s['default_pass_percentage']}%')),
                      DataCell(RaStatusChip('${s['status']}')),
                      DataCell(
                        IconButton(
                          tooltip: 'Set as Default Scheme',
                          icon: Icon(s['is_default'] == true ? Icons.radio_button_checked : Icons.radio_button_unchecked, color: RaPalette.primary),
                          onPressed: () async {
                            await RaApiService.instance.upsertGradingScheme({...s, 'is_default': true});
                            await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
                          },
                        ),
                      ),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _editSchemeDialog(s)),
                            IconButton(icon: const Icon(Icons.copy_rounded, size: 16, color: RaPalette.indigo), onPressed: () => _editSchemeDialog(s, true)),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 17, color: RaPalette.rose),
                              onPressed: s['is_default'] == true
                                  ? null
                                  : () async {
                                      await RaApiService.instance.deleteGradingScheme(sid);
                                      await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
                                    },
                            ),
                          ],
                        ),
                      ),
                    ],
                  );
                }).toList(),
              ),
            ),
          ),
        ),
        const SizedBox(height: 12),

        if (selectedScheme != null)
          RaResponsiveSplit(
            isWide: isWide,
            leftFlex: 7,
            rightFlex: 5,
            left: RaSectionCard(
              title: 'Grade Scale Tiers — ${selectedScheme['name']}',
              icon: Icons.format_list_numbered_rounded,
              trailing: ElevatedButton.icon(
                onPressed: () => _editTierDialog(selectedScheme),
                icon: const Icon(Icons.add_rounded, size: 15, color: Colors.white),
                label: const Text('Add Grade Tier', style: TextStyle(color: Colors.white, fontSize: 12)),
                style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
              ),
              child: RaStyledTable(
                isEmpty: details.isEmpty,
                child: ResizableDataTable(
                  headingRowHeight: 38,
                  dataRowMinHeight: 40,
                  sortColumnIndex: raSortColumnIndex(
                    const ['grade', 'min_percentage', 'max_percentage', 'grade_point', 'remarks', 'is_passing', null],
                    _tierSortBy,
                  ),
                  sortAscending: _tierSortAsc,
                  columns: [
                    DataColumn(
                      label: const Text('Grade'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'grade';
                        _tierSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Min %'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'min_percentage';
                        _tierSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Max %'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'max_percentage';
                        _tierSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Grade Pt'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'grade_point';
                        _tierSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Descriptor'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'remarks';
                        _tierSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Pass'),
                      onSort: (_, asc) => setState(() {
                        _tierSortBy = 'is_passing';
                        _tierSortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: raSortedItems(details.asMap().entries.toList(), (entry) {
                    if (_tierSortBy == 'is_passing') return entry.value['is_passing'] == true ? 1 : 0;
                    return entry.value[_tierSortBy] ?? '';
                  }, _tierSortAsc).map((entry) {
                    final idx = entry.key;
                    final d = entry.value;
                    return DataRow(cells: [
                      DataCell(RaStatusChip('${d['grade']}')),
                      DataCell(Text('${d['min_percentage']}%')),
                      DataCell(Text('${d['max_percentage']}%')),
                      DataCell(Text('${d['grade_point']}')),
                      DataCell(Text('${d['remarks'] ?? ''}')),
                      DataCell(RaStatusChip(d['is_passing'] == true ? 'PASS' : 'FAIL')),
                      DataCell(
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(icon: const Icon(Icons.edit_outlined, size: 16), onPressed: () => _editTierDialog(selectedScheme, idx)),
                            IconButton(
                              icon: const Icon(Icons.delete_outline, size: 16, color: RaPalette.rose),
                              onPressed: () async {
                                final updated = [...details]..removeAt(idx);
                                await RaApiService.instance.upsertGradingScheme({...selectedScheme, 'details': updated});
                                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(3);
                              },
                            ),
                          ],
                        ),
                      ),
                    ]);
                  }).toList(),
                ),
              ),
            ),
            right: Column(
              children: [
                RaSectionCard(
                  title: 'Live Score-to-Grade Simulator',
                  icon: Icons.calculate_outlined,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              initialValue: _simObtained.toString(),
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Obtained', border: OutlineInputBorder(), isDense: true),
                              onChanged: (v) => setState(() => _simObtained = double.tryParse(v) ?? 0),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: TextFormField(
                              initialValue: _simTotal.toString(),
                              keyboardType: TextInputType.number,
                              decoration: const InputDecoration(labelText: 'Total Marks', border: OutlineInputBorder(), isDense: true),
                              onChanged: (v) => setState(() => _simTotal = double.tryParse(v) ?? 100),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      RaStatusChip('${simPct.toStringAsFixed(2)}% → Grade ${matchedGrade?['grade'] ?? 'N/A'} (GP ${matchedGrade?['grade_point'] ?? 0})'),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                RaDonutCard(title: 'Band Span Overview', centerTop: '${details.length}', centerBottom: 'Tiers', slices: donutSlices),
                const SizedBox(height: 12),
                RaSectionCard(
                  title: 'Grading & Promotion Rules',
                  icon: Icons.rule_rounded,
                  child: Column(
                    children: [
                      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Calculate Grade Directly from %'), value: rulesJson['calculate_from_pct'] != false, onChanged: (v) => _updateSchemeRule(selectedScheme, 'rules_json', 'calculate_from_pct', v)),
                      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Apply Rounding Before Grade Lookup'), value: rulesJson['apply_rounding_before_grade'] == true, onChanged: (v) => _updateSchemeRule(selectedScheme, 'rules_json', 'apply_rounding_before_grade', v)),
                      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Show Grade Points / CGPA on Report'), value: rulesJson['show_grade_points'] != false, onChanged: (v) => _updateSchemeRule(selectedScheme, 'rules_json', 'show_grade_points', v)),
                      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Fail Overall If Any Mandatory Subject Fails'), value: promoJson['fail_if_any_subject_fails'] == true, onChanged: (v) => _updateSchemeRule(selectedScheme, 'promotion_rules_json', 'fail_if_any_subject_fails', v)),
                      SwitchListTile(dense: true, contentPadding: EdgeInsets.zero, title: const Text('Allow Compartment Promotion with Remedial'), value: promoJson['promote_with_compartment'] != false, onChanged: (v) => _updateSchemeRule(selectedScheme, 'promotion_rules_json', 'promote_with_compartment', v)),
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
