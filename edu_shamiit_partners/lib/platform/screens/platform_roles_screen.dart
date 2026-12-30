import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


class PlatformRolesScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const PlatformRolesScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<PlatformRolesScreen> createState() => _PlatformRolesScreenState();
}

class _PlatformRolesScreenState extends ConsumerState<PlatformRolesScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _catalog = [];
  List<Map<String, dynamic>> _history = [];
  Map<String, dynamic>? _selectedRole;
  Set<String> _draftKeys = {};
  bool _savingMatrix = false;
  final _roleSearchCtrl = TextEditingController();
  String _roleSearch = '';
  String _roleTypeFilter = 'ALL';

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: 3, vsync: this, initialIndex: widget.initialTab.clamp(0, 2));
    _load();
  }

  @override
  void didUpdateWidget(PlatformRolesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      final target = widget.initialTab.clamp(0, 2);
      if (_tabCtrl.index != target) _tabCtrl.animateTo(target);
    }
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _roleSearchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final rRes = await ApiService().get('/platform/roles', useCache: false);
      final hRes = await ApiService().get('/platform/roles/history', useCache: false);
      if (rRes['success'] == true && rRes['data'] is Map) {
        final roles = (rRes['data']['roles'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final catalog = (rRes['data']['catalog'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        Map<String, dynamic>? sel = _selectedRole != null
            ? roles.firstWhere((r) => r['id'] == _selectedRole!['id'], orElse: () => roles.isNotEmpty ? roles.first : <String, dynamic>{})
            : (roles.isNotEmpty ? roles.first : null);
        if (sel != null && sel.isEmpty) sel = null;

        setState(() {
          _roles = roles;
          _catalog = catalog;
          _history = (hRes['data'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
          _selectedRole = sel;
          _draftKeys = (sel?['allowed_keys'] as List<dynamic>? ?? []).map((e) => e.toString()).toSet();
          _loading = false;
        });
      }
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _openRoleDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final codeCtrl = TextEditingController(text: '${existing?['code'] ?? ''}');
    final nameCtrl = TextEditingController(text: '${existing?['display_name'] ?? ''}');
    final descCtrl = TextEditingController(text: '${existing?['description'] ?? ''}');
    int level = (existing?['hierarchy_level'] as num?)?.toInt() ?? 3;

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text(isEdit ? 'Edit Platform Role' : 'Create Platform Role'),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: codeCtrl, enabled: !isEdit, decoration: const InputDecoration(labelText: 'Role Code (e.g. COMPLIANCE_OFFICER) *')),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Display Name *')),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description')),
                  const SizedBox(height: 10),
                  AppSearchableDropdownFormField<int>(
                    value: level,
                    labelText: 'Hierarchy Level (2=Admin, 5=Read-Only)',
                    items: const [2, 3, 4, 5],
                    onChanged: (v) {
                      if (v != null) setS(() => level = v);
                    },
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  final body = {
                    if (isEdit) 'role_id': existing['id'],
                    'code': codeCtrl.text.trim(),
                    'display_name': nameCtrl.text.trim(),
                    'description': descCtrl.text.trim(),
                    'hierarchy_level': level,
                    'is_active': true,
                  };
                  if (isEdit) {
                    await ApiService().put('/platform/roles/${existing['id']}', body);
                  } else {
                    await ApiService().post('/platform/roles', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: Text(isEdit ? 'Update Role' : 'Create Role'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      if (mounted) showPlatformToast(context, 'Platform role saved.');
      _load();
    }
  }

  Future<void> _saveMatrix() async {
    if (_selectedRole == null) return;
    setState(() => _savingMatrix = true);
    try {
      await ApiService().put('/platform/roles/${_selectedRole!['id']}/matrix', {
        'permission_keys': _draftKeys.toList(),
        'reason': 'Updated via Platform Permission Matrix',
      });
      if (mounted) showPlatformToast(context, 'Role permissions saved & audited.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _savingMatrix = false);
    }
  }

  Future<void> _deleteRole(Map<String, dynamic> r) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Platform Role'),
        content: Text(
          'Delete role "${r['display_name'] ?? r['code']}"? Roles still assigned to active staff cannot be deleted.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService().delete('/platform/roles/${r['id']}');
      if (mounted) {
        showPlatformToast(context, 'Platform role deleted.');
        if (_selectedRole?['id']?.toString() == r['id']?.toString()) {
          _selectedRole = null;
        }
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final groupedCatalog = <String, List<Map<String, dynamic>>>{};
    for (final p in _catalog) {
      groupedCatalog.putIfAbsent('${p['module_name'] ?? 'General'}', () => []).add(p);
    }

    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Platform Governance',
            title: 'Platform Roles & Permission Matrix',
            subtitle: 'Strictly isolated from Institute RBAC. Prevents privilege escalation and protects the final active Platform Owner.',
            icon: Icons.verified_user_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openRoleDialog(),
                icon: Icons.add_moderator_rounded,
                label: 'New Platform Role',
              ),
            ],
          ),
          const SizedBox(height: 12),
          TabBar(
            controller: _tabCtrl,
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            tabs: const [
              Tab(text: 'Platform Roles'),
              Tab(text: 'Permission Matrix'),
              Tab(text: 'Change History'),
            ],
          ),
          const SizedBox(height: 12),
          Expanded(
            child: _loading
                ? const Center(child: CircularProgressIndicator())
                : TabBarView(
                    controller: _tabCtrl,
                    children: [
                      // Tab 1: Roles
                      () {
                        final q = _roleSearch.trim().toLowerCase();
                        final filteredRoles = _roles.where((r) {
                          final code = '${r['code'] ?? ''}'.toLowerCase();
                          final name = '${r['display_name'] ?? ''}'.toLowerCase();
                          final desc = '${r['description'] ?? ''}'.toLowerCase();
                          final isSys = r['is_system_role'] == true || r['is_system_owner'] == true;
                          final matchesQ = q.isEmpty || code.contains(q) || name.contains(q) || desc.contains(q);
                          final matchesType = _roleTypeFilter == 'ALL' ||
                              (_roleTypeFilter == 'SYSTEM' && isSys) ||
                              (_roleTypeFilter == 'CUSTOM' && !isSys);
                          return matchesQ && matchesType;
                        }).toList();
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 240,
                                  child: TextField(
                                    controller: _roleSearchCtrl,
                                    onChanged: (v) => setState(() => _roleSearch = v),
                                    decoration: const InputDecoration(
                                      hintText: 'Search platform roles...',
                                      prefixIcon: Icon(Icons.search, size: 16),
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                SizedBox(
                                  width: 170,
                                  child: AppSearchableDropdown<String>(
                                    value: _roleTypeFilter,
                                    label: 'Role Type',
                                    items: const ['ALL', 'SYSTEM', 'CUSTOM'],
                                    itemLabel: (v) => v == 'ALL' ? 'All Types' : (v == 'SYSTEM' ? 'System Roles' : 'Custom Roles'),
                                    onChanged: (v) {
                                      if (v != null) setState(() => _roleTypeFilter = v);
                                    },
                                  ),
                                ),
                                if (_roleSearch.isNotEmpty || _roleTypeFilter != 'ALL')
                                  TextButton.icon(
                                    onPressed: () {
                                      _roleSearchCtrl.clear();
                                      setState(() {
                                        _roleSearch = '';
                                        _roleTypeFilter = 'ALL';
                                      });
                                    },
                                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                                    label: const Text('Clear Filters'),
                                  ),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Expanded(
                              child: ListView.separated(
                                itemCount: filteredRoles.length,
                                separatorBuilder: (_, __) => const SizedBox(height: 10),
                                itemBuilder: (ctx, i) {
                                  final r = filteredRoles[i];
                                  return PlatformSectionCard(
                                    title: '${r['display_name']} (${r['code']})',
                                    subtitle: '${r['description'] ?? ''} • Level ${r['hierarchy_level']} • ${r['users_count'] ?? 0} staff • ${r['permissions_count'] ?? 0} permissions',
                                    trailing: [
                                      if (r['is_system_owner'] == true) const PlatformStatusBadge('ROOT OWNER'),
                                      PlatformPageHeader.secondaryButton(
                                        context: ctx,
                                        onPressed: () {
                                          setState(() {
                                            _selectedRole = r;
                                            _draftKeys = (r['allowed_keys'] as List<dynamic>? ?? []).map((e) => e.toString()).toSet();
                                          });
                                          _tabCtrl.animateTo(1);
                                        },
                                        icon: Icons.grid_on,
                                        label: 'Edit Matrix',
                                      ),
                                      IconButton(
                                        tooltip: 'Edit Role',
                                        icon: const Icon(Icons.edit_outlined),
                                        onPressed: () => _openRoleDialog(existing: r),
                                      ),
                                      if (r['is_system_owner'] != true && r['is_system_role'] != true)
                                        IconButton(
                                          tooltip: 'Delete Role',
                                          icon: const Icon(Icons.delete_outline, color: Colors.redAccent),
                                          onPressed: () => _deleteRole(r),
                                        ),
                                    ],
                                    child: const SizedBox.shrink(),
                                  );
                                },
                              ),
                            ),
                          ],
                        );
                      }(),
                      // Tab 2: Matrix
                      Column(
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 10,
                            alignment: WrapAlignment.spaceBetween,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: MediaQuery.sizeOf(context).width < 420 ? double.infinity : 320,
                                child: AppSearchableDropdown<String>(
                                  value: _selectedRole?['id']?.toString(),
                                  label: 'Select Platform Role',
                                  items: _roles.map((r) => r['id'].toString()).toList(),
                                  itemLabel: (id) {
                                    final m = _roles.firstWhere((r) => r['id'].toString() == id, orElse: () => {});
                                    return '${m['display_name'] ?? ''} (${m['code'] ?? ''})';
                                  },
                                  onChanged: (id) {
                                    if (id == null) return;
                                    final m = _roles.firstWhere((r) => r['id'].toString() == id);
                                    setState(() {
                                      _selectedRole = m;
                                      _draftKeys = (m['allowed_keys'] as List<dynamic>? ?? []).map((e) => e.toString()).toSet();
                                    });
                                  },
                                ),
                              ),
                              PlatformPageHeader.primaryButton(
                                onPressed: _savingMatrix ? null : _saveMatrix,
                                icon: Icons.save_rounded,
                                label: _savingMatrix ? 'Saving...' : 'Save Permission Matrix (${_draftKeys.length})',
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Expanded(
                            child: ListView(
                              children: groupedCatalog.entries.map((entry) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: PlatformSectionCard(
                                    title: entry.key,
                                    child: Column(
                                      children: entry.value.map((perm) {
                                        final pk = perm['permission_key'].toString();
                                        final isSens = perm['is_sensitive'] == true;
                                        return CheckboxListTile(
                                          value: _draftKeys.contains(pk),
                                          onChanged: (v) {
                                            setState(() {
                                              if (v == true) {
                                                _draftKeys.add(pk);
                                              } else {
                                                _draftKeys.remove(pk);
                                              }
                                            });
                                          },
                                          title: Row(
                                            children: [
                                              Text('${perm['label']}', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600)),
                                              if (isSens) ...[
                                                const SizedBox(width: 8),
                                                const PlatformStatusBadge('SENSITIVE'),
                                              ],
                                            ],
                                          ),
                                          subtitle: Text('$pk • ${perm['description'] ?? ''}'),
                                        );
                                      }).toList(),
                                    ),
                                  ),
                                );
                              }).toList(),
                            ),
                          ),
                        ],
                      ),
                      // Tab 3: History
                      ListView.separated(
                        itemCount: _history.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) {
                          final h = _history[i];
                          return ListTile(
                            tileColor: Theme.of(ctx).colorScheme.surface,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                            leading: PlatformStatusBadge('${h['action']}'),
                            title: Text('${h['role_code'] ?? ''} • by ${h['actor_email'] ?? 'System'}'),
                            subtitle: Text('${h['reason'] ?? ''} • ${h['created_at']}'),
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
