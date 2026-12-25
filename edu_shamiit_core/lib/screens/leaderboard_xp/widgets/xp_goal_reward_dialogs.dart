import 'package:flutter/material.dart';
import '../../../constants/app_fonts.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/leaderboard_xp_models.dart';
import '../services/leaderboard_xp_api_service.dart';
import 'xp_theme_and_header.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// 1. Create / Edit Goal & OKR Dialog (with dynamic Key Results + ERP metric binding)
class CreateGoalDialog extends StatefulWidget {
  final XpFilterOptions options;
  final String initialRecipientType;
  final Map<String, dynamic>? existingGoal;
  final VoidCallback onCreated;

  const CreateGoalDialog({
    super.key,
    required this.options,
    required this.initialRecipientType,
    this.existingGoal,
    required this.onCreated,
  });

  @override
  State<CreateGoalDialog> createState() => _CreateGoalDialogState();
}

class _KrDraft {
  final TextEditingController title = TextEditingController();
  final TextEditingController target = TextEditingController(text: '100');
  final TextEditingController unit = TextEditingController(text: '%');
  final TextEditingController weight = TextEditingController(text: '1');
  String metricSource = 'MANUAL';

  void dispose() {
    title.dispose();
    target.dispose();
    unit.dispose();
    weight.dispose();
  }
}

class _CreateGoalDialogState extends State<CreateGoalDialog> {
  final _api = LeaderboardXpApiService.instance;
  final _formKey = GlobalKey<FormState>();

  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _targetCtrl = TextEditingController(text: '100');
  final _unitCtrl = TextEditingController(text: '%');
  final _xpCtrl = TextEditingController(text: '300');

  late String _recipientType;
  String? _categoryCode;
  String? _financialYear;
  String _icon = '🎯';
  String _statusCode = 'ON_TRACK';
  DateTime _startDate = DateTime.now();
  DateTime _endDate = DateTime.now().add(const Duration(days: 60));
  bool _evidenceRequired = false;
  bool _approvalRequired = false;
  bool _isFeatured = false;
  bool _saving = false;

  final List<_KrDraft> _krs = [_KrDraft()];

  @override
  void initState() {
    super.initState();
    final ex = widget.existingGoal;
    if (ex != null) {
      _titleCtrl.text = ex['title']?.toString() ?? '';
      _descCtrl.text = ex['description']?.toString() ?? '';
      _targetCtrl.text = (ex['target_value'] ?? 100).toString();
      _unitCtrl.text = ex['measurement_unit']?.toString() ?? '%';
      _xpCtrl.text = (ex['xp_reward'] ?? 300).toString();
      _recipientType = ex['recipient_type_code']?.toString() ?? 'STUDENT';
      _categoryCode = ex['category_code']?.toString();
      _financialYear = ex['academic_year']?.toString();
      _icon = xpSafeEmoji(ex['icon']?.toString(), '🎯');
      _statusCode = ex['status_code']?.toString() ?? 'ON_TRACK';
      _evidenceRequired = ex['evidence_required'] == true;
      _approvalRequired = ex['approval_required'] == true;
      _isFeatured = ex['is_featured'] == true;
    } else {
      _recipientType =
          (widget.initialRecipientType == 'ALL' || widget.initialRecipientType == 'STAFF_ALL')
              ? 'STUDENT'
              : widget.initialRecipientType;
      final cats = widget.options.lookup('GOAL_CATEGORY');
      if (cats.isNotEmpty) _categoryCode = cats.first.code;
      final years = widget.options.lookup('ACADEMIC_YEAR');
      if (years.isNotEmpty) _financialYear = years.first.label;
    }
  }

  @override
  void dispose() {
    _titleCtrl.dispose();
    _descCtrl.dispose();
    _targetCtrl.dispose();
    _unitCtrl.dispose();
    _xpCtrl.dispose();
    for (final k in _krs) {
      k.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (_formKey.currentState?.validate() != true) return;
    setState(() => _saving = true);
    try {
      final validKrs = _krs
          .where((k) => k.title.text.trim().isNotEmpty)
          .map((k) => {
                'title': k.title.text.trim(),
                'baseline_value': 0,
                'target_value': double.tryParse(k.target.text.trim()) ?? 100.0,
                'unit': k.unit.text.trim().isEmpty ? '%' : k.unit.text.trim(),
                'weight': double.tryParse(k.weight.text.trim()) ?? 1.0,
                'metric_source': k.metricSource,
              })
          .toList();

      final payload = {
        'title': _titleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'icon': xpSafeEmoji(_icon, '🎯'),
        'category_code': _categoryCode ?? 'ACADEMIC_EXCELLENCE',
        'recipient_type_code': _recipientType,
        'academic_year': _financialYear ?? '2026-27',
        'status_code': _statusCode,
        'start_date': _startDate.toIso8601String().split('T').first,
        'end_date': _endDate.toIso8601String().split('T').first,
        'baseline_value': 0,
        'target_value': double.tryParse(_targetCtrl.text.trim()) ?? 100.0,
        'measurement_unit': _unitCtrl.text.trim().isEmpty ? '%' : _unitCtrl.text.trim(),
        'xp_reward': int.tryParse(_xpCtrl.text.trim()) ?? 300,
        'evidence_required': _evidenceRequired,
        'approval_required': _approvalRequired,
        'is_featured': _isFeatured,
        if (widget.existingGoal == null) 'key_results': validKrs,
      };

      if (widget.existingGoal != null) {
        await _api.updateGoal(widget.existingGoal!['id'].toString(), payload);
      } else {
        await _api.createGoal(payload);
      }

      if (mounted) {
        Navigator.pop(context);
        widget.onCreated();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to save goal: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final cats = widget.options.lookup('GOAL_CATEGORY');
    final rTypes = widget.options
        .lookup('RECIPIENT_TYPE')
        .where((r) => r.code.toUpperCase() != 'INSTITUTION')
        .toList();
    final financialYears = widget.options.lookup('ACADEMIC_YEAR');
    final statuses = widget.options.lookup('GOAL_STATUS');
    final isEdit = widget.existingGoal != null;

    return XpPremiumDialog(
      icon: Icons.track_changes_rounded,
      title: isEdit ? 'Edit Performance Goal / OKR' : 'Create Performance Goal / OKR',
      subtitle: 'Define measurable objectives, key results, and milestone XP rewards',
      headerGradient: XpPalette.primaryRankGradient,
      maxWidth: 660,
      body: Form(
        key: _formKey,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: 96,
                  child: XpIconPickerField(value: _icon, onChanged: (v) => setState(() => _icon = v)),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextFormField(
                    controller: _titleCtrl,
                    style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600),
                    decoration: xpInputDecoration(c, 'Goal / Objective Title *', prefixIcon: Icons.flag_rounded),
                    validator: (v) => v == null || v.trim().length < 3 ? 'Title is required' : null,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _descCtrl,
              maxLines: 2,
              style: TextStyle(color: c.textPrimary),
              decoration: xpInputDecoration(c, 'Description & Expected Outcome'),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                    value: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                    decoration: xpInputDecoration(c, 'Goal Category *'),
                    items: cats.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
                    onChanged: (v) => setState(() => _categoryCode = v),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                    value: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                    decoration: xpInputDecoration(c, 'Target Audience *'),
                    items: rTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                    onChanged: (v) => setState(() => _recipientType = v ?? 'STUDENT'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                if (isEdit && statuses.isNotEmpty) ...[
                  Expanded(
                    flex: 2,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      initialValue: statuses.any((s) => s.code == _statusCode) ? _statusCode : statuses.first.code,
                      value: statuses.any((s) => s.code == _statusCode) ? _statusCode : statuses.first.code,
                      decoration: xpInputDecoration(c, 'Status'),
                      items: statuses.map((s) => DropdownMenuItem(value: s.code, child: Text(s.label))).toList(),
                      onChanged: (v) => setState(() => _statusCode = v ?? _statusCode),
                    ),
                  ),
                  const SizedBox(width: 10),
                ] else if (financialYears.isNotEmpty) ...[
                  Expanded(
                    flex: 2,
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      initialValue: financialYears.any((y) => y.label == _financialYear) ? _financialYear : null,
                      value: financialYears.any((y) => y.label == _financialYear) ? _financialYear : null,
                      decoration: xpInputDecoration(c, 'Financial Year'),
                      items: financialYears.map((y) => DropdownMenuItem(value: y.label, child: Text(y.label))).toList(),
                      onChanged: (v) => setState(() => _financialYear = v),
                    ),
                  ),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: TextFormField(
                    controller: _targetCtrl,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: c.textPrimary),
                    decoration: xpInputDecoration(c, 'Target'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _unitCtrl,
                    style: TextStyle(color: c.textPrimary),
                    decoration: xpInputDecoration(c, 'Unit'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: TextFormField(
                    controller: _xpCtrl,
                    keyboardType: TextInputType.number,
                    style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
                    decoration: xpInputDecoration(c, 'XP Reward *'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_rounded, size: 16),
                    label: Text('Start: ${_startDate.toIso8601String().split('T').first}'),
                    onPressed: () async {
                      final d = await showDatePicker(context: context, initialDate: _startDate, firstDate: DateTime(2024), lastDate: DateTime(2030));
                      if (d != null) setState(() => _startDate = d);
                    },
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: OutlinedButton.icon(
                    icon: const Icon(Icons.event_available_rounded, size: 16),
                    label: Text('Due: ${_endDate.toIso8601String().split('T').first}'),
                    onPressed: () async {
                      final d = await showDatePicker(context: context, initialDate: _endDate, firstDate: DateTime(2024), lastDate: DateTime(2030));
                      if (d != null) setState(() => _endDate = d);
                    },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                XpPillToggle(label: 'Require Evidence', selected: _evidenceRequired, onTap: () => setState(() => _evidenceRequired = !_evidenceRequired)),
                XpPillToggle(label: 'Require Reviewer Approval', selected: _approvalRequired, onTap: () => setState(() => _approvalRequired = !_approvalRequired)),
                XpPillToggle(label: 'Featured Goal', selected: _isFeatured, onTap: () => setState(() => _isFeatured = !_isFeatured)),
              ],
            ),
            if (!isEdit) ...[
              const Divider(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text('Measurable Key Results (OKRs)', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 13.5, color: c.textPrimary)),
                  ),
                  TextButton.icon(
                    onPressed: () => setState(() => _krs.add(_KrDraft())),
                    icon: const Icon(Icons.add_circle_outline, size: 16),
                    label: const Text('Add Key Result'),
                  ),
                ],
              ),
              ..._krs.asMap().entries.map((entry) {
                final i = entry.key;
                final kr = entry.value;
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: c.paleSurface,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: c.blueBorder),
                  ),
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: TextField(
                              controller: kr.title,
                              style: TextStyle(color: c.textPrimary),
                              decoration: xpInputDecoration(c, 'Key Result #${i + 1}'),
                            ),
                          ),
                          if (_krs.length > 1)
                            IconButton(
                              icon: const Icon(Icons.delete_outline, color: XpPalette.rose, size: 18),
                              onPressed: () => setState(() => _krs.removeAt(i).dispose()),
                            ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            flex: 2,
                            child: AppSearchableDropdownFormField<String>.fromMenuItems(
                              initialValue: kr.metricSource,
                              value: kr.metricSource,
                              isDense: true,
                              decoration: xpInputDecoration(c, 'Metric Source'),
                              items: SystemLookupService.instance.cachedOptions('XP_TRACKING_MODE', platformMode: false, fallback: const [SystemLookupOption(code: 'MANUAL', label: 'Manual Entry'), SystemLookupOption(code: 'ERP_ATTENDANCE', label: 'ERP Attendance'), SystemLookupOption(code: 'ERP_EXAMS', label: 'ERP Exams Avg'), SystemLookupOption(code: 'ERP_HOMEWORK', label: 'ERP Homework'), SystemLookupOption(code: 'ERP_TRAINING', label: 'HR Training')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                              onChanged: (v) => setState(() => kr.metricSource = v ?? 'MANUAL'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(child: TextField(controller: kr.target, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Target'))),
                          const SizedBox(width: 8),
                          Expanded(child: TextField(controller: kr.unit, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Unit'))),
                        ],
                      ),
                    ],
                  ),
                );
              }),
            ],
          ],
        ),
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _saving ? null : _submit,
          icon: Icon(isEdit ? Icons.save_rounded : Icons.add_task_rounded, size: 17),
          label: Text(_saving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Create Goal')),
          style: ElevatedButton.styleFrom(
            backgroundColor: XpPalette.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

/// 2. Goal & OKR Detail Drawer (ERP Sync, Full KR & Milestone CRUD, Progress + Evidence, Complete)
class GoalDetailDrawer extends StatefulWidget {
  final String goalId;
  final bool canManage;
  final VoidCallback onChanged;

  const GoalDetailDrawer({
    super.key,
    required this.goalId,
    required this.canManage,
    required this.onChanged,
  });

  @override
  State<GoalDetailDrawer> createState() => _GoalDetailDrawerState();
}

class _GoalDetailDrawerState extends State<GoalDetailDrawer> {
  final _api = LeaderboardXpApiService.instance;
  final _commentCtrl = TextEditingController();
  bool _loading = true;
  bool _syncing = false;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _commentCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _api.getGoalDetail(widget.goalId);
      if (mounted) setState(() { _data = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _syncErp() async {
    setState(() => _syncing = true);
    try {
      final res = await _api.syncGoalFromErp(widget.goalId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('ERP Sync complete: ${res['synced_key_results'] ?? 0} Key Results updated')),
        );
        await _load();
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('ERP Sync error: $e')));
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _recordProgress({String? krId, String? krTitle, double? currentVal}) async {
    final valCtrl = TextEditingController(text: (currentVal ?? 0).toString());
    final notesCtrl = TextEditingController();
    XpUploadedEvidence? uploaded;
    String? errMsg;
    bool saving = false;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.trending_up_rounded,
            title: krTitle != null ? 'Update KR: $krTitle' : 'Update Goal Progress',
            subtitle: 'Record metric value & optional supporting proof',
            maxWidth: 520,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: valCtrl,
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
                  decoration: xpInputDecoration(c, 'New Metric Value *', prefixIcon: Icons.analytics_outlined),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  style: TextStyle(color: c.textPrimary),
                  decoration: xpInputDecoration(c, 'Progress Notes', hint: 'Summarize completed tasks or milestones...'),
                ),
                const SizedBox(height: 14),
                XpEvidenceUploadField(
                  label: 'Attach Proof / Evidence Photo or File',
                  onChanged: (ev) => setS(() => uploaded = ev),
                ),
                if (errMsg != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: XpPalette.rose.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10), border: Border.all(color: XpPalette.rose.withValues(alpha: 0.4))),
                    child: Text(errMsg!, style: const TextStyle(fontSize: 12, color: XpPalette.rose, fontWeight: FontWeight.w700)),
                  ),
                ],
              ],
            ),
            actions: [
              OutlinedButton(onPressed: saving ? null : () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton.icon(
                onPressed: saving
                    ? null
                    : () async {
                        final parsed = double.tryParse(valCtrl.text.trim());
                        if (parsed == null) {
                          setS(() => errMsg = 'Enter a valid numeric metric value.');
                          return;
                        }
                        setS(() {
                          saving = true;
                          errMsg = null;
                        });
                        try {
                          await _api.recordGoalProgress(widget.goalId, {
                            if (krId != null) 'key_result_id': krId,
                            'new_value': parsed,
                            'notes': notesCtrl.text.trim(),
                            if (uploaded != null) 'evidence_url': uploaded!.fileUrl,
                            if (uploaded?.documentId != null) 'evidence_document_id': uploaded!.documentId,
                          });
                          if (ctx.mounted) Navigator.pop(ctx, true);
                        } catch (e) {
                          if (ctx.mounted) {
                            setS(() {
                              saving = false;
                              errMsg = e.toString().replaceFirst('Exception: ', '');
                            });
                          }
                        }
                      },
                icon: const Icon(Icons.save_rounded, size: 16),
                label: Text(saving ? 'Saving...' : 'Save Progress'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: XpPalette.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ],
          );
        },
      ),
    );
    if (saved == true && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Progress saved')));
      _load();
      widget.onChanged();
    }
  }

  Future<void> _upsertKeyResult({Map? existing}) async {
    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final tgtCtrl = TextEditingController(text: (existing?['target_value'] ?? 100).toString());
    final unitCtrl = TextEditingController(text: existing?['unit']?.toString() ?? '%');
    String metricSource = existing?['metric_source']?.toString() ?? 'MANUAL';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.checklist_rtl_rounded,
            title: existing == null ? 'Add Key Result' : 'Edit Key Result',
            subtitle: 'Bind KPI target and ERP data source',
            maxWidth: 480,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(controller: titleCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Key Result Title *')),
                const SizedBox(height: 12),
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: metricSource,
                  value: metricSource,
                  decoration: xpInputDecoration(c, 'Metric Source'),
                  items: SystemLookupService.instance.cachedOptions('XP_TRACKING_MODE', platformMode: false, fallback: const [SystemLookupOption(code: 'MANUAL', label: 'Manual Entry'), SystemLookupOption(code: 'ERP_ATTENDANCE', label: 'ERP Attendance'), SystemLookupOption(code: 'ERP_EXAMS', label: 'ERP Exams Avg'), SystemLookupOption(code: 'ERP_HOMEWORK', label: 'ERP Homework'), SystemLookupOption(code: 'ERP_TRAINING', label: 'HR Training')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setS(() => metricSource = v ?? 'MANUAL'),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: tgtCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Target'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: unitCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Unit'))),
                  ],
                ),
              ],
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, titleCtrl.text.trim().length >= 2),
                style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                child: const Text('Save Key Result'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      final payload = {
        'title': titleCtrl.text.trim(),
        'metric_source': metricSource,
        'target_value': double.tryParse(tgtCtrl.text.trim()) ?? 100.0,
        'unit': unitCtrl.text.trim().isEmpty ? '%' : unitCtrl.text.trim(),
      };
      if (existing != null) {
        await _api.updateGoalKeyResult(widget.goalId, existing['id'].toString(), payload);
      } else {
        await _api.addGoalKeyResult(widget.goalId, payload);
      }
      _load();
      widget.onChanged();
    }
  }

  Future<void> _upsertMilestone({Map? existing}) async {
    final titleCtrl = TextEditingController(text: existing?['title']?.toString() ?? '');
    final pctCtrl = TextEditingController(text: (existing?['target_pct'] ?? 50).toString());
    final xpCtrl = TextEditingController(text: (existing?['xp_reward'] ?? 50).toString());
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final c = XpThemeColors.of(ctx);
        return XpPremiumDialog(
          icon: Icons.flag_circle_rounded,
          title: existing == null ? 'Add Goal Milestone' : 'Edit Milestone',
          subtitle: 'Checkpoint bonus XP awarded upon milestone approval',
          maxWidth: 460,
          body: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(controller: titleCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Milestone Title *')),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(child: TextField(controller: pctCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Target % (e.g. 50)'))),
                  const SizedBox(width: 10),
                  Expanded(child: TextField(controller: xpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Bonus XP'))),
                ],
              ),
            ],
          ),
          actions: [
            OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, titleCtrl.text.trim().isNotEmpty),
              style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
              child: const Text('Save Milestone'),
            ),
          ],
        );
      },
    );
    if (ok == true) {
      final payload = {
        'title': titleCtrl.text.trim(),
        'target_pct': double.tryParse(pctCtrl.text.trim()) ?? 50.0,
        'xp_reward': int.tryParse(xpCtrl.text.trim()) ?? 50,
      };
      if (existing != null) {
        await _api.updateGoalMilestone(widget.goalId, existing['id'].toString(), payload);
      } else {
        await _api.addGoalMilestone(widget.goalId, payload);
      }
      _load();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final goal = (_data['goal'] as Map?) ?? {};
    final krs = (_data['key_results'] as List?) ?? [];
    final milestones = (_data['milestones'] as List?) ?? [];
    final updates = (_data['progress_updates'] as List?) ?? [];
    final comments = (_data['comments'] as List?) ?? [];
    final pct = (goal['progress_pct'] as num?)?.toDouble() ?? 0.0;

    return Container(
      width: MediaQuery.sizeOf(context).width > 600 ? 560 : MediaQuery.sizeOf(context).width * 0.94,
      color: c.bg,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: const BoxDecoration(gradient: XpPalette.heroGradient),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(xpSafeEmoji(goal['icon']?.toString(), '🎯'), style: const TextStyle(fontSize: 28)),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              goal['title']?.toString() ?? '',
                              style: const TextStyle(fontFamily: AppFonts.heading, fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                            ),
                          ),
                          IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        '${goal['category_code'] ?? ''} • Owner: ${goal['owner_name'] ?? 'Admin'} • Reward: +${goal['xp_reward'] ?? 0} XP',
                        style: const TextStyle(color: Colors.white70, fontSize: 12),
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: XpProgressBar(pct: pct, color: Colors.amberAccent, height: 9)),
                          const SizedBox(width: 10),
                          Text('${pct.round()}%', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          ElevatedButton.icon(
                            onPressed: _syncing ? null : _syncErp,
                            icon: const Icon(Icons.sync_rounded, size: 15),
                            label: Text(_syncing ? 'Syncing...' : 'Sync from ERP'),
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.white, foregroundColor: XpPalette.indigo),
                          ),
                          ElevatedButton.icon(
                            onPressed: () => _recordProgress(currentVal: (goal['current_value'] as num?)?.toDouble()),
                            icon: const Icon(Icons.trending_up_rounded, size: 15),
                            label: const Text('Update Progress'),
                            style: ElevatedButton.styleFrom(backgroundColor: Colors.white.withValues(alpha: 0.2), foregroundColor: Colors.white),
                          ),
                          if (widget.canManage && goal['status_code'] != 'COMPLETED')
                            ElevatedButton.icon(
                              onPressed: () async {
                                final messenger = ScaffoldMessenger.of(context);
                                await _api.completeGoal(widget.goalId);
                                if (mounted) {
                                  messenger.showSnackBar(const SnackBar(content: Text('Goal completed & XP awarded!')));
                                  _load();
                                  widget.onChanged();
                                }
                              },
                              icon: const Icon(Icons.check_circle_rounded, size: 15),
                              label: const Text('Complete & Award XP'),
                              style: ElevatedButton.styleFrom(backgroundColor: XpPalette.emerald, foregroundColor: Colors.white),
                            ),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        XpSectionCard(
                          title: 'Key Results (${krs.length})',
                          trailing: widget.canManage
                              ? TextButton.icon(onPressed: () => _upsertKeyResult(), icon: const Icon(Icons.add, size: 16), label: const Text('Add KR'))
                              : null,
                          child: krs.isEmpty
                              ? Text('Single-metric goal. Click Update Progress above.', style: TextStyle(fontSize: 12, color: c.textMuted))
                              : Column(
                                  children: krs.map((kr) {
                                    final krPct = (kr['progress_pct'] as num?)?.toDouble() ?? 0.0;
                                    return Padding(
                                      padding: const EdgeInsets.only(bottom: 10),
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Expanded(
                                                child: Text(kr['title']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: c.textPrimary)),
                                              ),
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(8), border: Border.all(color: c.blueBorder)),
                                                child: Text(kr['metric_source']?.toString() ?? 'MANUAL', style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: XpPalette.primary)),
                                              ),
                                              const SizedBox(width: 4),
                                              TextButton(
                                                onPressed: () => _recordProgress(
                                                  krId: kr['id'].toString(),
                                                  krTitle: kr['title']?.toString(),
                                                  currentVal: (kr['current_value'] as num?)?.toDouble(),
                                                ),
                                                child: const Text('Update', style: TextStyle(fontSize: 11)),
                                              ),
                                              if (widget.canManage) ...[
                                                IconButton(
                                                  icon: Icon(Icons.edit_outlined, size: 15, color: c.textSecondary),
                                                  onPressed: () => _upsertKeyResult(existing: kr as Map),
                                                ),
                                                IconButton(
                                                  icon: const Icon(Icons.delete_outline, size: 15, color: XpPalette.rose),
                                                  onPressed: () async {
                                                    final confirm = await showXpConfirmReasonDialog(
                                                      context,
                                                      title: 'Delete Key Result',
                                                      message: 'Remove Key Result "${kr['title']}" from this objective?',
                                                      confirmLabel: 'Delete KR',
                                                      icon: Icons.delete_outline_rounded,
                                                    );
                                                    if (confirm == null) return;
                                                    await _api.deleteGoalKeyResult(widget.goalId, kr['id'].toString());
                                                    _load();
                                                    widget.onChanged();
                                                  },
                                                ),
                                              ],
                                            ],
                                          ),
                                          Row(
                                            children: [
                                              Expanded(child: XpProgressBar(pct: krPct, color: XpPalette.primary)),
                                              const SizedBox(width: 8),
                                              Text('${kr['current_value'] ?? 0} / ${kr['target_value'] ?? 100} ${kr['unit'] ?? ''} (${krPct.round()}%)',
                                                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: c.textSecondary)),
                                            ],
                                          ),
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                ),
                        ),
                        const SizedBox(height: 12),
                        XpSectionCard(
                          title: 'Milestones (${milestones.length})',
                          trailing: widget.canManage
                              ? TextButton.icon(onPressed: () => _upsertMilestone(), icon: const Icon(Icons.add, size: 16), label: const Text('Add'))
                              : null,
                          child: milestones.isEmpty
                              ? Text('No milestones defined yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                              : Column(
                                  children: milestones.map((m) {
                                    final st = m['status']?.toString() ?? 'PENDING';
                                    return ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      title: Text('${m['title']} (at ${m['target_pct']}%)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                      subtitle: Text('+${m['xp_reward'] ?? 0} XP Bonus', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                      trailing: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          if (widget.canManage && st == 'PENDING')
                                            ElevatedButton(
                                              onPressed: () async {
                                                await _api.approveGoalMilestone(widget.goalId, m['id'].toString());
                                                _load();
                                                widget.onChanged();
                                              },
                                              style: ElevatedButton.styleFrom(backgroundColor: XpPalette.emerald, foregroundColor: Colors.white),
                                              child: const Text('Approve', style: TextStyle(fontSize: 11)),
                                            )
                                          else
                                            XpStatusPill(status: st),
                                          if (widget.canManage) ...[
                                            IconButton(
                                              icon: Icon(Icons.edit_outlined, size: 15, color: c.textSecondary),
                                              onPressed: () => _upsertMilestone(existing: m as Map),
                                            ),
                                            IconButton(
                                              icon: const Icon(Icons.delete_outline, size: 15, color: XpPalette.rose),
                                              onPressed: () async {
                                                final confirm = await showXpConfirmReasonDialog(
                                                  context,
                                                  title: 'Delete Milestone',
                                                  message: 'Remove milestone "${m['title']}"?',
                                                  confirmLabel: 'Delete Milestone',
                                                  icon: Icons.delete_outline_rounded,
                                                );
                                                if (confirm == null) return;
                                                await _api.deleteGoalMilestone(widget.goalId, m['id'].toString());
                                                _load();
                                                widget.onChanged();
                                              },
                                            ),
                                          ],
                                        ],
                                      ),
                                    );
                                  }).toList(),
                                ),
                        ),
                        const SizedBox(height: 12),
                        XpSectionCard(
                          title: 'Check-In Updates (${updates.length})',
                          child: updates.isEmpty
                              ? Text('No progress updates recorded yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                              : Column(
                                  children: updates
                                      .take(5)
                                      .map((u) => ListTile(
                                            dense: true,
                                            contentPadding: EdgeInsets.zero,
                                            title: Text('${u['updated_by_name'] ?? 'User'}: ${u['previous_value']} -> ${u['new_value']}',
                                                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                            subtitle: Text(u['notes']?.toString() ?? '', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                            trailing: XpStatusPill(status: u['approval_status']?.toString() ?? 'APPROVED'),
                                          ))
                                      .toList(),
                                ),
                        ),
                        const SizedBox(height: 12),
                        XpSectionCard(
                          title: 'Discussion & Reviews (${comments.length})',
                          child: Column(
                            children: [
                              ...comments.map((cm) => Container(
                                    margin: const EdgeInsets.only(bottom: 6),
                                    padding: const EdgeInsets.all(8),
                                    decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(10), border: Border.all(color: c.blueBorder)),
                                    child: Row(
                                      children: [
                                        Expanded(
                                          child: Text('${cm['author_name'] ?? 'User'}: ${cm['comment_text'] ?? ''}',
                                              style: TextStyle(fontSize: 12, color: c.textPrimary)),
                                        ),
                                      ],
                                    ),
                                  )),
                              Row(
                                children: [
                                  Expanded(
                                    child: TextField(
                                      controller: _commentCtrl,
                                      decoration: const InputDecoration(hintText: 'Add review note or comment...', isDense: true, border: OutlineInputBorder()),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  IconButton(
                                    icon: const Icon(Icons.send_rounded, color: XpPalette.primary),
                                    onPressed: () async {
                                      if (_commentCtrl.text.trim().isEmpty) return;
                                      await _api.addGoalComment(widget.goalId, _commentCtrl.text.trim());
                                      _commentCtrl.clear();
                                      _load();
                                    },
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
    );
  }
}

/// 3. Create / Edit Achievement Dialog
class CreateAchievementDialog extends StatefulWidget {
  final XpFilterOptions options;
  final String initialRecipientType;
  final Map<String, dynamic>? existingAchievement;
  final VoidCallback onCreated;

  const CreateAchievementDialog({
    super.key,
    required this.options,
    required this.initialRecipientType,
    this.existingAchievement,
    required this.onCreated,
  });

  @override
  State<CreateAchievementDialog> createState() => _CreateAchievementDialogState();
}

class _CreateAchievementDialogState extends State<CreateAchievementDialog> {
  final _api = LeaderboardXpApiService.instance;
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _criteriaCtrl = TextEditingController();
  final _xpCtrl = TextEditingController(text: '200');
  String _icon = '🏅';

  late String _recipientType;
  String? _categoryCode;
  String? _rarity;
  bool _isAuto = false;
  bool _reqEvidence = false;
  bool _isFeatured = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final ex = widget.existingAchievement;
    if (ex != null) {
      _nameCtrl.text = ex['name']?.toString() ?? '';
      _descCtrl.text = ex['description']?.toString() ?? '';
      _criteriaCtrl.text = ex['criteria']?.toString() ?? '';
      _icon = xpSafeEmoji(ex['icon']?.toString(), '🏅');
      _xpCtrl.text = (ex['xp_reward'] ?? 200).toString();
      _recipientType = ex['recipient_type']?.toString() ?? 'STUDENT';
      _categoryCode = ex['category_code']?.toString();
      _rarity = (ex['rarity']?.toString() ?? 'COMMON').toUpperCase();
      _isAuto = ex['is_automatic'] == true;
      _reqEvidence = ex['requires_evidence'] == true;
      _isFeatured = ex['is_featured'] == true;
    } else {
      _recipientType =
          (widget.initialRecipientType == 'ALL' || widget.initialRecipientType == 'STAFF_ALL')
              ? 'STUDENT'
              : widget.initialRecipientType;
      final cats = widget.options.lookup('ACHIEVEMENT_CATEGORY');
      if (cats.isNotEmpty) _categoryCode = cats.first.code;
      final rarities = widget.options.lookup('ACHIEVEMENT_RARITY');
      if (rarities.isNotEmpty) _rarity = rarities.first.code;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final cats = widget.options.lookup('ACHIEVEMENT_CATEGORY');
    final rarities = widget.options.lookup('ACHIEVEMENT_RARITY');
    final rTypes = widget.options
        .lookup('RECIPIENT_TYPE')
        .where((r) => r.code.toUpperCase() != 'INSTITUTION')
        .toList();
    final isEdit = widget.existingAchievement != null;

    return XpPremiumDialog(
      icon: Icons.verified_rounded,
      title: isEdit ? 'Edit Achievement Badge' : 'Create Achievement Badge',
      subtitle: 'Configure eligibility criteria, rarity tier, and XP bonus',
      maxWidth: 540,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              SizedBox(
                width: 96,
                child: XpIconPickerField(value: _icon, onChanged: (v) => setState(() => _icon = v)),
              ),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _nameCtrl, style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600), decoration: xpInputDecoration(c, 'Achievement Title *'))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(controller: _descCtrl, maxLines: 2, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Description')),
          const SizedBox(height: 12),
          TextField(controller: _criteriaCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Eligibility Criteria *')),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                  value: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                  decoration: xpInputDecoration(c, 'Category'),
                  items: cats.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
                  onChanged: (v) => setState(() => _categoryCode = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: rarities.any((r) => r.code.toUpperCase() == (_rarity ?? '').toUpperCase()) ? _rarity?.toUpperCase() : null,
                  value: rarities.any((r) => r.code.toUpperCase() == (_rarity ?? '').toUpperCase()) ? _rarity?.toUpperCase() : null,
                  decoration: xpInputDecoration(c, 'Rarity'),
                  items: rarities.map((r) => DropdownMenuItem(value: r.code.toUpperCase(), child: Text(r.label))).toList(),
                  onChanged: (v) => setState(() => _rarity = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                  value: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                  decoration: xpInputDecoration(c, 'Recipient Group'),
                  items: rTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                  onChanged: (v) => setState(() => _recipientType = v ?? 'STUDENT'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _xpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700), decoration: xpInputDecoration(c, 'Bonus XP'))),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
            child: Column(
              children: [
                SwitchListTile(dense: true, title: Text('Require Evidence Submission', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _reqEvidence, onChanged: (v) => setState(() => _reqEvidence = v)),
                SwitchListTile(dense: true, title: Text('Automatic Rule Unlock', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _isAuto, onChanged: (v) => setState(() => _isAuto = v)),
                SwitchListTile(dense: true, title: Text('Featured Spotlight Badge', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _isFeatured, onChanged: (v) => setState(() => _isFeatured = v)),
              ],
            ),
          ),
        ],
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _saving
              ? null
              : () async {
                  if (_nameCtrl.text.trim().length < 2) return;
                  final nav = Navigator.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _saving = true);
                  try {
                    final payload = {
                      'name': _nameCtrl.text.trim(),
                      'description': _descCtrl.text.trim(),
                      'criteria': _criteriaCtrl.text.trim(),
                      'icon': xpSafeEmoji(_icon, '🏅'),
                      'category_code': _categoryCode ?? 'ACADEMIC_HONORS',
                      'rarity': (_rarity ?? 'COMMON').toLowerCase(),
                      'recipient_type': _recipientType,
                      'xp_reward': int.tryParse(_xpCtrl.text.trim()) ?? 200,
                      'is_automatic': _isAuto,
                      'requires_evidence': _reqEvidence,
                      'is_featured': _isFeatured,
                    };
                    if (isEdit) {
                      await _api.updateAchievement(widget.existingAchievement!['id'].toString(), payload);
                    } else {
                      await _api.createAchievement(payload);
                    }
                    if (mounted) {
                      nav.pop();
                      widget.onCreated();
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() => _saving = false);
                      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
                    }
                  }
                },
          icon: const Icon(Icons.verified_rounded, size: 17),
          label: Text(_saving ? 'Saving...' : (isEdit ? 'Save Badge' : 'Create Badge')),
          style: ElevatedButton.styleFrom(
            backgroundColor: XpPalette.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

/// 4. Award / Nominate Achievement Dialog
class NominateAwardAchievementDialog extends StatefulWidget {
  final String achievementId;
  final String achievementName;
  final String recipientType;
  final VoidCallback onAwarded;

  const NominateAwardAchievementDialog({
    super.key,
    required this.achievementId,
    required this.achievementName,
    required this.recipientType,
    required this.onAwarded,
  });

  @override
  State<NominateAwardAchievementDialog> createState() => _NominateAwardAchievementDialogState();
}

class _NominateAwardAchievementDialogState extends State<NominateAwardAchievementDialog> {
  final _api = LeaderboardXpApiService.instance;
  bool _loading = true;
  bool _saving = false;
  List<Map<String, dynamic>> _recipients = [];
  String? _selectedId;
  XpUploadedEvidence? _uploaded;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final res = await _api.getLeaderboard(recipientType: widget.recipientType, pageSize: 50);
      final items = (res['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) {
        setState(() {
          _recipients = items;
          if (items.isNotEmpty) _selectedId = items.first['id']?.toString();
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return XpPremiumDialog(
      icon: Icons.workspace_premium_rounded,
      title: 'Award "${widget.achievementName}"',
      subtitle: 'Recognize a participant with XP bonus & optional proof attachment',
      maxWidth: 490,
      body: _loading
          ? const SizedBox(height: 110, child: Center(child: CircularProgressIndicator()))
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: _selectedId,
                  value: _selectedId,
                  decoration: xpInputDecoration(c, 'Select Recipient *', prefixIcon: Icons.person_search_rounded),
                  items: _recipients
                      .map((r) => DropdownMenuItem(
                            value: r['id'].toString(),
                            child: Text('${r['full_name'] ?? r['name']} (${r['class'] ?? r['department'] ?? r['role'] ?? ''})'),
                          ))
                      .toList(),
                  onChanged: (v) => setState(() => _selectedId = v),
                ),
                const SizedBox(height: 14),
                XpEvidenceUploadField(
                  label: 'Attach Optional Proof (Image / Document)',
                  onChanged: (ev) => setState(() => _uploaded = ev),
                ),
              ],
            ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: (_selectedId == null || _saving)
              ? null
              : () async {
                  final nav = Navigator.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _saving = true);
                  try {
                    await _api.awardAchievement(widget.achievementId, _selectedId!, evidenceUrl: _uploaded?.fileUrl);
                    if (mounted) {
                      nav.pop();
                      widget.onAwarded();
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() => _saving = false);
                      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
                    }
                  }
                },
          icon: const Icon(Icons.emoji_events_rounded, size: 17),
          label: Text(_saving ? 'Awarding...' : 'Award Badge'),
          style: ElevatedButton.styleFrom(
            backgroundColor: XpPalette.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

/// 5. Create / Edit Reward Dialog
class CreateRewardDialog extends StatefulWidget {
  final XpFilterOptions options;
  final String initialRecipientType;
  final Map<String, dynamic>? existingReward;
  final VoidCallback onCreated;

  const CreateRewardDialog({
    super.key,
    required this.options,
    required this.initialRecipientType,
    this.existingReward,
    required this.onCreated,
  });

  @override
  State<CreateRewardDialog> createState() => _CreateRewardDialogState();
}

class _CreateRewardDialogState extends State<CreateRewardDialog> {
  final _api = LeaderboardXpApiService.instance;
  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _costCtrl = TextEditingController(text: '500');
  final _stockCtrl = TextEditingController(text: '25');
  String _icon = '🎁';

  late String _recipientType;
  String? _categoryCode;
  String? _rewardTypeCode;
  bool _isPhysical = false;
  bool _requiresApproval = true;
  bool _isFeatured = false;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final ex = widget.existingReward;
    if (ex != null) {
      _titleCtrl.text = ex['title']?.toString() ?? '';
      _descCtrl.text = ex['description']?.toString() ?? '';
      _icon = xpSafeEmoji(ex['icon']?.toString(), '🎁');
      _costCtrl.text = (ex['xp_cost'] ?? 500).toString();
      _stockCtrl.text = ex['stock_quantity']?.toString() ?? '';
      _recipientType = ex['recipient_type_code']?.toString() ?? 'STUDENT';
      _categoryCode = ex['category_code']?.toString();
      _rewardTypeCode = ex['reward_type_code']?.toString();
      _isPhysical = ex['is_physical'] == true;
      _requiresApproval = ex['requires_approval'] != false;
      _isFeatured = ex['is_featured'] == true;
    } else {
      _recipientType =
          (widget.initialRecipientType == 'ALL' || widget.initialRecipientType == 'STAFF_ALL')
              ? 'STUDENT'
              : widget.initialRecipientType;
      final cats = widget.options.lookup('REWARD_CATEGORY');
      if (cats.isNotEmpty) _categoryCode = cats.first.code;
      final types = widget.options.lookup('REWARD_TYPE');
      if (types.isNotEmpty) _rewardTypeCode = types.first.code;
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final cats = widget.options.lookup('REWARD_CATEGORY');
    final types = widget.options.lookup('REWARD_TYPE');
    final rTypes = widget.options
        .lookup('RECIPIENT_TYPE')
        .where((r) => r.code.toUpperCase() != 'INSTITUTION')
        .toList();
    final isEdit = widget.existingReward != null;

    return XpPremiumDialog(
      icon: Icons.card_giftcard_rounded,
      title: isEdit ? 'Edit Catalogue Reward' : 'Add Catalogue Reward',
      subtitle: 'Configure XP pricing, stock limit, and fulfillment workflow',
      headerGradient: XpPalette.primaryRankGradient,
      maxWidth: 540,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              SizedBox(width: 96, child: XpIconPickerField(value: _icon, onChanged: (v) => setState(() => _icon = v))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _titleCtrl, style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600), decoration: xpInputDecoration(c, 'Reward Title *'))),
            ],
          ),
          const SizedBox(height: 12),
          TextField(controller: _descCtrl, maxLines: 2, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Reward Details & Terms')),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                  value: cats.any((x) => x.code == _categoryCode) ? _categoryCode : null,
                  decoration: xpInputDecoration(c, 'Category'),
                  items: cats.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
                  onChanged: (v) => setState(() => _categoryCode = v),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: types.any((t) => t.code == _rewardTypeCode) ? _rewardTypeCode : null,
                  value: types.any((t) => t.code == _rewardTypeCode) ? _rewardTypeCode : null,
                  decoration: xpInputDecoration(c, 'Reward Type'),
                  items: types.map((t) => DropdownMenuItem(value: t.code, child: Text(t.label))).toList(),
                  onChanged: (v) => setState(() => _rewardTypeCode = v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                  value: rTypes.any((r) => r.code == _recipientType) ? _recipientType : null,
                  decoration: xpInputDecoration(c, 'Eligible Audience'),
                  items: rTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                  onChanged: (v) => setState(() => _recipientType = v ?? 'STUDENT'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _costCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700), decoration: xpInputDecoration(c, 'XP Cost *'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _stockCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Stock (blank=∞)'))),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
            child: Column(
              children: [
                SwitchListTile(dense: true, title: Text('Requires Approval Before Fulfillment', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _requiresApproval, onChanged: (v) => setState(() => _requiresApproval = v)),
                SwitchListTile(dense: true, title: Text('Physical Delivery Item', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _isPhysical, onChanged: (v) => setState(() => _isPhysical = v)),
                SwitchListTile(dense: true, title: Text('Featured Reward Card', style: TextStyle(fontSize: 13, color: c.textPrimary)), value: _isFeatured, onChanged: (v) => setState(() => _isFeatured = v)),
              ],
            ),
          ),
        ],
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _saving
              ? null
              : () async {
                  if (_titleCtrl.text.trim().length < 2) return;
                  final nav = Navigator.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _saving = true);
                  try {
                    final payload = {
                      'title': _titleCtrl.text.trim(),
                      'description': _descCtrl.text.trim(),
                      'icon': xpSafeEmoji(_icon, '🎁'),
                      'category_code': _categoryCode ?? 'CERTIFICATES',
                      'reward_type_code': _rewardTypeCode ?? 'DIGITAL_BADGE',
                      'recipient_type_code': _recipientType,
                      'xp_cost': int.tryParse(_costCtrl.text.trim()) ?? 500,
                      'stock_quantity': _stockCtrl.text.trim().isEmpty ? null : int.tryParse(_stockCtrl.text.trim()),
                      'requires_approval': _requiresApproval,
                      'is_physical': _isPhysical,
                      'is_featured': _isFeatured,
                    };
                    if (isEdit) {
                      await _api.updateReward(widget.existingReward!['id'].toString(), payload);
                    } else {
                      await _api.createReward(payload);
                    }
                    if (mounted) {
                      nav.pop();
                      widget.onCreated();
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() => _saving = false);
                      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
                    }
                  }
                },
          icon: const Icon(Icons.card_giftcard_rounded, size: 17),
          label: Text(_saving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Publish Reward')),
          style: ElevatedButton.styleFrom(
            backgroundColor: XpPalette.primary,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          ),
        ),
      ],
    );
  }
}

/// 6. Reward Wallet & Redemption Drawer (with Rating & Fulfillment actions)
class RewardWalletDrawer extends StatefulWidget {
  final String recipientId;
  final bool canApprove;
  final VoidCallback onChanged;

  const RewardWalletDrawer({
    super.key,
    required this.recipientId,
    required this.canApprove,
    required this.onChanged,
  });

  @override
  State<RewardWalletDrawer> createState() => _RewardWalletDrawerState();
}

class _RewardWalletDrawerState extends State<RewardWalletDrawer> {
  final _api = LeaderboardXpApiService.instance;
  bool _loading = true;
  Map<String, dynamic> _wallet = {};
  List<dynamic> _redemptions = [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _api.getWallet(widget.recipientId);
      if (mounted) {
        setState(() {
          _wallet = Map<String, dynamic>.from((d['wallet'] as Map?) ?? {});
          _redemptions = (d['redemptions'] as List?) ?? [];
          _loading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _act(String id, String action) async {
    try {
      await _api.handleRedemptionAction(id, action);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Redemption ${action}ed successfully.')));
        _load();
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
    }
  }

  Future<void> _rate(String redId) async {
    int stars = 5;
    final fbCtrl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.star_rounded,
            title: 'Rate Reward Experience',
            subtitle: 'Share your feedback on reward delivery & quality',
            maxWidth: 440,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: List.generate(
                      5,
                      (i) => IconButton(
                        icon: Icon(i < stars ? Icons.star_rounded : Icons.star_border_rounded, color: XpPalette.amber, size: 32),
                        onPressed: () => setS(() => stars = i + 1),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: fbCtrl,
                  maxLines: 2,
                  style: TextStyle(color: c.textPrimary),
                  decoration: xpInputDecoration(c, 'Feedback (optional)', hint: 'Share your experience...'),
                ),
              ],
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, true),
                style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                child: const Text('Submit Rating'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      await _api.rateRedemption(redId, stars, feedback: fbCtrl.text.trim());
      _load();
      widget.onChanged();
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return Container(
      width: MediaQuery.sizeOf(context).width > 540 ? 500 : MediaQuery.sizeOf(context).width * 0.94,
      color: c.bg,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Container(
                  padding: const EdgeInsets.all(20),
                  decoration: const BoxDecoration(gradient: XpPalette.primaryRankGradient),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Icon(Icons.account_balance_wallet_rounded, color: Colors.white, size: 24),
                          const SizedBox(width: 8),
                          const Expanded(
                            child: Text('My XP Reward Wallet', style: TextStyle(fontFamily: AppFonts.heading, fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
                          ),
                          IconButton(icon: const Icon(Icons.close, color: Colors.white), onPressed: () => Navigator.pop(context)),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          _wStat('Available XP', formatXpNumber(_wallet['available_xp'] as num?)),
                          const SizedBox(width: 10),
                          _wStat('Reserved', formatXpNumber(_wallet['reserved_xp'] as num?)),
                          const SizedBox(width: 10),
                          _wStat('Spent XP', formatXpNumber(_wallet['spent_xp'] as num?)),
                          const SizedBox(width: 10),
                          _wStat('Lifetime', formatXpNumber(_wallet['lifetime_xp'] as num?)),
                        ],
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: XpSectionCard(
                      title: 'Redemption History (${_redemptions.length})',
                      child: _redemptions.isEmpty
                          ? Text('No reward redemptions yet.', style: TextStyle(fontSize: 12, color: c.textMuted))
                          : Column(
                              children: _redemptions.map((r) {
                                final st = r['status_code']?.toString() ?? 'PENDING_APPROVAL';
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: Text(xpSafeEmoji(r['icon']?.toString(), '🎁'), style: const TextStyle(fontSize: 22)),
                                  title: Text('${r['reward_title']} (x${r['quantity'] ?? 1})', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                  subtitle: Text('-${r['xp_cost_total']} XP • $st ${r['rating'] != null ? '• ★${r['rating']}' : ''}', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                                  trailing: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      XpStatusPill(status: st),
                                      if (st == 'PENDING_APPROVAL')
                                        IconButton(
                                          tooltip: 'Cancel Redemption',
                                          icon: const Icon(Icons.cancel_outlined, color: XpPalette.rose, size: 18),
                                          onPressed: () async {
                                            final confirm = await showXpConfirmReasonDialog(
                                              context,
                                              title: 'Cancel Redemption',
                                              message: 'Cancel "${r['reward_title']}" and refund ${r['xp_cost_total']} reserved XP?',
                                              confirmLabel: 'Cancel & Refund',
                                              icon: Icons.cancel_rounded,
                                            );
                                            if (confirm != null) _act(r['id'].toString(), 'cancel');
                                          },
                                        ),
                                      if (st == 'DELIVERED' && r['rating'] == null)
                                        IconButton(
                                          tooltip: 'Rate Reward',
                                          icon: const Icon(Icons.star_outline_rounded, color: XpPalette.amber, size: 18),
                                          onPressed: () => _rate(r['id'].toString()),
                                        ),
                                      if (widget.canApprove && st == 'PENDING_APPROVAL')
                                        IconButton(
                                          tooltip: 'Approve',
                                          icon: const Icon(Icons.check_circle_outline, color: XpPalette.emerald, size: 18),
                                          onPressed: () => _act(r['id'].toString(), 'approve'),
                                        ),
                                      if (widget.canApprove && st == 'APPROVED')
                                        IconButton(
                                          tooltip: 'Mark Delivered',
                                          icon: const Icon(Icons.local_shipping_outlined, color: XpPalette.primary, size: 18),
                                          onPressed: () => _act(r['id'].toString(), 'deliver'),
                                        ),
                                    ],
                                  ),
                                );
                              }).toList(),
                            ),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  Widget _wStat(String label, String val) {
    return Expanded(
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.16), borderRadius: BorderRadius.circular(12)),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(val, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 15)),
            Text(label, style: const TextStyle(color: Colors.white70, fontSize: 10)),
          ],
        ),
      ),
    );
  }
}
