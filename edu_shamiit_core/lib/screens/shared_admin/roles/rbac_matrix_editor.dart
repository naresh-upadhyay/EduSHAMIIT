import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Full 5-Dimension Interactive RBAC Matrix Editor:
/// Portal -> Pillar -> Module -> Screen -> Tab / Feature / CRUD + Data Scope
class RbacMatrixEditor extends ConsumerStatefulWidget {
  final Map<String, dynamic> role;
  final String? selectedInstituteId;
  final List<Map<String, dynamic>> availableRoles;
  final ValueChanged<Map<String, dynamic>>? onRoleSelected;
  final ValueChanged<String>? onRoleResolved;
  final VoidCallback onSavedOrPublished;
  final VoidCallback onBack;
  final VoidCallback onCloneRequested;
  final VoidCallback onSimulateRequested;
  final VoidCallback onVersionsRequested;

  const RbacMatrixEditor({
    super.key,
    required this.role,
    this.selectedInstituteId,
    this.availableRoles = const [],
    this.onRoleSelected,
    this.onRoleResolved,
    required this.onSavedOrPublished,
    required this.onBack,
    required this.onCloneRequested,
    required this.onSimulateRequested,
    required this.onVersionsRequested,
  });

  @override
  ConsumerState<RbacMatrixEditor> createState() => _RbacMatrixEditorState();
}

class _RbacMatrixEditorState extends ConsumerState<RbacMatrixEditor> {
  static const List<String> _scopeOptions = [
    'ALL_INSTITUTES',
    'INSTITUTE',
    'DEPARTMENT',
    'ASSIGNED',
    'SELF',
  ];

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _scaffoldBg =>
      _isDark ? const Color(0xFF070913) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF0E1326) : Colors.white;
  Color get _surfaceAlt =>
      _isDark ? const Color(0xFF131B33) : const Color(0xFFF1F5F9);
  Color get _borderColor =>
      _isDark ? const Color(0xFF1E2846) : Colors.black.withValues(alpha: 0.08);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);
  Color get _textMuted =>
      _isDark ? const Color(0xFF64748B) : const Color(0xFF94A3B8);

  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;
  String? _resolvedRoleIdOverride;

  List<Map<String, dynamic>> _matrixItems = [];
  int _pendingDraftCount = 0;

  // Local edits: permission_key -> {'effect': allow|deny|inherit, 'scope_level': ...}
  final Map<String, Map<String, String>> _localEdits = {};

  String _portalFilter = 'ALL'; // ALL, ADMIN, ACADEMIC, DRIVER
  String _searchQuery = '';
  String? _selectedModuleId;
  final Set<String> _expandedScreens = {};

  String get _currentRoleId =>
      _resolvedRoleIdOverride ?? widget.role['id'].toString();

  @override
  void initState() {
    super.initState();
    _loadMatrix();
  }

  @override
  void didUpdateWidget(covariant RbacMatrixEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.role['id']?.toString() != widget.role['id']?.toString()) {
      _resolvedRoleIdOverride = null;
      _localEdits.clear();
      _selectedModuleId = null;
      _expandedScreens.clear();
      _loadMatrix();
    }
  }

  Future<void> _loadMatrix() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final roleId = _currentRoleId;
      final res = await ApiService()
          .get('/admin/institutes/roles/$roleId/matrix', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final data = Map<String, dynamic>.from(res['data']);
        final rawMatrix = data['matrix'] as List<dynamic>? ?? [];
        final items =
            rawMatrix.map((e) => Map<String, dynamic>.from(e as Map)).toList();

        String? firstMod;
        if (items.isNotEmpty) {
          firstMod = items.first['module_id']?.toString();
        }
        if (!mounted) return;
        setState(() {
          _matrixItems = items;
          _pendingDraftCount =
              int.tryParse((data['pending_changes_count'] ?? 0).toString()) ??
                  0;
          _selectedModuleId ??= firstMod;
          // Auto-expand first screen of selected module for immediate clarity
          final firstScreen = items.firstWhere(
            (i) =>
                i['module_id']?.toString() == _selectedModuleId &&
                i['resource_type'] == 'SCREEN',
            orElse: () => {},
          );
          if (firstScreen['screen_key'] != null) {
            _expandedScreens
                .add('${firstScreen['module_id']}:${firstScreen['screen_key']}');
          }
          _isLoading = false;
        });
      } else {
        setState(() {
          _error = res['message']?.toString() ?? 'Failed to load matrix';
          _isLoading = false;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = 'Error loading matrix: $e';
        _isLoading = false;
      });
    }
  }

  bool get _isRootRole =>
      widget.role['is_system_root'] == true ||
      (widget.role['name'] ?? '').toString().toLowerCase() == 'super_admin' ||
      (widget.role['code'] ?? '').toString().toUpperCase() == 'PLATFORM_OWNER';

  bool get _isSharedTemplate {
    if (_isRootRole) return false;
    final rbac = UnifiedRbacAccessor.read(ref);
    if (ApiService.isPlatformMode) {
      return widget.role['partner_id'] == null &&
          widget.role['institute_id'] == null &&
          !rbac.platform.isRootPlatformOwner;
    }
    return widget.role['institute_id'] == null &&
        !rbac.admin.hasCrossInstitutionAccess;
  }

  bool get _canEditMatrix {
    final rbac = UnifiedRbacAccessor.read(ref);
    if (rbac.isSystemRoot) return true;
    return ApiService.isPlatformMode
        ? rbac.platform.hasAnyPermission(const [
            'platform.roles.screen.main.update',
            'platform.roles.manage',
          ])
        : rbac.admin.hasPermission('roles_permissions.screen.main.update');
  }

  bool get _canPublishMatrix {
    final rbac = UnifiedRbacAccessor.read(ref);
    if (rbac.isSystemRoot) return true;
    return ApiService.isPlatformMode
        ? rbac.platform.hasAnyPermission(const [
            'platform.roles.feature.publish',
            'platform.roles.screen.main.update',
            'platform.roles.manage',
          ])
        : rbac.admin.hasAnyPermission(const [
            'roles_permissions.feature.publish',
            'roles_permissions.screen.main.update',
          ]);
  }

  bool get _isReadOnly => _isRootRole || !_canEditMatrix;

  String _effectiveEffect(Map<String, dynamic> item) {
    final key = item['permission_key'].toString();
    if (_localEdits.containsKey(key)) {
      return _localEdits[key]!['effect'] ?? 'inherit';
    }
    return (item['draft_effect'] ??
            item['published_effect'] ??
            item['inherited_effect'] ??
            'inherit')
        .toString()
        .toLowerCase();
  }

  String _directEffect(Map<String, dynamic> item) {
    final key = item['permission_key'].toString();
    if (_localEdits.containsKey(key)) {
      return _localEdits[key]!['effect'] ?? 'inherit';
    }
    final drf = item['draft_effect']?.toString();
    if (drf != null && drf.isNotEmpty) return drf.toLowerCase();
    final pub = item['published_effect']?.toString();
    if (pub != null && pub.isNotEmpty) return pub.toLowerCase();
    return 'inherit';
  }

  String _directScope(Map<String, dynamic> item) {
    final key = item['permission_key'].toString();
    if (_localEdits.containsKey(key)) {
      return _localEdits[key]!['scope_level'] ?? 'INSTITUTE';
    }
    return (item['draft_scope'] ??
            item['published_scope'] ??
            item['effective_scope'] ??
            widget.role['default_scope'] ??
            'INSTITUTE')
        .toString();
  }

  void _setEntry(Map<String, dynamic> item, String effect, {String? scope}) {
    if (_isReadOnly) return;
    final key = item['permission_key'].toString();
    final effScope = scope ?? _directScope(item);
    setState(() {
      _localEdits[key] = {
        'effect': effect,
        'scope_level': effScope,
      };
    });
  }

  void _applyModulePreset(String modId, String preset) {
    if (_isReadOnly) return;
    final modItems =
        _matrixItems.where((i) => i['module_id']?.toString() == modId).toList();
    setState(() {
      for (final item in modItems) {
        final key = item['permission_key'].toString();
        final rType = (item['resource_type'] ?? '').toString();
        final action = (item['action'] ?? '').toString();
        if (preset == 'full') {
          _localEdits[key] = {'effect': 'allow', 'scope_level': 'INSTITUTE'};
        } else if (preset == 'readonly') {
          final isRead = rType == 'MODULE' ||
              rType == 'SCREEN' ||
              rType == 'TAB' ||
              action == 'view' ||
              action == 'read';
          _localEdits[key] = {
            'effect': isRead ? 'allow' : 'inherit',
            'scope_level': 'INSTITUTE',
          };
        } else if (preset == 'department') {
          final allowIt = action != 'delete';
          _localEdits[key] = {
            'effect': allowIt ? 'allow' : 'deny',
            'scope_level': 'DEPARTMENT',
          };
        } else if (preset == 'clear') {
          _localEdits[key] = {'effect': 'inherit', 'scope_level': 'INSTITUTE'};
        }
      }
    });
  }

  Future<bool> _saveDraft({bool silentSuccess = false}) async {
    if (_isReadOnly) return false;
    setState(() => _isSaving = true);
    try {
      // Build full desired entries (preserving unaffected existing direct entries or changed ones)
      final entries = <Map<String, dynamic>>[];
      for (final item in _matrixItems) {
        final key = item['permission_key'].toString();
        final eff = _directEffect(item);
        if (_localEdits.containsKey(key) ||
            item['draft_effect'] != null ||
            item['published_effect'] != null) {
          entries.add({
            'permission_key': key,
            'effect': eff,
            'scope_level': _directScope(item),
          });
        }
      }

      final roleId = _currentRoleId;
      final res = await ApiService().put(
        '/admin/institutes/roles/$roleId/matrix',
        {'entries': entries},
      );
      if (res['success'] == true) {
        final resolvedId = res['data'] is Map
            ? res['data']['resolved_role_id']?.toString()
            : null;
        if (resolvedId != null && resolvedId.isNotEmpty) {
          _resolvedRoleIdOverride = resolvedId;
          widget.onRoleResolved?.call(resolvedId);
        }
        _localEdits.clear();
        if (!silentSuccess && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Draft matrix saved successfully'),
              backgroundColor: Color(0xFF10B981),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        await _loadMatrix();
        widget.onSavedOrPublished();
        return true;
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(res['detail']?.toString() ??
                  res['message']?.toString() ??
                  'Failed to save draft'),
              backgroundColor: const Color(0xFFEF4444),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Error saving draft: $e'),
            backgroundColor: const Color(0xFFEF4444),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
    return false;
  }

  Future<void> _publishWithNote() async {
    if (_isReadOnly) return;
    final noteCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        backgroundColor: _cardBg,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text(
          'Publish Permission Matrix',
          style: TextStyle(
              color: _textPrimary, fontSize: 15, fontWeight: FontWeight.bold),
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
            Text(
              'Publishing will make all configured screen, tab, feature, CRUD, and scope rules live immediately for "${widget.role['display_name'] ?? widget.role['name']}" and create a version snapshot for rollback.',
              style: TextStyle(color: _textSecondary, fontSize: 12),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              style: TextStyle(color: _textPrimary, fontSize: 12.5),
              decoration: InputDecoration(
                labelText: 'Release / Audit Note (optional)',
                labelStyle: TextStyle(color: _textSecondary, fontSize: 12),
                filled: true,
                fillColor: _scaffoldBg,
                border:
                    OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
              ),
            ),
          ],
        ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.white),
            child: const Text('Publish Live',
                style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;

    if (_localEdits.isNotEmpty) {
      final ok = await _saveDraft(silentSuccess: true);
      if (!ok) return;
    }

    setState(() => _isSaving = true);
    try {
      final roleId = _currentRoleId;
      final res = await ApiService().post(
        '/admin/institutes/roles/$roleId/publish',
        {'note': noteCtrl.text.trim().isEmpty ? 'Matrix update' : noteCtrl.text.trim()},
      );
      if (res['success'] == true) {
        final resolvedId = res['publish_meta'] is Map
            ? res['publish_meta']['resolved_role_id']?.toString()
            : (res['data'] is Map
                ? (res['data']['resolved_role_id'] ?? res['data']['id'])?.toString()
                : null);
        if (resolvedId != null && resolvedId.isNotEmpty) {
          _resolvedRoleIdOverride = resolvedId;
          widget.onRoleResolved?.call(resolvedId);
        }
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Permissions published live & snapshot saved!'),
              backgroundColor: Color(0xFF10B981),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        // Refresh caller's own runtime permissions in case this role affects them
        ref.read(permissionProvider.notifier).fetchPermissions(silent: true);
        await _loadMatrix();
        widget.onSavedOrPublished();
      } else {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content:
                  Text(res['detail']?.toString() ?? 'Failed to publish role'),
              backgroundColor: const Color(0xFFEF4444),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Error publishing: $e'),
              backgroundColor: const Color(0xFFEF4444)),
        );
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _discardDraft() async {
    if (_isReadOnly) return;
    setState(() => _isSaving = true);
    try {
      final roleId = _currentRoleId;
      final res = await ApiService()
          .post('/admin/institutes/roles/$roleId/discard-draft', {});
      if (res['success'] == true) {
        final resolvedId = res['data'] is Map
            ? res['data']['resolved_role_id']?.toString()
            : null;
        if (resolvedId != null && resolvedId.isNotEmpty) {
          _resolvedRoleIdOverride = resolvedId;
          widget.onRoleResolved?.call(resolvedId);
        }
        _localEdits.clear();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Unpublished draft reverted to live state.'),
              behavior: SnackBarBehavior.floating,
            ),
          );
        }
        await _loadMatrix();
        widget.onSavedOrPublished();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Error discarding draft: $e')));
      }
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isMobile = Responsive.isMobile(context);
    final roleName =
        (widget.role['display_name'] ?? widget.role['name']).toString();
    final roleCode = (widget.role['code'] ?? '').toString();

    // Group items by module preserving display_order
    final Map<String, Map<String, dynamic>> modulesMeta = {};
    final Map<String, List<Map<String, dynamic>>> itemsByModule = {};
    final q = _searchQuery.trim().toLowerCase();

    for (final item in _matrixItems) {
      final portal = (item['portal'] ?? 'ADMIN').toString().toUpperCase();
      if (_portalFilter != 'ALL' && portal != _portalFilter && portal != 'SHARED') {
        continue;
      }
      final modId = (item['module_id'] ?? 'general').toString();
      modulesMeta.putIfAbsent(modId, () => {
            'id': modId,
            'name': item['module_name'] ?? modId,
            'portal': portal,
            'pillar': item['pillar'] ?? 'GENERAL',
          });
      itemsByModule.putIfAbsent(modId, () => []).add(item);
    }

    final filteredModuleIds = modulesMeta.keys.where((modId) {
      if (q.isEmpty) return true;
      final mName = modulesMeta[modId]!['name'].toString().toLowerCase();
      if (mName.contains(q) || modId.toLowerCase().contains(q)) return true;
      return (itemsByModule[modId] ?? []).any((it) =>
          (it['label'] ?? '').toString().toLowerCase().contains(q) ||
          (it['permission_key'] ?? '').toString().toLowerCase().contains(q) ||
          (it['route_pattern'] ?? '').toString().toLowerCase().contains(q));
    }).toList();

    if (_selectedModuleId == null || !filteredModuleIds.contains(_selectedModuleId)) {
      if (filteredModuleIds.isNotEmpty) {
        _selectedModuleId = filteredModuleIds.first;
      }
    }

    final totalAllowed = _matrixItems
        .where((it) => _effectiveEffect(it) == 'allow')
        .length;

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Full-width Top Role Banner aligned flush left-to-right
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
                border: Border(bottom: BorderSide(color: _borderColor)),
              ),
              child: isMobile
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(Icons.security_rounded,
                                  size: 16, color: Color(0xFF818CF8)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                '$roleName ($roleCode)',
                                style: GoogleFonts.outfit(
                                    color: _textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            OutlinedButton.icon(
                              onPressed: widget.onSimulateRequested,
                              icon: const Icon(Icons.visibility_outlined, size: 14),
                              label: const Text('Simulate', style: TextStyle(fontSize: 11)),
                            ),
                            OutlinedButton.icon(
                              onPressed: widget.onVersionsRequested,
                              icon: const Icon(Icons.history_rounded, size: 14),
                              label: const Text('Versions', style: TextStyle(fontSize: 11)),
                            ),
                            OutlinedButton.icon(
                              onPressed: widget.onBack,
                              icon: const Icon(Icons.arrow_back, size: 13),
                              label: const Text('Back', style: TextStyle(fontSize: 11)),
                            ),
                          ],
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Container(
                                padding: const EdgeInsets.all(7),
                                decoration: BoxDecoration(
                                  color: Theme.of(context)
                                      .colorScheme
                                      .primary
                                      .withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: const Icon(Icons.security_rounded,
                                    size: 16, color: Color(0xFF818CF8)),
                              ),
                              Text('5-Dimension Access Matrix:',
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 12)),
                              if (widget.availableRoles.isNotEmpty &&
                                  widget.onRoleSelected != null)
                                SizedBox(
                                  width: 240,
                                  height: 32,
                                  child: AppSearchableDropdown<String>(
                                    value: widget.availableRoles.any((r) =>
                                            r['id']?.toString() ==
                                            widget.role['id']?.toString())
                                        ? widget.role['id'].toString()
                                        : null,
                                    items: widget.availableRoles
                                        .map((r) => r['id'].toString())
                                        .toList(),
                                    compact: true,
                                    isDense: true,
                                    itemLabel: (id) {
                                      final match = widget.availableRoles
                                          .firstWhere(
                                              (r) => r['id']?.toString() == id,
                                              orElse: () => <String, dynamic>{});
                                      final dn = (match['display_name'] ??
                                              match['name'] ??
                                              id)
                                          .toString();
                                      final cd = (match['code'] ?? '').toString();
                                      return cd.isEmpty ? dn : '$dn ($cd)';
                                    },
                                    onChanged: (val) {
                                      if (val == null) return;
                                      final match = widget.availableRoles
                                          .firstWhere(
                                              (r) => r['id']?.toString() == val,
                                              orElse: () => <String, dynamic>{});
                                      if (match.isNotEmpty) {
                                        widget.onRoleSelected!(match);
                                      }
                                    },
                                  ),
                                )
                              else
                                Text(
                                  '$roleName ($roleCode)',
                                  style: GoogleFonts.outfit(
                                    color: _textPrimary,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 9, vertical: 3.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF10B981)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '$totalAllowed / ${_matrixItems.length} Enabled',
                                  style: const TextStyle(
                                      color: Color(0xFF10B981),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.bold),
                                ),
                              ),
                              if (_pendingDraftCount > 0 ||
                                  _localEdits.isNotEmpty)
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 9, vertical: 3.5),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF59E0B)
                                        .withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '${_pendingDraftCount + _localEdits.length} Draft Changes',
                                    style: const TextStyle(
                                        color: Color(0xFFF59E0B),
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.bold),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        OutlinedButton.icon(
                          onPressed: widget.onSimulateRequested,
                          icon: const Icon(Icons.visibility_outlined, size: 14),
                          label: const Text('Simulate',
                              style: TextStyle(fontSize: 11.5)),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: widget.onVersionsRequested,
                          icon: const Icon(Icons.history_rounded, size: 14),
                          label: const Text('Versions',
                              style: TextStyle(fontSize: 11.5)),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton.icon(
                          onPressed: widget.onBack,
                          icon: const Icon(Icons.arrow_back, size: 13),
                          label: const Text('Back',
                              style: TextStyle(fontSize: 11.5)),
                        ),
                      ],
                    ),
            ),

            // Protection / Mode Info Banners
            if (_isRootRole)
              _buildBanner(
                color: Theme.of(context).colorScheme.primary,
                icon: Icons.verified_user_rounded,
                text:
                    'System Root retains unconditional wildcard access across every portal, screen, tab, feature, and CRUD action.',
              )
            else if (!_canEditMatrix)
              _buildBanner(
                color: const Color(0xFFF59E0B),
                icon: Icons.visibility_outlined,
                text:
                    'Read-Only View: Your role can inspect this permission matrix, but saving or publishing changes requires Role Update permission.',
              )
            else if (_isSharedTemplate)
              _buildBanner(
                color: const Color(0xFF0EA5E9),
                icon: Icons.auto_awesome_outlined,
                text:
                    'Shared Role Template: Any permission changes you save or publish here automatically apply to your organization without affecting other tenants.',
              ),

            // Full-width Filter Toolbar aligned flush from the left edge
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
              decoration: BoxDecoration(
                  color: _scaffoldBg.withValues(alpha: 0.35),
                  border: Border(bottom: BorderSide(color: _borderColor))),
              child: isMobile
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            for (final p in (ApiService.isPlatformMode
                                ? const ['ALL', 'ADMIN']
                                : const ['ALL', 'ADMIN', 'ACADEMIC', 'DRIVER']))
                              ChoiceChip(
                                label: Text(p == 'ALL' ? 'All Portals' : p,
                                    style: const TextStyle(
                                        fontSize: 11, fontWeight: FontWeight.w600)),
                                selected: _portalFilter == p,
                                onSelected: (_) => setState(() => _portalFilter = p),
                                selectedColor:
                                    Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                                labelStyle: TextStyle(
                                    color: _portalFilter == p
                                        ? const Color(0xFF818CF8)
                                        : _textSecondary),
                                side: BorderSide(
                                    color: _portalFilter == p
                                        ? Theme.of(context).colorScheme.primary
                                            .withValues(alpha: 0.5)
                                        : _borderColor),
                                visualDensity: VisualDensity.compact,
                              ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        SizedBox(
                          height: 36,
                          child: TextField(
                            style: TextStyle(color: _textPrimary, fontSize: 12),
                            onChanged: (v) => setState(() => _searchQuery = v),
                            decoration: InputDecoration(
                              hintText: 'Search modules, screens, tabs, routes...',
                              hintStyle: TextStyle(color: _textMuted, fontSize: 11.5),
                              prefixIcon:
                                  Icon(Icons.search_rounded, size: 15, color: _textMuted),
                              filled: true,
                              fillColor: _scaffoldBg,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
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
                            ),
                          ),
                        ),
                      ],
                    )
                  : Row(
                      children: [
                        Expanded(
                          child: Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final p in (ApiService.isPlatformMode
                                  ? const ['ALL', 'ADMIN']
                                  : const ['ALL', 'ADMIN', 'ACADEMIC', 'DRIVER']))
                                ChoiceChip(
                                  label: Text(p == 'ALL' ? 'All Portals' : p,
                                      style: const TextStyle(
                                          fontSize: 11, fontWeight: FontWeight.w600)),
                                  selected: _portalFilter == p,
                                  onSelected: (_) => setState(() => _portalFilter = p),
                                  selectedColor:
                                      Theme.of(context).colorScheme.primary.withValues(alpha: 0.18),
                                  labelStyle: TextStyle(
                                      color: _portalFilter == p
                                          ? const Color(0xFF818CF8)
                                          : _textSecondary),
                                  side: BorderSide(
                                      color: _portalFilter == p
                                          ? Theme.of(context).colorScheme.primary
                                              .withValues(alpha: 0.5)
                                          : _borderColor),
                                  visualDensity: VisualDensity.compact,
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 12),
                        SizedBox(
                          width: 320,
                          height: 36,
                          child: TextField(
                            style: TextStyle(color: _textPrimary, fontSize: 12),
                            onChanged: (v) => setState(() => _searchQuery = v),
                            decoration: InputDecoration(
                              hintText: 'Search modules, screens, tabs, routes...',
                              hintStyle: TextStyle(color: _textMuted, fontSize: 11.5),
                              prefixIcon:
                                  Icon(Icons.search_rounded, size: 15, color: _textMuted),
                              filled: true,
                              fillColor: _scaffoldBg,
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 8),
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
                            ),
                          ),
                        ),
                      ],
                    ),
            ),

            // Main Split View: Modules Left | Screen->Tab->Feature->CRUD Tree Right
            Expanded(
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary))
                  : _error != null
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(_error!,
                                  style:
                                      const TextStyle(color: Color(0xFFEF4444))),
                              const SizedBox(height: 10),
                              ElevatedButton(
                                  onPressed: _loadMatrix,
                                  child: const Text('Retry')),
                            ],
                          ),
                        )
                      : isMobile
                          ? Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Container(
                                  height: 54,
                                  decoration: BoxDecoration(
                                    color: _scaffoldBg.withValues(alpha: 0.45),
                                    border: Border(
                                        bottom:
                                            BorderSide(color: _borderColor)),
                                  ),
                                  child: ListView.separated(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 10, vertical: 8),
                                    itemCount: filteredModuleIds.length,
                                    separatorBuilder: (_, __) =>
                                        const SizedBox(width: 8),
                                    itemBuilder: (context, idx) {
                                      final modId = filteredModuleIds[idx];
                                      final meta = modulesMeta[modId]!;
                                      final modItems =
                                          itemsByModule[modId] ?? [];
                                      final isSel = modId == _selectedModuleId;
                                      final allowedCnt = modItems
                                          .where((it) =>
                                              _effectiveEffect(it) == 'allow')
                                          .length;
                                      return InkWell(
                                        onTap: () {
                                          setState(() {
                                            _selectedModuleId = modId;
                                            final firstScr = modItems.firstWhere(
                                              (it) =>
                                                  it['resource_type'] ==
                                                  'SCREEN',
                                              orElse: () => {},
                                            );
                                            if (firstScr['screen_key'] !=
                                                null) {
                                              _expandedScreens.add(
                                                  '$modId:${firstScr['screen_key']}');
                                            }
                                          });
                                        },
                                        borderRadius: BorderRadius.circular(8),
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 10, vertical: 6),
                                          decoration: BoxDecoration(
                                            color: isSel
                                                ? Theme.of(context)
                                                    .colorScheme
                                                    .primary
                                                    .withValues(alpha: 0.16)
                                                : _cardBg,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: isSel
                                                  ? Theme.of(context)
                                                      .colorScheme
                                                      .primary
                                                      .withValues(alpha: 0.45)
                                                  : _borderColor,
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Text(
                                                meta['name'].toString(),
                                                style: GoogleFonts.inter(
                                                  color: isSel
                                                      ? const Color(0xFF818CF8)
                                                      : _textPrimary,
                                                  fontSize: 11.5,
                                                  fontWeight: isSel
                                                      ? FontWeight.w700
                                                      : FontWeight.w500,
                                                ),
                                              ),
                                              const SizedBox(width: 6),
                                              Text(
                                                '$allowedCnt/${modItems.length}',
                                                style: TextStyle(
                                                  color: allowedCnt > 0
                                                      ? const Color(0xFF10B981)
                                                      : _textMuted,
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                                Expanded(
                                  child: _selectedModuleId == null
                                      ? Center(
                                          child: Text('No matching modules',
                                              style:
                                                  TextStyle(color: _textMuted)))
                                      : _buildModuleDetailPane(
                                          _selectedModuleId!,
                                          modulesMeta[_selectedModuleId!]!,
                                          itemsByModule[_selectedModuleId!] ??
                                              [],
                                        ),
                                ),
                              ],
                            )
                          : Row(
                          children: [
                            // Modules Sidebar with clean header & left indicator
                            Container(
                              width: 268,
                              decoration: BoxDecoration(
                                color: _scaffoldBg.withValues(alpha: 0.45),
                                border: Border(
                                    right: BorderSide(color: _borderColor)),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 9),
                                    decoration: BoxDecoration(
                                      border: Border(
                                          bottom:
                                              BorderSide(color: _borderColor)),
                                    ),
                                    child: Text(
                                      'MODULES (${filteredModuleIds.length})',
                                      style: TextStyle(
                                        color: _textMuted,
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: 0.8,
                                      ),
                                    ),
                                  ),
                                  Expanded(
                                    child: ListView.builder(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 6, horizontal: 8),
                                      itemCount: filteredModuleIds.length,
                                      itemBuilder: (context, idx) {
                                        final modId = filteredModuleIds[idx];
                                        final meta = modulesMeta[modId]!;
                                        final modItems =
                                            itemsByModule[modId] ?? [];
                                        final isSel =
                                            modId == _selectedModuleId;
                                        final allowedCnt = modItems
                                            .where((it) =>
                                                _effectiveEffect(it) == 'allow')
                                            .length;
                                        final hasDraft = modItems.any((it) =>
                                            it['has_draft_change'] == true ||
                                            _localEdits.containsKey(
                                                it['permission_key']));

                                        return Padding(
                                          padding:
                                              const EdgeInsets.only(bottom: 3),
                                          child: Material(
                                            color: isSel
                                                ? Theme.of(context)
                                                    .colorScheme
                                                    .primary
                                                    .withValues(alpha: 0.14)
                                                : Colors.transparent,
                                            shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              side: BorderSide(
                                                color: isSel
                                                    ? Theme.of(context)
                                                        .colorScheme
                                                        .primary
                                                        .withValues(alpha: 0.35)
                                                    : Colors.transparent,
                                              ),
                                            ),
                                            child: ListTile(
                                            dense: true,
                                            shape: RoundedRectangleBorder(
                                                borderRadius:
                                                    BorderRadius.circular(8)),
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 10,
                                                    vertical: 2),
                                            onTap: () {
                                              setState(() {
                                                _selectedModuleId = modId;
                                                final firstScr =
                                                    modItems.firstWhere(
                                                  (it) =>
                                                      it['resource_type'] ==
                                                      'SCREEN',
                                                  orElse: () => {},
                                                );
                                                if (firstScr['screen_key'] !=
                                                    null) {
                                                  _expandedScreens.add(
                                                      '$modId:${firstScr['screen_key']}');
                                                }
                                              });
                                            },
                                            title: Text(
                                              meta['name'].toString(),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: GoogleFonts.inter(
                                                color: isSel
                                                    ? const Color(0xFF818CF8)
                                                    : _textPrimary,
                                                fontSize: 12,
                                                fontWeight: isSel
                                                    ? FontWeight.w700
                                                    : FontWeight.w500,
                                              ),
                                            ),
                                            subtitle: Text(
                                              meta['portal'].toString(),
                                              style: TextStyle(
                                                  color: _textMuted,
                                                  fontSize: 9.5),
                                            ),
                                            trailing: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (hasDraft)
                                                  Container(
                                                    width: 6,
                                                    height: 6,
                                                    margin:
                                                        const EdgeInsets.only(
                                                            right: 5),
                                                    decoration:
                                                        const BoxDecoration(
                                                      color: Color(0xFFF59E0B),
                                                      shape: BoxShape.circle,
                                                    ),
                                                  ),
                                                Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                                  decoration: BoxDecoration(
                                                    color: allowedCnt > 0
                                                        ? const Color(
                                                                0xFF10B981)
                                                            .withValues(
                                                                alpha: 0.14)
                                                        : _surfaceAlt,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            4),
                                                  ),
                                                  child: Text(
                                                    '$allowedCnt/${modItems.length}',
                                                    style: TextStyle(
                                                      color: allowedCnt > 0
                                                          ? const Color(
                                                              0xFF10B981)
                                                          : _textMuted,
                                                      fontSize: 9.5,
                                                      fontWeight:
                                                          FontWeight.bold,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                        );
                                      },
                                    ),
                                  ),
                                ],
                              ),
                            ),

                            // Detailed 4-Level Screen -> Tab -> Feature -> CRUD Pane
                            Expanded(
                              child: _selectedModuleId == null
                                  ? Center(
                                      child: Text('No matching modules',
                                          style: TextStyle(color: _textMuted)))
                                  : _buildModuleDetailPane(
                                      _selectedModuleId!,
                                      modulesMeta[_selectedModuleId!]!,
                                      itemsByModule[_selectedModuleId!] ?? [],
                                    ),
                            ),
                          ],
                        ),
            ),

            // Sticky Footer Bar
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                  border: Border(top: BorderSide(color: _borderColor))),
              child: Wrap(
                spacing: 10,
                runSpacing: 10,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    _localEdits.isNotEmpty
                        ? '${_localEdits.length} unsaved local change(s)'
                        : (_pendingDraftCount > 0
                            ? '$_pendingDraftCount drafted change(s) pending publish'
                            : 'Synced with live published permissions'),
                    style: TextStyle(color: _textSecondary, fontSize: 11.5),
                  ),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (!_isReadOnly &&
                          (_pendingDraftCount > 0 || _localEdits.isNotEmpty))
                        OutlinedButton(
                          onPressed: _isSaving ? null : _discardDraft,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFEF4444),
                            side: const BorderSide(color: Color(0xFFEF4444)),
                          ),
                          child: const Text('Discard Draft',
                              style: TextStyle(fontSize: 12)),
                        ),
                      if (!_isReadOnly) ...[
                        OutlinedButton.icon(
                          onPressed: _isSaving ? null : () => _saveDraft(),
                          icon: const Icon(Icons.save_outlined, size: 15),
                          label: const Text('Save Draft',
                              style: TextStyle(fontSize: 12)),
                        ),
                        if (_canPublishMatrix)
                          ElevatedButton.icon(
                            onPressed: _isSaving ? null : _publishWithNote,
                            icon: const Icon(Icons.publish_rounded, size: 15),
                            label: Text(
                              _isSaving ? 'Saving...' : 'Save & Publish Live',
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.bold),
                            ),
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              foregroundColor: Colors.white,
                            ),
                          ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBanner({
    required Color color,
    required IconData icon,
    required String text,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        border: Border(bottom: BorderSide(color: color.withValues(alpha: 0.25))),
      ),
      child: Row(
        children: [
          Icon(icon, size: 16, color: color),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: TextStyle(color: _textPrimary, fontSize: 11.5)),
          ),
          if (actionLabel != null && onAction != null)
            TextButton(
              onPressed: onAction,
              child: Text(actionLabel,
                  style: TextStyle(color: color, fontWeight: FontWeight.bold)),
            ),
        ],
      ),
    );
  }

  Widget _buildModuleDetailPane(
    String modId,
    Map<String, dynamic> modMeta,
    List<Map<String, dynamic>> modItems,
  ) {
    final moduleAccessItem = modItems.firstWhere(
      (i) => i['resource_type'] == 'MODULE',
      orElse: () => {},
    );
    final screens = modItems
        .where((i) => i['resource_type'] == 'SCREEN')
        .toList();
    final features = modItems
        .where((i) =>
            i['resource_type'] == 'FEATURE' &&
            (i['screen_key'] == null ||
                screens.every((s) => s['screen_key'] != i['screen_key'])))
        .toList();

    return ListView(
      padding: const EdgeInsets.all(14),
      children: [
        // Module Header + Quick Presets
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: _surfaceAlt,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _borderColor),
          ),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    modMeta['name'].toString(),
                    style: GoogleFonts.outfit(
                      color: _textPrimary,
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    'Portal: ${modMeta['portal']} • Pillar: ${modMeta['pillar']} • ${screens.length} screen(s)',
                    style: TextStyle(color: _textSecondary, fontSize: 11),
                  ),
                ],
              ),
              const SizedBox(width: 12),
              if (moduleAccessItem.isNotEmpty)
                _buildEffectSegment(moduleAccessItem),
              if (!_isReadOnly) ...[
                _presetChip('Full Access', const Color(0xFF10B981),
                    () => _applyModulePreset(modId, 'full')),
                _presetChip('Read Only', const Color(0xFF3B82F6),
                    () => _applyModulePreset(modId, 'readonly')),
                _presetChip('Department Scope', const Color(0xFF8B5CF6),
                    () => _applyModulePreset(modId, 'department')),
                _presetChip('Clear', const Color(0xFFEF4444),
                    () => _applyModulePreset(modId, 'clear')),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),

        // Screen Cards (each expands to Tabs + Features + CRUD)
        for (final scr in screens) ...[
          _buildScreenCard(modId, scr, modItems),
          const SizedBox(height: 10),
        ],

        // Module-level Features (when not scoped under a single screen)
        if (features.isNotEmpty) ...[
          const SizedBox(height: 4),
          Text(
            'Module Features & Sensitive Actions',
            style: GoogleFonts.inter(
              color: _textSecondary,
              fontSize: 11.5,
              fontWeight: FontWeight.bold,
            ),
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: _scaffoldBg,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: _borderColor),
            ),
            child: Column(
              children: features.map(_buildLeafPermissionRow).toList(),
            ),
          ),
        ],
      ],
    );
  }

  Widget _presetChip(String label, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.12),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: color.withValues(alpha: 0.3)),
        ),
        child: Text(
          label,
          style: TextStyle(
              color: color, fontSize: 10.5, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildScreenCard(
    String modId,
    Map<String, dynamic> scr,
    List<Map<String, dynamic>> modItems,
  ) {
    final screenKey = (scr['screen_key'] ?? 'main').toString();
    final expandKey = '$modId:$screenKey';
    final isExpanded = _expandedScreens.contains(expandKey);

    final crudItems = modItems
        .where((i) =>
            i['resource_type'] == 'CRUD' &&
            i['screen_key']?.toString() == screenKey)
        .toList();
    final tabItems = modItems
        .where((i) =>
            i['resource_type'] == 'TAB' &&
            i['screen_key']?.toString() == screenKey)
        .toList();
    final screenFeatures = modItems
        .where((i) =>
            i['resource_type'] == 'FEATURE' &&
            i['screen_key']?.toString() == screenKey)
        .toList();

    final inheritedFrom = scr['inherited_from']?.toString();
    final route = scr['route_pattern']?.toString() ?? '';

    return Container(
      decoration: BoxDecoration(
        color: _scaffoldBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        children: [
          InkWell(
            onTap: () {
              setState(() {
                if (isExpanded) {
                  _expandedScreens.remove(expandKey);
                } else {
                  _expandedScreens.add(expandKey);
                }
              });
            },
            borderRadius: BorderRadius.circular(12),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final stackControls = constraints.maxWidth < 580;
                  final controls = Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      if (crudItems.isNotEmpty)
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final c in crudItems) _crudPill(c),
                          ],
                        ),
                      _scopeDropdown(scr),
                      _buildEffectSegment(scr),
                    ],
                  );
                  final titleBlock = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            scr['label']?.toString() ?? screenKey,
                            style: TextStyle(
                              color: _textPrimary,
                              fontSize: 12.5,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (route.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 1.5),
                              decoration: BoxDecoration(
                                color: _surfaceAlt,
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(route,
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 10)),
                            ),
                          if (inheritedFrom != null &&
                              inheritedFrom.isNotEmpty)
                            Tooltip(
                              message:
                                  'Effective fallback inherited from $inheritedFrom (${scr['inherited_effect']})',
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 6, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF3B82F6)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'From $inheritedFrom',
                                  style: const TextStyle(
                                      color: Color(0xFF60A5FA),
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w600),
                                ),
                              ),
                            ),
                          if (scr['has_draft_change'] == true ||
                              _localEdits.containsKey(scr['permission_key']))
                            _draftTag(),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '${tabItems.length} tabs • ${screenFeatures.length} features • ${crudItems.length} CRUD actions',
                        style: TextStyle(color: _textMuted, fontSize: 10),
                      ),
                    ],
                  );
                  if (stackControls) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Icon(
                              isExpanded
                                  ? Icons.keyboard_arrow_down_rounded
                                  : Icons.keyboard_arrow_right_rounded,
                              size: 18,
                              color: _textSecondary,
                            ),
                            const SizedBox(width: 6),
                            Expanded(child: titleBlock),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.only(left: 24),
                          child: controls,
                        ),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Icon(
                        isExpanded
                            ? Icons.keyboard_arrow_down_rounded
                            : Icons.keyboard_arrow_right_rounded,
                        size: 18,
                        color: _textSecondary,
                      ),
                      const SizedBox(width: 6),
                      Expanded(child: titleBlock),
                      const SizedBox(width: 8),
                      controls,
                    ],
                  );
                },
              ),
            ),
          ),

          // Expanded Content: Tabs + Screen Features + Explicit CRUD Rows
          if (isExpanded &&
              (tabItems.isNotEmpty ||
                  screenFeatures.isNotEmpty ||
                  crudItems.isNotEmpty))
            Container(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
              decoration: BoxDecoration(
                color: _cardBg.withValues(alpha: 0.6),
                border: Border(top: BorderSide(color: _borderColor)),
                borderRadius:
                    const BorderRadius.vertical(bottom: Radius.circular(12)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (tabItems.isNotEmpty) ...[
                    Text('Tabs & Sub-Tabs (${tabItems.length})',
                        style: TextStyle(
                            color: _textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    for (final t in tabItems) _buildLeafPermissionRow(t),
                    const SizedBox(height: 10),
                  ],
                  if (screenFeatures.isNotEmpty) ...[
                    Text('Features & Sensitive Controls (${screenFeatures.length})',
                        style: TextStyle(
                            color: _textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    for (final f in screenFeatures) _buildLeafPermissionRow(f),
                    const SizedBox(height: 10),
                  ],
                  if (crudItems.isNotEmpty) ...[
                    Text('CRUD Data Operations',
                        style: TextStyle(
                            color: _textSecondary,
                            fontSize: 11,
                            fontWeight: FontWeight.bold)),
                    const SizedBox(height: 6),
                    for (final c in crudItems) _buildLeafPermissionRow(c),
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _crudPill(Map<String, dynamic> crudItem) {
    final action = (crudItem['action'] ?? '').toString().toLowerCase();
    final letter = action.isNotEmpty ? action[0].toUpperCase() : '?';
    final eff = _effectiveEffect(crudItem);
    Color bg;
    Color fg;
    if (eff == 'allow') {
      bg = const Color(0xFF10B981).withValues(alpha: 0.18);
      fg = const Color(0xFF10B981);
    } else if (eff == 'deny') {
      bg = const Color(0xFFEF4444).withValues(alpha: 0.18);
      fg = const Color(0xFFEF4444);
    } else {
      bg = _surfaceAlt;
      fg = _textMuted;
    }

    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Tooltip(
        message: '${crudItem['label']} ($eff) — click to cycle Allow/Deny/Inherit',
        child: InkWell(
          onTap: _isReadOnly
              ? null
              : () {
                  final next = eff == 'allow'
                      ? 'deny'
                      : (eff == 'deny' ? 'inherit' : 'allow');
                  _setEntry(crudItem, next);
                },
          borderRadius: BorderRadius.circular(5),
          child: Container(
            width: 24,
            height: 24,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bg,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: fg.withValues(alpha: 0.45)),
            ),
            child: Text(letter,
                style: TextStyle(
                    color: fg, fontSize: 10.5, fontWeight: FontWeight.bold)),
          ),
        ),
      ),
    );
  }

  Widget _buildLeafPermissionRow(Map<String, dynamic> item) {
    final isSensitive = item['is_sensitive'] == true;
    final hasDraft = item['has_draft_change'] == true ||
        _localEdits.containsKey(item['permission_key']);
    final rType = (item['resource_type'] ?? '').toString();

    return Container(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 8),
      decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: _borderColor, width: 0.5))),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackControls = constraints.maxWidth < 500;
          final titleRow = Row(
            children: [
              Icon(
                isSensitive
                    ? Icons.gpp_maybe_rounded
                    : (rType == 'TAB'
                        ? Icons.tab_rounded
                        : (rType == 'CRUD'
                            ? Icons.storage_rounded
                            : Icons.tune_rounded)),
                size: 14,
                color: isSensitive ? const Color(0xFFF59E0B) : _textMuted,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          item['label']?.toString() ??
                              item['permission_key'].toString(),
                          style: TextStyle(
                              color: _textPrimary,
                              fontSize: 12,
                              fontWeight: FontWeight.w500),
                        ),
                        if (isSensitive)
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 1),
                            decoration: BoxDecoration(
                              color: const Color(0xFFF59E0B)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text('SENSITIVE',
                                style: TextStyle(
                                    color: Color(0xFFF59E0B),
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.bold)),
                          ),
                        if (hasDraft) _draftTag(),
                      ],
                    ),
                    Text(
                      item['permission_key'].toString(),
                      style: TextStyle(color: _textMuted, fontSize: 9.5),
                    ),
                  ],
                ),
              ),
            ],
          );

          if (stackControls) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleRow,
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(left: 22),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      _scopeDropdown(item),
                      _buildEffectSegment(item),
                    ],
                  ),
                ),
              ],
            );
          }

          return Row(
            children: [
              Expanded(child: titleRow),
              const SizedBox(width: 8),
              _scopeDropdown(item),
              const SizedBox(width: 8),
              _buildEffectSegment(item),
            ],
          );
        },
      ),
    );
  }

  Widget _draftTag() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
        borderRadius: BorderRadius.circular(4),
      ),
      child: const Text('DRAFT',
          style: TextStyle(
              color: Color(0xFFF59E0B),
              fontSize: 8.5,
              fontWeight: FontWeight.bold)),
    );
  }

  Widget _scopeDropdown(Map<String, dynamic> item) {
    final current = _directScope(item);
    final defaultList = ApiService.isPlatformMode
        ? const ['PLATFORM', 'PARTNER', 'OWN']
        : _scopeOptions;
    final rawAvail = item['available_scopes'] as List<dynamic>? ?? defaultList;
    final options = rawAvail.map((e) => e.toString()).toSet().toList();
    if (!options.contains(current)) options.add(current);

    return SizedBox(
      width: 132,
      height: 28,
      child: AppSearchableDropdown<String>(
        value: current,
        items: options,
        itemLabel: (s) => s.replaceAll('_', ' '),
        compact: true,
        isDense: true,
        onChanged: _isReadOnly
            ? null
            : (val) {
                if (val != null) {
                  _setEntry(item, _directEffect(item), scope: val);
                }
              },
      ),
    );
  }

  Widget _buildEffectSegment(Map<String, dynamic> item) {
    final direct = _directEffect(item);
    final inherited = (item['inherited_effect'] ?? '').toString().toLowerCase();

    return Container(
      decoration: BoxDecoration(
        color: _surfaceAlt,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: _borderColor),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _effectBtn(
            label: 'Allow',
            isSelected: direct == 'allow',
            color: const Color(0xFF10B981),
            onTap: () => _setEntry(item, 'allow'),
          ),
          _effectBtn(
            label: 'Deny',
            isSelected: direct == 'deny',
            color: const Color(0xFFEF4444),
            onTap: () => _setEntry(item, 'deny'),
          ),
          _effectBtn(
            label: inherited == 'allow' ? 'Inherit ✓' : 'Inherit',
            isSelected: direct == 'inherit',
            color: Theme.of(context).colorScheme.primary,
            onTap: () => _setEntry(item, 'inherit'),
          ),
        ],
      ),
    );
  }

  Widget _effectBtn({
    required String label,
    required bool isSelected,
    required Color color,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: _isReadOnly ? null : onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: isSelected ? color.withValues(alpha: 0.2) : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? color : _textMuted,
            fontSize: 10.5,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
