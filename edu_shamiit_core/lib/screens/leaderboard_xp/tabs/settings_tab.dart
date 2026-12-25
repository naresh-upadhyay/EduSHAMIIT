import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../models/leaderboard_xp_models.dart';
import '../providers/leaderboard_xp_provider.dart';
import '../services/leaderboard_xp_api_service.dart';
import '../widgets/xp_theme_and_header.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class SettingsTab extends ConsumerStatefulWidget {
  final bool canManageSettings;
  final bool canApprove;
  final VoidCallback onChanged;

  const SettingsTab({
    super.key,
    required this.canManageSettings,
    required this.canApprove,
    required this.onChanged,
  });

  @override
  ConsumerState<SettingsTab> createState() => _SettingsTabState();
}

class _SettingsTabState extends ConsumerState<SettingsTab> {
  final _api = LeaderboardXpApiService.instance;
  final _ruleSearchCtrl = TextEditingController();
  bool _saving = false;
  Map<String, dynamic> _draft = {};
  String _lastSeedHash = '';
  String _ruleSearch = '';
  String _ruleSortBy = 'activity_name';
  bool _ruleSortAsc = true;
  int _rulePage = 1;
  int _rulePageSize = 10;

  @override
  void dispose() {
    _ruleSearchCtrl.dispose();
    super.dispose();
  }

  void _syncDraft(Map<String, dynamic> settings) {
    final hash = settings.toString();
    if (_draft.isEmpty || _lastSeedHash != hash) {
      _draft = Map<String, dynamic>.from(settings);
      _lastSeedHash = hash;
    }
  }

  Future<void> _saveSettings() async {
    setState(() => _saving = true);
    try {
      await _api.updateSettings({
        'xp_enabled': _draft['xp_enabled'],
        'leaderboard_enabled': _draft['leaderboard_enabled'],
        'competitions_enabled': _draft['competitions_enabled'],
        'okrs_enabled': _draft['okrs_enabled'],
        'achievements_enabled': _draft['achievements_enabled'],
        'rewards_enabled': _draft['rewards_enabled'],
        'public_student_ranking': _draft['public_student_ranking'],
        'show_full_names_public': _draft['show_full_names_public'],
        'allow_appeals': _draft['allow_appeals'],
          'default_ranking_period': _draft['default_ranking_period'],
        'tie_handling': _draft['tie_handling'],
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('XP Module Settings saved.')));
        widget.onChanged();
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e')));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _upsertRuleDialog({Map? existing}) async {
    final state = ref.read(leaderboardXpProvider);
    final codeCtrl = TextEditingController(text: existing?['rule_code']?.toString() ?? '');
    final nameCtrl = TextEditingController(text: existing?['activity_name']?.toString() ?? '');
    final xpCtrl = TextEditingController(text: (existing?['xp_amount'] ?? 25).toString());
    final dailyCapCtrl = TextEditingController(text: existing?['max_per_day']?.toString() ?? '100');
    final cats = state.options.lookup('XP_ACTIVITY_CATEGORY');
    final rTypes = state.options.lookup('RECIPIENT_TYPE').where((r) => r.code.toUpperCase() != 'INSTITUTION').toList();
    String cat = existing?['activity_category_code']?.toString() ?? (cats.isNotEmpty ? cats.first.code : 'ACADEMIC');
    String rType = existing?['recipient_type_code']?.toString() ?? (rTypes.isNotEmpty ? rTypes.first.code : 'STUDENT');

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.rule_rounded,
            title: existing == null ? 'Add Automated XP Rule' : 'Edit XP Rule',
            subtitle: 'Configure event-driven XP credits and daily caps',
            maxWidth: 500,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: codeCtrl,
                  enabled: existing == null,
                  style: TextStyle(color: c.textPrimary, fontWeight: FontWeight.w600),
                  decoration: xpInputDecoration(c, 'Rule Code (e.g. CUSTOM_QUIZ_PASS) *'),
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Rule Title *')),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: cats.any((x) => x.code == cat) ? cat : null,
                        value: cats.any((x) => x.code == cat) ? cat : null,
                        decoration: xpInputDecoration(c, 'Category'),
                        items: cats.map((x) => DropdownMenuItem(value: x.code, child: Text(x.label))).toList(),
                        onChanged: (v) => setS(() => cat = v ?? cat),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: rTypes.any((r) => r.code == rType) ? rType : null,
                        value: rTypes.any((r) => r.code == rType) ? rType : null,
                        decoration: xpInputDecoration(c, 'Recipient'),
                        items: rTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                        onChanged: (v) => setS(() => rType = v ?? rType),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: xpCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'XP Amount'))),
                    const SizedBox(width: 10),
                    Expanded(child: TextField(controller: dailyCapCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Daily Cap'))),
                  ],
                ),
              ],
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, codeCtrl.text.trim().isNotEmpty && nameCtrl.text.trim().isNotEmpty),
                style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                child: const Text('Save Rule'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      final payload = {
        'rule_code': codeCtrl.text.trim().toUpperCase().replaceAll(' ', '_'),
        'activity_name': nameCtrl.text.trim(),
        'activity_category_code': cat,
        'recipient_type_code': rType,
        'xp_amount': int.tryParse(xpCtrl.text.trim()) ?? 25,
        'max_per_day': dailyCapCtrl.text.trim().isEmpty ? null : int.tryParse(dailyCapCtrl.text.trim()),
        'is_active': existing?['is_active'] ?? true,
      };
      if (existing != null) {
        await _api.updateRule(existing['id'].toString(), payload);
      } else {
        await _api.createRule(payload);
      }
      widget.onChanged();
    }
  }

  Future<void> _upsertLevelDialog({Map? existing}) async {
    final state = ref.read(leaderboardXpProvider);
    final rawRTypes = state.options
        .lookup('RECIPIENT_TYPE')
        .where((r) => r.code.toUpperCase() != 'INSTITUTION')
        .toList();
    final rTypes = rawRTypes.isNotEmpty
        ? rawRTypes
        : const [
            LookupOptionItem(id: 'STUDENT', code: 'STUDENT', label: 'Students'),
            LookupOptionItem(id: 'TEACHER', code: 'TEACHER', label: 'Teachers'),
            LookupOptionItem(id: 'NON_TEACHING_STAFF', code: 'NON_TEACHING_STAFF', label: 'Non-Teaching Staff'),
          ];
    final numCtrl = TextEditingController(text: (existing?['level_number'] ?? 7).toString());
    final nameCtrl = TextEditingController(text: existing?['level_name']?.toString() ?? '');
    final minCtrl = TextEditingController(text: (existing?['min_xp'] ?? 15000).toString());
    String badgeIcon = xpSafeEmoji(existing?['badge_icon']?.toString(), '👑');
    String badgeColor = existing?['badge_color']?.toString().trim().isNotEmpty == true
        ? existing!['badge_color'].toString().trim()
        : '#6366F1';
    final rawInitialRt = (existing?['recipient_type_code']?.toString() ?? '').toUpperCase().trim();
    String rType = rTypes.any((r) => r.code.toUpperCase() == rawInitialRt)
        ? rTypes.firstWhere((r) => r.code.toUpperCase() == rawInitialRt).code
        : rTypes.first.code;

    const paletteHex = [
      '#94A3B8',
      '#60A5FA',
      '#F59E0B',
      '#8B5CF6',
      '#06B6D4',
      '#10B981',
      '#EC4899',
      '#6366F1',
    ];

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.stairs_rounded,
            title: existing == null ? 'Add XP Level' : 'Update XP Level',
            subtitle: 'Configure rank progression threshold and badge icon',
            maxWidth: 460,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: rType,
                  value: rType,
                  decoration: xpInputDecoration(c, 'Recipient Group'),
                  items: rTypes.map((r) => DropdownMenuItem(value: r.code, child: Text(r.label))).toList(),
                  onChanged: (v) {
                    if (v != null && v.isNotEmpty) setS(() => rType = v);
                  },
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(child: TextField(controller: numCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Level #'))),
                    const SizedBox(width: 10),
                    SizedBox(width: 96, child: XpIconPickerField(value: badgeIcon, onChanged: (v) => setS(() => badgeIcon = v))),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(controller: nameCtrl, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Level Name *')),
                const SizedBox(height: 12),
                TextField(controller: minCtrl, keyboardType: TextInputType.number, style: TextStyle(color: c.textPrimary), decoration: xpInputDecoration(c, 'Minimum Lifetime XP *')),
                const SizedBox(height: 12),
                Text('Badge Accent Color', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: c.textSecondary)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: paletteHex.map((hex) {
                    final parsed = Color(int.parse('FF${hex.replaceFirst('#', '')}', radix: 16));
                    final active = badgeColor.toUpperCase() == hex.toUpperCase();
                    return InkWell(
                      onTap: () => setS(() => badgeColor = hex),
                      borderRadius: BorderRadius.circular(14),
                      child: Container(
                        width: 26,
                        height: 26,
                        decoration: BoxDecoration(
                          color: parsed,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: active ? c.textPrimary : Colors.transparent,
                            width: 2.5,
                          ),
                        ),
                        child: active ? const Icon(Icons.check, size: 14, color: Colors.white) : null,
                      ),
                    );
                  }).toList(),
                ),
              ],
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, nameCtrl.text.trim().isNotEmpty),
                style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                child: const Text('Save Level'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      await _api.upsertLevel({
        if (existing?['id'] != null) 'id': existing!['id'].toString(),
        'recipient_type_code': rType.toUpperCase(),
        'level_number': int.tryParse(numCtrl.text.trim()) ?? 7,
        'level_name': nameCtrl.text.trim(),
        'min_xp': int.tryParse(minCtrl.text.trim()) ?? 15000,
        'badge_icon': xpSafeEmoji(badgeIcon, '🏅'),
        'badge_color': badgeColor,
      });
      widget.onChanged();
    }
  }

  Future<void> _submitAppealDialog() async {
    final reasonCtrl = TextEditingController();
    String entityType = 'XP_TRANSACTION';
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final c = XpThemeColors.of(ctx);
          return XpPremiumDialog(
            icon: Icons.gavel_rounded,
            title: 'Submit XP or Ranking Appeal',
            subtitle: 'Request formal review of XP credits, competition scoring, or OKRs',
            maxWidth: 480,
            body: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  initialValue: entityType,
                  value: entityType,
                  decoration: xpInputDecoration(c, 'Appeal Area'),
                  items: SystemLookupService.instance.cachedOptions('XP_SOURCE_TYPE', platformMode: false, fallback: const [SystemLookupOption(code: 'XP_TRANSACTION', label: 'XP Award / Reversal'), SystemLookupOption(code: 'COMPETITION', label: 'Competition Scoring'), SystemLookupOption(code: 'GOAL_OKR', label: 'Goal / OKR Verification')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                  onChanged: (v) => setS(() => entityType = v ?? 'XP_TRANSACTION'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 3,
                  style: TextStyle(color: c.textPrimary),
                  decoration: xpInputDecoration(c, 'Explain Discrepancy *', hint: 'Provide details & context for reviewers...'),
                ),
              ],
            ),
            actions: [
              OutlinedButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx, reasonCtrl.text.trim().length >= 5),
                style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                child: const Text('Submit Appeal'),
              ),
            ],
          );
        },
      ),
    );
    if (ok == true) {
      await _api.createAppeal({
        'entity_type': entityType,
        'entity_id': '00000000-0000-0000-0000-000000000000',
        'reason': reasonCtrl.text.trim(),
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Appeal submitted to reviewers.')));
        widget.onChanged();
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = XpThemeColors.of(context);
    final state = ref.watch(leaderboardXpProvider);
    final sData = state.settingsData;
    final settings = Map<String, dynamic>.from((sData['settings'] as Map?) ?? {});
    if (settings.isNotEmpty) _syncDraft(settings);
    final rules = (sData['rules'] as List?) ?? [];
    final levels = (sData['levels'] as List?) ?? [];
    final approvals = state.approvalsData;
    final pendingXp = (approvals['pending_xp'] as List?) ?? [];
    final pendingRew = (approvals['pending_redemptions'] as List?) ?? [];
    final appeals = state.appealsList;
    final periods = state.options.lookup('RANKING_PERIOD');

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          XpSectionCard(
            title: 'Platform Controls, Privacy & Fairness Policy',
            titleIcon: Icons.admin_panel_settings_rounded,
            trailing: widget.canManageSettings
                ? ElevatedButton.icon(
                    onPressed: _saving ? null : _saveSettings,
                    icon: const Icon(Icons.save_rounded, size: 16),
                    label: Text(_saving ? 'Saving...' : 'Save Policy'),
                    style: ElevatedButton.styleFrom(backgroundColor: XpPalette.primary, foregroundColor: Colors.white),
                  )
                : const Chip(label: Text('Read-Only')),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    _toggle(c, 'xp_enabled', 'Enable XP Engine'),
                    _toggle(c, 'leaderboard_enabled', 'Enable Leaderboards'),
                    _toggle(c, 'competitions_enabled', 'Enable Competitions'),
                    _toggle(c, 'okrs_enabled', 'Enable Goals & OKRs'),
                    _toggle(c, 'achievements_enabled', 'Enable Achievements'),
                    _toggle(c, 'rewards_enabled', 'Enable Rewards Store'),
                    _toggle(c, 'public_student_ranking', 'Public Student Rankings'),
                    _toggle(c, 'show_full_names_public', 'Show Full Names to Students'),
                                  _toggle(c, 'allow_appeals', 'Allow XP Appeals'),
                  ],
                ),
                const Divider(height: 18),
                Wrap(
                  spacing: 16,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (periods.isNotEmpty)
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text('Default Ranking Period: ', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: c.textPrimary)),
                          XpFilterDropdown<String>(
                            label: 'Default Period',
                            value: periods.any((p) => p.code == _draft['default_ranking_period'])
                                ? _draft['default_ranking_period']?.toString()
                                : periods.first.code,
                            items: periods.map((p) => DropdownMenuItem(value: p.code, child: Text(p.label))).toList(),
                            onChanged: (v) {
                              if (widget.canManageSettings && v != null) setState(() => _draft['default_ranking_period'] = v);
                            },
                          ),
                        ],
                      ),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('Tie Handling Rule: ', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12, color: c.textPrimary)),
                        XpFilterDropdown<String>(
                          label: 'Tie Handling',
                          icon: Icons.format_list_numbered_rounded,
                          value: const {'COMPETITION_RANK', 'DENSE_RANK', 'SEQUENTIAL'}.contains(_draft['tie_handling']?.toString())
                              ? _draft['tie_handling'].toString()
                              : 'COMPETITION_RANK',
                          items: const [
                            DropdownMenuItem(value: 'COMPETITION_RANK', child: Text('Competition (1,2,2,4)')),
                            DropdownMenuItem(value: 'DENSE_RANK', child: Text('Dense (1,2,2,3)')),
                            DropdownMenuItem(value: 'SEQUENTIAL', child: Text('Sequential (1,2,3,4)')),
                          ],
                          onChanged: (v) {
                            if (widget.canManageSettings && v != null) setState(() => _draft['tie_handling'] = v);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),

          if (widget.canApprove)
            Padding(
              padding: const EdgeInsets.only(bottom: 16),
              child: XpSectionCard(
                title: 'Unified Approval Queue (${pendingXp.length + pendingRew.length})',
                titleIcon: Icons.fact_check_rounded,
                child: (pendingXp.isEmpty && pendingRew.isEmpty)
                    ? Text('All XP awards and reward redemptions are up to date.', style: TextStyle(fontSize: 12, color: c.textMuted))
                    : Column(
                        children: [
                          ...pendingXp.map((tx) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${tx['recipient_name']}: ${tx['summary']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text('Pending Manual XP Award', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.check_circle_rounded, color: XpPalette.emerald),
                                      onPressed: () async {
                                        await _api.approveXp(tx['id'].toString());
                                        widget.onChanged();
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.cancel_rounded, color: XpPalette.rose),
                                      onPressed: () async {
                                        await _api.rejectXp(tx['id'].toString());
                                        widget.onChanged();
                                      },
                                    ),
                                  ],
                                ),
                              )),
                          ...pendingRew.map((rw) => ListTile(
                                dense: true,
                                contentPadding: EdgeInsets.zero,
                                title: Text('${rw['recipient_name']}: ${rw['summary']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                                subtitle: Text('Pending Reward Redemption', style: TextStyle(fontSize: 10, color: c.textSecondary)),
                                trailing: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    IconButton(
                                      icon: const Icon(Icons.check_circle_rounded, color: XpPalette.emerald),
                                      onPressed: () async {
                                        await _api.handleRedemptionAction(rw['id'].toString(), 'approve');
                                        widget.onChanged();
                                      },
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.cancel_rounded, color: XpPalette.rose),
                                      onPressed: () async {
                                        await _api.handleRedemptionAction(rw['id'].toString(), 'reject');
                                        widget.onChanged();
                                      },
                                    ),
                                  ],
                                ),
                              )),
                        ],
                      ),
              ),
            ),

          Builder(builder: (context) {
            final q = _ruleSearch.trim().toLowerCase();
            final filteredRules = rules.where((r) {
              if ((r['recipient_type_code']?.toString() ?? '').toUpperCase() == 'INSTITUTION') {
                return false;
              }
              if (q.isEmpty) return true;
              final txt = '${r['activity_name'] ?? ''} ${r['rule_code'] ?? ''} ${r['recipient_type_code'] ?? ''} ${r['activity_category_code'] ?? ''}'.toLowerCase();
              return txt.contains(q);
            }).toList()
              ..sort((a, b) {
                int cmp;
                if (_ruleSortBy == 'xp_amount') {
                  cmp = ((a['xp_amount'] as num?) ?? 0).compareTo((b['xp_amount'] as num?) ?? 0);
                } else if (_ruleSortBy == 'recipient') {
                  cmp = (a['recipient_type_code']?.toString() ?? '').compareTo(b['recipient_type_code']?.toString() ?? '');
                } else {
                  cmp = (a['activity_name']?.toString() ?? '').toLowerCase().compareTo((b['activity_name']?.toString() ?? '').toLowerCase());
                }
                return _ruleSortAsc ? cmp : -cmp;
              });
            final totalRules = filteredRules.length;
            final startIdx = ((_rulePage - 1) * _rulePageSize).clamp(0, totalRules);
            final endIdx = (startIdx + _rulePageSize).clamp(0, totalRules);
            final pagedRules = filteredRules.sublist(startIdx, endIdx);

            return XpSectionCard(
              title: 'Automated & Role-Scoped XP Rules ($totalRules)',
              titleIcon: Icons.rule_rounded,
              trailing: widget.canManageSettings
                  ? ElevatedButton.icon(onPressed: () => _upsertRuleDialog(), icon: const Icon(Icons.add, size: 16), label: const Text('Add Rule'))
                  : null,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      XpSearchField(
                        controller: _ruleSearchCtrl,
                        hintText: 'Search XP rules...',
                        onSubmitted: (v) => setState(() {
                          _ruleSearch = v.trim();
                          _rulePage = 1;
                        }),
                      ),
                      XpFilterDropdown<String>(
                        label: 'Sort By',
                        icon: Icons.sort_rounded,
                        value: _ruleSortBy,
                        items: const [
                          DropdownMenuItem(value: 'activity_name', child: Text('Rule Name')),
                          DropdownMenuItem(value: 'xp_amount', child: Text('XP Amount')),
                          DropdownMenuItem(value: 'recipient', child: Text('Recipient')),
                        ],
                        onChanged: (v) => setState(() {
                          _ruleSortBy = v ?? 'activity_name';
                          _rulePage = 1;
                        }),
                      ),
                      IconButton(
                        tooltip: _ruleSortAsc ? 'Ascending' : 'Descending',
                        onPressed: () => setState(() => _ruleSortAsc = !_ruleSortAsc),
                        icon: Icon(_ruleSortAsc ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded, size: 18, color: XpPalette.primary),
                      ),
                      XpClearFiltersButton(
                        hasActiveFilters: _ruleSearch.isNotEmpty || _ruleSortBy != 'activity_name' || !_ruleSortAsc,
                        onPressed: () {
                          _ruleSearchCtrl.clear();
                          setState(() {
                            _ruleSearch = '';
                            _ruleSortBy = 'activity_name';
                            _ruleSortAsc = true;
                            _rulePage = 1;
                          });
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  if (pagedRules.isEmpty)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 20),
                      child: Center(child: Text('No XP rules match your search.', style: TextStyle(fontSize: 12, color: c.textMuted))),
                    )
                  else
                    ...pagedRules.map((r) {
                      final active = r['is_active'] == true;
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${r['activity_name'] ?? ''} (${r['rule_code']})', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                        subtitle: Text('${r['recipient_type_code']} • ${r['activity_category_code'] ?? ''} • +${r['xp_amount'] ?? 0} XP • Daily Cap: ${r['max_per_day'] ?? '∞'}',
                            style: TextStyle(fontSize: 11, color: c.textSecondary)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.canManageSettings) ...[
                              IconButton(icon: Icon(Icons.edit_outlined, size: 17, color: c.textSecondary), onPressed: () => _upsertRuleDialog(existing: r as Map)),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 17, color: XpPalette.rose),
                                onPressed: () async {
                                  final ok = await showXpConfirmReasonDialog(
                                    context,
                                    title: 'Delete XP Rule',
                                    message: 'Remove automated rule "${r['activity_name'] ?? r['rule_code']}"?',
                                    confirmLabel: 'Delete Rule',
                                    icon: Icons.delete_outline_rounded,
                                  );
                                  if (ok == null) return;
                                  await _api.deleteRule(r['id'].toString());
                                  widget.onChanged();
                                },
                              ),
                            ],
                            Switch(
                              value: active,
                              onChanged: widget.canManageSettings
                                  ? (v) async {
                                      await _api.updateRule(r['id'].toString(), {
                                        'rule_code': r['rule_code'],
                                        'activity_name': r['activity_name'] ?? 'XP Rule',
                                        'description': r['description'] ?? '',
                                        'activity_category_code': r['activity_category_code'] ?? 'ACADEMIC',
                                        'recipient_type_code': r['recipient_type_code'] ?? 'STUDENT',
                                        'xp_amount': r['xp_amount'] ?? 10,
                                        'calculation_mode': r['calculation_mode'] ?? 'FIXED',
                                        'max_per_day': r['max_per_day'],
                                        'is_active': v,
                                      });
                                      widget.onChanged();
                                    }
                                  : null,
                            ),
                          ],
                        ),
                      );
                    }),
                  const SizedBox(height: 10),
                  XpGridPaginationBar(
                    page: _rulePage,
                    pageSize: _rulePageSize,
                    currentItemCount: pagedRules.length,
                    totalRecords: totalRules,
                    onPageChanged: (p) => setState(() => _rulePage = p),
                    onPageSizeChanged: (sz) => setState(() {
                      _rulePageSize = sz;
                      _rulePage = 1;
                    }),
                  ),
                ],
              ),
            );
          }),
          const SizedBox(height: 16),

          XpSectionCard(
            title: 'Level Progression Thresholds (${levels.length})',
            titleIcon: Icons.stairs_rounded,
            trailing: widget.canManageSettings
                ? ElevatedButton.icon(onPressed: () => _upsertLevelDialog(), icon: const Icon(Icons.add, size: 16), label: const Text('Add / Edit Level'))
                : null,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: levels
                  .where((l) => (l['recipient_type_code']?.toString() ?? '').toUpperCase() != 'INSTITUTION')
                  .map((l) {
                final iconChar = xpSafeEmoji(l['badge_icon']?.toString(), '🏅');
                final hex = (l['badge_color']?.toString() ?? '').trim().replaceFirst('#', '');
                final accentInt = hex.length == 6 ? int.tryParse('FF$hex', radix: 16) : null;
                final accent = accentInt != null ? Color(accentInt) : XpPalette.primary;
                return InputChip(
                  avatar: Container(
                    width: 24,
                    height: 24,
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.18),
                      shape: BoxShape.circle,
                    ),
                    child: Text(iconChar, style: const TextStyle(fontSize: 13)),
                  ),
                  label: Text('${l['recipient_type_code']} L${l['level_number']}: ${l['level_name']} (${l['min_xp']}+ XP)',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c.textPrimary)),
                  backgroundColor: c.paleSurface,
                  side: BorderSide(color: accent.withValues(alpha: 0.35)),
                  onPressed: widget.canManageSettings ? () => _upsertLevelDialog(existing: l as Map) : null,
                  onDeleted: widget.canManageSettings
                      ? () async {
                          final ok = await showXpConfirmReasonDialog(
                            context,
                            title: 'Delete Level Tier',
                            message: 'Remove level "${l['level_name']}"?',
                            confirmLabel: 'Delete Level',
                            icon: Icons.delete_outline_rounded,
                          );
                          if (ok == null) return;
                          await _api.deleteLevel(l['id'].toString());
                          widget.onChanged();
                        }
                      : null,
                );
              }).toList(),
            ),
          ),
          const SizedBox(height: 16),

          XpSectionCard(
            title: 'Fairness & Score Appeals (${appeals.length})',
            titleIcon: Icons.gavel_rounded,
            trailing: OutlinedButton.icon(onPressed: _submitAppealDialog, icon: const Icon(Icons.add_circle_outline, size: 15), label: const Text('Submit Appeal')),
            child: appeals.isEmpty
                ? Text('No active appeals.', style: TextStyle(fontSize: 12, color: c.textMuted))
                : Column(
                    children: appeals.map((ap) {
                      final st = (ap['status_code'] ?? ap['status'] ?? 'OPEN').toString();
                      return ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text('${ap['appellant_name'] ?? 'Participant'} — ${ap['entity_type']}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c.textPrimary)),
                        subtitle: Text(ap['reason']?.toString() ?? '', style: TextStyle(fontSize: 11, color: c.textSecondary)),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (widget.canApprove && st == 'OPEN') ...[
                              IconButton(
                                icon: const Icon(Icons.check_circle_outline, color: XpPalette.emerald),
                                onPressed: () async {
                                  await _api.resolveAppeal(ap['id'].toString(), 'APPROVED', 'Reviewed and accepted');
                                  widget.onChanged();
                                },
                              ),
                              IconButton(
                                icon: const Icon(Icons.cancel_outlined, color: XpPalette.rose),
                                onPressed: () async {
                                  await _api.resolveAppeal(ap['id'].toString(), 'REJECTED', 'Reviewed and declined');
                                  widget.onChanged();
                                },
                              ),
                            ] else
                              XpStatusPill(status: st),
                            IconButton(
                              tooltip: 'Delete Appeal',
                              icon: const Icon(Icons.delete_outline, size: 17, color: XpPalette.rose),
                              onPressed: () async {
                                final ok = await showXpConfirmReasonDialog(
                                  context,
                                  title: 'Delete Appeal',
                                  message: 'Permanently delete this appeal record?',
                                  confirmLabel: 'Delete Appeal',
                                  icon: Icons.delete_outline_rounded,
                                );
                                if (ok == null) return;
                                await _api.deleteAppeal(ap['id'].toString());
                                widget.onChanged();
                              },
                            ),
                          ],
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _toggle(XpThemeColors c, String key, String label) {
    final val = _draft[key] == true;
    return SizedBox(
      width: 245,
      child: SwitchListTile(
        contentPadding: EdgeInsets.zero,
        dense: true,
        title: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: c.textPrimary)),
        value: val,
        onChanged: widget.canManageSettings ? (v) => setState(() => _draft[key] = v) : null,
      ),
    );
  }
}
