import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import '../platform_providers.dart';



class PlatformUsersScreen extends ConsumerStatefulWidget {
  const PlatformUsersScreen({super.key});

  @override
  ConsumerState<PlatformUsersScreen> createState() => _PlatformUsersScreenState();
}

class _PlatformUsersScreenState extends ConsumerState<PlatformUsersScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _roles = [];
  List<Map<String, dynamic>> _institutes = [];
  final _searchCtrl = TextEditingController();
  String _search = '';
  String _statusFilter = 'All';
  String _sortBy = 'full_name';
  String _sortDir = 'ASC';

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final uRes = await ApiService().get(
        '/platform/users',
        query: {
          if (_search.isNotEmpty) 'search': _search,
          if (_statusFilter != 'All') 'status': _statusFilter,
          'sort_by': _sortBy,
          'sort_dir': _sortDir,
        },
        useCache: false,
      );
      final rRes = await ApiService().get('/platform/roles', useCache: false);
      final sRes = await ApiService().get('/platform/institutes', query: {'page_size': 100}, useCache: false);

      setState(() {
        _users = (uRes['data'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _roles = (rRes['data']?['roles'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _institutes = (sRes['data']?['items'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loading = false;
      });
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _openUserDialog({Map<String, dynamic>? existing}) async {
    final isEdit = existing != null;
    final emailCtrl = TextEditingController(text: '${existing?['email'] ?? ''}');
    final nameCtrl = TextEditingController(text: '${existing?['full_name'] ?? ''}');
    final phoneCtrl = TextEditingController(text: '${existing?['phone'] ?? ''}');
    final deptCtrl = TextEditingController(text: '${existing?['department'] ?? 'Platform Operations'}');
    final desigCtrl = TextEditingController(text: '${existing?['designation'] ?? 'Platform Staff'}');
    final passCtrl = TextEditingController();
    String status = '${existing?['status'] ?? 'active'}';
    bool mfaEnforced = existing?['mfa_enforced'] ?? true;
    final isRootOwner = ref.read(platformAuthProvider).isPlatformOwner;
    bool allInstitutes = existing?['all_institutes_scope'] ?? isRootOwner;
    final selectedRoles = <String>{
      for (final r in (existing?['roles'] as List<dynamic>? ?? [])) r['code'].toString()
    };
    if (selectedRoles.isEmpty && _roles.isNotEmpty) {
      selectedRoles.add('PLATFORM_SUPPORT');
    }
    final selectedInstitutes = <String>{
      for (final s in (existing?['scoped_institutes'] as List<dynamic>? ?? [])) s['id'].toString()
    };

    final saved = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
          title: Text(isEdit ? 'Edit Platform Staff' : 'Invite / Create Platform Staff'),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(controller: emailCtrl, enabled: !isEdit, decoration: const InputDecoration(labelText: 'Email *')),
                  const SizedBox(height: 10),
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Full Name *')),
                  const SizedBox(height: 10),
                  if (!isEdit) ...[
                    TextField(controller: passCtrl, obscureText: true, decoration: const InputDecoration(labelText: 'Initial Password (optional auto-generated if blank)')),
                    const SizedBox(height: 10),
                  ],
                  Row(
                    children: [
                      Expanded(child: TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Phone'))),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdownFormField<String>(
                          value: status,
                          labelText: 'Account Status',
                          items: (() {
                            final opts = ref
                                .read(platformLookupsProvider)
                                .optionsFor('USER_ACCOUNT_STATUS')
                                .map((e) => e.code)
                                .toList();
                            return opts.isNotEmpty
                                ? opts
                                : const ['active', 'inactive', 'suspended'];
                          })(),
                          onChanged: (v) {
                            if (v != null) setS(() => status = v);
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(child: TextField(controller: deptCtrl, decoration: const InputDecoration(labelText: 'Department'))),
                      const SizedBox(width: 10),
                      Expanded(child: TextField(controller: desigCtrl, decoration: const InputDecoration(labelText: 'Designation'))),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const Text('Assign Platform Roles:', style: TextStyle(fontWeight: FontWeight.w700)),
                  Wrap(
                    spacing: 8,
                    children: _roles.map((r) {
                      final code = r['code'].toString();
                      return FilterChip(
                        label: Text('${r['display_name']}'),
                        selected: selectedRoles.contains(code),
                        onSelected: (v) => setS(() => v ? selectedRoles.add(code) : selectedRoles.remove(code)),
                      );
                    }).toList(),
                  ),
                  AppGradientSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: mfaEnforced,
                    onChanged: (v) => setS(() => mfaEnforced = v),
                    title: const Text('Enforce MFA for Privileged Access'),
                  ),
                  AppGradientSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: allInstitutes,
                    onChanged: (v) => setS(() => allInstitutes = v),
                    title: const Text('Unrestricted Access to All Institutes'),
                  ),
                  if (!allInstitutes) ...[
                    const Text('Restrict to Selected Institutes:', style: TextStyle(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: _institutes.map((s) {
                        final id = s['id'].toString();
                        return FilterChip(
                          label: Text('${s['name']}'),
                          selected: selectedInstitutes.contains(id),
                          onSelected: (v) => setS(() => v ? selectedInstitutes.add(id) : selectedInstitutes.remove(id)),
                        );
                      }).toList(),
                    ),
                  ],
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
                    'email': emailCtrl.text.trim(),
                    'full_name': nameCtrl.text.trim(),
                    'phone': phoneCtrl.text.trim(),
                    'department': deptCtrl.text.trim(),
                    'designation': desigCtrl.text.trim(),
                    if (!isEdit && passCtrl.text.isNotEmpty) 'password': passCtrl.text,
                    'status': status,
                    'mfa_enforced': mfaEnforced,
                    'all_institutes_scope': allInstitutes,
                    'role_codes': selectedRoles.toList(),
                    'institute_ids': allInstitutes ? [] : selectedInstitutes.toList(),
                  };
                  if (isEdit) {
                    await ApiService().put('/platform/users/${existing['id']}', body);
                  } else {
                    await ApiService().post('/platform/users', body);
                  }
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  if (ctx.mounted) showPlatformToast(ctx, e.toString(), isError: true);
                }
              },
              child: Text(isEdit ? 'Save Changes' : 'Create Platform User'),
            ),
          ],
        ),
      ),
    );
    if (saved == true) {
      if (mounted) showPlatformToast(context, isEdit ? 'Platform user updated.' : 'Platform user created.');
      _load();
    }
  }

  Future<void> _deleteUser(Map<String, dynamic> u) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove Platform Staff'),
        content: Text(
          'Remove "${u['full_name'] ?? u['email']}" from active platform staff? Their active sessions will be revoked.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService().delete('/platform/users/${u['id']}');
      if (mounted) showPlatformToast(context, 'Platform staff removed.');
      _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final currentUserId = ref.watch(platformAuthProvider).user?['id']?.toString();
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Governance & Identity',
            title: 'Platform Staff Management',
            subtitle: 'Manage internal SaaS staff, least-privilege platform roles, institute-scope restrictions, and MFA.',
            icon: Icons.badge_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              PlatformPageHeader.primaryButton(
                onPressed: () => _openUserDialog(),
                icon: Icons.person_add_alt_1_rounded,
                label: 'Add Platform Staff',
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: CommonGrid<Map<String, dynamic>>(
              title: 'Internal Platform Users',
              items: _users,
              loading: _loading,
              onRefresh: _load,
              onSortChanged: (colIdx, sortKey, asc) {
                if (sortKey != null) {
                  setState(() {
                    _sortBy = sortKey;
                    _sortDir = asc ? 'ASC' : 'DESC';
                  });
                  _load();
                }
              },
              extraCommandFilters: [
                SizedBox(
                  width: 210,
                  child: TextField(
                    controller: _searchCtrl,
                    decoration: const InputDecoration(hintText: 'Search staff...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() => _search = v.trim());
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 140,
                  child: AppSearchableDropdown<String>(
                    value: _statusFilter,
                    label: 'Status',
                    items: SystemLookupService.instance.cachedCodes(
                      'USER_ACCOUNT_STATUS',
                      includeAll: true,
                      allValue: 'All',
                      platformMode: true,
                      fallback: const ['active', 'inactive', 'suspended'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _statusFilter = v);
                        _load();
                      }
                    },
                  ),
                ),
                if (_search.isNotEmpty || _statusFilter != 'All')
                  TextButton.icon(
                    onPressed: () {
                      _searchCtrl.clear();
                      setState(() {
                        _search = '';
                        _statusFilter = 'All';
                      });
                      _load();
                    },
                    icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                    label: const Text('Clear Filters'),
                  ),
              ],
              columns: [
                CommonGridColumn(
                  label: 'Staff Member',
                  sortKey: 'full_name',
                  width: 230,
                  cellBuilder: (u) => Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text('${u['full_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                      Text('${u['email']}', style: const TextStyle(fontSize: 11, color: Color(0xFF64748B))),
                    ],
                  ),
                ),
                CommonGridColumn(
                  label: 'Platform Roles',
                  width: 220,
                  cellBuilder: (u) => Wrap(
                    spacing: 4,
                    children: (u['roles'] as List<dynamic>? ?? [])
                        .map((r) => Chip(label: Text('${r['display_name']}', style: const TextStyle(fontSize: 10.5)), visualDensity: VisualDensity.compact))
                        .toList(),
                  ),
                ),
                CommonGridColumn(
                  label: 'Scope',
                  sortKey: 'all_institutes_scope',
                  width: 150,
                  cellBuilder: (u) => Text(u['all_institutes_scope'] == true ? 'All Institutes' : '${(u['scoped_institutes'] as List? ?? []).length} Institute(s)'),
                ),
                CommonGridColumn(
                  label: 'MFA',
                  sortKey: 'mfa_enabled',
                  width: 110,
                  cellBuilder: (u) => PlatformStatusBadge(u['mfa_enabled'] == true ? 'enabled' : (u['mfa_enforced'] == true ? 'enforced' : 'optional')),
                ),
                CommonGridColumn(
                  label: 'Sessions',
                  sortKey: 'active_sessions_count',
                  width: 90,
                  cellBuilder: (u) => Text('${u['active_sessions_count'] ?? 0} active'),
                ),
                CommonGridColumn(
                  label: 'Status',
                  sortKey: 'status',
                  width: 110,
                  cellBuilder: (u) => PlatformStatusBadge('${u['status']}'),
                ),
                CommonGridColumn(
                  label: 'Actions',
                  width: 110,
                  cellBuilder: (u) => Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: 'Edit Staff & Scopes',
                        icon: const Icon(Icons.edit_outlined, size: 18),
                        onPressed: () => _openUserDialog(existing: u),
                      ),
                      if (u['is_platform_owner'] != true && '${u['id']}' != currentUserId)
                        IconButton(
                          tooltip: 'Remove Staff',
                          icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                          onPressed: () => _deleteUser(u),
                        ),
                    ],
                  ),
                ),
              ],
              mobileCardBuilder: (ctx, u) => Card(
                child: ListTile(
                  title: Text('${u['full_name']}'),
                  subtitle: Text('${u['email']}'),
                  trailing: PlatformStatusBadge('${u['status']}'),
                  onTap: () => _openUserDialog(existing: u),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
