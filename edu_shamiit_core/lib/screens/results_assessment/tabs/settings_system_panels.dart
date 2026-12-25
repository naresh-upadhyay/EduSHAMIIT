import 'dart:convert';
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
/// Settings 9 — Notifications Event Rules, Live Template Studio & Channels
class RaNotificationsPanel extends ConsumerStatefulWidget {
  const RaNotificationsPanel({super.key});
  @override
  ConsumerState<RaNotificationsPanel> createState() => _RaNotificationsPanelState();
}

class _RaNotificationsPanelState extends ConsumerState<RaNotificationsPanel> {
  String? _selectedId;
  final _tplNameCtrl = TextEditingController();
  final _subjCtrl = TextEditingController();
  final _msgCtrl = TextEditingController();
  String _eventTrigger = 'RESULT_PUBLISHED';
  String _category = 'Publication';
  String _status = 'Active';
  Set<String> _channels = {'EMAIL', 'APP'};
  Set<String> _recipients = {'STUDENT', 'PARENT'};
  Map<String, dynamic> _globalNotif = {};
  bool _initGlobal = false;
  String _notifSortBy = 'event_trigger';
  bool _notifSortAsc = true;

  @override
  void dispose() {
    _tplNameCtrl.dispose();
    _subjCtrl.dispose();
    _msgCtrl.dispose();
    super.dispose();
  }

  void _selectRule(Map<String, dynamic>? r) {
    setState(() {
      _selectedId = r?['id']?.toString();
      _eventTrigger = (r?['event_trigger'] ?? 'RESULT_PUBLISHED').toString();
      _category = (r?['category'] ?? 'Publication').toString();
      _tplNameCtrl.text = (r?['template_name'] ?? '').toString();
      _subjCtrl.text = (r?['subject_template'] ?? '').toString();
      _msgCtrl.text = (r?['message_template'] ?? '').toString();
      _status = (r?['status'] ?? 'Active').toString();
      _channels = (r?['channels'] as List? ?? ['EMAIL', 'APP']).map((e) => '$e'.toUpperCase()).toSet();
      _recipients = (r?['recipient_groups'] as List? ?? ['STUDENT']).map((e) => '$e'.toUpperCase()).toSet();
    });
  }

  Future<void> _saveRule() async {
    if (_tplNameCtrl.text.trim().isEmpty) return;
    await RaApiService.instance.upsertNotificationRule({
      if (_selectedId != null) 'id': _selectedId,
      'event_trigger': _eventTrigger,
      'category': _category,
      'template_name': _tplNameCtrl.text.trim(),
      'subject_template': _subjCtrl.text.trim(),
      'message_template': _msgCtrl.text.trim(),
      'channels': _channels.toList(),
      'recipient_groups': _recipients.toList(),
      'status': _status,
    });
    await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(8);
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Notification rule & template saved.'), backgroundColor: RaPalette.emerald));
    }
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final rules = st.notificationRules;
    final stats = st.notificationStats;
    final opts = st.filterOptions;
    if (!_initGlobal) {
      final server = opts.settings['notifications'] is Map
          ? Map<String, dynamic>.from(opts.settings['notifications'] as Map)
          : (opts.settings['notification'] is Map ? Map<String, dynamic>.from(opts.settings['notification'] as Map) : <String, dynamic>{});
      _globalNotif = {'enable_app': true, 'enable_email': true, 'enable_sms': false, 'enable_whatsapp': false, 'quiet_hours_enabled': true, 'quiet_hours_start': '21:00', 'quiet_hours_end': '07:00', ...server};
      _initGlobal = true;
    }

    if (_selectedId == null && _tplNameCtrl.text.isEmpty && rules.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedId == null && rules.isNotEmpty) _selectRule(rules.first);
      });
    }

    final activeCount = rules.where((r) => r['status'] == 'Active').length;
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Event Rules', value: '${rules.length}', icon: Icons.notifications_active_outlined, color: RaPalette.primary),
          RaKpiItem(label: 'Active Rules', value: '$activeCount', icon: Icons.check_circle_outline, color: RaPalette.emerald),
          RaKpiItem(label: 'Total Delivered', value: '${stats['sent'] ?? 0}', icon: Icons.send_rounded, color: RaPalette.indigo),
          RaKpiItem(label: 'Read Receipts', value: '${stats['read'] ?? 0}', icon: Icons.mark_email_read_outlined, color: RaPalette.purple),
          RaKpiItem(label: 'Quiet Hours', value: _globalNotif['quiet_hours_enabled'] == true ? '${_globalNotif['quiet_hours_start']}-${_globalNotif['quiet_hours_end']}' : 'Off', icon: Icons.bedtime_outlined, color: RaPalette.amber),
        ]),
        const SizedBox(height: 12),

        RaSectionCard(
          title: 'Global Channels & Quiet Hours Configuration',
          icon: Icons.hub_outlined,
          trailing: ElevatedButton.icon(
            onPressed: () => saveSettingsMap(context, ref, 'notifications', _globalNotif),
            icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
            label: const Text('Save Channel Policy', style: TextStyle(color: Colors.white)),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
          ),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              FilterChip(label: const Text('In-App Alerts'), selected: _globalNotif['enable_app'] == true, onSelected: (v) => setState(() => _globalNotif['enable_app'] = v)),
              FilterChip(label: const Text('Email Dispatch'), selected: _globalNotif['enable_email'] == true, onSelected: (v) => setState(() => _globalNotif['enable_email'] = v)),
              FilterChip(label: const Text('SMS Gateway'), selected: _globalNotif['enable_sms'] == true, onSelected: (v) => setState(() => _globalNotif['enable_sms'] = v)),
              FilterChip(label: const Text('WhatsApp'), selected: _globalNotif['enable_whatsapp'] == true, onSelected: (v) => setState(() => _globalNotif['enable_whatsapp'] = v)),
              FilterChip(label: const Text('Quiet Hours (No Night Alerts)'), selected: _globalNotif['quiet_hours_enabled'] == true, onSelected: (v) => setState(() => _globalNotif['quiet_hours_enabled'] = v)),
            ],
          ),
        ),
        const SizedBox(height: 12),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 6,
          rightFlex: 6,
          left: RaSectionCard(
            title: 'Notification Event Rules (${rules.length})',
            icon: Icons.notifications_active_rounded,
            trailing: ElevatedButton.icon(
              onPressed: () => _selectRule(null),
              icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
              label: const Text('Add Rule', style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
            ),
            child: RaLocalPaginatedView<Map<String, dynamic>>(
              items: raSortedItems(rules, (r) => r[_notifSortBy] ?? '', _notifSortAsc),
              builder: (pageRules) => RaStyledTable(
                isEmpty: pageRules.isEmpty,
                emptyMessage: 'No notification rules configured yet.',
                child: ResizableDataTable(
                  showCheckboxColumn: false,
                  sortColumnIndex: raSortColumnIndex(
                    const ['event_trigger', 'category', 'template_name', 'status', null],
                    _notifSortBy,
                  ),
                  sortAscending: _notifSortAsc,
                  columns: [
                    DataColumn(
                      label: const Text('Event Trigger'),
                      onSort: (_, asc) => setState(() {
                        _notifSortBy = 'event_trigger';
                        _notifSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Category'),
                      onSort: (_, asc) => setState(() {
                        _notifSortBy = 'category';
                        _notifSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Template Name'),
                      onSort: (_, asc) => setState(() {
                        _notifSortBy = 'template_name';
                        _notifSortAsc = asc;
                      }),
                    ),
                    DataColumn(
                      label: const Text('Status'),
                      onSort: (_, asc) => setState(() {
                        _notifSortBy = 'status';
                        _notifSortAsc = asc;
                      }),
                    ),
                    const DataColumn(label: Text('Actions')),
                  ],
                  rows: pageRules.map((r) {
                    final rid = r['id'].toString();
                    return DataRow(
                      selected: rid == _selectedId,
                      onSelectChanged: (_) => _selectRule(r),
                      cells: [
                        DataCell(Text('${r['event_trigger']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(Text('${r['category']}')),
                        DataCell(Text('${r['template_name']}')),
                        DataCell(
                          Switch(
                            value: r['status'] == 'Active',
                            onChanged: (v) async {
                              await RaApiService.instance.upsertNotificationRule({'id': r['id'], 'status': v ? 'Active' : 'Inactive'});
                              await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(8);
                            },
                          ),
                        ),
                        DataCell(
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _selectRule(r)),
                              IconButton(
                                icon: const Icon(Icons.delete_outline, size: 17, color: RaPalette.rose),
                                onPressed: () async {
                                  await RaApiService.instance.deleteNotificationRule(rid);
                                  if (_selectedId == rid) _selectRule(null);
                                  await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(8);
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
          right: RaSectionCard(
            title: 'Live Message Template Studio',
            icon: Icons.edit_note_rounded,
            iconColor: RaPalette.purple,
            trailing: ElevatedButton.icon(
              onPressed: _saveRule,
              icon: const Icon(Icons.save_rounded, size: 16, color: Colors.white),
              label: const Text('Save Rule', style: TextStyle(color: Colors.white)),
              style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AppSearchableDropdown<String>(
                  label: 'Event Trigger',
                  value: _eventTrigger,
                  items: raSafeItems(['RESULT_PUBLISHED', 'MODERATION_PENDING', 'MODERATION_RETURNED', 'REVALUATION_SUBMITTED', 'REVALUATION_DECISION', 'REMEDIAL_ASSIGNED'], _eventTrigger),
                  itemLabel: (v) => v,
                  onChanged: (v) => setState(() => _eventTrigger = v ?? _eventTrigger),
                ),
                const SizedBox(height: 10),
                AppSearchableDropdown<String>(
                  label: 'Category',
                  value: _category,
                  items: raSafeItems(['Publication', 'Moderation', 'Revaluation', 'Remedial', 'Evaluation'], _category),
                  itemLabel: (v) => v,
                  onChanged: (v) => setState(() => _category = v ?? _category),
                ),
                const SizedBox(height: 10),
                TextField(controller: _tplNameCtrl, decoration: const InputDecoration(labelText: 'Template Name *', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 10),
                TextField(controller: _subjCtrl, decoration: const InputDecoration(labelText: 'Email / Push Subject', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 10),
                TextField(controller: _msgCtrl, maxLines: 3, decoration: const InputDecoration(labelText: 'Message Body Template', border: OutlineInputBorder(), isDense: true)),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ['{{StudentName}}', '{{AdmissionNo}}', '{{ClassName}}', '{{Percentage}}', '{{Grade}}'].map((tok) {
                    return ActionChip(
                      label: Text(tok, style: const TextStyle(fontSize: 11)),
                      onPressed: () => setState(() => _msgCtrl.text = '${_msgCtrl.text} $tok'.trim()),
                    );
                  }).toList(),
                ),
                const Divider(height: 16),
                Text('Channels & Recipient Groups', style: RaFonts.inter(fontSize: 11.5, fontWeight: FontWeight.w700)),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ['APP', 'EMAIL', 'SMS', 'WHATSAPP'].map((c) => FilterChip(
                        label: Text(c, style: const TextStyle(fontSize: 11)),
                        selected: _channels.contains(c),
                        onSelected: (v) => setState(() => v ? _channels.add(c) : _channels.remove(c)),
                      )).toList(),
                ),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: ['STUDENT', 'PARENT', 'TEACHER', 'HOD', 'ADMIN'].map((g) => FilterChip(
                        label: Text(g, style: const TextStyle(fontSize: 11)),
                        selected: _recipients.contains(g),
                        onSelected: (v) => setState(() => v ? _recipients.add(g) : _recipients.remove(g)),
                      )).toList(),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}

/// Settings 11 — Access & Permissions Multi-Module Matrix + Security Policies
class RaAccessPermissionsPanel extends ConsumerStatefulWidget {
  const RaAccessPermissionsPanel({super.key});
  @override
  ConsumerState<RaAccessPermissionsPanel> createState() => _RaAccessPermissionsPanelState();
}

class _RaAccessPermissionsPanelState extends ConsumerState<RaAccessPermissionsPanel> {
  String? _selectedRoleId;
  Map<String, dynamic> _securityCfg = {};
  bool _initSec = false;
  String _roleSortBy = 'display_name';
  bool _roleSortAsc = true;

  static const _modules = ['evaluation', 'results', 'moderation', 'revaluation', 'remedial'];
  static const _actions = ['view', 'create', 'edit', 'delete', 'approve', 'publish', 'unlock', 'export'];

  Future<void> _addCustomRoleDialog() async {
    final nameCtrl = TextEditingController();
    final dispCtrl = TextEditingController();
    String scope = 'INSTITUTION';
    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setD) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Create Custom RA Permission Role'),
          content: SizedBox(
            width: math.min(400, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: dispCtrl, decoration: const InputDecoration(labelText: 'Display Name (e.g. Exam Coordinator) *', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Role Key (e.g. exam_coordinator)', border: OutlineInputBorder(), isDense: true)),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>(
                    label: 'Data Access Scope',
                    value: scope,
                    items: SystemLookupService.instance.cachedCodes('DATA_SCOPE_RESULTS', platformMode: false, fallback: const ['INSTITUTION', 'CAMPUS', 'ASSIGNED_CLASSES', 'OWN_CLASSES', 'OWN_RECORDS']),
                    itemLabel: (v) => v,
                    onChanged: (v) => setD(() => scope = v ?? scope),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (dispCtrl.text.trim().isEmpty) return;
                await RaApiService.instance.upsertRoleScope({
                  'role_name': nameCtrl.text.trim().isNotEmpty ? nameCtrl.text.trim().toLowerCase() : dispCtrl.text.trim().toLowerCase().replaceAll(' ', '_'),
                  'display_name': dispCtrl.text.trim(),
                  'role_scope': scope,
                  'role_type': 'Custom',
                  'status': 'Active',
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(9);
              },
              child: const Text('Save Role'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final roles = st.roleScopes;
    final opts = st.filterOptions;
    if (!_initSec) {
      final server = opts.settings['access'] is Map
          ? Map<String, dynamic>.from(opts.settings['access'] as Map)
          : (opts.settings['access_security'] is Map ? Map<String, dynamic>.from(opts.settings['access_security'] as Map) : <String, dynamic>{});
      _securityCfg = {
        'enforce_rbac_strictly': true,
        'enforce_maker_checker': true,
        'require_reason_for_unlock': true,
        'log_mark_exports': true,
        ...server,
      };
      _initSec = true;
    }

    final selectedRole = roles.where((r) => r['id'].toString() == _selectedRoleId).firstOrNull ?? (roles.isNotEmpty ? roles.first : null);
    final pm = selectedRole?['permissions_matrix'] is Map ? Map<String, dynamic>.from(selectedRole!['permissions_matrix'] as Map) : <String, dynamic>{};
    final approveRoles = roles.where((r) => (r['permissions_matrix'] is Map) && ((r['permissions_matrix']['results'] is Map && r['permissions_matrix']['results']['approve'] == true))).length;
    final totalUsers = roles.fold<int>(0, (s, r) => s + (int.tryParse('${r['user_count'] ?? 0}') ?? 0));
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'ERP Roles', value: '${roles.length}', icon: Icons.security_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Assigned Users', value: '$totalUsers', icon: Icons.people_outline, color: RaPalette.indigo),
          RaKpiItem(label: 'Approval Roles', value: '$approveRoles', icon: Icons.verified_outlined, color: RaPalette.emerald),
          RaKpiItem(label: 'RBAC Enforcement', value: _securityCfg['enforce_rbac_strictly'] == true ? 'Strict' : 'Standard', icon: Icons.shield_outlined, color: RaPalette.purple),
          RaKpiItem(label: 'Maker-Checker', value: _securityCfg['enforce_maker_checker'] == true ? 'Enforced' : 'Off', icon: Icons.gavel_rounded, color: RaPalette.amber),
        ]),
        const SizedBox(height: 12),

        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 5,
          rightFlex: 7,
          left: Column(
            children: [
              RaSectionCard(
                title: 'ERP Roles (${roles.length})',
                icon: Icons.admin_panel_settings_outlined,
                trailing: ElevatedButton.icon(
                  onPressed: _addCustomRoleDialog,
                  icon: const Icon(Icons.add_rounded, size: 15, color: Colors.white),
                  label: const Text('Add Role', style: TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                ),
                child: RaLocalPaginatedView<Map<String, dynamic>>(
                  items: raSortedItems(roles, (r) => r[_roleSortBy] ?? '', _roleSortAsc),
                  builder: (pageRoles) => RaStyledTable(
                    isEmpty: pageRoles.isEmpty,
                    child: ResizableDataTable(
                      showCheckboxColumn: false,
                      sortColumnIndex: raSortColumnIndex(
                        const ['display_name', 'role_scope', 'user_count', 'status'],
                        _roleSortBy,
                      ),
                      sortAscending: _roleSortAsc,
                      columns: [
                        DataColumn(
                          label: const Text('Role'),
                          onSort: (_, asc) => setState(() {
                            _roleSortBy = 'display_name';
                            _roleSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Scope'),
                          onSort: (_, asc) => setState(() {
                            _roleSortBy = 'role_scope';
                            _roleSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Users'),
                          onSort: (_, asc) => setState(() {
                            _roleSortBy = 'user_count';
                            _roleSortAsc = asc;
                          }),
                        ),
                        DataColumn(
                          label: const Text('Status'),
                          onSort: (_, asc) => setState(() {
                            _roleSortBy = 'status';
                            _roleSortAsc = asc;
                          }),
                        ),
                      ],
                      rows: pageRoles.map((r) {
                        final rid = r['id'].toString();
                        return DataRow(
                          selected: selectedRole?['id']?.toString() == rid,
                          onSelectChanged: (_) => setState(() => _selectedRoleId = rid),
                          cells: [
                            DataCell(Text('${r['display_name']}', style: const TextStyle(fontWeight: FontWeight.w700))),
                            DataCell(Text('${r['role_scope']}')),
                            DataCell(Text('${r['user_count'] ?? 0}')),
                            DataCell(RaStatusChip('${r['status']}')),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              RaPolicyToggleGrid(
                title: 'Access & Security Compliance',
                icon: Icons.lock_person_outlined,
                map: _securityCfg,
                labels: const {
                  'enforce_rbac_strictly': 'Enforce module/action RBAC on every API call',
                  'enforce_maker_checker': 'Enforce strict Maker-Checker separation',
                  'require_reason_for_unlock': 'Require mandatory reason to unlock marks',
                  'log_mark_exports': 'Audit all gradebook & result exports',
                },
                trailing: ElevatedButton.icon(
                  onPressed: () => saveSettingsMap(context, ref, 'access', _securityCfg),
                  icon: const Icon(Icons.save_rounded, size: 15, color: Colors.white),
                  label: const Text('Save Security', style: TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
                ),
                onChanged: () => setState(() {}),
              ),
            ],
          ),
          right: selectedRole == null
              ? const SizedBox.shrink()
              : RaSectionCard(
                  title: 'Multi-Module Permission Matrix — ${selectedRole['display_name']}',
                  icon: Icons.grid_on_rounded,
                  iconColor: RaPalette.purple,
                  trailing: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 245),
                    child: AppSearchableDropdown<String>(
                      label: 'Scope',
                      isExpanded: false,
                      value: (selectedRole['role_scope'] ?? 'INSTITUTION').toString(),
                      items: raSafeItems(['INSTITUTION', 'CAMPUS', 'ASSIGNED_CLASSES', 'OWN_CLASSES', 'OWN_RECORDS'], (selectedRole['role_scope'] ?? 'INSTITUTION').toString()),
                      itemLabel: (v) => v,
                      onChanged: (v) async {
                        await RaApiService.instance.upsertRoleScope({'id': selectedRole['id'], 'role_scope': v});
                        await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(9);
                      },
                    ),
                  ),
                  child: RaStyledTable(
                    isEmpty: false,
                    child: ResizableDataTable(
                      headingRowHeight: 38,
                      dataRowMinHeight: 42,
                      columns: [
                        const DataColumn(label: Text('Sub-Module')),
                        ..._actions.map((a) => DataColumn(label: Text(a.toUpperCase(), style: const TextStyle(fontSize: 11)))),
                      ],
                      rows: _modules.map((mod) {
                        final modMap = Map<String, dynamic>.from(pm[mod] is Map ? pm[mod] as Map : {});
                        return DataRow(cells: [
                          DataCell(Text(mod.toUpperCase(), style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                          ..._actions.map((act) {
                            return DataCell(Checkbox(
                              value: modMap[act] == true,
                              onChanged: (v) async {
                                final nextPm = Map<String, dynamic>.from(pm);
                                final nextMod = Map<String, dynamic>.from(modMap)..[act] = (v ?? false);
                                nextPm[mod] = nextMod;
                                await RaApiService.instance.upsertRoleScope({'id': selectedRole['id'], 'permissions_matrix': nextPm});
                                await ref.read(resultsAssessmentProvider.notifier).loadSettingsSubTab(9);
                              },
                            ));
                          }),
                        ]);
                      }).toList(),
                    ),
                  ),
                ),
        ),
      ],
    );
  }
}

/// Settings 12 — Enterprise Audit & Logs Explorer + Detail Drawer + Capture Policies
class RaAuditLogsPanel extends ConsumerStatefulWidget {
  const RaAuditLogsPanel({super.key});
  @override
  ConsumerState<RaAuditLogsPanel> createState() => _RaAuditLogsPanelState();
}

class _RaAuditLogsPanelState extends ConsumerState<RaAuditLogsPanel> {
  String _cat = 'ALL';
  String _status = 'ALL';
  Map<String, dynamic> _auditCfg = {};
  bool _initCfg = false;

  void _inspectLog(Map<String, dynamic> l) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: Text('Audit Record — ${l['action'] ?? ''}'),
        content: SizedBox(
          width: math.min(520, MediaQuery.sizeOf(ctx).width - 80),
          child: SingleChildScrollView(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Actor: ${l['actor_name']} (${l['actor_role'] ?? ''})', style: const TextStyle(fontWeight: FontWeight.w700)),
                Text('Timestamp: ${l['occurred_at']} • Result: ${l['result']}'),
                const SizedBox(height: 8),
                Text('Target: ${l['target_name']} • Category: ${l['event_category']}'),
                const SizedBox(height: 8),
                Text('Details: ${l['details']}'),
                const SizedBox(height: 12),
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.08), borderRadius: BorderRadius.circular(8)),
                  child: Text(const JsonEncoder.withIndent('  ').convert(l['metadata'] ?? l), style: const TextStyle(fontFamily: 'monospace', fontSize: 11.5)),
                ),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close'))],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(resultsAssessmentProvider);
    final opts = st.filterOptions;
    if (!_initCfg) {
      final server = opts.settings['audit'] is Map ? Map<String, dynamic>.from(opts.settings['audit'] as Map) : <String, dynamic>{};
      _auditCfg = {'capture_mark_edits': true, 'capture_moderation': true, 'capture_publication': true, 'capture_exports': true, ...server};
      _initCfg = true;
    }

    final data = st.auditLogsData;
    final kpis = data['kpis'] is Map ? Map<String, dynamic>.from(data['kpis'] as Map) : const <String, dynamic>{};
    final items = (data['items'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final totalLogs = int.tryParse((data['total_count'] ?? kpis['total_logs'] ?? items.length).toString()) ?? items.length;

    final catCounts = <String, int>{};
    for (final l in items) {
      final c = '${l['event_category'] ?? 'General'}';
      catCounts[c] = (catCounts[c] ?? 0) + 1;
    }
    final catSlices = catCounts.entries.map((e) => {'label': e.key, 'count': e.value}).toList();
    final isWide = MediaQuery.of(context).size.width >= 1060;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        RaKpiStrip(items: [
          RaKpiItem(label: 'Total Log Records', value: '${kpis['total_logs'] ?? 0}', icon: Icons.receipt_long_rounded, color: RaPalette.primary),
          RaKpiItem(label: 'Successful', value: '${kpis['success_actions'] ?? 0}', icon: Icons.check_circle_outline, color: RaPalette.emerald),
          RaKpiItem(label: 'Warnings', value: '${kpis['warnings'] ?? 0}', icon: Icons.warning_amber_rounded, color: RaPalette.amber),
          RaKpiItem(label: 'Failed', value: '${kpis['failed_actions'] ?? 0}', icon: Icons.error_outline, color: RaPalette.rose),
          RaKpiItem(label: 'Users Involved', value: '${kpis['users_involved'] ?? 0}', icon: Icons.people_outline, color: RaPalette.purple),
        ]),
        const SizedBox(height: 12),
        RaResponsiveSplit(
          isWide: isWide,
          leftFlex: 8,
          rightFlex: 4,
          left: RaSectionCard(
            title: 'Audit Log Explorer ($totalLogs)',
            icon: Icons.history_rounded,
            trailing: Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ...['ALL', 'Evaluation', 'Moderation', 'Publication', 'Settings'].map((c) => ChoiceChip(
                      label: Text(c, style: const TextStyle(fontSize: 11)),
                      selected: _cat == c,
                      onSelected: (_) {
                        setState(() => _cat = c);
                        ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(page: 1, category: _cat, status: _status);
                      },
                    )),
                ...['ALL', 'Success', 'Warning', 'Failed'].map((s) => FilterChip(
                      label: Text(s, style: const TextStyle(fontSize: 11)),
                      selected: _status == s,
                      onSelected: (_) {
                        setState(() => _status = s);
                        ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(page: 1, category: _cat, status: _status);
                      },
                    )),
                ElevatedButton.icon(
                  onPressed: () async {
                    final bytes = await RaApiService.instance.downloadBytes('/settings/audit-logs/export');
                    await raSaveAndOpenBytes('results_assessment_audit.xlsx', bytes);
                  },
                  icon: const Icon(Icons.download_rounded, size: 15, color: Colors.white),
                  label: const Text('Export (.xlsx)', style: TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
                ),
              ],
            ),
            child: Column(
              children: [
                RaStyledTable(
                  isEmpty: items.isEmpty,
                  emptyMessage: 'No audit log entries match the active filters.',
                  child: ResizableDataTable(
                    sortColumnIndex: raSortColumnIndex(
                      const ['occurred_at', 'actor_name', 'action', 'event_category', 'target_name', 'result', null],
                      st.auditSortBy,
                    ),
                    sortAscending: st.auditSortOrder == 'asc',
                    columns: [
                      DataColumn(
                        label: const Text('Timestamp'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'occurred_at', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Actor'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'actor_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Action'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'action', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Category'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'event_category', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Target'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'target_name', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      DataColumn(
                        label: const Text('Status'),
                        onSort: (_, asc) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(category: _cat, status: _status, sortBy: 'result', sortOrder: asc ? 'asc' : 'desc'),
                      ),
                      const DataColumn(label: Text('Detail')),
                    ],
                    rows: items.map((l) {
                      final ts = (l['occurred_at'] ?? '').toString().replaceFirst('T', ' ');
                      return DataRow(cells: [
                        DataCell(Text(ts.substring(0, ts.length.clamp(0, 16)))),
                        DataCell(Text('${l['actor_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                        DataCell(RaStatusChip('${l['action']}')),
                        DataCell(Text('${l['event_category']}')),
                        DataCell(Text('${l['target_name']}')),
                        DataCell(RaStatusChip('${l['result']}')),
                        DataCell(IconButton(tooltip: 'Inspect JSON Payload', icon: const Icon(Icons.visibility_outlined, size: 17), onPressed: () => _inspectLog(l))),
                      ]);
                    }).toList(),
                  ),
                ),
                const SizedBox(height: 10),
                RaPaginationBar(
                  page: st.auditPage,
                  pageSize: st.auditPageSize,
                  totalCount: totalLogs,
                  onPageChanged: (p) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(page: p, category: _cat, status: _status),
                  onPageSizeChanged: (ps) => ref.read(resultsAssessmentProvider.notifier).loadAuditLogsTab(page: 1, pageSize: ps, category: _cat, status: _status),
                ),
              ],
            ),
          ),
          right: Column(
            children: [
              RaDonutCard(title: 'Activity by Category', centerTop: '${items.length}', centerBottom: 'Page Rows', slices: catSlices),
              const SizedBox(height: 12),
              RaPolicyToggleGrid(
                title: 'Audit Capture Policies',
                icon: Icons.policy_outlined,
                map: _auditCfg,
                labels: const {
                  'capture_mark_edits': 'Log every mark entry & grace change',
                  'capture_moderation': 'Log moderation reviews, returns & rejections',
                  'capture_publication': 'Log result calculations & publish batches',
                  'capture_exports': 'Log PDF report card & Excel exports',
                },
                trailing: ElevatedButton.icon(
                  onPressed: () => saveSettingsMap(context, ref, 'audit', _auditCfg),
                  icon: const Icon(Icons.save_rounded, size: 15, color: Colors.white),
                  label: const Text('Save', style: TextStyle(color: Colors.white, fontSize: 12)),
                  style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
                ),
                onChanged: () => setState(() {}),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
