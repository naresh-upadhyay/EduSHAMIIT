import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:intl/intl.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:edu_shamiit_admin/core/admin_web_helper.dart';
import 'package:edu_shamiit_admin/core/file_download_helper.dart';
import 'rbac_matrix_editor.dart';
import 'rbac_draft_diff_and_tools.dart';

class AdminRolesScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const AdminRolesScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<AdminRolesScreen> createState() => _AdminRolesScreenState();
}

class _AdminRolesScreenState extends ConsumerState<AdminRolesScreen> {
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _scaffoldBg =>
      _isDark ? const Color(0xFF070913) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF0E1326) : Colors.white;
  Color get _dialogBg => _isDark ? const Color(0xFF11172E) : Colors.white;
  Color get _borderColor =>
      _isDark ? const Color(0xFF334155) : const Color(0xFF94A3B8);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
  Color get _textMuted =>
      _isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);

  final ScrollController _leftScrollController = ScrollController();
  final ScrollController _rightScrollController = ScrollController();
  final ScrollController _horizScrollController = ScrollController();
  final ScrollController _hierarchyScrollController = ScrollController();
  final ScrollController _tableHorizController = ScrollController();
  final ScrollController _tableVertController = ScrollController();
  final ScrollController _rightSidebarScrollController = ScrollController();

  bool _isLoading = true;
  List<dynamic> _roles = [];
  List<dynamic> _hierarchyTree = [];
  Map<String, dynamic>? _selectedRole;

  // Active Tab: "Roles", "Role Hierarchy", "Assign Permissions", "Drafted Permissions", "User Overrides"
  static const List<String> _tabNames = [
    "Roles",
    "Role Hierarchy",
    "Assign Permissions",
    "Drafted Permissions",
    "User Overrides",
  ];
  late String _activeTab;

  List<Map<String, dynamic>> _schools = [];
  String _selectedSchoolFilter = 'all';

  void _switchTab(int index) {
    if (index >= 0 && index < _tabNames.length) {
      setState(() {
        _activeTab = _tabNames[index];
      });
      if (ApiService.isPlatformMode) {
        context.go('/platform/roles?tab=$index');
      } else {
        _syncTabUrl(index);
      }
    }
  }

  void _syncTabUrl(int index) {
    if (kIsWeb) {
      Future.microtask(() {
        syncAdminTabUrl(
            ApiService.isPlatformMode ? '/platform/roles' : '/admin/roles',
            index);
      });
    }
  }

  // Modules data
  List<dynamic> _modules = [];
  Map<String, dynamic>? _selectedModule;

  // Search & Filter state for Roles tab
  String _searchQuery = "";
  String _statusFilter = "All Status"; // "All Status", "Active", "Inactive"
  String _roleTypeFilter = "ALL"; // "ALL", "SYSTEM", "CUSTOM"

  // Pagination for Roles Tab
  int _currentPage = 1;
  int _pageSize = 10;

  // Search & Pagination for Role Hierarchy Tab
  String _hierarchySearchQuery = "";
  int _hierarchyCurrentPage = 1;
  int _hierarchyPageSize = 10;

  // Tree interactive state
  final Set<String> _collapsedNodeIds = {};

  // In-memory legacy map retained for quick sidebar count compatibility
  final Map<String, String> _rolePermissionsMap = {};

  @override
  void initState() {
    super.initState();
    final idx = widget.initialTab.clamp(0, _tabNames.length - 1);
    _activeTab = _tabNames[idx];
    _fetchSchools();
    _fetchRoles();
    _fetchModules();
  }

  Future<void> _fetchSchools() async {
    if (ApiService.isPlatformMode) return;
    try {
      final res = await ApiService().get('/admin/schools', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final raw = res['data']['schools'] as List<dynamic>? ?? [];
        if (mounted) {
          setState(() {
            _schools =
                raw.map((e) => Map<String, dynamic>.from(e as Map)).toList();
          });
        }
      }
    } catch (_) {}
  }

  @override
  void didUpdateWidget(AdminRolesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final idx = widget.initialTab.clamp(0, _tabNames.length - 1);
          setState(() {
            _activeTab = _tabNames[idx];
          });
        }
      });
    }
  }

  @override
  void dispose() {
    _leftScrollController.dispose();
    _rightScrollController.dispose();
    _horizScrollController.dispose();
    _hierarchyScrollController.dispose();
    _tableHorizController.dispose();
    _tableVertController.dispose();
    _rightSidebarScrollController.dispose();
    super.dispose();
  }

  Future<void> _fetchRoles() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final sidQuery = _selectedSchoolFilter != 'all'
          ? '?school_id=$_selectedSchoolFilter'
          : '';
      final res = await ApiService()
          .get('/admin/schools/roles$sidQuery', useCache: false);
      if (res['success'] == true) {
        final rolesData = res['data'] as List<dynamic>? ?? [];
        final hierarchyRes = await ApiService()
            .get('/admin/schools/roles/hierarchy$sidQuery', useCache: false);
        final treeData = hierarchyRes['success'] == true
            ? ((hierarchyRes['data'] ?? hierarchyRes['tree'])
                    as List<dynamic>? ??
                [])
            : [];

        setState(() {
          _roles = rolesData;
          _hierarchyTree = treeData;

          if (_roles.isNotEmpty) {
            final storedRoleId = CacheService().get<String>('selected_role_id');
            if (storedRoleId != null) {
              final stillExists = _roles.firstWhere(
                (r) => r['id'].toString() == storedRoleId,
                orElse: () => null,
              );
              _selectedRole = stillExists ?? _roles.first;
            } else {
              _selectedRole ??= _roles.first;
            }
            _loadRolePermissions();
          } else {
            _selectedRole = null;
          }
        });
      } else {
        _showErrorSnackBar(res['message'] ?? 'Failed to fetch roles');
      }
    } catch (e) {
      _showErrorSnackBar('Network error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _fetchModules() async {
    try {
      final res =
          await ApiService().get('/admin/schools/modules/all', useCache: false);
      if (res['success'] == true) {
        setState(() {
          _modules = res['data'] as List<dynamic>? ?? [];
          if (_modules.isNotEmpty && _selectedModule == null) {
            _selectedModule = _modules.first;
          }
        });
      }
    } catch (_) {
      // Ignored
    }
  }

  void _loadRolePermissions() {
    _rolePermissionsMap.clear();
    if (_selectedRole != null) {
      final List<dynamic> draftPerms =
          _selectedRole!['draft_permissions'] ?? [];
      final List<dynamic> activePerms = _selectedRole!['permissions'] ?? [];
      final bool hasDraftModulePerms =
          draftPerms.any((p) => p.toString().contains(':'));
      final List<dynamic> perms =
          hasDraftModulePerms ? draftPerms : activePerms;

      for (final p in perms) {
        final str = p.toString();
        final parts = str.split(':');
        if (parts.length == 3) {
          _rolePermissionsMap['${parts[0]}:${parts[1]}'] = parts[2];
        } else {
          _rolePermissionsMap[str] = 'allow';
        }
      }
    }
  }

  void _showErrorSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.error_outline, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: const Color(0xFFEF4444),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  void _showSuccessSnackBar(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(Icons.check_circle_outline, color: Colors.white),
            const SizedBox(width: 8),
            Expanded(child: Text(message)),
          ],
        ),
        backgroundColor: const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  bool _hasPendingPublish(Map<String, dynamic> role) {
    return role['has_pending_publish'] ?? false;
  }

  @override
  Widget build(BuildContext context) {
    final screenWidth = MediaQuery.of(context).size.width;
    final isMobile = Responsive.isMobile(context);

    return Scaffold(
      backgroundColor: _scaffoldBg,
      body: SafeArea(
        child: _isLoading
            ? Center(
                child: CircularProgressIndicator(
                    color: Theme.of(context).colorScheme.primary))
            : isMobile && _activeTab == "Roles"
                ? SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildHeader(screenWidth, isMobile),
                        _buildTabsRow(),
                        _buildMetricsRow(screenWidth),
                        Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16.0, vertical: 12.0),
                          child: _buildRolesTabContent(true, nestedScroll: false),
                        ),
                      ],
                    ),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Top Header matching the SaaS screenshot layout
                      _buildHeader(screenWidth, isMobile),

                      // Dynamic Tabs Bar: Roles | Role Hierarchy | Assign Permissions | Drafted Permissions
                      _buildTabsRow(),

                      // Metrics summary row (for Roles tab)
                      if (_activeTab == "Roles") ...[
                        _buildMetricsRow(screenWidth),
                      ],

                      // Main View Content Container
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20.0, vertical: 12.0),
                          child: _buildActiveTabContent(isMobile),
                        ),
                      ),
                    ],
                  ),
      ),
    );
  }

  // =========================================================================
  // TOP HEADER (Search, Institution Picker, Notifications, Create New Role)
  // =========================================================================
  Widget _buildHeader(double screenWidth, bool isMobile) {
    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Row(
          children: [
            Flexible(
              child: Text(
                'Roles Management',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: isMobile ? 18 : 22,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit',
                  letterSpacing: -0.3,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: Theme.of(context)
                        .colorScheme
                        .primary
                        .withValues(alpha: 0.3)),
              ),
              child: Text(
                '${_roles.length} ROLES',
                style: const TextStyle(
                  color: Color(0xFF818CF8),
                  fontSize: 9.5,
                  fontWeight: FontWeight.bold,
                  letterSpacing: 0.5,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 2),
        Text(
          'Manage user roles, tree hierarchy and granular system permissions',
          style: TextStyle(
            color: _textSecondary,
            fontSize: 12,
          ),
        ),
      ],
    );

    final perm = ref.watch(permissionProvider);
    final pendingDraftCount = _roles.where((r) => _hasPendingPublish(r)).length;
    final schoolItems = ['all', ..._schools.map((s) => s['id'].toString())];
    final schoolById = {
      for (final s in _schools)
        s['id'].toString():
            (s['name'] ?? s['school_name'] ?? 'Institution').toString()
    };

    final actionsRow = Wrap(
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 10,
      runSpacing: 8,
      children: [
        // Real Institution Picker Dropdown
        if (!ApiService.isPlatformMode && perm.hasCrossInstitutionAccess)
          SizedBox(
            width: isMobile ? 160 : 210,
            height: 36,
            child: AppSearchableDropdown<String>(
              value: schoolItems.contains(_selectedSchoolFilter)
                  ? _selectedSchoolFilter
                  : 'all',
              items: schoolItems,
              itemLabel: (id) =>
                  id == 'all' ? 'All Institutions' : (schoolById[id] ?? id),
              icon: Icons.apartment_rounded,
              compact: true,
              onChanged: (val) {
                if (val != null && val != _selectedSchoolFilter) {
                  setState(() {
                    _selectedSchoolFilter = val;
                    _currentPage = 1;
                  });
                  _fetchRoles();
                }
              },
            ),
          ),

        // Global Search bar
        SizedBox(
          width: isMobile ? 180 : 220,
          height: 36,
          child: TextField(
            textAlignVertical: TextAlignVertical.center,
            style: TextStyle(color: _textPrimary, fontSize: 12),
            onChanged: (val) {
              setState(() {
                _searchQuery = val;
                _currentPage = 1;
              });
            },
            decoration: InputDecoration(
              hintText: 'Search roles...',
              hintStyle: TextStyle(color: _textSecondary, fontSize: 12),
              prefixIcon:
                  Icon(Icons.search_rounded, size: 16, color: _textSecondary),
              filled: true,
              fillColor: _cardBg,
              isDense: true,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: _borderColor),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(color: _borderColor),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(8),
                borderSide: BorderSide(
                    color: Theme.of(context).colorScheme.primary, width: 1.5),
              ),
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            ),
          ),
        ),

        // Live Pending Drafts Bell
        Tooltip(
          message: pendingDraftCount > 0
              ? '$pendingDraftCount role(s) have unpublished draft changes — click to review'
              : 'All roles are synced live',
          child: InkWell(
            onTap: () {
              final pendingRole = _roles.firstWhere(
                (r) => _hasPendingPublish(r),
                orElse: () => null,
              );
              if (pendingRole != null) {
                setState(() {
                  _selectedRole = pendingRole;
                });
                _switchTab(3);
              } else {
                _showSuccessSnackBar(
                    'All roles are published live — no pending drafts.');
              }
            },
            borderRadius: BorderRadius.circular(8),
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _borderColor),
                  ),
                  child: Icon(Icons.notifications_none_rounded,
                      size: 16, color: _textSecondary),
                ),
                if (pendingDraftCount > 0)
                  Positioned(
                    top: -2,
                    right: -2,
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: const BoxDecoration(
                          color: Color(0xFFF59E0B), shape: BoxShape.circle),
                      child: Text(
                        '$pendingDraftCount',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 7,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),

        // Create New Role Button (Purple Glow CTA)
        PermissionGate(
          anyOf: const [
            'roles_permissions.screen.main.create',
            'roles_permissions.feature.create_role'
          ],
          child: ElevatedButton.icon(
            onPressed: () => _openRoleFormModal(),
            icon: const Icon(Icons.add_rounded, size: 16),
            label: const Text(
              'Create New Role',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.bold,
                fontFamily: 'Outfit',
              ),
            ),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              foregroundColor: Colors.white,
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
      ],
    );

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20.0, vertical: 14.0),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border(bottom: BorderSide(color: _borderColor)),
      ),
      child: isMobile
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleColumn,
                const SizedBox(height: 12),
                SingleChildScrollView(
                    scrollDirection: Axis.horizontal, child: actionsRow),
              ],
            )
          : Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(child: titleColumn),
                const SizedBox(width: 16),
                actionsRow,
              ],
            ),
    );
  }

  // =========================================================================
  // METRICS ROW (Roles Tab)
  // =========================================================================
  Widget _buildMetricsRow(double screenWidth) {
    final systemRoles = _roles
        .where((r) =>
            r['is_custom'] != true &&
            (r['role_type'] ?? '').toString().toUpperCase() != 'CUSTOM')
        .length;
    final customRoles = _roles
        .where((r) =>
            r['is_custom'] == true ||
            (r['role_type'] ?? '').toString().toUpperCase() == 'CUSTOM')
        .length;
    final usersCount = _roles.fold<int>(
        0, (sum, r) => sum + ((r['user_count'] as num?)?.toInt() ?? 0));
    final totalPermissionsAssigned = _roles.fold<int>(0, (sum, r) {
      final List<dynamic> perms = r['permissions'] ?? [];
      return sum + perms.length;
    });

    return Padding(
      padding: const EdgeInsets.only(left: 20.0, right: 20.0, top: 14.0),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double width = constraints.maxWidth;
          const double spacing = 12.0;
          final cards = [
            (
              'Total Roles',
              '${systemRoles + customRoles}',
              'Active roles in system',
              Icons.shield_outlined,
              const Color(0xFF818CF8),
            ),
            (
              'System Roles',
              '$systemRoles',
              'Default system roles',
              Icons.security_outlined,
              const Color(0xFF38BDF8),
            ),
            (
              'Custom Roles',
              '$customRoles',
              'Custom created roles',
              Icons.group_outlined,
              const Color(0xFF60A5FA),
            ),
            (
              'Users Assigned',
              '$usersCount',
              'Users with roles',
              Icons.people_outline,
              const Color(0xFF34D399),
            ),
            (
              'Permissions',
              '$totalPermissionsAssigned',
              'Total assigned permissions',
              Icons.key_outlined,
              const Color(0xFFFBBF24),
            ),
          ];

          if (width < 600) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (int i = 0; i < cards.length; i++) ...[
                    _buildMetricCardItem(
                      cards[i].$1,
                      cards[i].$2,
                      cards[i].$3,
                      cards[i].$4,
                      cards[i].$5,
                      176,
                    ),
                    if (i < cards.length - 1) const SizedBox(width: spacing),
                  ],
                ],
              ),
            );
          }

          final int cols = width >= 820 ? 5 : (width >= 540 ? 3 : 2);
          final double totalSpacing = (cols - 1) * spacing;
          final double cardWidth =
              ((width - totalSpacing) / cols).floorToDouble();

          return Wrap(
            spacing: spacing,
            runSpacing: spacing,
            children: [
              for (final c in cards)
                _buildMetricCardItem(c.$1, c.$2, c.$3, c.$4, c.$5, cardWidth),
            ],
          );
        },
      ),
    );
  }

  Widget _buildMetricCardItem(String title, String value, String subtitle,
      IconData icon, Color accentColor, double width) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title.toUpperCase(),
                  style: TextStyle(
                    color: _textMuted,
                    fontSize: 9.5,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 0.5,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  value,
                  style: TextStyle(
                    color: _textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Outfit',
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: _textMuted,
                    fontSize: 9.5,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accentColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: accentColor, size: 18),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // DYNAMIC TABS BAR (Roles | Role Hierarchy | Assign Permissions | Drafted Permissions)
  // =========================================================================
  Widget _buildTabsRow() {
    final isMobile = MediaQuery.of(context).size.width < 700;
    return Container(
      margin: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      height: 48,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _borderColor),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Row(
          children: [
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildTabItem("Roles", Icons.badge_outlined, 0),
                    _buildTabItem(
                        "Role Hierarchy", Icons.account_tree_outlined, 1),
                    _buildTabItem(
                        "Assign Permissions", Icons.security_outlined, 2),
                    _buildTabItem(
                        "Drafted Permissions", Icons.rule_folder_outlined, 3),
                    _buildTabItem(
                        "User Overrides", Icons.person_add_alt_1_outlined, 4),
                  ],
                ),
              ),
            ),
            if (_activeTab == "Role Hierarchy") ...[
              VerticalDivider(
                  width: 1, indent: 8, endIndent: 8, color: _borderColor),
              Builder(builder: (ctx) {
                final narrow = MediaQuery.sizeOf(ctx).width < 650;
                return InkWell(
                  onTap: _showHowHierarchyWorksDialog,
                  child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: narrow ? 8 : 14, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.help_outline_rounded,
                            size: 15, color: _textSecondary),
                        if (!narrow) ...[
                          const SizedBox(width: 6),
                          Text(
                            'How Role Hierarchy Works?',
                            style: GoogleFonts.inter(
                              color: _textSecondary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                );
              }),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabItem(String tabName, IconData icon, int tabIndex) {
    final isActive = _activeTab == tabName;
    return InkWell(
      onTap: () => _switchTab(tabIndex),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
        decoration: BoxDecoration(
          color: isActive
              ? Theme.of(context)
                  .colorScheme
                  .primary
                  .withValues(alpha: _isDark ? 0.15 : 0.08)
              : Colors.transparent,
          border: Border(
            bottom: BorderSide(
              color: isActive
                  ? Theme.of(context).colorScheme.primary
                  : Colors.transparent,
              width: 2.5,
            ),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 16,
              color: isActive
                  ? Theme.of(context).colorScheme.primary
                  : _textSecondary,
            ),
            const SizedBox(width: 8),
            Text(
              tabName,
              style: GoogleFonts.inter(
                color: isActive
                    ? (_isDark
                        ? Colors.white
                        : Theme.of(context).colorScheme.primary)
                    : _textSecondary,
                fontSize: 13,
                fontWeight: isActive ? FontWeight.w600 : FontWeight.w500,
              ),
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // ACTIVE TAB CONTENT SWITCHER
  // =========================================================================
  Widget _buildActiveTabContent(bool isMobile) {
    switch (_activeTab) {
      case "Roles":
        return _buildRolesTabContent(isMobile);
      case "Role Hierarchy":
        return _buildHierarchyTabContent(isMobile);
      case "Assign Permissions":
        if (_selectedRole == null) {
          return Center(
              child: Text("Please select a role first",
                  style: TextStyle(color: _textSecondary)));
        }
        return RbacMatrixEditor(
          role: _selectedRole!,
          selectedSchoolId: _selectedSchoolFilter,
          onSavedOrPublished: _fetchRoles,
          onBack: () => _switchTab(0),
          onCloneRequested: () => showCloneRoleDialog(
            context: context,
            sourceRole: _selectedRole!,
            selectedSchoolId: _selectedSchoolFilter,
            onCloned: _fetchRoles,
          ),
          onSimulateRequested: () => showSimulateRoleDialog(
            context: context,
            role: _selectedRole!,
            schoolId: _selectedSchoolFilter,
          ),
          onVersionsRequested: () => showRoleVersionsDialog(
            context: context,
            role: _selectedRole!,
            onRolledBack: _fetchRoles,
          ),
        );
      case "Drafted Permissions":
        if (_selectedRole == null) {
          return Center(
              child: Text("Please select a role first",
                  style: TextStyle(color: _textSecondary)));
        }
        return RbacDraftComparisonView(
          role: _selectedRole!,
          onSavedOrPublished: _fetchRoles,
          onEditMatrix: () => _switchTab(2),
          onBack: () => _switchTab(0),
        );
      case "User Overrides":
        return RbacUserOverridesTab(
          selectedSchoolId:
              _selectedSchoolFilter == 'all' ? null : _selectedSchoolFilter,
        );
      default:
        return _buildHierarchyTabContent(isMobile);
    }
  }

  // =========================================================================
  // TAB 1: ROLES MANAGEMENT VIEW (Table + Sidebar)
  // =========================================================================
  Widget _buildRolesTabContent(bool isMobile, {bool nestedScroll = true}) {
    if (isMobile) {
      final col = Column(
        children: [
          SizedBox(
            height: 440,
            child: Container(
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: _borderColor),
              ),
              child: Column(
                children: [
                  _buildFilterSection(),
                  Expanded(child: _buildRolesTable()),
                ],
              ),
            ),
          ),
          if (_selectedRole != null) ...[
            const SizedBox(height: 12),
            _buildRolesRightSidebarSection(isMobile: true),
          ],
        ],
      );
      return nestedScroll ? SingleChildScrollView(child: col) : col;
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column (70%): Roles Table with Filter
        Expanded(
          flex: 7,
          child: Container(
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: _borderColor),
            ),
            child: LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxHeight < 300) {
                  return SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildFilterSection(),
                        SizedBox(
                          height: 240,
                          child: _buildRolesTable(),
                        ),
                      ],
                    ),
                  );
                }
                return Column(
                  children: [
                    _buildFilterSection(),
                    Expanded(child: _buildRolesTable()),
                  ],
                );
              },
            ),
          ),
        ),
        const SizedBox(width: 16),

        // Right Column (30%): Selected Role Details
        Expanded(
          flex: 3,
          child: _buildRolesRightSidebarSection(),
        ),
      ],
    );
  }

  Widget _buildFilterSection() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: _borderColor)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 210,
                height: 32,
                child: TextField(
                  textAlignVertical: TextAlignVertical.center,
                  style: TextStyle(color: _textPrimary, fontSize: 12),
                  onChanged: (val) {
                    setState(() {
                      _searchQuery = val;
                      _currentPage = 1;
                    });
                  },
                  decoration: InputDecoration(
                    hintText: 'Search roles...',
                    hintStyle: TextStyle(color: _textSecondary, fontSize: 11),
                    prefixIcon: Icon(Icons.search_rounded,
                        size: 14, color: _textSecondary),
                    filled: true,
                    fillColor: _scaffoldBg,
                    isDense: true,
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: _borderColor),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(color: _borderColor),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(6),
                      borderSide: BorderSide(
                          color: Theme.of(context).colorScheme.primary,
                          width: 1.5),
                    ),
                    contentPadding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                ),
              ),
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: _scaffoldBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _borderColor),
                ),
                child: DropdownButtonHideUnderline(
                  child: AppSearchableDropdown<String>.fromMenuItems(
                    value: _statusFilter,
                    dropdownColor: _cardBg,
                    style: TextStyle(color: _textPrimary, fontSize: 11.5),
                    items: const [
                      DropdownMenuItem(
                          value: "All Status", child: Text("All Status")),
                      DropdownMenuItem(value: "Active", child: Text("Active")),
                      DropdownMenuItem(
                          value: "Inactive", child: Text("Inactive")),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _statusFilter = val;
                          _currentPage = 1;
                        });
                      }
                    },
                  ),
                ),
              ),
              Container(
                height: 32,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                decoration: BoxDecoration(
                  color: _scaffoldBg,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _borderColor),
                ),
                child: DropdownButtonHideUnderline(
                  child: AppSearchableDropdown<String>.fromMenuItems(
                    value: _roleTypeFilter,
                    dropdownColor: _cardBg,
                    style: TextStyle(color: _textPrimary, fontSize: 11.5),
                    items: const [
                      DropdownMenuItem(value: "ALL", child: Text("All Types")),
                      DropdownMenuItem(
                          value: "SYSTEM", child: Text("System Roles")),
                      DropdownMenuItem(
                          value: "CUSTOM", child: Text("Custom Roles")),
                    ],
                    onChanged: (val) {
                      if (val != null) {
                        setState(() {
                          _roleTypeFilter = val;
                          _currentPage = 1;
                        });
                      }
                    },
                  ),
                ),
              ),
            ],
          ),
          OutlinedButton.icon(
            onPressed: _exportHierarchyPdf,
            icon: const Icon(Icons.picture_as_pdf_rounded,
                size: 14, color: Color(0xFF818CF8)),
            label: const Text('Export PDF', style: TextStyle(fontSize: 11)),
            style: OutlinedButton.styleFrom(
              foregroundColor: const Color(0xFF818CF8),
              side: BorderSide(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.3)),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(6)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRolesTable() {
    final filteredRoles = _roles.where((r) {
      final name = (r['name'] ?? '').toString().toLowerCase();
      final displayName = (r['display_name'] ?? '').toString().toLowerCase();
      final desc = (r['description'] ?? '').toString().toLowerCase();
      final code = (r['code'] ?? '').toString().toLowerCase();
      final status = (r['status'] ?? 'Active').toString().toLowerCase();
      final roleType =
          (r['role_type'] ?? (r['is_custom'] == true ? 'CUSTOM' : 'SYSTEM'))
              .toString()
              .toUpperCase();

      final matchesSearch = name.contains(_searchQuery.toLowerCase()) ||
          displayName.contains(_searchQuery.toLowerCase()) ||
          desc.contains(_searchQuery.toLowerCase()) ||
          code.contains(_searchQuery.toLowerCase());

      final matchesStatus = _statusFilter == "All Status" ||
          status == _statusFilter.toLowerCase();
      final matchesType =
          _roleTypeFilter == "ALL" || roleType == _roleTypeFilter;

      return matchesSearch && matchesStatus && matchesType;
    }).toList();

    final totalRolesCount = filteredRoles.length;
    final startIndex = (_currentPage - 1) * _pageSize;
    final endIndex = (startIndex + _pageSize).clamp(0, totalRolesCount);
    final pageRoles = startIndex < totalRolesCount
        ? filteredRoles.sublist(startIndex, endIndex)
        : [];

    return Column(
      children: [
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final tableContent = Column(
                children: [
                  // Table Header
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 16, vertical: 10),
                    decoration: BoxDecoration(
                      color: _scaffoldBg.withValues(alpha: 0.5),
                      border: Border(bottom: BorderSide(color: _borderColor)),
                    ),
          child: Row(
            children: [
              Expanded(
                  flex: 4,
                  child: Text('ROLE NAME',
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
              Expanded(
                  flex: 3,
                  child: Text('ROLE CODE',
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
              Expanded(
                  flex: 2,
                  child: Text('TYPE',
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
              Expanded(
                  flex: 2,
                  child: Text('USERS',
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
              Expanded(
                  flex: 2,
                  child: Text('STATUS',
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
              SizedBox(
                  width: 80,
                  child: Text('ACTIONS',
                      textAlign: TextAlign.right,
                      style: TextStyle(
                          color: _textMuted,
                          fontSize: 10.5,
                          fontWeight: FontWeight.bold,
                          letterSpacing: 0.5))),
            ],
          ),
        ),

        // Table Rows
        Expanded(
          child: pageRoles.isEmpty
              ? Center(
                  child: Text('No roles match your search filters.',
                      style: TextStyle(color: _textSecondary, fontSize: 12)))
              : ListView.builder(
                  controller: _leftScrollController,
                  itemCount: pageRoles.length,
                  itemBuilder: (context, idx) {
                    final role = pageRoles[idx] as Map<String, dynamic>;
                    final isSelected = _selectedRole != null &&
                        _selectedRole!['id'] == role['id'];
                    final isCustom = role['is_custom'] == true ||
                        (role['role_type'] ?? '').toString().toUpperCase() ==
                            'CUSTOM';
                    final status = role['status'] ?? 'Active';
                    final isActive =
                        status.toString().toLowerCase() == 'active';
                    final userCount = role['user_count'] ?? 0;
                    final displayName = (role['display_name'] ??
                            role['name']
                                ?.toString()
                                .replaceAll('_', ' ')
                                .toUpperCase())
                        .toString();
                    final code = role['code'] ?? '';

                    return InkWell(
                      onTap: () {
                        setState(() {
                          _selectedRole = role;
                          _loadRolePermissions();
                          CacheService()
                              .set('selected_role_id', role['id'].toString());
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: isSelected
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.08)
                              : null,
                          border: Border(
                            left: BorderSide(
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: 3,
                            ),
                            bottom: BorderSide(
                                color: _borderColor.withValues(alpha: 0.5)),
                          ),
                        ),
                        child: Row(
                          children: [
                            // Role Name
                            Expanded(
                              flex: 4,
                              child: Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                      color: (isCustom
                                              ? const Color(0xFF38BDF8)
                                              : const Color(0xFF818CF8))
                                          .withValues(alpha: 0.1),
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Icon(
                                      isCustom
                                          ? Icons.badge_outlined
                                          : Icons.shield_outlined,
                                      size: 14,
                                      color: isCustom
                                          ? const Color(0xFF38BDF8)
                                          : const Color(0xFF818CF8),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          displayName,
                                          style: TextStyle(
                                            color: isSelected
                                                ? const Color(0xFF818CF8)
                                                : _textPrimary,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.bold,
                                            fontFamily: 'Outfit',
                                          ),
                                        ),
                                        if (role['description'] != null)
                                          Text(
                                            role['description'],
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: TextStyle(
                                                color: _textMuted,
                                                fontSize: 10.5),
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Role Code
                            Expanded(
                              flex: 3,
                              child: Text(
                                code,
                                style: TextStyle(
                                    color: _textSecondary,
                                    fontSize: 11.5,
                                    fontFamily: 'monospace'),
                              ),
                            ),

                            // Role Type
                            Expanded(
                              flex: 2,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (isCustom
                                            ? const Color(0xFF38BDF8)
                                            : const Color(0xFF818CF8))
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                    border: Border.all(
                                        color: (isCustom
                                                ? const Color(0xFF38BDF8)
                                                : const Color(0xFF818CF8))
                                            .withValues(alpha: 0.3),
                                        width: 0.5),
                                  ),
                                  child: Text(
                                    isCustom ? 'CUSTOM' : 'SYSTEM',
                                    style: TextStyle(
                                      color: isCustom
                                          ? const Color(0xFF38BDF8)
                                          : const Color(0xFF818CF8),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Users Assigned
                            Expanded(
                              flex: 2,
                              child: Text(
                                '$userCount users',
                                style: TextStyle(
                                    color: _textPrimary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600),
                              ),
                            ),

                            // Status
                            Expanded(
                              flex: 2,
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: (isActive
                                            ? const Color(0xFF10B981)
                                            : const Color(0xFFEF4444))
                                        .withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    isActive ? 'ACTIVE' : 'INACTIVE',
                                    style: TextStyle(
                                      color: isActive
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFFEF4444),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Actions
                            SizedBox(
                              width: 80,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.end,
                                children: [
                                  InkWell(
                                    onTap: () => _openRoleFormModal(role: role),
                                    borderRadius: BorderRadius.circular(4),
                                    child: Padding(
                                      padding: const EdgeInsets.all(4.0),
                                      child: Icon(Icons.edit_outlined,
                                          size: 14, color: _textSecondary),
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  PopupMenuButton<String>(
                                    padding: EdgeInsets.zero,
                                    color: _dialogBg,
                                    icon: Icon(Icons.more_horiz_rounded,
                                        size: 16, color: _textSecondary),
                                    onSelected: (action) =>
                                        _handleRoleRowAction(action, role),
                                    itemBuilder: (context) => [
                                      const PopupMenuItem(
                                        value: 'view_users',
                                        child: Row(
                                          children: [
                                            Icon(Icons.people_outline_rounded,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('View Users',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'manage_perms',
                                        child: Row(
                                          children: [
                                            Icon(Icons.vpn_key_outlined,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Manage Permissions',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'clone_role',
                                        child: Row(
                                          children: [
                                            Icon(Icons.copy_all_rounded,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Clone Role',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'simulate',
                                        child: Row(
                                          children: [
                                            Icon(Icons.visibility_outlined,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Simulate Access',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'versions',
                                        child: Row(
                                          children: [
                                            Icon(Icons.restore_rounded,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Versions & Rollback',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'add_child',
                                        child: Row(
                                          children: [
                                            Icon(Icons.account_tree_outlined,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Add Sub Role',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      const PopupMenuItem(
                                        value: 'audit_logs',
                                        child: Row(
                                          children: [
                                            Icon(Icons.history_rounded,
                                                size: 14),
                                            SizedBox(width: 8),
                                            Text('Audit Logs',
                                                style:
                                                    TextStyle(fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      PopupMenuItem(
                                        value: 'toggle_status',
                                        child: Row(
                                          children: [
                                            Icon(
                                                isActive
                                                    ? Icons.block_rounded
                                                    : Icons
                                                        .check_circle_outline,
                                                size: 14),
                                            const SizedBox(width: 8),
                                            Text(
                                                isActive
                                                    ? 'Deactivate'
                                                    : 'Activate',
                                                style: const TextStyle(
                                                    fontSize: 11.5)),
                                          ],
                                        ),
                                      ),
                                      if (isCustom)
                                        const PopupMenuItem(
                                          value: 'delete',
                                          child: Row(
                                            children: [
                                              Icon(Icons.delete_outline,
                                                  size: 14,
                                                  color: Color(0xFFEF4444)),
                                              SizedBox(width: 8),
                                              Text('Delete Role',
                                                  style: TextStyle(
                                                      fontSize: 11.5,
                                                      color:
                                                          Color(0xFFEF4444))),
                                            ],
                                          ),
                                        ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
                ],
              );
              final effectiveHeight =
                  constraints.maxHeight < 220 ? 220.0 : constraints.maxHeight;
              final Widget view = constraints.maxWidth < 720
                  ? SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: 720,
                        height: effectiveHeight,
                        child: tableContent,
                      ),
                    )
                  : SizedBox(
                      height: effectiveHeight,
                      child: tableContent,
                    );
              if (constraints.maxHeight < 220) {
                return SingleChildScrollView(child: view);
              }
              return view;
            },
          ),
        ),

        // Reusable Pagination Footer with Rows Per Page Selection
        _buildPaginationFooter(
          totalCount: totalRolesCount,
          currentPage: _currentPage,
          pageSize: _pageSize,
          onPageChanged: (p) => setState(() => _currentPage = p),
          onPageSizeChanged: (s) => setState(() {
            _pageSize = s;
            _currentPage = 1;
          }),
        ),
      ],
    );
  }

  // =========================================================================
  // REUSABLE PAGINATION FOOTER WITH ROWS PER PAGE SELECTION & PAGE PILLS
  // =========================================================================
  Widget _buildPaginationFooter({
    required int totalCount,
    required int currentPage,
    required int pageSize,
    required ValueChanged<int> onPageChanged,
    required ValueChanged<int> onPageSizeChanged,
  }) {
    return AppPaginationBar(
      currentPage: currentPage,
      totalItems: totalCount,
      pageSize: pageSize,
      pageSizes: const [5, 10, 25, 50, 100],
      itemLabel: 'roles',
      showContainer: true,
      surfaceColor: _cardBg,
      borderColor: _borderColor,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      onPageChanged: onPageChanged,
      onPageSizeChanged: onPageSizeChanged,
    );
  }

  // Right sidebar details for Roles Tab
  Widget _buildRolesRightSidebarSection({bool isMobile = false}) {
    if (_selectedRole == null) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: Center(
          child: Text('Select a role to view details',
              style: TextStyle(color: _textSecondary, fontSize: 12)),
        ),
      );
    }

    final role = _selectedRole!;
    final name = (role['display_name'] ?? role['name']).toString();
    final code = (role['code'] ?? '').toString();
    final desc = (role['description'] ?? 'No description provided.').toString();
    final userCount = role['user_count'] ?? 0;
    final isCustom = role['is_custom'] == true;
    final permsCount = role['permissions_count'] ??
        (role['permissions'] as List<dynamic>?)?.length ??
        0;

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(Icons.shield_outlined,
                    color: Color(0xFF818CF8), size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      style: TextStyle(
                        color: _textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Outfit',
                      ),
                    ),
                    Text(code,
                        style: TextStyle(
                            color: _textSecondary,
                            fontSize: 11,
                            fontFamily: 'monospace')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(desc,
              style: TextStyle(
                  color: _textSecondary, fontSize: 11.5, height: 1.4)),
          Divider(height: 24, color: _borderColor),
          _buildSidebarDetailRow('Users Assigned', '$userCount'),
          _buildSidebarDetailRow('Direct Permissions', '$permsCount'),
          _buildSidebarDetailRow(
              'Type', isCustom ? 'Custom Role' : 'System Role'),
          _buildSidebarDetailRow('Status', role['status'] ?? 'Active'),
          if (_hasPendingPublish(role)) ...[
            const SizedBox(height: 12),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: const Color(0xFFF59E0B).withValues(alpha: 0.2)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded,
                      color: Color(0xFFF59E0B), size: 14),
                  SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Pending draft changes',
                      style: TextStyle(
                          color: Color(0xFFF59E0B),
                          fontSize: 11,
                          fontWeight: FontWeight.bold),
                    ),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _openRoleFormModal(role: role),
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: const Text('Edit Role',
                      style: TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.bold)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _textPrimary,
                    side: BorderSide(color: _borderColor),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _showUsersAssignedModal(role),
                  icon: const Icon(Icons.people_outline_rounded, size: 14),
                  label: Text('View Users ($userCount)',
                      style: const TextStyle(
                          fontSize: 11.5, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: OutlinedButton.icon(
              onPressed: () => _switchTab(2),
              icon: const Icon(Icons.settings_outlined, size: 14),
              label: const Text('Manage Permissions',
                  style:
                      TextStyle(fontSize: 11.5, fontWeight: FontWeight.bold)),
              style: OutlinedButton.styleFrom(
                foregroundColor: _textPrimary,
                side: BorderSide(color: _borderColor),
                padding: const EdgeInsets.symmetric(vertical: 10),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showCloneRoleDialog(
                    context: context,
                    sourceRole: role,
                    selectedSchoolId: _selectedSchoolFilter,
                    onCloned: _fetchRoles,
                  ),
                  icon: const Icon(Icons.copy_all_rounded, size: 13),
                  label: const Text('Clone', style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _textPrimary,
                    side: BorderSide(color: _borderColor),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => showSimulateRoleDialog(
                    context: context,
                    role: role,
                    schoolId: _selectedSchoolFilter,
                  ),
                  icon: const Icon(Icons.visibility_outlined, size: 13),
                  label: const Text('Simulate', style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _textPrimary,
                    side: BorderSide(color: _borderColor),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 6),
              IconButton(
                tooltip: 'Version History & Rollback',
                onPressed: () => showRoleVersionsDialog(
                  context: context,
                  role: role,
                  onRolledBack: _fetchRoles,
                ),
                icon: Icon(Icons.history_rounded,
                    size: 17, color: _textSecondary),
              ),
            ],
          ),
        ],
        ),
      ),
    );
  }

  // =========================================================================
  // TAB 2: ROLE HIERARCHY VIEW (Tree Visualizer + Hierarchy List + Sidebar)
  // =========================================================================
  Widget _buildHierarchyTabContent(bool isMobile) {
    if (isMobile) {
      return SingleChildScrollView(
        child: Column(
          children: [
            _buildHierarchyTreeCard(),
            const SizedBox(height: 16),
            _buildHierarchyTableCard(),
            const SizedBox(height: 16),
            _buildHierarchySidebar(),
          ],
        ),
      );
    }

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Left Column (70%): Visual Tree + Hierarchy List
        Expanded(
          flex: 7,
          child: SingleChildScrollView(
            controller: _tableVertController,
            child: Column(
              children: [
                _buildHierarchyTreeCard(),
                const SizedBox(height: 16),
                _buildHierarchyTableCard(),
              ],
            ),
          ),
        ),
        const SizedBox(width: 16),

        // Right Column (30%): Selected Role Details & Legend & Actions
        Expanded(
          flex: 3,
          child: SingleChildScrollView(
            controller: _rightSidebarScrollController,
            child: _buildHierarchySidebar(),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // CARD 1: ROLE HIERARCHY VISUALIZATION TREE
  // =========================================================================
  Widget _buildHierarchyTreeCard() {
    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header Bar
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final isNarrow = constraints.maxWidth < 720;

                final titleSection = Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Role Hierarchy Visualization',
                      style: TextStyle(
                        color: _textPrimary,
                        fontSize: 13.5,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Outfit',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Interactive hierarchical tree showing organizational reporting lines and permission inheritance',
                      style: TextStyle(color: _textSecondary, fontSize: 11),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                );

                final actionButtons = Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    // Expand All
                    OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          _collapsedNodeIds.clear();
                        });
                      },
                      icon: const Icon(Icons.unfold_more_rounded, size: 13),
                      label: const Text('Expand All',
                          style: TextStyle(fontSize: 11)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _textSecondary,
                        side: BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6)),
                      ),
                    ),
                    const SizedBox(width: 6),
                    // Collapse All
                    OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          for (final r in _roles) {
                            _collapsedNodeIds.add(r['id'].toString());
                          }
                        });
                      },
                      icon: const Icon(Icons.unfold_less_rounded, size: 13),
                      label: const Text('Collapse All',
                          style: TextStyle(fontSize: 11)),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _textSecondary,
                        side: BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6)),
                      ),
                    ),
                    const SizedBox(width: 8),
                    // Export Hierarchy PDF
                    IconButton(
                      onPressed: _exportHierarchyPdf,
                      tooltip: 'Download Role Hierarchy (PDF)',
                      icon: const Icon(Icons.picture_as_pdf_rounded,
                          size: 16, color: Color(0xFF818CF8)),
                      style: IconButton.styleFrom(
                        side: BorderSide(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.3)),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(6)),
                        padding: const EdgeInsets.all(6),
                      ),
                    ),
                  ],
                );

                if (isNarrow) {
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      titleSection,
                      const SizedBox(height: 10),
                      actionButtons,
                    ],
                  );
                }

                return Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(child: titleSection),
                    const SizedBox(width: 12),
                    actionButtons,
                  ],
                );
              },
            ),
          ),
          Divider(height: 1, color: _borderColor),

          // Interactive Visual Tree Container
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
            child: DesktopHorizontalScrollbar(
              controller: _hierarchyScrollController,
              child: SingleChildScrollView(
                controller: _hierarchyScrollController,
                scrollDirection: Axis.horizontal,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: _buildDynamicHierarchyTreeNodes(),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDynamicHierarchyTreeNodes() {
    if (_hierarchyTree.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32.0),
          child: Column(
            children: [
              Icon(Icons.account_tree_outlined, size: 40, color: _textMuted),
              const SizedBox(height: 8),
              Text('No hierarchy configured yet.',
                  style: TextStyle(color: _textSecondary, fontSize: 13)),
            ],
          ),
        ),
      );
    }

    final rootNodes =
        _hierarchyTree.where((r) => r['name'] != 'owner').toList();
    final displayRoots = rootNodes.isNotEmpty ? rootNodes : _hierarchyTree;

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: displayRoots
          .map((root) => _buildTreeNodeWidget(root as Map<String, dynamic>))
          .toList(),
    );
  }

  Widget _buildTreeNodeWidget(Map<String, dynamic> node) {
    final String nodeId = node['id'].toString();
    final List<dynamic> children = (node['children'] as List<dynamic>?) ?? [];
    final bool hasChildren = children.isNotEmpty;
    final bool isCollapsed = _collapsedNodeIds.contains(nodeId);

    final bool matchesSearch = _searchQuery.isNotEmpty &&
        ((node['name'] ?? '')
                .toString()
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()) ||
            (node['display_name'] ?? '')
                .toString()
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()) ||
            (node['code'] ?? '')
                .toString()
                .toLowerCase()
                .contains(_searchQuery.toLowerCase()));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Current Node Card
        _buildRoleNodeCard(node, isHighlighted: matchesSearch),

        if (hasChildren && !isCollapsed) ...[
          // Vertical Connector down from bottom center of parent
          Container(
            width: 1.5,
            height: 20.0,
            color: const Color(0xFF475569),
          ),

          // Subtree with children connected by geometric branches
          _buildChildrenWithBranches(children),
        ],
      ],
    );
  }

  Widget _buildChildrenWithBranches(List<dynamic> children) {
    if (children.isEmpty) return const SizedBox();

    if (children.length == 1) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            width: 1.5,
            height: 20.0,
            color: const Color(0xFF475569),
          ),
          _buildTreeNodeWidget(children.first as Map<String, dynamic>),
        ],
      );
    }

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: children.asMap().entries.map((entry) {
        final idx = entry.key;
        final child = entry.value as Map<String, dynamic>;
        final isFirst = idx == 0;
        final isLast = idx == children.length - 1;

        return IntrinsicWidth(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              // Top horizontal and vertical connector junction
              _buildChildBranchConnector(isFirst: isFirst, isLast: isLast),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 8.0),
                child: _buildTreeNodeWidget(child),
              ),
            ],
          ),
        );
      }).toList(),
    );
  }

  Widget _buildChildBranchConnector(
      {required bool isFirst, required bool isLast}) {
    return SizedBox(
      height: 20.0,
      child: Row(
        children: [
          // Left half of the horizontal connector line
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: isFirst
                  ? const SizedBox()
                  : Container(height: 1.5, color: const Color(0xFF475569)),
            ),
          ),
          // Vertical drop stem into the child card
          Container(
            width: 1.5,
            height: 20.0,
            color: const Color(0xFF475569),
          ),
          // Right half of the horizontal connector line
          Expanded(
            child: Align(
              alignment: Alignment.topCenter,
              child: isLast
                  ? const SizedBox()
                  : Container(height: 1.5, color: const Color(0xFF475569)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRoleNodeCard(Map<String, dynamic> role,
      {bool isHighlighted = false}) {
    final id = role['id'].toString();
    final name = (role['name'] ?? '').toString();
    final displayName = (role['display_name'] ??
            name.replaceFirst('ROLE_', '').replaceAll('_', ' ').toUpperCase())
        .toString();
    final isCustom = role['is_custom'] == true ||
        (role['role_type'] ?? '').toString().toUpperCase() == 'CUSTOM';
    final userCount = (role['user_count'] as num?)?.toInt() ?? 0;
    final level = (role['level'] as num?)?.toInt() ?? 1;
    final isSelected =
        _selectedRole != null && _selectedRole!['id'].toString() == id;

    final formattedUserCount = NumberFormat('#,###').format(userCount);

    Color cardBgColor;
    Color borderColor;
    Widget leadingIcon;
    Color badgeBg;
    Color badgeFg;

    if (level == 1) {
      // Level 1: Super Admin (Royal Purple)
      cardBgColor = const Color(0xFF2E1B5B);
      borderColor = const Color(0xFF8B5CF6);
      leadingIcon = Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(
            color: Color(0xFFA855F7), shape: BoxShape.circle),
      );
      badgeBg = const Color(0xFF4338CA).withValues(alpha: 0.7);
      badgeFg = const Color(0xFFC7D2FE);
    } else if (level == 2) {
      // Level 2: Institution Admin & Academic Admin (Emerald Green)
      cardBgColor = const Color(0xFF044332);
      borderColor = const Color(0xFF10B981);
      leadingIcon = Container(
        width: 7,
        height: 7,
        decoration: const BoxDecoration(
            color: Color(0xFF34D399), shape: BoxShape.circle),
      );
      badgeBg = const Color(0xFF065F46).withValues(alpha: 0.8);
      badgeFg = const Color(0xFFA7F3D0);
    } else if (level == 3) {
      // Level 3: Teacher, Accountant, Librarian, Student, Front Office (Navy/Slate)
      cardBgColor = const Color(0xFF0F1E36);
      borderColor =
          Theme.of(context).colorScheme.primary.withValues(alpha: 0.6);
      leadingIcon =
          const Icon(Icons.person, size: 12, color: Color(0xFF60A5FA));
      badgeBg = isCustom
          ? const Color(0xFF0369A1).withValues(alpha: 0.7)
          : const Color(0xFF1E3A8A).withValues(alpha: 0.7);
      badgeFg = isCustom ? const Color(0xFF7DD3FC) : const Color(0xFF93C5FD);
    } else {
      // Level 4
      if (name.contains('student') || name.contains('parent')) {
        // Students (Plum / Maroon)
        cardBgColor = const Color(0xFF4A0E2E);
        borderColor = const Color(0xFFBE185D);
        leadingIcon =
            const Icon(Icons.person, size: 12, color: Color(0xFFF472B6));
        badgeBg = const Color(0xFF831843).withValues(alpha: 0.8);
        badgeFg = const Color(0xFFFBCFE8);
      } else {
        // Teachers (Warm Amber)
        cardBgColor = const Color(0xFF451A03);
        borderColor = const Color(0xFFD97706);
        leadingIcon = const Icon(Icons.badge_outlined,
            size: 12, color: Color(0xFFFBBF24));
        badgeBg = const Color(0xFF78350F).withValues(alpha: 0.8);
        badgeFg = const Color(0xFFFDE68A);
      }
    }

    final hasChildren =
        (role['children'] as List<dynamic>?)?.isNotEmpty ?? false;
    final isCollapsed = _collapsedNodeIds.contains(id);

    return InkWell(
      onTap: () {
        setState(() {
          _selectedRole = role;
          _loadRolePermissions();
          CacheService().set('selected_role_id', id);
        });
      },
      borderRadius: BorderRadius.circular(10),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 175,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: cardBgColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: isSelected
                ? Theme.of(context).colorScheme.primary
                : (isHighlighted ? const Color(0xFFF59E0B) : borderColor),
            width: isSelected ? 2.0 : (isHighlighted ? 2.0 : 1.2),
          ),
          boxShadow: [
            BoxShadow(
              color: isSelected
                  ? Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.45)
                  : Colors.black.withValues(alpha: 0.25),
              blurRadius: isSelected ? 12 : 6,
              spreadRadius: isSelected ? 2 : 0,
              offset: const Offset(0, 3),
            ),
          ],
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            // Row 1: Icon + Title + Badge + Collapse Toggle
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                leadingIcon,
                const SizedBox(width: 5),
                Expanded(
                  child: Text(
                    displayName,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'Outfit',
                      letterSpacing: -0.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                  decoration: BoxDecoration(
                    color: badgeBg,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    isCustom ? 'Custom' : 'System',
                    style: TextStyle(
                      color: badgeFg,
                      fontSize: 8.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (hasChildren) ...[
                  const SizedBox(width: 3),
                  InkWell(
                    onTap: () {
                      setState(() {
                        if (isCollapsed) {
                          _collapsedNodeIds.remove(id);
                        } else {
                          _collapsedNodeIds.add(id);
                        }
                      });
                    },
                    child: Icon(
                      isCollapsed
                          ? Icons.add_circle_outline
                          : Icons.remove_circle_outline,
                      size: 11,
                      color: Colors.white.withValues(alpha: 0.7),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            // Row 2: Centered User Count
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.person,
                    size: 11, color: Colors.white.withValues(alpha: 0.6)),
                const SizedBox(width: 3.5),
                Text(
                  formattedUserCount,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 10.5,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // =========================================================================
  // CARD 2: ROLES HIERARCHY LIST TABLE (Hierarchy Tab)
  // =========================================================================
  Widget _buildHierarchyTableCard() {
    final filteredRoles = _roles.where((r) {
      final status = (r['status'] ?? 'Active').toString().toLowerCase();
      if (status != 'active') return false;

      final name = (r['name'] ?? '').toString().toLowerCase();
      final displayName = (r['display_name'] ?? '').toString().toLowerCase();
      final desc = (r['description'] ?? '').toString().toLowerCase();
      final code = (r['code'] ?? '').toString().toLowerCase();

      return name.contains(_hierarchySearchQuery.toLowerCase()) ||
          displayName.contains(_hierarchySearchQuery.toLowerCase()) ||
          desc.contains(_hierarchySearchQuery.toLowerCase()) ||
          code.contains(_hierarchySearchQuery.toLowerCase());
    }).toList();

    final totalRolesCount = filteredRoles.length;
    final startIndex = (_hierarchyCurrentPage - 1) * _hierarchyPageSize;
    final endIndex =
        (startIndex + _hierarchyPageSize).clamp(0, totalRolesCount);
    final isMobile = MediaQuery.of(context).size.width < 700;
    final pageRoles = startIndex < totalRolesCount
        ? filteredRoles.sublist(startIndex, endIndex)
        : [];

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  'Roles Hierarchy List',
                  style: TextStyle(
                    color: _textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.bold,
                    fontFamily: 'Outfit',
                  ),
                ),
                SizedBox(
                  width: MediaQuery.sizeOf(context).width < 650 ? 180 : 200,
                  height: 30,
                  child: TextField(
                    textAlignVertical: TextAlignVertical.center,
                    style: TextStyle(color: _textPrimary, fontSize: 11.5),
                    onChanged: (val) {
                      setState(() {
                        _hierarchySearchQuery = val;
                        _hierarchyCurrentPage = 1;
                      });
                    },
                    decoration: InputDecoration(
                      hintText: 'Filter hierarchy...',
                      hintStyle: TextStyle(color: _textSecondary, fontSize: 11),
                      prefixIcon: Icon(Icons.search_rounded,
                          size: 13, color: _textSecondary),
                      filled: true,
                      fillColor: _scaffoldBg,
                      isDense: true,
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: _borderColor),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(color: _borderColor),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(6),
                        borderSide: BorderSide(
                            color: Theme.of(context).colorScheme.primary,
                            width: 1.5),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 6),
                    ),
                  ),
                ),
              ],
            ),
          ),
          Divider(height: 1, color: _borderColor),

          // Horizontal Scrollbar Container for Grid Content
          DesktopHorizontalScrollbar(
            controller: _tableHorizController,
            child: SingleChildScrollView(
              controller: _tableHorizController,
              scrollDirection: Axis.horizontal,
              child: SizedBox(
                width: 1080,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Table Header
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        color: _scaffoldBg.withValues(alpha: 0.5),
                        border: Border(bottom: BorderSide(color: _borderColor)),
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                              width: 190,
                              child: Text('ROLE NAME',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 140,
                              child: Text('ROLE CODE',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 95,
                              child: Text('TYPE',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 70,
                              child: Text('LEVEL',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 150,
                              child: Text('PARENT ROLE',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 80,
                              child: Text('USERS',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 110,
                              child: Text('PERMISSIONS',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 95,
                              child: Text('STATUS',
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                          SizedBox(
                              width: 80,
                              child: Text('ACTIONS',
                                  textAlign: TextAlign.right,
                                  style: TextStyle(
                                      color: _textMuted,
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold,
                                      letterSpacing: 0.5))),
                        ],
                      ),
                    ),

                    // Table Rows
                    if (pageRoles.isEmpty)
                      Container(
                        width: 1080,
                        padding: const EdgeInsets.symmetric(vertical: 36),
                        alignment: Alignment.center,
                        child: Text(
                          'No active roles found matching the hierarchy filter.',
                          style: TextStyle(color: _textMuted, fontSize: 12),
                        ),
                      )
                    else
                      ListView.builder(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: pageRoles.length,
                        itemBuilder: (context, idx) {
                          final role = pageRoles[idx] as Map<String, dynamic>;
                          final isSelected = _selectedRole != null &&
                              _selectedRole!['id'] == role['id'];
                          final isCustom = role['is_custom'] == true ||
                              (role['role_type'] ?? '')
                                      .toString()
                                      .toUpperCase() ==
                                  'CUSTOM';
                          final status = role['status'] ?? 'Active';
                          final isActive =
                              status.toString().toLowerCase() == 'active';
                          final userCount = role['user_count'] ?? 0;
                          final permsCount = role['permissions_count'] ??
                              (role['permissions'] as List<dynamic>?)?.length ??
                              0;
                          final level = role['level'] ?? 1;
                          final parentName =
                              role['parent_role_display_name'] ?? '—';
                          final displayName = (role['display_name'] ??
                                  role['name']
                                      ?.toString()
                                      .replaceAll('_', ' ')
                                      .toUpperCase())
                              .toString();
                          final code = role['code'] ?? '';

                          return InkWell(
                            onTap: () {
                              setState(() {
                                _selectedRole = role;
                                _loadRolePermissions();
                                CacheService().set(
                                    'selected_role_id', role['id'].toString());
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 16, vertical: 10),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Theme.of(context)
                                        .colorScheme
                                        .primary
                                        .withValues(alpha: 0.08)
                                    : null,
                                border: Border(
                                  left: BorderSide(
                                    color: isSelected
                                        ? Theme.of(context).colorScheme.primary
                                        : Colors.transparent,
                                    width: 3,
                                  ),
                                  bottom: BorderSide(
                                      color:
                                          _borderColor.withValues(alpha: 0.5)),
                                ),
                              ),
                              child: Row(
                                children: [
                                  // Role Name
                                  SizedBox(
                                    width: 190,
                                    child: Text(
                                      displayName,
                                      style: TextStyle(
                                        color: isSelected
                                            ? const Color(0xFF818CF8)
                                            : _textPrimary,
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        fontFamily: 'Outfit',
                                      ),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),

                                  // Code
                                  SizedBox(
                                    width: 140,
                                    child: Text(
                                      code,
                                      style: TextStyle(
                                          color: _textSecondary,
                                          fontSize: 11,
                                          fontFamily: 'monospace'),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),

                                  // Type
                                  SizedBox(
                                    width: 95,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: (isCustom
                                                  ? const Color(0xFF38BDF8)
                                                  : const Color(0xFF818CF8))
                                              .withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          isCustom ? 'Custom' : 'System',
                                          style: TextStyle(
                                            color: isCustom
                                                ? const Color(0xFF38BDF8)
                                                : const Color(0xFF818CF8),
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Level
                                  SizedBox(
                                    width: 70,
                                    child: Text('L$level',
                                        style: TextStyle(
                                            color: _textSecondary,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold)),
                                  ),

                                  // Parent Role
                                  SizedBox(
                                    width: 150,
                                    child: Text(
                                      parentName,
                                      style: TextStyle(
                                          color: _textSecondary, fontSize: 11),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),

                                  // Users
                                  SizedBox(
                                    width: 80,
                                    child: Text('$userCount',
                                        style: TextStyle(
                                            color: _textPrimary,
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold)),
                                  ),

                                  // Permissions
                                  SizedBox(
                                    width: 110,
                                    child: Text('$permsCount',
                                        style: TextStyle(
                                            color: _textSecondary,
                                            fontSize: 11)),
                                  ),

                                  // Status
                                  SizedBox(
                                    width: 95,
                                    child: Align(
                                      alignment: Alignment.centerLeft,
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 5, vertical: 1.5),
                                        decoration: BoxDecoration(
                                          color: (isActive
                                                  ? const Color(0xFF10B981)
                                                  : const Color(0xFFEF4444))
                                              .withValues(alpha: 0.1),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          isActive ? 'ACTIVE' : 'INACTIVE',
                                          style: TextStyle(
                                            color: isActive
                                                ? const Color(0xFF10B981)
                                                : const Color(0xFFEF4444),
                                            fontSize: 9,
                                            fontWeight: FontWeight.bold,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),

                                  // Actions
                                  SizedBox(
                                    width: 80,
                                    child: Row(
                                      mainAxisAlignment: MainAxisAlignment.end,
                                      children: [
                                        InkWell(
                                          onTap: () =>
                                              _openRoleFormModal(role: role),
                                          borderRadius:
                                              BorderRadius.circular(4),
                                          child: Padding(
                                            padding: const EdgeInsets.all(4.0),
                                            child: Icon(Icons.edit_outlined,
                                                size: 14,
                                                color: _textSecondary),
                                          ),
                                        ),
                                        const SizedBox(width: 4),
                                        SizedBox(
                                          width: 24,
                                          height: 24,
                                          child: PopupMenuButton<String>(
                                            padding: EdgeInsets.zero,
                                            color: _dialogBg,
                                            icon: Icon(Icons.more_horiz_rounded,
                                                size: 16,
                                                color: _textSecondary),
                                            onSelected: (action) =>
                                                _handleRoleRowAction(
                                                    action, role),
                                            itemBuilder: (context) => [
                                              const PopupMenuItem(
                                                value: 'view_users',
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                        Icons
                                                            .people_outline_rounded,
                                                        size: 14),
                                                    SizedBox(width: 8),
                                                    Text('View Users',
                                                        style: TextStyle(
                                                            fontSize: 11.5)),
                                                  ],
                                                ),
                                              ),
                                              const PopupMenuItem(
                                                value: 'manage_perms',
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.vpn_key_outlined,
                                                        size: 14),
                                                    SizedBox(width: 8),
                                                    Text('Manage Permissions',
                                                        style: TextStyle(
                                                            fontSize: 11.5)),
                                                  ],
                                                ),
                                              ),
                                              const PopupMenuItem(
                                                value: 'add_child',
                                                child: Row(
                                                  children: [
                                                    Icon(
                                                        Icons
                                                            .account_tree_outlined,
                                                        size: 14),
                                                    SizedBox(width: 8),
                                                    Text('Add Sub Role',
                                                        style: TextStyle(
                                                            fontSize: 11.5)),
                                                  ],
                                                ),
                                              ),
                                              const PopupMenuItem(
                                                value: 'audit_logs',
                                                child: Row(
                                                  children: [
                                                    Icon(Icons.history_rounded,
                                                        size: 14),
                                                    SizedBox(width: 8),
                                                    Text('Audit Logs',
                                                        style: TextStyle(
                                                            fontSize: 11.5)),
                                                  ],
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          ),

          // Pagination Footer with Rows Per Page Selection
          _buildPaginationFooter(
            totalCount: totalRolesCount,
            currentPage: _hierarchyCurrentPage,
            pageSize: _hierarchyPageSize,
            onPageChanged: (p) => setState(() => _hierarchyCurrentPage = p),
            onPageSizeChanged: (s) => setState(() {
              _hierarchyPageSize = s;
              _hierarchyCurrentPage = 1;
            }),
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // RIGHT SIDEBAR (Hierarchy Tab)
  // =========================================================================
  Widget _buildHierarchySidebar() {
    if (_selectedRole == null) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: Center(
          child: Text('Select a role to view details',
              style: TextStyle(color: _textSecondary, fontSize: 12)),
        ),
      );
    }

    final role = _selectedRole!;
    final name = (role['display_name'] ?? role['name']).toString();
    final code = (role['code'] ?? '').toString();
    final desc = (role['description'] ?? 'No description provided.').toString();
    final userCount = role['user_count'] ?? 0;
    final permsCount = role['permissions_count'] ??
        (role['permissions'] as List<dynamic>?)?.length ??
        0;
    final childCount = role['child_roles_count'] ??
        (role['children'] as List<dynamic>?)?.length ??
        0;

    final createdAtStr = role['created_at'] != null
        ? DateFormat('MMM dd, yyyy')
            .format(DateTime.parse(role['created_at'].toString()))
        : 'N/A';
    final updatedAtStr = role['updated_at'] != null
        ? DateFormat('MMM dd, yyyy')
            .format(DateTime.parse(role['updated_at'].toString()))
        : 'N/A';

    return Column(
      children: [
        // CARD 1: Selected Role Details
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: Theme.of(context)
                          .colorScheme
                          .primary
                          .withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: const Icon(Icons.shield_outlined,
                        color: Color(0xFF818CF8), size: 18),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: _textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            fontFamily: 'Outfit',
                          ),
                        ),
                        Text(
                          code,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              color: _textSecondary,
                              fontSize: 11,
                              fontFamily: 'monospace'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(desc,
                  style: TextStyle(
                      color: _textSecondary, fontSize: 11.5, height: 1.4)),
              Divider(height: 24, color: _borderColor),
              _buildSidebarDetailRow('Role Code', code),
              _buildSidebarDetailRow('Users Assigned', '$userCount'),
              _buildSidebarDetailRow('Permissions', '$permsCount'),
              _buildSidebarDetailRow('Child Roles', '$childCount'),
              _buildSidebarDetailRow('Created On', createdAtStr),
              _buildSidebarDetailRow('Last Updated', updatedAtStr),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openRoleFormModal(role: role),
                      icon: const Icon(Icons.edit_outlined, size: 14),
                      label: const Text(
                        'Edit Role',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _textPrimary,
                        side: BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ElevatedButton.icon(
                      onPressed: () => _showUsersAssignedModal(role),
                      icon: const Icon(Icons.people_outline_rounded, size: 14),
                      label: Text(
                        'View Users ($userCount)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 11.5, fontWeight: FontWeight.bold),
                      ),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // CARD 2: Hierarchy Legend
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Hierarchy Legend',
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit',
                ),
              ),
              const SizedBox(height: 14),
              _buildLegendItem('System Role', const Color(0xFF818CF8)),
              _buildLegendItem('Custom Role', const Color(0xFF38BDF8)),
              _buildLegendItem('Default Role', const Color(0xFFF59E0B)),
              _buildLegendItem('Inherited Role', const Color(0xFFEC4899)),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // CARD 3: Information Card
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Information',
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit',
                ),
              ),
              const SizedBox(height: 12),
              _buildInfoBullet(
                Icons.verified_user_outlined,
                'Roles inherit permissions from their parent roles automatically.',
              ),
              const SizedBox(height: 8),
              _buildInfoBullet(
                Icons.people_alt_outlined,
                'Users assigned to a role will automatically inherit permissions from all parent roles.',
              ),
              const SizedBox(height: 8),
              _buildInfoBullet(
                Icons.warning_amber_rounded,
                'Changes to a parent role will affect all dependent child roles.',
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // CARD 4: Quick Actions
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Quick Actions',
                style: TextStyle(
                  color: _textPrimary,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit',
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () => _openRoleFormModal(parentRole: role),
                      icon: const Icon(Icons.add_rounded, size: 14),
                      label: const Text(
                        'Add Sub Role',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _textPrimary,
                        side: BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        setState(() {
                          _activeTab = "Assign Permissions";
                        });
                      },
                      icon: const Icon(Icons.settings_outlined, size: 14),
                      label: const Text(
                        'Manage Permissions',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                      style: OutlinedButton.styleFrom(
                        foregroundColor: _textPrimary,
                        side: BorderSide(color: _borderColor),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 10),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton.icon(
                  onPressed: () => _showAuditLogsModal(role),
                  icon: const Icon(Icons.history_rounded, size: 14),
                  label: const Text('View Audit Logs',
                      style:
                          TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _textPrimary,
                    side: BorderSide(color: _borderColor),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSidebarDetailRow(String key, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 9.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(key, style: TextStyle(color: _textSecondary, fontSize: 11.5)),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.right,
              style: TextStyle(
                  color: _textPrimary,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLegendItem(String label, Color dotColor) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: dotColor, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text(label, style: TextStyle(color: _textSecondary, fontSize: 11.5)),
        ],
      ),
    );
  }

  Widget _buildInfoBullet(IconData icon, String text) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 14, color: const Color(0xFF818CF8)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            text,
            style: TextStyle(color: _textSecondary, fontSize: 11, height: 1.4),
          ),
        ),
      ],
    );
  }

  // =========================================================================
  // TAB 3: ASSIGN PERMISSIONS VIEW
  // =========================================================================
  // Legacy assign/draft view methods moved cleanly to RbacMatrixEditor & RbacDraftComparisonView.

  // =========================================================================
  // CREATE / EDIT ROLE MODAL
  // =========================================================================
  void _openRoleFormModal(
      {Map<String, dynamic>? role, Map<String, dynamic>? parentRole}) {
    final isEdit = role != null;
    final nameController = TextEditingController(
        text: role?['display_name'] ?? role?['name'] ?? '');
    final codeController = TextEditingController(text: role?['code'] ?? '');
    final descController =
        TextEditingController(text: role?['description'] ?? '');
    String status = role?['status'] ?? 'Active';
    String roleType = role?['role_type'] ?? 'CUSTOM';
    String portalAccess = (role?['portal_access'] ?? 'ADMIN').toString();
    String defaultScope = (role?['default_scope'] ?? (ApiService.isPlatformMode ? 'PLATFORM' : 'INSTITUTE')).toString();
    bool inheritPermissions = role?['inherit_permissions'] ?? true;
    String? selectedParentId =
        role?['parent_role_id']?.toString() ?? parentRole?['id']?.toString();
    int selectedLevel = (role?['level'] as num?)?.toInt() ??
        (parentRole != null ? (((parentRole['level'] as num?)?.toInt() ?? 1) + 1) : 1);

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            final isBuiltIn =
                isEdit && !(role['is_custom'] ?? true) && (role['level'] == 1);
            final calculatedLevel = isBuiltIn ? 1 : selectedLevel.clamp(1, 10);

            final eligibleParents = _roles.where((r) {
              if ((r['status'] ?? 'Active').toString().toLowerCase() !=
                  'active') return false;
              if (isEdit && r['id'].toString() == role['id'].toString())
                return false;
              return true;
            }).toList();

            return Dialog(
              backgroundColor: _dialogBg,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              insetPadding: const ResponsiveInsetPadding(maxWidth: 680),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 650,
                  maxHeight: (MediaQuery.sizeOf(context).height -
                          MediaQuery.viewInsetsOf(context).bottom -
                          24)
                      .clamp(280.0, 740.0),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(
                            isEdit
                                ? Icons.edit_rounded
                                : Icons.add_moderator_rounded,
                            color: Theme.of(context).colorScheme.primary,
                            size: 20,
                          ),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                isEdit
                                    ? 'Edit Role: ${role['display_name'] ?? role['name']}'
                                    : 'Create New Role',
                                style: TextStyle(
                                  color: _textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'Outfit',
                                ),
                              ),
                              Text(
                                isEdit
                                    ? 'Update hierarchy position and role metadata'
                                    : 'Define new role hierarchy node and permissions',
                                style: TextStyle(
                                    color: _textSecondary, fontSize: 11),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close,
                              size: 18, color: _textSecondary),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    Divider(height: 24, color: _borderColor),

                    Flexible(
                      child: SingleChildScrollView(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Role Name & Code
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Role Display Name *',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      TextField(
                                        controller: nameController,
                                        enabled: !isBuiltIn,
                                        style: TextStyle(
                                            color: _textPrimary,
                                            fontSize: 12.5),
                                        decoration: InputDecoration(
                                          hintText: 'e.g. Assistant Teacher',
                                          hintStyle: TextStyle(
                                              color: _textMuted, fontSize: 12),
                                          filled: true,
                                          fillColor: _scaffoldBg,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 12, vertical: 12),
                                          border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              borderSide: BorderSide(
                                                  color: _borderColor)),
                                        ),
                                        onChanged: (val) {
                                          if (!isEdit &&
                                              codeController.text.isEmpty) {
                                            codeController.text =
                                                'ROLE_${val.trim().toUpperCase().replaceAll(' ', '_')}';
                                          }
                                        },
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Role Code (Unique Identifier) *',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      TextField(
                                        controller: codeController,
                                        enabled: !isBuiltIn,
                                        style: TextStyle(
                                            color: _textPrimary,
                                            fontSize: 12.5,
                                            fontFamily: 'monospace'),
                                        decoration: InputDecoration(
                                          hintText: 'e.g. ASST_TEACHER',
                                          hintStyle: TextStyle(
                                              color: _textMuted, fontSize: 12),
                                          filled: true,
                                          fillColor: _scaffoldBg,
                                          contentPadding:
                                              const EdgeInsets.symmetric(
                                                  horizontal: 12, vertical: 12),
                                          border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              borderSide: BorderSide(
                                                  color: _borderColor)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // Parent Role Selection
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Text('Parent Role (Reports To)',
                                        style: TextStyle(
                                            color: _textSecondary,
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.bold)),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 2),
                                      decoration: BoxDecoration(
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary
                                            .withValues(alpha: 0.15),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        'Derived Level: L$calculatedLevel',
                                        style: const TextStyle(
                                            color: Color(0xFF818CF8),
                                            fontSize: 10,
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: _scaffoldBg,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: _borderColor),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: AppSearchableDropdown<
                                        String?>.fromMenuItems(
                                      value: selectedParentId,
                                      isExpanded: true,
                                      dropdownColor: _dialogBg,
                                      style: TextStyle(
                                          color: _textPrimary, fontSize: 12.5),
                                      hint: Text('None (Root Level 1 Role)',
                                          style: TextStyle(
                                              color: _textMuted, fontSize: 12)),
                                      items: [
                                        const DropdownMenuItem<String?>(
                                          value: null,
                                          child: Text(
                                              'None (Top Root Role - Level 1)',
                                              style: TextStyle(
                                                  color: Color(0xFF818CF8),
                                                  fontWeight: FontWeight.bold)),
                                        ),
                                        ...eligibleParents.map((p) {
                                          final pName =
                                              (p['display_name'] ?? p['name'])
                                                  .toString();
                                          final pLevel = p['level'] ?? 1;
                                          return DropdownMenuItem<String?>(
                                            value: p['id'].toString(),
                                            child:
                                                Text('$pName (Level $pLevel)'),
                                          );
                                        }),
                                      ],
                                      onChanged: isBuiltIn
                                          ? null
                                          : (val) {
                                              setModalState(() {
                                                selectedParentId = val;
                                                if (val != null && val.isNotEmpty) {
                                                  final parent = _roles.firstWhere(
                                                    (r) => r['id'].toString() == val,
                                                    orElse: () => null,
                                                  );
                                                  if (parent != null) {
                                                    selectedLevel = (((parent['level'] as num?)?.toInt() ?? 1) + 1).clamp(1, 10);
                                                  }
                                                } else {
                                                  selectedLevel = 1;
                                                }
                                              });
                                            },
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text('Hierarchy Level',
                                    style: TextStyle(
                                        color: _textSecondary,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.bold)),
                                const SizedBox(height: 6),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                  decoration: BoxDecoration(
                                    color: _scaffoldBg,
                                    borderRadius: BorderRadius.circular(8),
                                    border: Border.all(color: _borderColor),
                                  ),
                                  child: DropdownButtonHideUnderline(
                                    child: AppSearchableDropdown<int>.fromMenuItems(
                                      value: calculatedLevel,
                                      isExpanded: true,
                                      dropdownColor: _dialogBg,
                                      style: TextStyle(color: _textPrimary, fontSize: 12.5),
                                      items: [
                                        for (var lvl = 1; lvl <= 6; lvl++)
                                          DropdownMenuItem<int>(
                                            value: lvl,
                                            child: Text('Level $lvl (L$lvl)'),
                                          ),
                                      ],
                                      onChanged: isBuiltIn
                                          ? null
                                          : (val) {
                                              if (val != null) {
                                                setModalState(() => selectedLevel = val);
                                              }
                                            },
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // Role Type & Status
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Role Type',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        decoration: BoxDecoration(
                                          color: _scaffoldBg,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border:
                                              Border.all(color: _borderColor),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            value: roleType,
                                            isExpanded: true,
                                            dropdownColor: _dialogBg,
                                            style: TextStyle(
                                                color: _textPrimary,
                                                fontSize: 12),
                                            items: const [
                                              DropdownMenuItem(
                                                  value: 'CUSTOM',
                                                  child: Text('Custom Role')),
                                              DropdownMenuItem(
                                                  value: 'SYSTEM',
                                                  child: Text('System Role')),
                                              DropdownMenuItem(
                                                  value: 'DEFAULT',
                                                  child: Text('Default Role')),
                                            ],
                                            onChanged: (val) {
                                              if (val != null) {
                                                setModalState(() {
                                                  roleType = val;
                                                });
                                              }
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Status',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        decoration: BoxDecoration(
                                          color: _scaffoldBg,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border:
                                              Border.all(color: _borderColor),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            value: status,
                                            isExpanded: true,
                                            dropdownColor: _dialogBg,
                                            style: TextStyle(
                                                color: _textPrimary,
                                                fontSize: 12),
                                            items: const [
                                              DropdownMenuItem(
                                                  value: 'Active',
                                                  child: Text('Active')),
                                              DropdownMenuItem(
                                                  value: 'Inactive',
                                                  child: Text('Inactive')),
                                            ],
                                            onChanged: (val) {
                                              if (val != null) {
                                                setModalState(() {
                                                  status = val;
                                                });
                                              }
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // Portal Access & Default Scope Row
                            Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Portal Access',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        decoration: BoxDecoration(
                                          color: _scaffoldBg,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border:
                                              Border.all(color: _borderColor),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            value: (ApiService.isPlatformMode
                                                    ? const ['ADMIN', 'ALL']
                                                    : const [
                                                        'ADMIN',
                                                        'ACADEMIC',
                                                        'DRIVER',
                                                        'ALL'
                                                      ])
                                                .contains(portalAccess)
                                                ? portalAccess
                                                : 'ADMIN',
                                            isExpanded: true,
                                            dropdownColor: _dialogBg,
                                            style: TextStyle(
                                                color: _textPrimary,
                                                fontSize: 12),
                                            items: ApiService.isPlatformMode
                                                ? const [
                                                    DropdownMenuItem(
                                                        value: 'ADMIN',
                                                        child: Text('Platform Admin')),
                                                    DropdownMenuItem(
                                                        value: 'ALL',
                                                        child: Text('All Platform Areas')),
                                                  ]
                                                : const [
                                                    DropdownMenuItem(
                                                        value: 'ADMIN',
                                                        child: Text('Admin Suite')),
                                                    DropdownMenuItem(
                                                        value: 'ACADEMIC',
                                                        child: Text('Academic Portal')),
                                                    DropdownMenuItem(
                                                        value: 'DRIVER',
                                                        child: Text('Driver Portal')),
                                                    DropdownMenuItem(
                                                        value: 'ALL',
                                                        child: Text('All Portals')),
                                                  ],
                                            onChanged: (val) {
                                              if (val != null)
                                                setModalState(
                                                    () => portalAccess = val);
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text('Default Data Scope',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.bold)),
                                      const SizedBox(height: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12),
                                        decoration: BoxDecoration(
                                          color: _scaffoldBg,
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          border:
                                              Border.all(color: _borderColor),
                                        ),
                                        child: DropdownButtonHideUnderline(
                                          child: AppSearchableDropdown<
                                              String>.fromMenuItems(
                                            value: (ApiService.isPlatformMode
                                                    ? const ['PLATFORM', 'OWN']
                                                    : const [
                                                        'ALL_INSTITUTES',
                                                        'INSTITUTE',
                                                        'DEPARTMENT',
                                                        'ASSIGNED',
                                                        'SELF'
                                                      ])
                                                .contains(defaultScope)
                                                ? defaultScope
                                                : (ApiService.isPlatformMode ? 'PLATFORM' : 'INSTITUTE'),
                                            isExpanded: true,
                                            dropdownColor: _dialogBg,
                                            style: TextStyle(
                                                color: _textPrimary,
                                                fontSize: 12),
                                            items: ApiService.isPlatformMode
                                                ? const [
                                                    DropdownMenuItem(
                                                        value: 'PLATFORM',
                                                        child: Text('Platform Wide')),
                                                    DropdownMenuItem(
                                                        value: 'OWN',
                                                        child: Text('Own Assigned Records')),
                                                  ]
                                                : [
                                                    const DropdownMenuItem(
                                                        value: 'INSTITUTE',
                                                        child:
                                                            Text('Institute Wide')),
                                                    const DropdownMenuItem(
                                                        value: 'DEPARTMENT',
                                                        child:
                                                            Text('Department Only')),
                                                    const DropdownMenuItem(
                                                        value: 'ASSIGNED',
                                                        child: Text(
                                                            'Assigned Classes/Depts')),
                                                    const DropdownMenuItem(
                                                        value: 'SELF',
                                                        child: Text(
                                                            'Self Records Only')),
                                                    if (ref.read(permissionProvider).hasCrossInstitutionAccess)
                                                      const DropdownMenuItem(
                                                          value: 'ALL_INSTITUTES',
                                                          child: Text(
                                                              'All Institutions')),
                                                  ],
                                            onChanged: (val) {
                                              if (val != null)
                                                setModalState(
                                                    () => defaultScope = val);
                                            },
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 14),

                            // Inherit Permissions Toggle
                            SwitchListTile(
                              value: inheritPermissions,
                              title: Text('Inherit Parent Permissions',
                                  style: TextStyle(
                                      color: _textPrimary,
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold)),
                              subtitle: Text(
                                  'Child role automatically gains all permissions granted to parent role',
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 10.5)),
                              activeTrackColor:
                                  Theme.of(context).colorScheme.primary,
                              activeThumbColor: Colors.white,
                              contentPadding: EdgeInsets.zero,
                              onChanged: (val) {
                                setModalState(() {
                                  inheritPermissions = val;
                                });
                              },
                            ),
                            const SizedBox(height: 10),

                            // Description
                            Text('Description',
                                style: TextStyle(
                                    color: _textSecondary,
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold)),
                            const SizedBox(height: 6),
                            TextField(
                              controller: descController,
                              maxLines: 3,
                              style: TextStyle(
                                  color: _textPrimary, fontSize: 12.5),
                              decoration: InputDecoration(
                                hintText:
                                    'Enter role details and responsibilities...',
                                hintStyle:
                                    TextStyle(color: _textMuted, fontSize: 12),
                                filled: true,
                                fillColor: _scaffoldBg,
                                contentPadding: const EdgeInsets.all(12),
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(8),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    Divider(height: 24, color: _borderColor),

                    // Actions
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        TextButton(
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text('Cancel',
                              style: TextStyle(color: _textSecondary)),
                        ),
                        const SizedBox(width: 12),
                        ElevatedButton(
                          onPressed: () async {
                            final rawName = nameController.text.trim();
                            final code =
                                codeController.text.trim().toUpperCase();
                            final desc = descController.text.trim();

                            if (rawName.isEmpty || code.isEmpty) {
                              _showErrorSnackBar(
                                  'Role name and code are required');
                              return;
                            }

                            final body = {
                              'name':
                                  rawName.toLowerCase().replaceAll(' ', '_'),
                              'display_name': rawName,
                              'code': code,
                              'description': desc,
                              'status': status,
                              'role_type': roleType,
                              'is_custom': roleType != 'SYSTEM',
                              'parent_role_id': selectedParentId,
                              'level': calculatedLevel,
                              'inherit_permissions': inheritPermissions,
                              'portal_access': portalAccess,
                              'default_scope': defaultScope,
                              if (!isEdit && _selectedSchoolFilter != 'all')
                                'school_id': _selectedSchoolFilter,
                            };

                            Navigator.of(context).pop();

                            try {
                              dynamic res;
                              if (isEdit) {
                                res = await ApiService().put(
                                    '/admin/schools/roles/${role['id']}', body);
                              } else {
                                res = await ApiService()
                                    .post('/admin/schools/roles', body);
                              }

                              if (res['success'] == true) {
                                _showSuccessSnackBar(isEdit
                                    ? 'Role updated successfully'
                                    : 'Role created successfully');
                                _fetchRoles();
                              } else {
                                _showErrorSnackBar(
                                    res['message'] ?? 'Operation failed');
                              }
                            } catch (e) {
                              _showErrorSnackBar('Error saving role: $e');
                            }
                          },
                          style: ElevatedButton.styleFrom(
                            backgroundColor:
                                Theme.of(context).colorScheme.primary,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 20, vertical: 12),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(8)),
                          ),
                          child: Text(isEdit ? 'Save Changes' : 'Create Role',
                              style:
                                  const TextStyle(fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                  ],
                ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // =========================================================================
  // VIEW USERS ASSIGNED MODAL
  // =========================================================================
  void _showUsersAssignedModal(Map<String, dynamic> role) {
    final roleId = role['id'].toString();
    final roleName = (role['display_name'] ?? role['name']).toString();
    String userQuery = "";
    int userPage = 1;

    showDialog(
      context: context,
      builder: (context) {
        return StatefulBuilder(
          builder: (context, setModalState) {
            return Dialog(
              backgroundColor: _dialogBg,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              insetPadding: const ResponsiveInsetPadding(maxWidth: 640),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: 600,
                  maxHeight: (MediaQuery.sizeOf(context).height -
                          MediaQuery.viewInsetsOf(context).bottom -
                          24)
                      .clamp(260.0, 540.0),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Icon(Icons.people_alt_rounded,
                              color: Theme.of(context).colorScheme.primary,
                              size: 20),
                        ),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'Users with Role: $roleName',
                                style: TextStyle(
                                    color: _textPrimary,
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    fontFamily: 'Outfit'),
                              ),
                              Text(
                                  'Active users and personnel assigned to this position',
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 11)),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: Icon(Icons.close,
                              size: 18, color: _textSecondary),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                    Divider(height: 24, color: _borderColor),

                    // Search input
                    SizedBox(
                      height: 36,
                      child: TextField(
                        textAlignVertical: TextAlignVertical.center,
                        style: TextStyle(color: _textPrimary, fontSize: 12),
                        onChanged: (val) {
                          setModalState(() {
                            userQuery = val;
                            userPage = 1;
                          });
                        },
                        decoration: InputDecoration(
                          hintText:
                              'Search assigned users by name, email or ID...',
                          hintStyle:
                              TextStyle(color: _textSecondary, fontSize: 11.5),
                          prefixIcon: Icon(Icons.search_rounded,
                              size: 16, color: _textSecondary),
                          filled: true,
                          fillColor: _scaffoldBg,
                          isDense: true,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _borderColor),
                          ),
                          enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _borderColor),
                          ),
                          focusedBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(
                                color: Theme.of(context).colorScheme.primary,
                                width: 1.5),
                          ),
                          contentPadding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 8),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Async Users List
                    Expanded(
                      child: FutureBuilder<Map<String, dynamic>>(
                        future: ApiService().get(
                          '/admin/schools/roles/$roleId/users?q=$userQuery&page=$userPage&limit=10',
                          useCache: false,
                        ),
                        builder: (context, snapshot) {
                          if (snapshot.connectionState ==
                              ConnectionState.waiting) {
                            return Center(
                                child: CircularProgressIndicator(
                                    color:
                                        Theme.of(context).colorScheme.primary));
                          }
                          if (snapshot.hasError ||
                              snapshot.data?['success'] != true) {
                            return Center(
                                child: Text(
                                    'Failed to load users: ${snapshot.error ?? snapshot.data?['message']}',
                                    style: TextStyle(color: _textSecondary)));
                          }

                          final users =
                              (snapshot.data!['data'] as List<dynamic>?) ?? [];

                          if (users.isEmpty) {
                            return Center(
                              child: Column(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Icon(Icons.person_search_rounded,
                                      size: 36, color: _textMuted),
                                  const SizedBox(height: 8),
                                  Text('No assigned users found for this role.',
                                      style: TextStyle(
                                          color: _textSecondary,
                                          fontSize: 12.5)),
                                ],
                              ),
                            );
                          }

                          return ListView.builder(
                            itemCount: users.length,
                            itemBuilder: (context, idx) {
                              final u = users[idx];
                              final uName =
                                  (u['full_name'] ?? 'User').toString();
                              final uEmail =
                                  (u['email'] ?? 'No email').toString();
                              final uStatus =
                                  (u['status'] ?? 'Active').toString();
                              final uId = (u['employee_id'] ??
                                      u['admission_number'] ??
                                      'ID: —')
                                  .toString();

                              return Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 12, vertical: 10),
                                decoration: BoxDecoration(
                                  color: _scaffoldBg,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _borderColor),
                                ),
                                child: Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 16,
                                      backgroundColor: Theme.of(context)
                                          .colorScheme
                                          .primary
                                          .withValues(alpha: 0.2),
                                      child: Text(
                                        uName.isNotEmpty
                                            ? uName[0].toUpperCase()
                                            : 'U',
                                        style: const TextStyle(
                                            color: Color(0xFF818CF8),
                                            fontSize: 12,
                                            fontWeight: FontWeight.bold),
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(uName,
                                              style: TextStyle(
                                                  color: _textPrimary,
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.bold)),
                                          Text(uEmail,
                                              style: TextStyle(
                                                  color: _textSecondary,
                                                  fontSize: 11)),
                                        ],
                                      ),
                                    ),
                                    Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.end,
                                      children: [
                                        Text(uId,
                                            style: TextStyle(
                                                color: _textMuted,
                                                fontSize: 10.5,
                                                fontFamily: 'monospace')),
                                        const SizedBox(height: 2),
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 5, vertical: 1.5),
                                          decoration: BoxDecoration(
                                            color: (uStatus == 'Active'
                                                    ? const Color(0xFF10B981)
                                                    : const Color(0xFFEF4444))
                                                .withValues(alpha: 0.1),
                                            borderRadius:
                                                BorderRadius.circular(4),
                                          ),
                                          child: Text(
                                            uStatus.toUpperCase(),
                                            style: TextStyle(
                                              color: uStatus == 'Active'
                                                  ? const Color(0xFF10B981)
                                                  : const Color(0xFFEF4444),
                                              fontSize: 8.5,
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ],
                ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  // =========================================================================
  // ROLE AUDIT LOGS MODAL
  // =========================================================================
  void _showAuditLogsModal(Map<String, dynamic> role) {
    final roleId = role['id'].toString();
    final roleName = (role['display_name'] ?? role['name']).toString();

    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          backgroundColor: _dialogBg,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding: const ResponsiveInsetPadding(maxWidth: 640),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 600,
              maxHeight: (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      24)
                  .clamp(260.0, 520.0),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(Icons.history_rounded,
                          color: Theme.of(context).colorScheme.primary,
                          size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('Audit Trail: $roleName',
                              style: TextStyle(
                                  color: _textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  fontFamily: 'Outfit')),
                          Text(
                              'Immutable log of changes, permission updates and assignment events',
                              style: TextStyle(
                                  color: _textSecondary, fontSize: 11)),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: Icon(Icons.close, size: 18, color: _textSecondary),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                Divider(height: 24, color: _borderColor),
                Expanded(
                  child: FutureBuilder<Map<String, dynamic>>(
                    future: ApiService().get(
                        '/admin/schools/roles/$roleId/audit-logs',
                        useCache: false),
                    builder: (context, snapshot) {
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return Center(
                            child: CircularProgressIndicator(
                                color: Theme.of(context).colorScheme.primary));
                      }
                      if (snapshot.hasError ||
                          snapshot.data?['success'] != true) {
                        return Center(
                            child: Text(
                                'Failed to load audit logs: ${snapshot.error ?? snapshot.data?['message']}',
                                style: TextStyle(color: _textSecondary)));
                      }

                      final logs =
                          (snapshot.data!['data'] as List<dynamic>?) ?? [];
                      if (logs.isEmpty) {
                        return Center(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Icon(Icons.receipt_long_outlined,
                                  size: 36, color: _textMuted),
                              const SizedBox(height: 8),
                              Text(
                                  'No audit entries recorded for this role yet.',
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 12.5)),
                            ],
                          ),
                        );
                      }

                      return ListView.builder(
                        itemCount: logs.length,
                        itemBuilder: (context, idx) {
                          final l = logs[idx];
                          final action = (l['action'] ?? 'MODIFIED').toString();
                          final details =
                              (l['details'] ?? 'Configuration updated')
                                  .toString();
                          final createdStr = l['created_at'] != null
                              ? DateFormat('MMM dd, yyyy hh:mm a').format(
                                  DateTime.parse(l['created_at'].toString()))
                              : 'Recent';

                          return Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _scaffoldBg,
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: _borderColor),
                            ),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context)
                                        .colorScheme
                                        .primary
                                        .withValues(alpha: 0.15),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(action,
                                      style: const TextStyle(
                                          color: Color(0xFF818CF8),
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold)),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(details,
                                          style: TextStyle(
                                              color: _textPrimary,
                                              fontSize: 12)),
                                      const SizedBox(height: 2),
                                      Text(createdStr,
                                          style: TextStyle(
                                              color: _textMuted, fontSize: 10)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
            ),
          ),
        );
      },
    );
  }

  // =========================================================================
  // HOW ROLE HIERARCHY WORKS MODAL
  // =========================================================================
  void _showHowHierarchyWorksDialog() {
    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          backgroundColor: _dialogBg,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          insetPadding: const ResponsiveInsetPadding(maxWidth: 620),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 580),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Icon(Icons.help_outline_rounded,
                            color: Theme.of(context).colorScheme.primary,
                            size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Text(
                          'How Role Hierarchy Works in EduSHAMIIT ERP',
                          style: TextStyle(
                              color: _textPrimary,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                              fontFamily: 'Outfit'),
                        ),
                      ),
                      IconButton(
                        icon: Icon(Icons.close, size: 18, color: _textSecondary),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                    ],
                  ),
                  Divider(height: 24, color: _borderColor),
                  _buildHowItWorksItem(
                    '1. Tree Hierarchy & Depth Levels',
                    'Roles exist in a directed tree structure. Level 1 represents root management (e.g. Super Admin), Level 2 covers institutional heads, Level 3 operational roles, and Level 4 specialized functions.',
                  ),
                  const SizedBox(height: 12),
                  _buildHowItWorksItem(
                    '2. Automatic Permission Inheritance',
                    'Child roles automatically inherit all functional permissions granted to their ancestor roles. Direct grants supplement inherited privileges.',
                  ),
                  const SizedBox(height: 12),
                  _buildHowItWorksItem(
                    '3. Graph Integrity & Cycle Prevention',
                    'The hierarchy engine prevents circular references (e.g. A -> B -> A) and self-parenting to guarantee reliable authorization trees.',
                  ),
                  const SizedBox(height: 12),
                  _buildHowItWorksItem(
                    '4. Cascading Level Recalculation',
                    'When a parent role is moved or re-anchored, all subordinate children and grandchildren have their hierarchy depth levels automatically updated.',
                  ),
                  const SizedBox(height: 20),
                  Align(
                    alignment: Alignment.centerRight,
                    child: ElevatedButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                      ),
                      child: const Text('Got It'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildHowItWorksItem(String title, String desc) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title,
            style: TextStyle(
                color: _textPrimary,
                fontSize: 12.5,
                fontWeight: FontWeight.bold)),
        const SizedBox(height: 4),
        Text(desc,
            style:
                TextStyle(color: _textSecondary, fontSize: 11.5, height: 1.4)),
      ],
    );
  }

  // =========================================================================
  // ROW ACTIONS HANDLER
  // =========================================================================
  void _handleRoleRowAction(String action, Map<String, dynamic> role) {
    final id = role['id'].toString();
    final name = (role['display_name'] ?? role['name']).toString();
    final status = (role['status'] ?? 'Active').toString();

    if (action == 'view_users') {
      _showUsersAssignedModal(role);
    } else if (action == 'manage_perms') {
      setState(() {
        _selectedRole = role;
        _loadRolePermissions();
      });
      _switchTab(2);
    } else if (action == 'clone_role') {
      showCloneRoleDialog(
        context: context,
        sourceRole: role,
        selectedSchoolId: _selectedSchoolFilter,
        onCloned: _fetchRoles,
      );
    } else if (action == 'simulate') {
      showSimulateRoleDialog(
        context: context,
        role: role,
        schoolId: _selectedSchoolFilter,
      );
    } else if (action == 'versions') {
      showRoleVersionsDialog(
        context: context,
        role: role,
        onRolledBack: _fetchRoles,
      );
    } else if (action == 'add_child') {
      _openRoleFormModal(parentRole: role);
    } else if (action == 'audit_logs') {
      _showAuditLogsModal(role);
    } else if (action == 'toggle_status') {
      final newStatus = status == 'Active' ? 'Inactive' : 'Active';
      ApiService()
          .put('/admin/schools/roles/$id', {'status': newStatus}).then((res) {
        if (res['success'] == true) {
          _showSuccessSnackBar('Role "$name" status set to $newStatus');
          _fetchRoles();
        } else {
          _showErrorSnackBar(res['message'] ?? 'Failed to update status');
        }
      });
    } else if (action == 'delete') {
      final userCount = role['user_count'] ?? 0;
      final childCount = role['child_roles_count'] ?? 0;

      if (userCount > 0 || childCount > 0) {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            backgroundColor: _dialogBg,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Deletion Restricted',
                style: TextStyle(
                    color: _textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.bold)),
            content: Text(
              'Cannot delete "$name" because it has $userCount active users and $childCount dependent child roles. Reassign users and children first.',
              style: TextStyle(color: _textSecondary, fontSize: 12.5),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Acknowledge')),
            ],
          ),
        );
      } else {
        showDialog(
          context: context,
          builder: (context) => AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            backgroundColor: _dialogBg,
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            title: Text('Delete Role?',
                style: TextStyle(
                    color: _textPrimary,
                    fontSize: 15,
                    fontWeight: FontWeight.bold)),
            content: Text(
                'Are you sure you want to permanently delete custom role "$name"?',
                style: TextStyle(color: _textSecondary, fontSize: 12.5)),
            actions: [
              TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('Cancel')),
              ElevatedButton(
                onPressed: () async {
                  Navigator.of(context).pop();
                  final res =
                      await ApiService().delete('/admin/schools/roles/$id');
                  if (res['success'] == true) {
                    _showSuccessSnackBar('Role deleted successfully');
                    _fetchRoles();
                  } else {
                    _showErrorSnackBar(
                        res['message'] ?? 'Failed to delete role');
                  }
                },
                style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFFEF4444)),
                child: const Text('Delete',
                    style: TextStyle(
                        color: Colors.white, fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        );
      }
    }
  }

  // =========================================================================
  // EXPORT ROLE HIERARCHY & MATRIX TO PDF
  // =========================================================================
  Future<void> _exportHierarchyPdf() async {
    try {
      _showSuccessSnackBar('Generating official Role Hierarchy PDF report...');
      final prefs = await SharedPreferences.getInstance();
      final token = ApiService.isPlatformMode
          ? (prefs.getString('platform_auth_token') ??
              prefs.getString('auth_token'))
          : prefs.getString('auth_token');
      final uri = Uri.parse(
          '${AppConfig.apiBaseUrl}${ApiService.rewriteEndpoint('/admin/schools/roles/hierarchy/pdf')}');

      final res = await http.get(
        uri,
        headers: {
          if (token != null) 'Authorization': 'Bearer $token',
        },
      );

      if (res.statusCode == 200 && res.bodyBytes.isNotEmpty) {
        final fileName =
            'EduSHAMIIT_Role_Hierarchy_${DateFormat('yyyyMMdd_HHmmss').format(DateTime.now())}.pdf';
        downloadBytes(res.bodyBytes, fileName, mimeType: 'application/pdf');

        _showSuccessSnackBar('Downloaded "$fileName" successfully!');
      } else {
        _showErrorSnackBar(
            'Failed to generate PDF. Server returned ${res.statusCode}');
      }
    } catch (e) {
      _showErrorSnackBar('Error downloading PDF: $e');
    }
  }
}

// =========================================================================
// CUSTOM PAINTER FOR TREE CONNECTOR BRANCHES
// =========================================================================
class BranchJunctionPainter extends CustomPainter {
  final bool isFirst;
  final bool isLast;
  final Color color;

  BranchJunctionPainter({
    required this.isFirst,
    required this.isLast,
    required this.color,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1.5
      ..style = PaintingStyle.stroke;

    final midX = size.width / 2;
    const topY = 0.0;
    final bottomY = size.height;

    // Horizontal line connecting with adjacent sibling padding
    if (isFirst) {
      canvas.drawLine(
          Offset(midX, topY), Offset(size.width + 8.0, topY), paint);
    } else if (isLast) {
      canvas.drawLine(const Offset(-8.0, topY), Offset(midX, topY), paint);
    } else {
      canvas.drawLine(
          const Offset(-8.0, topY), Offset(size.width + 8.0, topY), paint);
    }

    // Vertical drop stem into child card
    canvas.drawLine(Offset(midX, topY), Offset(midX, bottomY), paint);
  }

  @override
  bool shouldRepaint(covariant BranchJunctionPainter oldDelegate) {
    return oldDelegate.isFirst != isFirst ||
        oldDelegate.isLast != isLast ||
        oldDelegate.color != color;
  }
}
