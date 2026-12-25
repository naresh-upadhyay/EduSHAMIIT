import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../../constants/app_fonts.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/leaderboard_xp_models.dart';
import '../services/leaderboard_xp_api_service.dart';
import 'xp_theme_and_header.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
/// 1. Ranking / Recipient Detail Drawer
class RecipientDetailDrawer extends StatefulWidget {
  final String recipientId;
  final bool canManage;
  final VoidCallback onChanged;

  const RecipientDetailDrawer({
    super.key,
    required this.recipientId,
    required this.canManage,
    required this.onChanged,
  });

  @override
  State<RecipientDetailDrawer> createState() => _RecipientDetailDrawerState();
}

class _RecipientDetailDrawerState extends State<RecipientDetailDrawer> {
  final _api = LeaderboardXpApiService.instance;
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _data = {};

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await _api.getRecipientDetail(widget.recipientId);
      if (mounted) setState(() { _data = d; _loading = false; });
    } catch (e) {
      if (mounted) setState(() { _error = e.toString(); _loading = false; });
    }
  }

  Future<void> _reverseTx(String txId) async {
    final reason = await showXpConfirmReasonDialog(
      context,
      title: 'Reverse XP Transaction',
      subtitle: 'Audit-logged XP rollback',
      message: 'This will deduct the awarded XP from the recipient wallet and record an immutable audit trail entry.',
      confirmLabel: 'Confirm Reversal',
      icon: Icons.undo_rounded,
      isDanger: true,
      requireReason: true,
      reasonLabel: 'Reversal Reason *',
      reasonHint: 'Why is this XP transaction being reversed?',
    );
    if (reason != null && reason.isNotEmpty) {
      try {
        await _api.reverseXp(txId, reason);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('XP transaction reversed.')));
          _load();
          widget.onChanged();
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed: $e')));
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final profile = (_data['profile'] as Map?) ?? {};
    final levels = (_data['levels'] as List?) ?? [];
    final breakdown = (_data['xp_breakdown'] as List?) ?? [];
    final history = (_data['xp_history'] as List?) ?? [];
    final achievements = (_data['achievements'] as List?) ?? [];
    final competitions = (_data['competitions'] as List?) ?? [];
    final goals = (_data['goals'] as List?) ?? [];
    final redemptions = (_data['redemptions'] as List?) ?? [];
    final workSummary = (_data['work_items_summary'] as Map?) ?? {};
    final workItemsList = (workSummary['recent'] as List?) ?? [];

    final lifetimeXp = (profile['lifetime_xp'] as num?)?.toInt() ?? 0;
    final availableXp = (profile['available_xp'] as num?)?.toInt() ?? 0;
    final currLvl = (profile['level_number'] as num?)?.toInt() ?? 1;
    Map<String, dynamic>? nextLvl;
    for (final l in levels) {
      if ((l['level_number'] as num?)?.toInt() == currLvl + 1) {
        nextLvl = Map<String, dynamic>.from(l as Map);
        break;
      }
    }
    final nextMinXp = (nextLvl?['min_xp'] as num?)?.toInt() ?? (currLvl * 1000 + 1000);
    final pctToNext = nextMinXp > 0 ? (lifetimeXp / nextMinXp * 100).clamp(0, 100).toDouble() : 100.0;

    return Drawer(
      width: MediaQuery.sizeOf(context).width > 560 ? 520 : MediaQuery.sizeOf(context).width * 0.92,
      backgroundColor: XpThemeColors.of(context).bg,
      child: _loading
          ? const Center(child: CircularProgressIndicator())
          : _error != null
              ? Center(child: Padding(padding: const EdgeInsets.all(24), child: Text(_error!)))
              : Column(
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 20, 12, 16),
                      decoration: const BoxDecoration(gradient: XpPalette.heroGradient),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 26,
                            backgroundColor: Colors.white.withValues(alpha: 0.2),
                            child: Text(
                              (profile['full_name']?.toString() ?? 'U')[0].toUpperCase(),
                              style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profile['full_name']?.toString() ?? 'Recipient',
                                  style: const TextStyle(fontFamily: AppFonts.heading, fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                                Text(
                                  '${profile['role'] ?? ''} • ${profile['class'] ?? profile['department'] ?? 'General'}',
                                  style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.85)),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(context),
                            icon: const Icon(Icons.close_rounded, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                    Expanded(
                      child: ListView(
                        padding: const EdgeInsets.all(16),
                        children: [
                          XpSectionCard(
                            title: 'Wallet & Level Progression',
                            trailing: XpLevelPill(levelName: profile['level_name']?.toString() ?? 'Bronze'),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    _miniStat('Lifetime XP', formatXpNumber(lifetimeXp), XpPalette.indigo),
                                    _miniStat('Available', formatXpNumber(availableXp), XpPalette.emerald),
                                    _miniStat('Spent', formatXpNumber(profile['spent_xp']), XpPalette.purple),
                                    _miniStat('Streak', '${profile['learning_streak'] ?? 0}d', XpPalette.amber),
                                  ],
                                ),
                                const SizedBox(height: 12),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Progress to Level ${currLvl + 1} (${nextLvl?['level_name'] ?? 'Max'})', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600)),
                                    Text('${formatXpNumber(lifetimeXp)} / ${formatXpNumber(nextMinXp)} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: XpPalette.primary)),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                XpProgressBar(pct: pctToNext, color: XpPalette.indigo, height: 10),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          if (breakdown.isNotEmpty) ...[
                            XpSectionCard(
                              title: 'XP Breakdown by Category',
                              child: XpDonutChart(
                                centerValue: formatXpNumber(lifetimeXp),
                                centerLabel: 'Total XP',
                                slices: List.generate(breakdown.length, (i) {
                                  final b = breakdown[i];
                                  return (
                                    label: (b['category_code'] ?? b['category'] ?? 'Other').toString(),
                                    value: ((b['total_xp'] as num?) ?? 0).toDouble(),
                                    color: XpPalette.chartColors[i % XpPalette.chartColors.length],
                                  );
                                }),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          XpSectionCard(
                            title: 'Achievements (${achievements.length})',
                            child: achievements.isEmpty
                                ? Text('No achievements unlocked yet.', style: TextStyle(fontSize: 12, color: XpThemeColors.of(context).textMuted))
                                : Wrap(
                                    spacing: 8,
                                    runSpacing: 8,
                                    children: achievements.map((a) {
                                      final tc = XpThemeColors.of(context);
                                      return Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color: tc.paleSurface,
                                          borderRadius: BorderRadius.circular(16),
                                          border: Border.all(color: tc.blueBorder),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(xpSafeEmoji(a['icon']?.toString(), '🏆'), style: const TextStyle(fontSize: 14)),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${a['name']} (+${a['xp_reward']} XP)',
                                              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: tc.textPrimary),
                                            ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                          ),
                          const SizedBox(height: 12),
                          XpSectionCard(
                            title: 'Competitions (${competitions.length}) & Goals (${goals.length})',
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (competitions.isEmpty && goals.isEmpty)
                                  Text('No active competition or goal enrollments.', style: TextStyle(fontSize: 12, color: XpThemeColors.of(context).textMuted)),
                                ...competitions.map((comp) => ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.emoji_events_outlined, color: XpPalette.primary, size: 18),
                                      title: Text(comp['title']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: XpThemeColors.of(context).textPrimary)),
                                      trailing: XpStatusPill(status: comp['status']?.toString() ?? 'JOINED'),
                                    )),
                                ...goals.map((g) => ListTile(
                                      dense: true,
                                      contentPadding: EdgeInsets.zero,
                                      leading: const Icon(Icons.track_changes_rounded, color: XpPalette.purple, size: 18),
                                      title: Text(g['title']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: XpThemeColors.of(context).textPrimary)),
                                      trailing: Text('${g['progress_pct'] ?? 0}%', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: XpPalette.emerald)),
                                    )),
                              ],
                            ),
                          ),
                          const SizedBox(height: 12),
                          if ((workSummary['completed_count'] as num? ?? 0) > 0 || workItemsList.isNotEmpty) ...[
                            XpSectionCard(
                              title: 'Completed Work Items (${workSummary['completed_count'] ?? workItemsList.length}) • +${workSummary['total_xp'] ?? 0} XP',
                              child: Column(
                                children: workItemsList.map((w) {
                                  final assigneesCnt = (w['assignees_count'] as num?)?.toInt() ?? 1;
                                  final poolXp = (w['total_pool_xp'] as num?)?.toInt() ?? 0;
                                  final earnedXp = (w['earned_xp'] as num?)?.toInt() ?? 0;
                                  final tc = XpThemeColors.of(context);
                                  return ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    leading: const Icon(Icons.task_alt_rounded, color: XpPalette.emerald, size: 18),
                                    title: Text(
                                      '${w['item_number'] ?? ''} • ${w['title'] ?? ''}',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: tc.textPrimary),
                                    ),
                                    subtitle: Text(
                                      '${w['work_type'] ?? 'TASK'} • ${assigneesCnt > 1 ? 'Equal split ($poolXp XP ÷ $assigneesCnt members)' : 'Solo reward'}',
                                      style: TextStyle(fontSize: 10.5, color: tc.textSecondary),
                                    ),
                                    trailing: Text(
                                      '+$earnedXp XP',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: XpPalette.emerald),
                                    ),
                                  );
                                }).toList(),
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],
                          XpSectionCard(
                            title: 'Redeemed Rewards (${redemptions.length})',
                            child: redemptions.isEmpty
                                ? Text('No reward redemptions yet.', style: TextStyle(fontSize: 12, color: XpThemeColors.of(context).textMuted))
                                : Column(
                                    children: redemptions
                                        .map((r) => ListTile(
                                              dense: true,
                                              contentPadding: EdgeInsets.zero,
                                              leading: Text(xpSafeEmoji(r['icon']?.toString(), '🎁'), style: const TextStyle(fontSize: 18)),
                                              title: Text(r['reward_title']?.toString() ?? '', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: XpThemeColors.of(context).textPrimary)),
                                              subtitle: Text('-${r['xp_cost_total']} XP', style: TextStyle(fontSize: 11, color: XpThemeColors.of(context).textSecondary)),
                                              trailing: XpStatusPill(status: r['status_code']?.toString() ?? ''),
                                            ))
                                        .toList(),
                                  ),
                          ),
                          const SizedBox(height: 12),
                          XpSectionCard(
                            title: 'Auditable XP Ledger (${history.length})',
                            child: history.isEmpty
                                ? Text('No XP transactions recorded.', style: TextStyle(fontSize: 12, color: XpThemeColors.of(context).textMuted))
                                : Column(
                                    children: history.map((tx) {
                                      final amt = (tx['amount'] as num?)?.toInt() ?? 0;
                                      final reversed = tx['is_reversed'] == true;
                                      final tc = XpThemeColors.of(context);
                                      return ListTile(
                                        dense: true,
                                        contentPadding: EdgeInsets.zero,
                                        title: Text(
                                          tx['description']?.toString() ?? tx['source_type']?.toString() ?? '',
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: tc.textPrimary,
                                            decoration: reversed ? TextDecoration.lineThrough : null,
                                          ),
                                        ),
                                        subtitle: Text('${tx['category_code'] ?? ''} • ${tx['approval_status'] ?? ''}', style: TextStyle(fontSize: 10, color: tc.textSecondary)),
                                        trailing: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Text(
                                              '${amt >= 0 ? '+' : ''}$amt XP',
                                              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: amt >= 0 ? XpPalette.emerald : XpPalette.rose),
                                            ),
                                            if (widget.canManage && !reversed && amt > 0)
                                              IconButton(
                                                tooltip: 'Reverse XP',
                                                icon: const Icon(Icons.undo_rounded, size: 16, color: XpPalette.rose),
                                                onPressed: () => _reverseTx(tx['id'].toString()),
                                              ),
                                          ],
                                        ),
                                      );
                                    }).toList(),
                                  ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
    );
  }

  Widget _miniStat(String label, String val, Color color) {
    return Expanded(
      child: Column(
        children: [
          Text(val, style: TextStyle(fontFamily: AppFonts.heading, fontSize: 15, fontWeight: FontWeight.w900, color: color)),
          Text(label, style: const TextStyle(fontSize: 10, color: XpPalette.textSecondary)),
        ],
      ),
    );
  }
}

/// 2. Manual Award / Deduct XP Dialog
class ManualAwardXpDialog extends StatefulWidget {
  final XpFilterOptions options;
  final String? initialRecipientId;
  final VoidCallback onSaved;

  const ManualAwardXpDialog({
    super.key,
    required this.options,
    this.initialRecipientId,
    required this.onSaved,
  });

  @override
  State<ManualAwardXpDialog> createState() => _ManualAwardXpDialogState();
}

class _ManualAwardXpDialogState extends State<ManualAwardXpDialog> {
  final _api = LeaderboardXpApiService.instance;
  final _formKey = GlobalKey<FormState>();
  final _xpCtrl = TextEditingController(text: '50');
  final _reasonCtrl = TextEditingController();
  String _recipientType = 'STUDENT';
  String? _selectedRecipientId;
  String? _selectedCategory;
  bool _requiresApproval = false;
  bool _saving = false;
  List<Map<String, dynamic>> _recipients = [];

  @override
  void initState() {
    super.initState();
    _selectedRecipientId = widget.initialRecipientId;
    final cats = widget.options.lookup('XP_ACTIVITY_CATEGORY');
    if (cats.isNotEmpty) _selectedCategory = cats.first.code;
    _loadRecipients();
  }

  Future<void> _loadRecipients() async {
    try {
      final res = await _api.getLeaderboard(recipientType: _recipientType, page: 1, pageSize: 100);
      final items = (res['items'] as List? ?? []).map((e) => Map<String, dynamic>.from(e as Map)).toList();
      if (mounted) {
        setState(() {
          _recipients = items;
          if (_selectedRecipientId == null && items.isNotEmpty) {
            _selectedRecipientId = items.first['id']?.toString();
          }
        });
      }
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final categories = widget.options.lookup('XP_ACTIVITY_CATEGORY');
    final recTypes = widget.options.lookup('RECIPIENT_TYPE').where((r) => r.code != 'INSTITUTION').toList();

    return XpPremiumDialog(
      icon: Icons.bolt_rounded,
      title: 'Award or Adjust XP',
      subtitle: 'Credit bonus XP or record an auditable adjustment',
      headerGradient: XpPalette.primaryRankGradient,
      maxWidth: 520,
      body: Form(
        key: _formKey,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _recipientType,
              value: _recipientType,
              decoration: xpInputDecoration(c, 'Recipient Group', prefixIcon: Icons.groups_rounded),
              items: (recTypes.isNotEmpty
                      ? recTypes
                      : const [
                          LookupOptionItem(id: '1', code: 'STUDENT', label: 'Students'),
                          LookupOptionItem(id: '2', code: 'TEACHER', label: 'Teachers'),
                          LookupOptionItem(id: '3', code: 'NON_TEACHING_STAFF', label: 'Non-Teaching Staff'),
                        ])
                  .map((r) => DropdownMenuItem(value: r.code, child: Text(r.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) {
                  setState(() {
                    _recipientType = v;
                    _selectedRecipientId = null;
                  });
                  _loadRecipients();
                }
              },
            ),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _recipients.any((r) => r['id']?.toString() == _selectedRecipientId) ? _selectedRecipientId : null,
              value: _recipients.any((r) => r['id']?.toString() == _selectedRecipientId) ? _selectedRecipientId : null,
              decoration: xpInputDecoration(c, 'Recipient *', prefixIcon: Icons.person_search_rounded),
              items: _recipients
                  .map((r) => DropdownMenuItem(
                        value: r['id'].toString(),
                        child: Text('${r['full_name']} (${r['class'] ?? r['department'] ?? r['role']})'),
                      ))
                  .toList(),
              onChanged: (v) => setState(() => _selectedRecipientId = v),
              validator: (v) => v == null || v.isEmpty ? 'Select a recipient' : null,
            ),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _selectedCategory,
              value: _selectedCategory,
              decoration: xpInputDecoration(c, 'XP Activity Category *', prefixIcon: Icons.category_rounded),
              items: categories.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
              onChanged: (v) => setState(() => _selectedCategory = v),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _xpCtrl,
              keyboardType: TextInputType.number,
              style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w700),
              decoration: xpInputDecoration(c, 'XP Amount * (use negative for penalty)', prefixIcon: Icons.stars_rounded),
              validator: (v) => int.tryParse(v ?? '') == null ? 'Enter valid integer' : null,
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _reasonCtrl,
              maxLines: 3,
              style: TextStyle(color: c.textPrimary),
              decoration: xpInputDecoration(c, 'Auditable Reason *', hint: 'Explain why XP is awarded or adjusted...'),
              validator: (v) => v == null || v.trim().length < 3 ? 'Reason is required' : null,
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
              child: SwitchListTile(
                dense: true,
                title: Text('Require Reviewer Approval', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: c.textPrimary)),
                subtitle: Text('Queue transaction in Settings > Approval Queue', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                value: _requiresApproval,
                onChanged: (v) => setState(() => _requiresApproval = v),
              ),
            ),
          ],
        ),
      ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _saving
              ? null
              : () async {
                  if (_formKey.currentState?.validate() != true) return;
                  final nav = Navigator.of(context);
                  final messenger = ScaffoldMessenger.of(context);
                  setState(() => _saving = true);
                  try {
                    await _api.awardXp({
                      'recipient_id': _selectedRecipientId,
                      'amount': int.parse(_xpCtrl.text.trim()),
                      'category_code': _selectedCategory ?? 'SPECIAL_RECOGNITION',
                      'source_type': 'manual_award',
                      'description': _reasonCtrl.text.trim(),
                      'requires_approval': _requiresApproval,
                    });
                    if (mounted) {
                      nav.pop();
                      widget.onSaved();
                    }
                  } catch (e) {
                    if (mounted) {
                      setState(() => _saving = false);
                      messenger.showSnackBar(SnackBar(content: Text('Error: $e')));
                    }
                  }
                },
          icon: const Icon(Icons.bolt_rounded, size: 17),
          label: Text(_saving ? 'Submitting...' : 'Submit XP'),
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

/// 3. 8-Step Create / Edit Competition Wizard Dialog
class CreateCompetitionWizardDialog extends StatefulWidget {
  final XpFilterOptions options;
  final String initialRecipientType;
  final Map<String, dynamic>? existingCompetition;
  final VoidCallback onCreated;

  const CreateCompetitionWizardDialog({
    super.key,
    required this.options,
    required this.initialRecipientType,
    this.existingCompetition,
    required this.onCreated,
  });

  @override
  State<CreateCompetitionWizardDialog> createState() => _CreateCompetitionWizardDialogState();
}

class _CreateCompetitionWizardDialogState extends State<CreateCompetitionWizardDialog> {
  final _api = LeaderboardXpApiService.instance;
  int _step = 0;
  bool _saving = false;

  final _titleCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _rulesCtrl = TextEditingController();
  final _partXpCtrl = TextEditingController(text: '50');
  final _compXpCtrl = TextEditingController(text: '200');
  final _firstXpCtrl = TextEditingController(text: '500');
  final _secondXpCtrl = TextEditingController(text: '300');
  final _thirdXpCtrl = TextEditingController(text: '150');
  final _maxXpCtrl = TextEditingController(text: '1000');

  late String _recipientType;
  String? _categoryCode;
  String? _compTypeCode;
  String _icon = '🚀';
  String _participationMode = 'INDIVIDUAL';
  String _evidenceType = 'NONE';
  String _approverRole = 'teacher';
  bool _rewardBadge = true;
  bool _rewardCert = true;
  final Set<String> _selectedClasses = {};
  final Set<String> _selectedDepts = {};
  DateTime _startAt = DateTime.now();
  DateTime _endAt = DateTime.now().add(const Duration(days: 30));

  @override
  void initState() {
    super.initState();
    final ex = widget.existingCompetition;
    if (ex != null) {
      _titleCtrl.text = ex['title']?.toString() ?? '';
      _descCtrl.text = ex['description']?.toString() ?? '';
      _rulesCtrl.text = ex['rules_text']?.toString() ?? '';
      _recipientType = ex['recipient_type_code']?.toString() ?? 'STUDENT';
      _categoryCode = ex['category_code']?.toString();
      _compTypeCode = ex['competition_type_code']?.toString();
      _icon = xpSafeEmoji(ex['icon']?.toString(), '🚀');
      _participationMode = ex['participation_mode']?.toString() ?? 'INDIVIDUAL';
      _maxXpCtrl.text = (ex['max_xp'] ?? 1000).toString();
      final sc = (ex['scoring_config'] as Map?) ?? {};
      _partXpCtrl.text = (sc['participation_xp'] ?? 50).toString();
      _compXpCtrl.text = (sc['completion_xp'] ?? 200).toString();
      _firstXpCtrl.text = (sc['first_place_xp'] ?? ex['max_xp'] ?? 500).toString();
      _secondXpCtrl.text = (sc['second_place_xp'] ?? 300).toString();
      _thirdXpCtrl.text = (sc['third_place_xp'] ?? 150).toString();
      final ec = (ex['evidence_config'] as Map?) ?? {};
      _evidenceType = ec['type']?.toString() ?? 'NONE';
      final rc = (ex['reward_config'] as Map?) ?? {};
      _rewardBadge = rc['badge'] != false;
      _rewardCert = rc['certificate'] != false;
    } else {
      _recipientType = widget.initialRecipientType == 'ALL' ? 'STUDENT' : (widget.initialRecipientType == 'STAFF_ALL' ? 'TEACHER' : widget.initialRecipientType);
      final cats = widget.options.lookup('COMPETITION_CATEGORY');
      if (cats.isNotEmpty) _categoryCode = cats.first.code;
      final types = widget.options.lookup('COMPETITION_TYPE');
      if (types.isNotEmpty) _compTypeCode = types.first.code;
    }
  }

  Future<void> _save(String status) async {
    if (_titleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Competition title is required.')));
      setState(() => _step = 0);
      return;
    }
    setState(() => _saving = true);
    try {
      final payload = {
        'title': _titleCtrl.text.trim(),
        'description': _descCtrl.text.trim(),
        'icon': xpSafeEmoji(_icon, '🚀'),
        'category_code': _categoryCode ?? 'ACADEMIC',
        'competition_type_code': _compTypeCode ?? 'INDIVIDUAL',
        'recipient_type_code': _recipientType,
        'rules_text': _rulesCtrl.text.trim(),
        'audience_config': {
          'classes': _selectedClasses.toList(),
          'departments': _selectedDepts.toList(),
        },
        'start_at': _startAt.toIso8601String(),
        'end_at': _endAt.toIso8601String(),
        'scoring_config': {
          'participation_xp': int.tryParse(_partXpCtrl.text) ?? 50,
          'completion_xp': int.tryParse(_compXpCtrl.text) ?? 200,
          'first_place_xp': int.tryParse(_firstXpCtrl.text) ?? 500,
          'second_place_xp': int.tryParse(_secondXpCtrl.text) ?? 300,
          'third_place_xp': int.tryParse(_thirdXpCtrl.text) ?? 150,
          'max_xp': int.tryParse(_maxXpCtrl.text) ?? 1000,
        },
        'max_xp': int.tryParse(_maxXpCtrl.text) ?? 1000,
        'participation_mode': _participationMode,
        'evidence_config': {'type': _evidenceType, 'approver_role': _approverRole},
        'reward_config': {'xp': true, 'badge': _rewardBadge, 'certificate': _rewardCert},
        'status': widget.existingCompetition != null ? (widget.existingCompetition!['status'] ?? status) : status,
      };
      if (widget.existingCompetition != null) {
        await _api.updateCompetition(widget.existingCompetition!['id'].toString(), payload);
      } else {
        await _api.createCompetition(payload);
      }
      if (mounted) {
        Navigator.pop(context);
        widget.onCreated();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Failed to save competition: $e')));
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final cats = widget.options.lookup('COMPETITION_CATEGORY');
    final types = widget.options.lookup('COMPETITION_TYPE');
    final recTypes = widget.options
        .lookup('RECIPIENT_TYPE')
        .where((r) => r.code.toUpperCase() != 'INSTITUTION')
        .toList();
    final depts = widget.options.lookup('DEPARTMENT');
    final isEdit = widget.existingCompetition != null;
    const stepLabels = ['Basic', 'Audience', 'Schedule', 'Scoring', 'Participation', 'Evidence', 'Rewards', 'Review'];

    return XpPremiumDialog(
      icon: Icons.emoji_events_rounded,
      title: isEdit ? 'Edit Competition' : 'Create Competition',
      subtitle: 'Step ${_step + 1} of ${stepLabels.length} • ${stepLabels[_step]}',
      maxWidth: 740,
      maxHeight: MediaQuery.sizeOf(context).height * 0.90,
      topStrip: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          color: c.paleSurface,
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: List.generate(stepLabels.length, (i) {
              final active = i == _step;
              final done = i < _step;
              return InkWell(
                onTap: () => setState(() => _step = i),
                borderRadius: BorderRadius.circular(14),
                child: Container(
                  margin: const EdgeInsets.only(right: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                  decoration: BoxDecoration(
                    gradient: active ? XpPalette.activeTabGradient : null,
                    color: active ? null : (done ? XpPalette.emerald.withValues(alpha: 0.16) : c.surface),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: active ? Colors.transparent : (done ? XpPalette.emerald.withValues(alpha: 0.5) : c.border)),
                  ),
                  child: Text(
                    '${i + 1}. ${stepLabels[i]}',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: active ? Colors.white : c.textPrimary),
                  ),
                ),
              );
            }),
          ),
        ),
      ),
      body: _buildStepBody(c, cats, types, recTypes, depts),
      actions: [
        if (_step > 0)
          OutlinedButton.icon(
            onPressed: () => setState(() => _step--),
            icon: const Icon(Icons.arrow_back_rounded, size: 16),
            label: const Text('Back'),
          ),
        OutlinedButton(
          onPressed: _saving ? null : () => _save('DRAFT'),
          child: const Text('Save Draft'),
        ),
        if (_step < 7)
          ElevatedButton.icon(
            onPressed: () => setState(() => _step++),
            icon: const Icon(Icons.arrow_forward_rounded, size: 16),
            label: const Text('Next Step'),
            style: ElevatedButton.styleFrom(
              backgroundColor: XpPalette.primary,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          )
        else ...[
          OutlinedButton(
            onPressed: _saving ? null : () => _save('SCHEDULED'),
            child: const Text('Schedule'),
          ),
          ElevatedButton.icon(
            onPressed: _saving ? null : () => _save('ACTIVE'),
            icon: const Icon(Icons.rocket_launch_rounded, size: 16),
            label: Text(_saving ? 'Saving...' : (isEdit ? 'Save Changes' : 'Publish Now')),
            style: ElevatedButton.styleFrom(
              backgroundColor: XpPalette.emerald,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildStepBody(
    XpThemeColors c,
    List<LookupOptionItem> cats,
    List<LookupOptionItem> types,
    List<LookupOptionItem> recTypes,
    List<LookupOptionItem> depts,
  ) {
    switch (_step) {
      case 0:
        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(width: 96, child: XpIconPickerField(value: _icon, onChanged: (v) => setState(() => _icon = v))),
                const SizedBox(width: 10),
                Expanded(child: TextField(controller: _titleCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Competition Name *', prefixIcon: Icons.emoji_events_outlined))),
              ],
            ),
            const SizedBox(height: 12),
            TextField(controller: _descCtrl, maxLines: 2, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Description & Highlights')),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _recipientType,
                    value: _recipientType,
                    decoration: xpInputDecoration(c, 'Recipient Type'),
                    items: recTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                    onChanged: (v) => setState(() => _recipientType = v ?? 'STUDENT'),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _categoryCode,
                    value: _categoryCode,
                    decoration: xpInputDecoration(c, 'Category'),
                    items: cats.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
                    onChanged: (v) => setState(() => _categoryCode = v),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _compTypeCode,
              value: _compTypeCode,
              decoration: xpInputDecoration(c, 'Competition Type'),
              items: types.map((t) => DropdownMenuItem(value: t.code, child: Text(t.label))).toList(),
              onChanged: (v) => setState(() => _compTypeCode = v),
            ),
            const SizedBox(height: 12),
            TextField(controller: _rulesCtrl, maxLines: 3, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Competition Rules & Eligibility')),
          ],
        );
      case 1:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Select Target Classes (optional — leave empty for all):', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: widget.options.classes.map((cl) {
                final name = cl['name']?.toString() ?? '';
                final sel = _selectedClasses.contains(name);
                return XpPillToggle(
                  label: name,
                  selected: sel,
                  onTap: () => setState(() => sel ? _selectedClasses.remove(name) : _selectedClasses.add(name)),
                );
              }).toList(),
            ),
            const SizedBox(height: 16),
            Text('Select Target Departments (optional):', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: depts.map((d) {
                final sel = _selectedDepts.contains(d.label);
                return XpPillToggle(
                  label: d.label,
                  selected: sel,
                  onTap: () => setState(() => sel ? _selectedDepts.remove(d.label) : _selectedDepts.add(d.label)),
                );
              }).toList(),
            ),
          ],
        );
      case 2:
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
              child: ListTile(
                title: Text('Start Date', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
                subtitle: Text(_startAt.toIso8601String().split('T').first, style: TextStyle(color: c.primary, fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.calendar_today, color: XpPalette.primary),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: _startAt, firstDate: DateTime(2024), lastDate: DateTime(2030));
                  if (d != null) setState(() => _startAt = d);
                },
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
              child: ListTile(
                title: Text('End Date', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
                subtitle: Text(_endAt.toIso8601String().split('T').first, style: TextStyle(color: c.primary, fontWeight: FontWeight.w700)),
                trailing: const Icon(Icons.event_available_rounded, color: XpPalette.primary),
                onTap: () async {
                  final d = await showDatePicker(context: context, initialDate: _endAt, firstDate: DateTime(2024), lastDate: DateTime(2030));
                  if (d != null) setState(() => _endAt = d);
                },
              ),
            ),
          ],
        );
      case 3:
        return Column(
          children: [
            Row(children: [
              Expanded(child: TextField(controller: _partXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Participation XP'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _compXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Completion XP'))),
            ]),
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: TextField(controller: _firstXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, '1st Place XP'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _secondXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, '2nd Place XP'))),
              const SizedBox(width: 10),
              Expanded(child: TextField(controller: _thirdXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, '3rd Place XP'))),
            ]),
            const SizedBox(height: 12),
            TextField(controller: _maxXpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Maximum XP Cap', prefixIcon: Icons.bolt_rounded)),
          ],
        );
      case 4:
        return AppSearchableDropdownFormField<String>.fromMenuItems(
          initialValue: _participationMode,
          value: _participationMode,
          decoration: xpInputDecoration(c, 'Participation Mode'),
          items: types.map((t) => DropdownMenuItem(value: t.code, child: Text(t.label))).toList(),
          onChanged: (v) => setState(() => _participationMode = v ?? 'INDIVIDUAL'),
        );
      case 5:
        return Column(
          children: [
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _evidenceType,
              value: _evidenceType,
              decoration: xpInputDecoration(c, 'Evidence Requirement'),
              items: SystemLookupService.instance.cachedOptions('XP_EVIDENCE_TYPE', platformMode: false, fallback: const [SystemLookupOption(code: 'NONE', label: 'No Evidence Required'), SystemLookupOption(code: 'DOCUMENT', label: 'Document / File Upload'), SystemLookupOption(code: 'IMAGE', label: 'Image Upload'), SystemLookupOption(code: 'ERP_AUTO', label: 'Automatic ERP Verification')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
              onChanged: (v) => setState(() => _evidenceType = v ?? 'NONE'),
            ),
            const SizedBox(height: 12),
            AppSearchableDropdownFormField<String>.fromMenuItems(
              initialValue: _approverRole,
              value: _approverRole,
              decoration: xpInputDecoration(c, 'Approver Role'),
              items: widget.options.roles
                  .map((r) => DropdownMenuItem(value: r['name'].toString(), child: Text(r['display_name'].toString())))
                  .toList(),
              onChanged: (v) => setState(() => _approverRole = v ?? 'teacher'),
            ),
          ],
        );
      case 6:
        return Column(
          children: [
            Container(
              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
              child: SwitchListTile(
                title: Text('Award Achievement Badge', style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600)),
                value: _rewardBadge,
                onChanged: (v) => setState(() => _rewardBadge = v),
              ),
            ),
            const SizedBox(height: 10),
            Container(
              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
              child: SwitchListTile(
                title: Text('Generate Digital Certificate', style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600)),
                value: _rewardCert,
                onChanged: (v) => setState(() => _rewardCert = v),
              ),
            ),
          ],
        );
      default:
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(14), border: Border.all(color: c.blueBorder)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _titleCtrl.text.isEmpty ? '(Untitled Competition)' : _titleCtrl.text,
                style: TextStyle(fontFamily: AppFonts.heading, fontSize: 17, fontWeight: FontWeight.w800, color: c.textPrimary),
              ),
              const SizedBox(height: 10),
              Text('Recipient Group: $_recipientType • Category: $_categoryCode • Mode: $_participationMode', style: TextStyle(fontSize: 12.5, color: c.textSecondary)),
              const SizedBox(height: 4),
              Text('Schedule: ${_startAt.toIso8601String().split('T').first} -> ${_endAt.toIso8601String().split('T').first}', style: TextStyle(fontSize: 12.5, color: c.textSecondary)),
              const SizedBox(height: 4),
              Text('Rewards: Up to ${_maxXpCtrl.text} XP • Participation: ${_partXpCtrl.text} XP • 1st Place: ${_firstXpCtrl.text} XP', style: const TextStyle(fontSize: 12.5, color: XpPalette.emerald, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              Text('Evidence: $_evidenceType (Approver: $_approverRole)', style: TextStyle(fontSize: 12.5, color: c.textSecondary)),
            ],
          ),
        );
    }
  }
}

/// 4. Competition Detail Dialog (Participants, Leaderboard, Submissions, Review & Finalize)
class CompetitionDetailDialog extends StatefulWidget {
  final String competitionId;
  final bool canManage;
  final VoidCallback onChanged;

  const CompetitionDetailDialog({
    super.key,
    required this.competitionId,
    required this.canManage,
    required this.onChanged,
  });

  @override
  State<CompetitionDetailDialog> createState() => _CompetitionDetailDialogState();
}

class _CompetitionDetailDialogState extends State<CompetitionDetailDialog> with SingleTickerProviderStateMixin {
  final _api = LeaderboardXpApiService.instance;
  late TabController _tabs;
  bool _loading = true;
  Map<String, dynamic> _detail = {};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabs.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final d = await _api.getCompetitionDetail(widget.competitionId);
      if (mounted) setState(() { _detail = d; _loading = false; });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _submitEvidence() async {
    final compTitle = ((_detail['competition'] as Map?)?['title'])?.toString() ?? 'Competition';
    final submitted = await showDialog<bool>(
      context: context,
      builder: (_) => _SubmitCompetitionEvidenceModal(
        competitionId: widget.competitionId,
        competitionTitle: compTitle,
        api: _api,
      ),
    );
    if (submitted == true) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Competition evidence submitted for review.')));
      }
      _load();
      widget.onChanged();
    }
  }

  void _previewEvidenceImage(String url, String title) {
    final resolved = _api.resolveMediaUrl(url);
    showDialog<void>(
      context: context,
      builder: (ctx) => XpPremiumDialog(
        icon: Icons.image_rounded,
        title: title,
        subtitle: 'Submitted Evidence Attachment',
        maxWidth: 680,
        body: Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: Image.network(
              resolved,
              fit: BoxFit.contain,
              errorBuilder: (_, __, ___) => Padding(
                padding: const EdgeInsets.all(24),
                child: Text('Preview unavailable. File URL: $resolved'),
              ),
            ),
          ),
        ),
        actions: [
          ElevatedButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
        ],
      ),
    );
  }

  bool _isImgUrl(String? u) {
    final l = (u ?? '').toLowerCase();
    return l.endsWith('.png') || l.endsWith('.jpg') || l.endsWith('.jpeg') || l.endsWith('.webp') || l.endsWith('.gif');
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final comp = (_detail['competition'] as Map?) ?? {};
    final participants = (_detail['participants'] as List?) ?? [];
    final submissions = (_detail['submissions'] as List?) ?? [];
    final approvals = (_detail['approvals'] as List?) ?? [];
    final mq = MediaQuery.sizeOf(context);

    return XpPremiumDialog(
      icon: Icons.emoji_events_rounded,
      title: '${xpSafeEmoji(comp['icon']?.toString(), '🏆')}  ${comp['title']?.toString() ?? 'Competition Details'}',
      subtitle: '${comp['category_code'] ?? ''} • Max ${comp['max_xp'] ?? 0} XP • ${comp['status'] ?? ''}',
      maxWidth: 820,
      maxHeight: mq.height * 0.90,
      scrollableBody: false,
      headerActions: [
        ElevatedButton.icon(
          onPressed: _submitEvidence,
          icon: const Icon(Icons.upload_file_rounded, size: 15),
          label: const Text('Submit Evidence', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.white,
            foregroundColor: XpPalette.indigo,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          ),
        ),
      ],
      topStrip: Container(
        decoration: BoxDecoration(
          color: c.paleSurface,
          border: Border(bottom: BorderSide(color: c.border)),
        ),
        child: TabBar(
          controller: _tabs,
          isScrollable: mq.width < 600,
          labelColor: c.isDark ? const Color(0xFF93C5FD) : XpPalette.primary,
          unselectedLabelColor: c.textSecondary,
          indicatorColor: c.isDark ? const Color(0xFF93C5FD) : XpPalette.primary,
          indicatorWeight: 2.8,
          labelStyle: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800),
          tabs: [
            const Tab(text: 'Overview & Rules'),
            Tab(text: 'Participants (${participants.length})'),
            Tab(text: 'Submissions (${submissions.length})'),
            Tab(text: 'Approvals (${approvals.length})'),
          ],
        ),
      ),
      body: _loading
          ? const SizedBox(height: 280, child: Center(child: CircularProgressIndicator()))
          : SizedBox(
              height: math.min(440, mq.height * 0.56),
              child: TabBarView(
                controller: _tabs,
                children: [
                  SingleChildScrollView(
                    padding: const EdgeInsets.all(18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if ((comp['description']?.toString() ?? '').isNotEmpty) ...[
                          Text(comp['description'].toString(), style: TextStyle(fontSize: 13.5, height: 1.5, color: c.textPrimary)),
                          const SizedBox(height: 14),
                        ],
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('Rules & Scoring Criteria', style: TextStyle(fontWeight: FontWeight.w800, color: c.textPrimary, fontSize: 13)),
                              const SizedBox(height: 6),
                              Text(
                                (comp['rules_text']?.toString().isNotEmpty == true)
                                    ? comp['rules_text'].toString()
                                    : 'Standard fairness & verification rules apply.',
                                style: TextStyle(fontSize: 12.5, color: c.textSecondary, height: 1.45),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 16),
                        if (widget.canManage)
                          Wrap(
                            spacing: 10,
                            runSpacing: 8,
                            children: [
                              if (comp['status'] == 'DRAFT' || comp['status'] == 'SCHEDULED')
                                ElevatedButton.icon(
                                  onPressed: () async {
                                    await _api.transitionCompetition(widget.competitionId, 'ACTIVE');
                                    _load();
                                    widget.onChanged();
                                  },
                                  icon: const Icon(Icons.publish, size: 16),
                                  label: const Text('Publish Competition'),
                                  style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                                ),
                              if (comp['status'] == 'ACTIVE' || comp['status'] == 'UNDER_REVIEW')
                                ElevatedButton.icon(
                                  onPressed: () async {
                                    await _api.finalizeCompetitionResults(widget.competitionId);
                                    _load();
                                    widget.onChanged();
                                  },
                                  style: ElevatedButton.styleFrom(backgroundColor: XpPalette.emerald, foregroundColor: Colors.white),
                                  icon: const Icon(Icons.verified, size: 16),
                                  label: const Text('Finalize & Award XP'),
                                ),
                              if (comp['status'] != 'ARCHIVED')
                                OutlinedButton(
                                  onPressed: () async {
                                    await _api.transitionCompetition(widget.competitionId, comp['status'] == 'COMPLETED' ? 'ARCHIVED' : 'CANCELLED');
                                    _load();
                                    widget.onChanged();
                                  },
                                  child: Text(comp['status'] == 'COMPLETED' ? 'Archive' : 'Cancel Competition'),
                                ),
                            ],
                          ),
                      ],
                    ),
                  ),
                  participants.isEmpty
                      ? Center(child: Text('No participants joined yet.', style: TextStyle(color: c.textMuted)))
                      : ListView.builder(
                          padding: const EdgeInsets.all(14),
                          itemCount: participants.length,
                          itemBuilder: (_, i) {
                            final p = participants[i];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                              child: ListTile(
                                leading: CircleAvatar(
                                  backgroundColor: XpPalette.primary.withValues(alpha: 0.16),
                                  child: Text('#${p['rank'] ?? (i + 1)}', style: const TextStyle(fontWeight: FontWeight.w800, color: XpPalette.primary, fontSize: 12)),
                                ),
                                title: Text(p['participant_name']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text('Progress: ${p['progress_pct'] ?? 0}% • Score: ${p['score'] ?? 0}', style: TextStyle(fontSize: 11.5, color: c.textSecondary)),
                                trailing: Column(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    XpStatusPill(status: p['status']?.toString() ?? ''),
                                    if ((p['xp_awarded'] ?? 0) > 0)
                                      Text('+${p['xp_awarded']} XP', style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: XpPalette.emerald)),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                  submissions.isEmpty
                      ? Center(child: Text('No evidence submissions yet. Click "Submit Evidence" above.', style: TextStyle(color: c.textMuted)))
                      : ListView.builder(
                          padding: const EdgeInsets.all(14),
                          itemCount: submissions.length,
                          itemBuilder: (_, i) {
                            final s = submissions[i];
                            final evUrl = s['evidence_url']?.toString();
                            final hasImg = evUrl != null && evUrl.isNotEmpty && _isImgUrl(evUrl);
                            return Container(
                              margin: const EdgeInsets.only(bottom: 10),
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  if (hasImg) ...[
                                    InkWell(
                                      onTap: () => _previewEvidenceImage(evUrl, s['title']?.toString() ?? 'Submission Evidence'),
                                      child: ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: Image.network(
                                          _api.resolveMediaUrl(evUrl),
                                          width: 56,
                                          height: 56,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, __, ___) => const Icon(Icons.image_not_supported_outlined, size: 32),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                  ] else if (evUrl != null && evUrl.isNotEmpty) ...[
                                    Container(
                                      width: 44,
                                      height: 44,
                                      decoration: BoxDecoration(color: XpPalette.primary.withValues(alpha: 0.14), borderRadius: BorderRadius.circular(10)),
                                      child: const Icon(Icons.description_rounded, color: XpPalette.primary),
                                    ),
                                    const SizedBox(width: 12),
                                  ],
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(s['title']?.toString() ?? '', style: TextStyle(fontWeight: FontWeight.w800, color: c.textPrimary)),
                                        const SizedBox(height: 2),
                                        Text('${s['submitted_by_name'] ?? 'Participant'} • ${s['notes'] ?? ''}', style: TextStyle(fontSize: 11.5, color: c.textSecondary)),
                                        if (evUrl != null && evUrl.isNotEmpty)
                                          Padding(
                                            padding: const EdgeInsets.only(top: 4),
                                            child: Text(evUrl.split('/').last, style: const TextStyle(fontSize: 10.5, color: XpPalette.primary, fontWeight: FontWeight.w700)),
                                          ),
                                      ],
                                    ),
                                  ),
                                  if (widget.canManage && s['status'] == 'PENDING')
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        IconButton(
                                          tooltip: 'Approve Submission',
                                          icon: const Icon(Icons.check_circle, color: XpPalette.emerald),
                                          onPressed: () async {
                                            await _api.reviewCompetitionSubmission(widget.competitionId, s['id'].toString(), 'APPROVED', scoreAwarded: 100);
                                            _load();
                                          },
                                        ),
                                        IconButton(
                                          tooltip: 'Reject Submission',
                                          icon: const Icon(Icons.cancel, color: XpPalette.rose),
                                          onPressed: () async {
                                            await _api.reviewCompetitionSubmission(widget.competitionId, s['id'].toString(), 'REJECTED');
                                            _load();
                                          },
                                        ),
                                      ],
                                    )
                                  else
                                    XpStatusPill(status: s['status']?.toString() ?? 'PENDING'),
                                ],
                              ),
                            );
                          },
                        ),
                  approvals.isEmpty
                      ? Center(child: Text('No reviewer approval actions recorded yet.', style: TextStyle(color: c.textMuted)))
                      : ListView.builder(
                          padding: const EdgeInsets.all(14),
                          itemCount: approvals.length,
                          itemBuilder: (_, i) {
                            final a = approvals[i];
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              decoration: BoxDecoration(color: c.paleSurface, borderRadius: BorderRadius.circular(12), border: Border.all(color: c.blueBorder)),
                              child: ListTile(
                                title: Text('${a['decision']} by ${a['reviewer_name'] ?? 'Reviewer'}', style: TextStyle(fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text(a['comments']?.toString() ?? '', style: TextStyle(color: c.textSecondary)),
                              ),
                            );
                          },
                        ),
                ],
              ),
            ),
      actions: [
        OutlinedButton(onPressed: () => Navigator.pop(context), child: const Text('Close')),
      ],
    );
  }
}

class _SubmitCompetitionEvidenceModal extends StatefulWidget {
  final String competitionId;
  final String competitionTitle;
  final LeaderboardXpApiService api;

  const _SubmitCompetitionEvidenceModal({
    required this.competitionId,
    required this.competitionTitle,
    required this.api,
  });

  @override
  State<_SubmitCompetitionEvidenceModal> createState() => _SubmitCompetitionEvidenceModalState();
}

class _SubmitCompetitionEvidenceModalState extends State<_SubmitCompetitionEvidenceModal> {
  final _titleCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  XpUploadedEvidence? _uploaded;
  bool _saving = false;
  String? _error;

  @override
  void dispose() {
    _titleCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_titleCtrl.text.trim().length < 2) {
      setState(() => _error = 'Please enter a submission title (min 2 characters).');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await widget.api.submitCompetitionEvidence(widget.competitionId, {
        'title': _titleCtrl.text.trim(),
        'notes': _notesCtrl.text.trim(),
        if (_uploaded != null) 'evidence_url': _uploaded!.fileUrl,
        if (_uploaded?.documentId != null) 'evidence_document_id': _uploaded!.documentId,
      });
      if (mounted) Navigator.pop(context, true);
    } catch (e) {
      if (mounted) {
        setState(() {
          _saving = false;
          _error = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    return XpPremiumDialog(
      icon: Icons.upload_file_rounded,
      title: 'Submit Competition Evidence',
      subtitle: widget.competitionTitle,
      maxWidth: 540,
      body: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            controller: _titleCtrl,
            style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600),
            decoration: xpInputDecoration(c, 'Submission Title *', hint: 'e.g. Science Fair Poster & Demo Video', prefixIcon: Icons.title_rounded),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _notesCtrl,
            maxLines: 3,
            style: TextStyle(color: c.textPrimary),
            decoration: xpInputDecoration(c, 'Description / Supporting Notes', hint: 'Describe what you achieved or attach proof below...'),
          ),
          const SizedBox(height: 14),
          XpEvidenceUploadField(
            label: 'Upload Photo, Certificate or Supporting File',
            onChanged: (ev) => setState(() => _uploaded = ev),
          ),
          if (_error != null) ...[
            const SizedBox(height: 10),
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: XpPalette.rose.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(10), border: Border.all(color: XpPalette.rose.withValues(alpha: 0.4))),
              child: Text(_error!, style: const TextStyle(fontSize: 12, color: XpPalette.rose, fontWeight: FontWeight.w700)),
            ),
          ],
        ],
      ),
      actions: [
        OutlinedButton(onPressed: _saving ? null : () => Navigator.pop(context, false), child: const Text('Cancel')),
        ElevatedButton.icon(
          onPressed: _saving ? null : _submit,
          icon: const Icon(Icons.send_rounded, size: 16),
          label: Text(_saving ? 'Submitting...' : 'Submit Evidence'),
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
