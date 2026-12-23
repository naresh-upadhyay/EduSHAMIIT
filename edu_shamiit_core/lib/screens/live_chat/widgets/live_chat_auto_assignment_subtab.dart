import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../services/live_chat_api_service.dart';
import 'live_chat_enterprise_grid.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
/// Dedicated Enterprise Routing, Workload & Team SLA Engine (`tab=7`).
/// Distinct from Master Operations & Schedule Settings (`tab=10`).
class LiveChatAutoAssignmentSubtab extends StatefulWidget {
  final List<Map<String, dynamic>> categories;
  final List<Map<String, dynamic>> departments;
  final VoidCallback onChanged;

  const LiveChatAutoAssignmentSubtab({
    super.key,
    required this.categories,
    required this.departments,
    required this.onChanged,
  });

  @override
  State<LiveChatAutoAssignmentSubtab> createState() =>
      _LiveChatAutoAssignmentSubtabState();
}

class _LiveChatAutoAssignmentSubtabState
    extends State<LiveChatAutoAssignmentSubtab> {
  Map<String, dynamic> _draft = {};
  List<Map<String, dynamic>> _agents = [];
  List<Map<String, dynamic>> _instituteStaff = [];
  List<Map<String, dynamic>> _teams = [];
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _priorities = [];
  bool _loading = true;
  bool _saving = false;
  String? _error;

  static final List<Map<String, dynamic>> _strategies = [
    {
      'code': 'LEAST_ACTIVE',
      'title': 'Least Active Workload',
      'subtitle':
          'Routes incoming visitor chats to the available responder carrying the fewest active conversations.',
      'icon': Icons.balance_rounded,
      'color': const Color(0xFF4F46E5),
      'badge': 'Balanced Load',
    },
    {
      'code': 'ROUND_ROBIN',
      'title': 'Fair Round Robin',
      'subtitle':
          'Rotates new visitor handovers sequentially across all online responders by longest idle time.',
      'icon': Icons.loop_rounded,
      'color': const Color(0xFF06B6D4),
      'badge': 'Equal Turn',
    },
    {
      'code': 'DEPARTMENT',
      'title': 'Department & Category Match',
      'subtitle':
          'Matches the enquiry category to the mapped Department Team first, then balances within team capacity.',
      'icon': Icons.account_tree_outlined,
      'color': const Color(0xFF10B981),
      'badge': 'Skill Based',
    },
  ];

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
      final results = await Future.wait([
        LiveChatApiService.instance.fetchConfig(),
        LiveChatApiService.instance.fetchAgentsAndTeams(),
        LiveChatApiService.instance
            .fetchAdminLookups()
            .catchError((_) => <String, dynamic>{}),
      ]);
      if (!mounted) return;
      final cfgRes = results[0];
      final agRes = results[1];
      final lkRes = results[2];
      setState(() {
        _draft =
            Map<String, dynamic>.from((cfgRes['draft_config'] as Map?) ?? {});
        _agents = (agRes['agents'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _instituteStaff = (agRes['institute_staff'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _teams = (agRes['teams'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _roles = (agRes['roles'] as List? ?? lkRes['roles'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _priorities = (lkRes['priorities'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString();
          _loading = false;
        });
      }
    }
  }

  void _updateOps(Map<String, dynamic> patch) {
    final ops = Map<String, dynamic>.from((_draft['operations'] as Map?) ?? {});
    ops.addAll(patch);
    setState(() => _draft['operations'] = ops);
  }

  Future<void> _saveRouting() async {
    setState(() => _saving = true);
    try {
      await LiveChatApiService.instance.saveConfigDraft(_draft);
      await LiveChatApiService.instance.publishConfig();
      widget.onChanged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Auto-assignment routing & SLA rules published!'),
            backgroundColor: Colors.green),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: Text('Failed to save: $e'), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _openTeamDialog([Map<String, dynamic>? team]) {
    final nameCtrl =
        TextEditingController(text: team?['team_name']?.toString() ?? '');
    final descCtrl =
        TextEditingController(text: team?['description']?.toString() ?? '');
    final memberSearchCtrl = TextEditingController();
    String memberRoleFilter = 'ALL';
    final deptCodes = widget.departments
        .map((d) => d['code']?.toString() ?? '')
        .where((c) => c.isNotEmpty)
        .toList();
    String deptCode = team?['department_code']?.toString() ??
        (deptCodes.isNotEmpty ? deptCodes.first : 'GENERAL');
    if (deptCodes.isNotEmpty && !deptCodes.contains(deptCode)) {
      deptCode = deptCodes.first;
    }
    int slaMin = int.tryParse('${team?['sla_response_minutes'] ?? 15}') ?? 15;
    int maxCap = int.tryParse('${team?['max_capacity'] ?? 25}') ?? 25;
    bool isActive = team?['is_active'] != false;
    final selectedMemberIds = ((team?['members'] as List? ?? [])
        .whereType<Map>()
        .map((m) => m['profile_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)).toSet();
    final staffPool = _instituteStaff.isNotEmpty ? _instituteStaff : _agents;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final q = memberSearchCtrl.text.trim().toLowerCase();
          final filteredStaff = staffPool.where((s) {
            final roleCode = (s['role'] ?? '').toString().toLowerCase();
            final roleLabel =
                (s['role_label'] ?? s['role'] ?? '').toString().toLowerCase();
            final name = (s['full_name'] ?? '').toString().toLowerCase();
            if (memberRoleFilter != 'ALL' &&
                roleCode != memberRoleFilter.toLowerCase()) return false;
            if (q.isEmpty) return true;
            return name.contains(q) || roleLabel.contains(q);
          }).toList();

          return lcFormDialog(
            ctx,
            title: team == null
                ? 'Create Support Team'
                : 'Edit Team — ${team['team_name']}',
            maxWidth: 580,
            content: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: nameCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Team Name *', border: OutlineInputBorder()),
                ),
                const SizedBox(height: 10),
                if (widget.departments.isNotEmpty)
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    value: deptCode,
                    initialValue: deptCode,
                    labelText: 'Primary Department',
                    decoration: const InputDecoration(
                        labelText: 'Primary Department',
                        border: OutlineInputBorder(),
                        isDense: true),
                    items: widget.departments
                        .map((d) => DropdownMenuItem(
                              value: d['code'].toString(),
                              child: Text((d['name'] ?? d['label'] ?? d['code'])
                                  .toString()),
                            ))
                        .toList(),
                    onChanged: (v) => setS(() => deptCode = v ?? deptCode),
                  ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    SizedBox(
                      width: 245,
                      child: AppSearchableDropdownFormField<int>.fromMenuItems(
                        value:
                            [5, 10, 15, 30, 60].contains(slaMin) ? slaMin : 15,
                        initialValue:
                            [5, 10, 15, 30, 60].contains(slaMin) ? slaMin : 15,
                        decoration: const InputDecoration(
                            labelText: 'Response SLA',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: const [5, 10, 15, 30, 60]
                            .map((m) => DropdownMenuItem(
                                value: m, child: Text('$m mins')))
                            .toList(),
                        onChanged: (v) => setS(() => slaMin = v ?? 15),
                      ),
                    ),
                    SizedBox(
                      width: 245,
                      child: AppSearchableDropdownFormField<int>.fromMenuItems(
                        value: [10, 20, 25, 50, 100].contains(maxCap)
                            ? maxCap
                            : 25,
                        initialValue: [10, 20, 25, 50, 100].contains(maxCap)
                            ? maxCap
                            : 25,
                        decoration: const InputDecoration(
                            labelText: 'Max Team Capacity',
                            border: OutlineInputBorder(),
                            isDense: true),
                        items: const [10, 20, 25, 50, 100]
                            .map((c) => DropdownMenuItem(
                                value: c, child: Text('$c chats')))
                            .toList(),
                        onChanged: (v) => setS(() => maxCap = v ?? 25),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: descCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                      labelText: 'Team Scope / Description',
                      border: OutlineInputBorder()),
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Team Active for Auto-Routing'),
                  value: isActive,
                  onChanged: (v) => setS(() => isActive = v),
                ),
                const Divider(),
                Text(
                    'Assign Institute Staff (${selectedMemberIds.length} selected)',
                    style: GoogleFonts.outfit(
                        fontSize: 13.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    SizedBox(
                      width: 280,
                      child: TextField(
                        controller: memberSearchCtrl,
                        onChanged: (_) => setS(() {}),
                        decoration: const InputDecoration(
                          isDense: true,
                          prefixIcon: Icon(Icons.search, size: 17),
                          hintText: 'Search staff by name or role...',
                          border: OutlineInputBorder(),
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 220,
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: memberRoleFilter,
                        label: 'Role',
                        isExpanded: true,
                        items: [
                          const DropdownMenuItem(
                              value: 'ALL', child: Text('All Institute Roles')),
                          ..._roles.map((r) => DropdownMenuItem(
                                value: (r['name'] ?? r['code']).toString(),
                                child: Text(
                                    (r['label'] ?? r['name'] ?? r['code'])
                                        .toString()),
                              )),
                        ],
                        onChanged: (v) =>
                            setS(() => memberRoleFilter = v ?? 'ALL'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                SizedBox(
                  height: 190,
                  child: ListView(
                    children: filteredStaff.map((ag) {
                      final pid = ag['profile_id'].toString();
                      final checked = selectedMemberIds.contains(pid);
                      final agName =
                          (ag['full_name']?.toString().trim().isNotEmpty ==
                                  true)
                              ? ag['full_name'].toString().trim()
                              : 'Support Staff';
                      final roleLbl =
                          (ag['role_label'] ?? ag['role'] ?? 'Staff')
                              .toString();
                      return CheckboxListTile(
                        dense: true,
                        value: checked,
                        title:
                            Text(agName, style: const TextStyle(fontSize: 13)),
                        subtitle: Text(
                            '$roleLbl • ${ag['availability'] ?? 'Offline'}',
                            style: const TextStyle(fontSize: 11)),
                        onChanged: (v) {
                          setS(() {
                            if (v == true) {
                              selectedMemberIds.add(pid);
                            } else {
                              selectedMemberIds.remove(pid);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel')),
              ElevatedButton.icon(
                onPressed: () async {
                  if (nameCtrl.text.trim().isEmpty) return;
                  await LiveChatApiService.instance.saveTeam({
                    if (team?['id'] != null) 'id': team!['id'].toString(),
                    'team_name': nameCtrl.text.trim(),
                    'department_code': deptCode,
                    'description': descCtrl.text.trim(),
                    'max_capacity': maxCap,
                    'sla_response_minutes': slaMin,
                    'is_active': isActive,
                    'is_available': isActive,
                    'member_ids': selectedMemberIds.toList(),
                  });
                  if (ctx.mounted) Navigator.pop(ctx);
                  _load();
                },
                icon: const Icon(Icons.save, size: 16),
                label: const Text('Save Team'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Center(
          child: Padding(
              padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
    }
    if (_error != null) {
      return lcSurfaceCard(
        context,
        child: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.redAccent),
            const SizedBox(width: 10),
            Expanded(
                child:
                    Text('Could not load auto-assignment settings: $_error')),
            ElevatedButton(onPressed: _load, child: const Text('Retry')),
          ],
        ),
      );
    }

    final ops = Map<String, dynamic>.from((_draft['operations'] as Map?) ?? {});
    final activeStrategy =
        ops['assignment_strategy']?.toString() ?? 'LEAST_ACTIVE';
    final routingRules = (ops['routing_rules'] is Map)
        ? Map<String, dynamic>.from(ops['routing_rules'] as Map)
        : <String, dynamic>{};

    final enabledCount = _agents.where((a) => a['is_enabled'] == true).length;
    final availableCount = _agents
        .where(
            (a) => a['is_enabled'] == true && a['availability'] == 'Available')
        .length;
    final activeTeams = _teams.where((t) => t['is_active'] != false).toList();
    final avgSla = activeTeams.isEmpty
        ? 15
        : (activeTeams.fold<int>(
                    0,
                    (sum, t) =>
                        sum +
                        (int.tryParse('${t['sla_response_minutes'] ?? 15}') ??
                            15)) /
                activeTeams.length)
            .round();

    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LcKpiRow(cards: [
          LcKpiStatCard(
            label: 'Active Routing Mode',
            value: _strategies
                .firstWhere((s) => s['code'] == activeStrategy,
                    orElse: () => _strategies.first)['title']
                .toString(),
            icon: Icons.alt_route_rounded,
            accent: Theme.of(context).colorScheme.primary,
          ),
          LcKpiStatCard(
            label: 'Available Bell Responders',
            value: '$availableCount / $enabledCount',
            subtitle: 'Eligible for incoming handover',
            icon: Icons.support_agent_rounded,
            accent: const Color(0xFF10B981),
          ),
          LcKpiStatCard(
            label: 'Support Teams',
            value: '${activeTeams.length} Active',
            subtitle: '${_teams.length} configured total',
            icon: Icons.groups_rounded,
            accent: const Color(0xFF06B6D4),
          ),
          LcKpiStatCard(
            label: 'Target First-Response SLA',
            value: '$avgSla min',
            subtitle: 'Across configured queues',
            icon: Icons.speed_rounded,
            accent: const Color(0xFFF59E0B),
          ),
        ]),
        const SizedBox(height: 16),

        // 1. Visual Routing Algorithm Selector + Workload Guardrails
        LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 980;
            final strategyCard = lcSurfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Intelligent Assignment Algorithm',
                      style: GoogleFonts.outfit(
                          fontSize: 17, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(
                      'Select how incoming live chat handovers are scored and distributed across active responders.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 14),
                  ..._strategies.map((st) {
                    final code = st['code'].toString();
                    final selected = activeStrategy == code;
                    final color = st['color'] as Color;
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: InkWell(
                        onTap: () => _updateOps({'assignment_strategy': code}),
                        borderRadius: BorderRadius.circular(12),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: selected
                                ? color.withValues(alpha: isDark ? 0.16 : 0.08)
                                : (isDark
                                    ? const Color(0xFF0F172A)
                                    : const Color(0xFFF8FAFC)),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: selected
                                  ? color
                                  : (isDark
                                      ? Colors.white12
                                      : const Color(0xFFE2E8F0)),
                              width: selected ? 1.6 : 1,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(9),
                                decoration: BoxDecoration(
                                  color: color.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: Icon(st['icon'] as IconData,
                                    color: color, size: 20),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Wrap(
                                      spacing: 8,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Text(st['title'].toString(),
                                            style: GoogleFonts.outfit(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 14.5)),
                                        LcStatusPill(
                                            label: st['badge'].toString(),
                                            color: color),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(st['subtitle'].toString(),
                                        style: GoogleFonts.dmSans(
                                            fontSize: 12, color: Colors.grey)),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Icon(
                                selected
                                    ? Icons.check_circle_rounded
                                    : Icons.radio_button_unchecked_rounded,
                                color: selected ? color : Colors.grey,
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  }),
                ],
              ),
            );

            final overflowPolicy =
                ops['overflow_fallback']?.toString() ?? 'AI_AND_QUEUE';
            final defaultCap =
                int.tryParse('${ops['default_max_concurrent_chats'] ?? 5}') ??
                    5;
            final slaEscalation =
                int.tryParse('${ops['sla_escalation_minutes'] ?? 5}') ?? 5;

            final guardrailsCard = lcSurfaceCard(
              context,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('Capacity & Overflow Policy',
                      style: GoogleFonts.outfit(
                          fontSize: 17, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(
                      'Control queue fallbacks, sticky returning visitors, and SLA alert thresholds.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                  const SizedBox(height: 14),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Sticky Returning Visitor Routing',
                        style: TextStyle(
                            fontSize: 13.5, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Re-assign returning visitors to their previous agent when available.',
                        style: TextStyle(fontSize: 11.5)),
                    value: ops['sticky_agent_assignment'] != false,
                    onChanged: (v) =>
                        _updateOps({'sticky_agent_assignment': v}),
                  ),
                  const Divider(height: 16),
                  AppSearchableDropdownFormField<String>.fromMenuItems(
                    value: ['AI_AND_QUEUE', 'KEEP_RINGING', 'AUTO_ENQUIRY']
                            .contains(overflowPolicy)
                        ? overflowPolicy
                        : 'AI_AND_QUEUE',
                    initialValue: [
                      'AI_AND_QUEUE',
                      'KEEP_RINGING',
                      'AUTO_ENQUIRY'
                    ].contains(overflowPolicy)
                        ? overflowPolicy
                        : 'AI_AND_QUEUE',
                    decoration: const InputDecoration(
                      labelText: 'When All Agents Are At Max Capacity',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'AI_AND_QUEUE',
                          child: Text(
                              'Keep in Priority Queue + EduAI Engages Visitor',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'KEEP_RINGING',
                          child: Text(
                              'Continue Ringing Next Available Responder',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'AUTO_ENQUIRY',
                          child: Text(
                              'Offer Formal Enquiry Capture Immediately',
                              overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (v) =>
                        _updateOps({'overflow_fallback': v ?? 'AI_AND_QUEUE'}),
                  ),
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child:
                            AppSearchableDropdownFormField<int>.fromMenuItems(
                          value: [3, 5, 8, 10, 15].contains(defaultCap)
                              ? defaultCap
                              : 5,
                          initialValue: [3, 5, 8, 10, 15].contains(defaultCap)
                              ? defaultCap
                              : 5,
                          decoration: const InputDecoration(
                              labelText: 'Default Max Chats / Agent',
                              border: OutlineInputBorder(),
                              isDense: true),
                          items: const [3, 5, 8, 10, 15]
                              .map((c) => DropdownMenuItem(
                                  value: c,
                                  child: Text('$c concurrent',
                                      overflow: TextOverflow.ellipsis)))
                              .toList(),
                          onChanged: (v) => _updateOps(
                              {'default_max_concurrent_chats': v ?? 5}),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child:
                            AppSearchableDropdownFormField<int>.fromMenuItems(
                          value: [2, 5, 10, 15].contains(slaEscalation)
                              ? slaEscalation
                              : 5,
                          initialValue: [2, 5, 10, 15].contains(slaEscalation)
                              ? slaEscalation
                              : 5,
                          decoration: const InputDecoration(
                              labelText: 'Unclaimed Escalation SLA',
                              border: OutlineInputBorder(),
                              isDense: true),
                          items: const [2, 5, 10, 15]
                              .map((m) => DropdownMenuItem(
                                  value: m,
                                  child: Text('$m mins',
                                      overflow: TextOverflow.ellipsis)))
                              .toList(),
                          onChanged: (v) =>
                              _updateOps({'sla_escalation_minutes': v ?? 5}),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  ElevatedButton.icon(
                    onPressed: _saving ? null : _saveRouting,
                    icon: const Icon(Icons.publish_rounded, size: 16),
                    label: Text(_saving
                        ? 'Publishing Rules...'
                        : 'Save & Publish Routing Rules'),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 14),
                    ),
                  ),
                ],
              ),
            );

            if (isWide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(flex: 6, child: strategyCard),
                  const SizedBox(width: 16),
                  Expanded(flex: 5, child: guardrailsCard),
                ],
              );
            }
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                strategyCard,
                const SizedBox(height: 16),
                guardrailsCard
              ],
            );
          },
        ),
        const SizedBox(height: 16),

        // 2. Category -> Department & Team Routing Matrix (Uses live DB Lookups)
        if (widget.categories.isNotEmpty)
          lcSurfaceCard(
            context,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Category & Department Routing Matrix',
                            style: GoogleFonts.outfit(
                                fontSize: 16.5, fontWeight: FontWeight.bold)),
                        Text(
                            'Map Enquiry Categories from Lookups to target Departments and Support Teams.',
                            style: GoogleFonts.dmSans(
                                fontSize: 12, color: Colors.grey)),
                      ],
                    ),
                    OutlinedButton.icon(
                      onPressed: _saving ? null : _saveRouting,
                      icon: const Icon(Icons.save_outlined, size: 16),
                      label: const Text('Save Matrix'),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (context, constraints) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints:
                          BoxConstraints(minWidth: constraints.maxWidth),
                      child: ResizableDataTable(
                        headingRowHeight: 42,
                        dataRowMinHeight: 54,
                        dataRowMaxHeight: 62,
                        headingRowColor: WidgetStatePropertyAll(isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF8FAFC)),
                        columns: const [
                          DataColumn(label: Text('Enquiry Category')),
                          DataColumn(label: Text('Target Department')),
                          DataColumn(label: Text('Preferred Support Team')),
                          DataColumn(label: Text('Auto-Priority')),
                        ],
                        rows: widget.categories.map((cat) {
                          final catCode = (cat['code'] ?? '').toString();
                          final catLabel =
                              (cat['label'] ?? cat['name'] ?? catCode)
                                  .toString();
                          final rule = (routingRules[catCode] is Map)
                              ? Map<String, dynamic>.from(
                                  routingRules[catCode] as Map)
                              : <String, dynamic>{};

                          final deptCodes = widget.departments
                              .map((d) => d['code'].toString())
                              .where((v) => v.isNotEmpty)
                              .toList();
                          final curDept = rule['department_code']?.toString() ??
                              (deptCodes.contains(catCode)
                                  ? catCode
                                  : (deptCodes.isNotEmpty
                                      ? deptCodes.first
                                      : 'GENERAL'));
                          final safeDept = deptCodes.contains(curDept)
                              ? curDept
                              : (deptCodes.isNotEmpty ? deptCodes.first : null);
                          final curTeamId = rule['team_id']?.toString() ?? '';
                          final safeTeamId =
                              _teams.any((t) => t['id'].toString() == curTeamId)
                                  ? curTeamId
                                  : '';
                          final curPrio =
                              rule['priority']?.toString() ?? 'Medium';

                          void patchRule(Map<String, dynamic> p) {
                            final nextRules =
                                Map<String, dynamic>.from(routingRules);
                            nextRules[catCode] = {...rule, ...p};
                            _updateOps({'routing_rules': nextRules});
                          }

                          return DataRow(cells: [
                            DataCell(Text(catLabel,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    fontSize: 12.5))),
                            DataCell(
                              SizedBox(
                                width: 210,
                                child: widget.departments.isEmpty
                                    ? Text(curDept)
                                    : AppSearchableDropdown<
                                        String>.fromMenuItems(
                                        value: safeDept,
                                        isExpanded: true,
                                        compact: true,
                                        items: widget.departments
                                            .map((d) => DropdownMenuItem(
                                                  value: d['code'].toString(),
                                                  child: Text(
                                                      (d['name'] ??
                                                              d['label'] ??
                                                              d['code'])
                                                          .toString(),
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                          fontSize: 12)),
                                                ))
                                            .toList(),
                                        onChanged: (v) {
                                          if (v != null)
                                            patchRule({'department_code': v});
                                        },
                                      ),
                              ),
                            ),
                            DataCell(
                              SizedBox(
                                width: 210,
                                child:
                                    AppSearchableDropdown<String>.fromMenuItems(
                                  value: safeTeamId,
                                  isExpanded: true,
                                  compact: true,
                                  items: [
                                    const DropdownMenuItem(
                                        value: '',
                                        child: Text('Any Available Team',
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(fontSize: 12))),
                                    ..._teams.map((t) => DropdownMenuItem(
                                          value: t['id'].toString(),
                                          child: Text(t['team_name'].toString(),
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 12)),
                                        )),
                                  ],
                                  onChanged: (v) =>
                                      patchRule({'team_id': v ?? ''}),
                                ),
                              ),
                            ),
                            DataCell(
                              Builder(builder: (_) {
                                final prioLabels = _priorities.isNotEmpty
                                    ? _priorities
                                        .map((p) => (p['label'] ??
                                                p['value_name'] ??
                                                p['name'] ??
                                                p['code'] ??
                                                '')
                                            .toString())
                                        .where((s) => s.isNotEmpty)
                                        .toList()
                                    : const ['Low', 'Medium', 'High', 'Urgent'];
                                final safePrio = prioLabels.contains(curPrio)
                                    ? curPrio
                                    : (prioLabels.contains('Medium')
                                        ? 'Medium'
                                        : prioLabels.first);
                                return SizedBox(
                                  width: 140,
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    value: safePrio,
                                    isExpanded: true,
                                    compact: true,
                                    items: prioLabels
                                        .map((p) => DropdownMenuItem(
                                            value: p,
                                            child: Text(p,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(
                                                    fontSize: 12))))
                                        .toList(),
                                    onChanged: (v) {
                                      if (v != null) patchRule({'priority': v});
                                    },
                                  ),
                                );
                              }),
                            ),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 16),

        // 3. Support Teams & SLA Directory
        lcSurfaceCard(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 10,
                runSpacing: 8,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Support Teams, Capacity & SLA Directory',
                          style: GoogleFonts.outfit(
                              fontSize: 16.5, fontWeight: FontWeight.bold)),
                      Text(
                          'Configure department queues, concurrent chat limits, and response SLAs.',
                          style: GoogleFonts.dmSans(
                              fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  ElevatedButton.icon(
                    onPressed: () => _openTeamDialog(),
                    icon: const Icon(Icons.group_add_rounded, size: 16),
                    label: const Text('Create Team'),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              if (_teams.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(20),
                  child: Text(
                      'No support teams created yet. Click "Create Team" to set up department queues.',
                      style: TextStyle(color: Colors.grey)),
                )
              else
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: _teams.map((t) {
                    final active = t['is_active'] != false;
                    final members =
                        (t['members'] as List? ?? []).whereType<Map>().toList();
                    return SizedBox(
                      width: 320,
                      child: lcSurfaceCard(
                        context,
                        padding: const EdgeInsets.all(14),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(t['team_name']?.toString() ?? '',
                                      style: GoogleFonts.outfit(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15)),
                                ),
                                LcStatusPill(
                                  label: active ? 'Active' : 'Paused',
                                  color: active ? Colors.green : Colors.grey,
                                  showDot: true,
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                LcStatusPill(
                                    label: t['department_code']?.toString() ??
                                        'GENERAL',
                                    color:
                                        Theme.of(context).colorScheme.primary),
                                LcStatusPill(
                                    label: 'SLA: ${t['sla_response_minutes']}m',
                                    color: Colors.amber.shade700),
                                LcStatusPill(
                                    label: 'Cap: ${t['max_capacity']}',
                                    color: const Color(0xFF06B6D4)),
                              ],
                            ),
                            if ((t['description'] ?? '')
                                .toString()
                                .isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Text(t['description'].toString(),
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                      fontSize: 12, color: Colors.grey)),
                            ],
                            const SizedBox(height: 8),
                            if (members.isNotEmpty)
                              Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: members.map((m) {
                                  final mid = m['profile_id']?.toString() ?? '';
                                  final mName = (m['full_name']
                                              ?.toString()
                                              .trim()
                                              .isNotEmpty ==
                                          true)
                                      ? m['full_name'].toString().trim()
                                      : 'Support Agent';
                                  return InputChip(
                                    label: Text(mName,
                                        style: const TextStyle(fontSize: 11)),
                                    visualDensity: VisualDensity.compact,
                                    onDeleted: mid.isEmpty
                                        ? null
                                        : () async {
                                            await LiveChatApiService.instance
                                                .removeTeamMember(
                                                    t['id'].toString(), mid);
                                            _load();
                                          },
                                  );
                                }).toList(),
                              )
                            else
                              const Text('No members assigned yet.',
                                  style: TextStyle(
                                      fontSize: 11.5, color: Colors.grey)),
                            const SizedBox(height: 10),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                      '${members.length} assigned member(s)',
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600)),
                                ),
                                IconButton(
                                  tooltip: 'Delete Team',
                                  icon: const Icon(Icons.delete_outline,
                                      size: 17, color: Colors.redAccent),
                                  onPressed: () async {
                                    await LiveChatApiService.instance
                                        .deleteTeam(t['id'].toString());
                                    _load();
                                  },
                                ),
                                TextButton.icon(
                                  onPressed: () => _openTeamDialog(t),
                                  icon:
                                      const Icon(Icons.edit_outlined, size: 15),
                                  label: const Text('Configure'),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
            ],
          ),
        ),
      ],
    );
  }
}
