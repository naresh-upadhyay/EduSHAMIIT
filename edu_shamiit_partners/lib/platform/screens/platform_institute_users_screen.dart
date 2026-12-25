import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';



class PlatformInstituteUsersScreen extends ConsumerStatefulWidget {
  const PlatformInstituteUsersScreen({super.key});

  @override
  ConsumerState<PlatformInstituteUsersScreen> createState() =>
      _PlatformInstituteUsersScreenState();
}

class _PlatformInstituteUsersScreenState
    extends ConsumerState<PlatformInstituteUsersScreen> {
  bool _loading = true;
  List<Map<String, dynamic>> _users = [];
  int _total = 0;
  int _page = 1;
  int _pageSize = 25;
  String _search = '';
  String _roleFilter = 'All';
  String _sortBy = 'full_name';
  String _sortDir = 'ASC';

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ApiService().get(
        '/platform/institute-users',
        query: {
          if (_search.isNotEmpty) 'search': _search,
          if (_roleFilter != 'All') 'role': _roleFilter,
          'page': _page,
          'page_size': _pageSize,
          'sort_by': _sortBy,
          'sort_dir': _sortDir,
        },
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        setState(() {
          _users = (d['items'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _total = (d['total'] as num?)?.toInt() ?? _users.length;
          _loading = false;
        });
      }
    } catch (e) {
      setState(() => _loading = false);
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        children: [
          PlatformPageHeader(
            eyebrow: 'Tenant Ecosystem',
            title: 'Institute User Overview',
            subtitle: 'Read-only cross-institute user overview (Platform Owners are strictly excluded from institute directories).',
            icon: Icons.groups_2_rounded,
            isLoading: _loading,
            onRefresh: _load,
          ),
          const SizedBox(height: 16),
          Expanded(
            child: CommonGrid<Map<String, dynamic>>(
              title: 'Institute Users',
              items: _users,
              loading: _loading,
              totalItemsOverride: _total,
              currentPageOverride: _page - 1,
              pageSizeOverride: _pageSize,
              onRefresh: _load,
              onPageChanged: (p) {
                setState(() => _page = p + 1);
                _load();
              },
              onPageSizeChanged: (ps) {
                setState(() {
                  _pageSize = ps;
                  _page = 1;
                });
                _load();
              },
              onSortChanged: (colIdx, sortKey, asc) {
                if (sortKey != null) {
                  setState(() {
                    _sortBy = sortKey;
                    _sortDir = asc ? 'ASC' : 'DESC';
                    _page = 1;
                  });
                  _load();
                }
              },
              extraCommandFilters: [
                SizedBox(
                  width: 220,
                  child: TextField(
                    decoration: const InputDecoration(hintText: 'Search name, email, ID...', prefixIcon: Icon(Icons.search, size: 16), isDense: true),
                    onSubmitted: (v) {
                      setState(() {
                        _search = v.trim();
                        _page = 1;
                      });
                      _load();
                    },
                  ),
                ),
                SizedBox(
                  width: 150,
                  child: AppSearchableDropdown<String>(
                    value: _roleFilter,
                    label: 'Role',
                    items: SystemLookupService.instance.cachedCodes(
                      'INSTITUTE_USER_ROLE',
                      includeAll: true,
                      allValue: 'All',
                      platformMode: true,
                      fallback: const ['admin', 'principal', 'teacher', 'student', 'parent', 'finance', 'driver'],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() {
                          _roleFilter = v;
                          _page = 1;
                        });
                        _load();
                      }
                    },
                  ),
                ),
              ],
              columns: [
                CommonGridColumn(label: 'Name', sortKey: 'full_name', width: 200, cellBuilder: (u) => Text('${u['full_name']}', style: const TextStyle(fontWeight: FontWeight.w600))),
                CommonGridColumn(label: 'Email', sortKey: 'email', width: 210, cellBuilder: (u) => Text('${u['email'] ?? '-'}')),
                CommonGridColumn(label: 'Role', sortKey: 'role', width: 120, cellBuilder: (u) => PlatformStatusBadge('${u['role']}')),
                CommonGridColumn(label: 'Institute', sortKey: 'institute_name', width: 220, cellBuilder: (u) => Text('${u['institute_name']} (${u['institute_code'] ?? ''})')),
                CommonGridColumn(label: 'Status', sortKey: 'status', width: 110, cellBuilder: (u) => PlatformStatusBadge('${u['status'] ?? 'Active'}')),
              ],
              mobileCardBuilder: (ctx, u) => Card(
                child: ListTile(
                  title: Text('${u['full_name']}'),
                  subtitle: Text('${u['role']} • ${u['institute_name']}'),
                  trailing: PlatformStatusBadge('${u['status'] ?? 'Active'}'),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
