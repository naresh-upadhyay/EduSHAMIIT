import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

/// Drafted vs Live Comparison View backed by `/admin/institutes/roles/{id}/matrix`
class RbacDraftComparisonView extends ConsumerStatefulWidget {
  final Map<String, dynamic> role;
  final VoidCallback onSavedOrPublished;
  final VoidCallback onEditMatrix;
  final VoidCallback onBack;

  const RbacDraftComparisonView({
    super.key,
    required this.role,
    required this.onSavedOrPublished,
    required this.onEditMatrix,
    required this.onBack,
  });

  @override
  ConsumerState<RbacDraftComparisonView> createState() =>
      _RbacDraftComparisonViewState();
}

class _RbacDraftComparisonViewState
    extends ConsumerState<RbacDraftComparisonView> {
  bool _isLoading = true;
  bool _isBusy = false;
  List<Map<String, dynamic>> _changes = [];

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _cardBg => _isDark ? const Color(0xFF0E1326) : Colors.white;
  Color get _scaffoldBg =>
      _isDark ? const Color(0xFF070913) : const Color(0xFFF8FAFC);
  Color get _borderColor =>
      _isDark ? const Color(0xFF1E2846) : Colors.black.withValues(alpha: 0.08);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  @override
  void initState() {
    super.initState();
    _loadDiffs();
  }

  @override
  void didUpdateWidget(covariant RbacDraftComparisonView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.role['id']?.toString() != widget.role['id']?.toString()) {
      _loadDiffs();
    }
  }

  Future<void> _loadDiffs() async {
    setState(() => _isLoading = true);
    try {
      final roleId = widget.role['id'].toString();
      final res = await ApiService()
          .get('/admin/institutes/roles/$roleId/matrix', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final raw = res['data']['matrix'] as List<dynamic>? ?? [];
        final diffs = raw
            .map((e) => Map<String, dynamic>.from(e as Map))
            .where((i) => i['has_draft_change'] == true)
            .toList();
        if (!mounted) return;
        setState(() {
          _changes = diffs;
          _isLoading = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _isLoading = false);
  }

  Future<void> _discardDraft() async {
    setState(() => _isBusy = true);
    try {
      final res = await ApiService().post(
        '/admin/institutes/roles/${widget.role['id']}/discard-draft',
        {},
      );
      if (res['success'] == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Draft changes discarded.'),
            behavior: SnackBarBehavior.floating,
          ),
        );
        await _loadDiffs();
        widget.onSavedOrPublished();
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _publishDraft() async {
    setState(() => _isBusy = true);
    try {
      final res = await ApiService().post(
        '/admin/institutes/roles/${widget.role['id']}/publish',
        {'note': 'Published from Draft Comparison tab'},
      );
      if (res['success'] == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Draft changes published live!'),
            backgroundColor: Color(0xFF10B981),
            behavior: SnackBarBehavior.floating,
          ),
        );
        await _loadDiffs();
        widget.onSavedOrPublished();
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final roleName =
        (widget.role['display_name'] ?? widget.role['name']).toString();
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
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
              decoration: BoxDecoration(
                color: const Color(0xFFF59E0B).withValues(alpha: 0.08),
                border: Border(bottom: BorderSide(color: _borderColor)),
              ),
            child: Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Icon(Icons.rate_review_outlined,
                        color: Color(0xFFF59E0B), size: 17),
                    Text('Draft Comparison for ',
                        style: TextStyle(color: _textSecondary, fontSize: 12)),
                    Text(roleName,
                        style: TextStyle(
                            color: _textPrimary,
                            fontSize: 13.5,
                            fontWeight: FontWeight.bold)),
                    Container(
                      padding:
                          const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_changes.length} Pending Diffs',
                        style: const TextStyle(
                            color: Color(0xFFF59E0B),
                            fontSize: 10.5,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: [
                    OutlinedButton.icon(
                      onPressed: widget.onEditMatrix,
                      icon: const Icon(Icons.tune_rounded, size: 14),
                      label: const Text('Edit Matrix',
                          style: TextStyle(fontSize: 11)),
                    ),
                    OutlinedButton.icon(
                      onPressed: widget.onBack,
                      icon: const Icon(Icons.arrow_back, size: 13),
                      label: const Text('Back', style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Expanded(
            child: _isLoading
                ? Center(
                    child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary))
                : _changes.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.check_circle_outline_rounded,
                                size: 42, color: Color(0xFF10B981)),
                            const SizedBox(height: 10),
                            Text('No unpublished draft changes for $roleName',
                                style: TextStyle(
                                    color: _textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.bold)),
                            const SizedBox(height: 4),
                            Text(
                                'Published permissions and draft permissions are in sync.',
                                style: TextStyle(
                                    color: _textSecondary, fontSize: 12)),
                          ],
                        ),
                      )
                    : ListView.separated(
                        padding: const EdgeInsets.all(14),
                        itemCount: _changes.length,
                        separatorBuilder: (_, __) => const SizedBox(height: 8),
                        itemBuilder: (_, idx) {
                          final c = _changes[idx];
                          final pubEff = (c['published_effect'] ?? 'inherit')
                              .toString()
                              .toUpperCase();
                          final drfEff = (c['draft_effect'] ?? 'inherit')
                              .toString()
                              .toUpperCase();
                          final pubScope =
                              (c['published_scope'] ?? '—').toString();
                          final drfScope = (c['draft_scope'] ?? '—').toString();

                          return Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: _scaffoldBg,
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(color: _borderColor),
                            ),
                            child: LayoutBuilder(
                              builder: (context, constraints) {
                                final pillsRow = Wrap(
                                  spacing: 8,
                                  runSpacing: 6,
                                  crossAxisAlignment: WrapCrossAlignment.center,
                                  children: [
                                    _pill('$pubEff ($pubScope)',
                                        const Color(0xFF64748B)),
                                    const Icon(Icons.arrow_forward_rounded,
                                        size: 16, color: Color(0xFFF59E0B)),
                                    _pill(
                                      '$drfEff ($drfScope)',
                                      drfEff == 'ALLOW'
                                          ? const Color(0xFF10B981)
                                          : (drfEff == 'DENY'
                                              ? const Color(0xFFEF4444)
                                              : Theme.of(context)
                                                  .colorScheme
                                                  .primary),
                                    ),
                                  ],
                                );
                                final infoCol = Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      '${c['module_name']} • ${c['label']}',
                                      style: TextStyle(
                                          color: _textPrimary,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.bold),
                                    ),
                                    Text(
                                      c['permission_key'].toString(),
                                      style: TextStyle(
                                          color: _textSecondary,
                                          fontSize: 10.5),
                                    ),
                                  ],
                                );
                                if (constraints.maxWidth < 560) {
                                  return Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      infoCol,
                                      const SizedBox(height: 8),
                                      pillsRow,
                                    ],
                                  );
                                }
                                return Row(
                                  children: [
                                    Expanded(flex: 3, child: infoCol),
                                    const SizedBox(width: 12),
                                    pillsRow,
                                  ],
                                );
                              },
                            ),
                          );
                        },
                      ),
          ),
          if (_changes.isNotEmpty)
            Builder(builder: (_) {
              final rbac = UnifiedRbacAccessor.watch(ref);
              final canEdit = rbac.hasAny(const [
                'roles_permissions.screen.main.update',
                'platform.roles.screen.main.update',
                'platform.roles.manage',
              ]);
              final canPub = rbac.hasAny(const [
                'roles_permissions.feature.publish',
                'roles_permissions.screen.main.update',
                'platform.roles.feature.publish',
                'platform.roles.manage',
              ]);
              if (!canEdit && !canPub) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                    border: Border(top: BorderSide(color: _borderColor))),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 8,
                  alignment: WrapAlignment.end,
                  children: [
                    if (canEdit)
                      OutlinedButton(
                        onPressed: _isBusy ? null : _discardDraft,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: const Color(0xFFEF4444),
                          side: const BorderSide(color: Color(0xFFEF4444)),
                        ),
                        child: const Text('Discard Draft'),
                      ),
                    if (canPub)
                      ElevatedButton(
                        onPressed: _isBusy ? null : _publishDraft,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: const Color(0xFF10B981),
                          foregroundColor: Colors.white,
                        ),
                        child: const Text('Publish Draft Changes',
                            style: TextStyle(fontWeight: FontWeight.bold)),
                      ),
                  ],
                ),
              );
            }),
        ],
      ),
      ),
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Text(label,
          style: TextStyle(
              color: color, fontSize: 10.5, fontWeight: FontWeight.bold)),
    );
  }
}

/// Per-User Exceptions & Overrides Tab (User Overrides)
class RbacUserOverridesTab extends ConsumerStatefulWidget {
  final String? selectedInstituteId;
  const RbacUserOverridesTab({super.key, this.selectedInstituteId});

  @override
  ConsumerState<RbacUserOverridesTab> createState() =>
      _RbacUserOverridesTabState();
}

class _RbacUserOverridesTabState extends ConsumerState<RbacUserOverridesTab> {
  bool _isLoading = true;
  bool _isSubmitting = false;
  List<Map<String, dynamic>> _overrides = [];
  List<Map<String, dynamic>> _users = [];
  List<Map<String, dynamic>> _catalog = [];

  String? _selectedUserId;
  String? _selectedPermKey;
  String _effect = 'allow';
  late String _scope;
  final TextEditingController _reasonCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _scope = ApiService.isPlatformMode ? 'PARTNER' : 'INSTITUTE';
    _loadAll();
  }

  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _cardBg => _isDark ? const Color(0xFF0E1326) : Colors.white;
  Color get _scaffoldBg =>
      _isDark ? const Color(0xFF070913) : const Color(0xFFF8FAFC);
  Color get _borderColor =>
      _isDark ? const Color(0xFF1E2846) : Colors.black.withValues(alpha: 0.08);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  @override
  void dispose() {
    _reasonCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() => _isLoading = true);
    try {
      final sidQuery = (widget.selectedInstituteId != null &&
              widget.selectedInstituteId != 'all')
          ? '?institute_id=${widget.selectedInstituteId}'
          : '';
      final ovRes = await ApiService()
          .get('/admin/institutes/roles/user-overrides$sidQuery', useCache: false);
      final usrRes = await ApiService().get(
          '/auth/users?limit=200${sidQuery.isNotEmpty ? '&institute_id=${widget.selectedInstituteId}' : ''}',
          useCache: false);
      final catRes = await ApiService()
          .get('/admin/institutes/roles/catalog', useCache: false);

      if (!mounted) return;
      setState(() {
        _overrides = (ovRes['data'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _users = (usrRes['data'] as List<dynamic>? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        final catItems =
            (catRes['data']?['items'] as List<dynamic>? ?? []);
        _catalog = catItems
            .map((e) => Map<String, dynamic>.from(e as Map))
            .toList();
        _isLoading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _saveOverride() async {
    if (_selectedUserId == null || _selectedPermKey == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please select both a staff user and a permission key.'),
          backgroundColor: Color(0xFFEF4444),
        ),
      );
      return;
    }
    setState(() => _isSubmitting = true);
    try {
      final res = await ApiService().post('/admin/institutes/roles/user-overrides', {
        'user_id': _selectedUserId,
        'permission_key': _selectedPermKey,
        'effect': _effect,
        'scope_level': _scope,
        'reason': _reasonCtrl.text.trim(),
      });
      if (res['success'] == true && mounted) {
        _reasonCtrl.clear();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Per-user permission override saved!'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
        await _loadAll();
      }
    } finally {
      if (mounted) setState(() => _isSubmitting = false);
    }
  }

  Future<void> _deleteOverride(String overrideId) async {
    final res = await ApiService()
        .delete('/admin/institutes/roles/user-overrides/$overrideId');
    if (res['success'] == true) {
      await _loadAll();
    }
  }

  @override
  Widget build(BuildContext context) {
    final userIds = _users.map((u) => u['id'].toString()).toList();
    final userById = {for (final u in _users) u['id'].toString(): u};
    final permKeys = _catalog.map((c) => c['permission_key'].toString()).toList();
    final permByKey = {
      for (final c in _catalog) c['permission_key'].toString(): c
    };

    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: Container(
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: _borderColor),
        ),
        child: _isLoading
            ? Center(
                child: CircularProgressIndicator(color: Theme.of(context).colorScheme.primary))
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // Full-width Override Builder Header
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(18),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.07),
                      border: Border(bottom: BorderSide(color: _borderColor)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(7),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: const Icon(
                                  Icons.admin_panel_settings_rounded,
                                  size: 16,
                                  color: Color(0xFF818CF8)),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Grant or Revoke Individual User Permission Override',
                                    style: GoogleFonts.outfit(
                                        color: _textPrimary,
                                        fontSize: 14,
                                        fontWeight: FontWeight.bold),
                                  ),
                                  Text(
                                    'Per-user overrides supersede role permissions (explicit Deny always wins over Allow).',
                                    style: TextStyle(
                                        color: _textSecondary, fontSize: 11),
                                  ),
                                ],
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 4),
                              decoration: BoxDecoration(
                                color: Theme.of(context).colorScheme.primary
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                '${_overrides.length} Active Overrides',
                                style: const TextStyle(
                                    color: Color(0xFF818CF8),
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.bold),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        PermissionGate(
                          anyOf: const [
                            'roles_permissions.feature.manage_overrides',
                            'roles_permissions.screen.main.update',
                          ],
                          platformAnyOf: const [
                            'platform.roles.feature.manage_overrides',
                            'platform.roles.manage',
                          ],
                          child: LayoutBuilder(
                          builder: (context, constraints) {
                            final isWide = constraints.maxWidth >= 900;
                            if (isWide) {
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: AppSearchableDropdown<String>(
                                      value: _selectedUserId,
                                      items: userIds,
                                      hint: 'Select Staff / User...',
                                      itemLabel: (id) {
                                        final u = userById[id];
                                        if (u == null) return id;
                                        return '${u['full_name'] ?? u['email']} (${u['role']})';
                                      },
                                      onChanged: (v) =>
                                          setState(() => _selectedUserId = v),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 4,
                                    child: AppSearchableDropdown<String>(
                                      value: _selectedPermKey,
                                      items: permKeys,
                                      hint:
                                          'Select Screen / Tab / Feature / CRUD...',
                                      itemLabel: (k) {
                                        final c = permByKey[k];
                                        return c == null
                                            ? k
                                            : '${c['module_name']} • ${c['label']} ($k)';
                                      },
                                      onChanged: (v) =>
                                          setState(() => _selectedPermKey = v),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 120,
                                    child: AppSearchableDropdown<String>(
                                      value: _effect,
                                      items: SystemLookupService.instance.cachedCodes('PERMISSION_EFFECT', platformMode: ApiService.isPlatformMode, fallback: const ['allow', 'deny']),
                                      itemLabel: (e) => e.toUpperCase(),
                                      onChanged: (v) => setState(
                                          () => _effect = v ?? 'allow'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    width: 150,
                                    child: AppSearchableDropdown<String>(
                                      value: _scope,
                                      items: ApiService.isPlatformMode
                                          ? const ['PLATFORM', 'PARTNER', 'OWN']
                                          : SystemLookupService.instance.cachedCodes('DATA_ACCESS_SCOPE', platformMode: false, fallback: const ['ALL_INSTITUTES', 'INSTITUTE', 'DEPARTMENT', 'ASSIGNED', 'SELF']),
                                      itemLabel: (s) => s.replaceAll('_', ' '),
                                      onChanged: (v) => setState(
                                          () => _scope = v ?? 'INSTITUTE'),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    flex: 2,
                                    child: SizedBox(
                                      height: 38,
                                      child: TextField(
                                        controller: _reasonCtrl,
                                        style: TextStyle(
                                            color: _textPrimary, fontSize: 12),
                                        decoration: InputDecoration(
                                          hintText: 'Reason / audit note...',
                                          hintStyle: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11.5),
                                          filled: true,
                                          fillColor: _scaffoldBg,
                                          isDense: true,
                                          border: OutlineInputBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              borderSide: BorderSide(
                                                  color: _borderColor)),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  SizedBox(
                                    height: 38,
                                    child: ElevatedButton.icon(
                                      onPressed:
                                          _isSubmitting ? null : _saveOverride,
                                      icon: const Icon(Icons.add_rounded,
                                          size: 16),
                                      label: Text(
                                          _isSubmitting
                                              ? 'Saving...'
                                              : 'Apply Override',
                                          style: const TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.bold)),
                                      style: ElevatedButton.styleFrom(
                                        backgroundColor:
                                            Theme.of(context).colorScheme.primary,
                                        foregroundColor: Colors.white,
                                        shape: RoundedRectangleBorder(
                                            borderRadius:
                                                BorderRadius.circular(8)),
                                      ),
                                    ),
                                  ),
                                ],
                              );
                            }
                            return Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                SizedBox(
                                  width: 250,
                                  child: AppSearchableDropdown<String>(
                                    value: _selectedUserId,
                                    items: userIds,
                                    hint: 'Select Staff / User...',
                                    itemLabel: (id) {
                                      final u = userById[id];
                                      if (u == null) return id;
                                      return '${u['full_name'] ?? u['email']} (${u['role']})';
                                    },
                                    onChanged: (v) =>
                                        setState(() => _selectedUserId = v),
                                  ),
                                ),
                                SizedBox(
                                  width: 310,
                                  child: AppSearchableDropdown<String>(
                                    value: _selectedPermKey,
                                    items: permKeys,
                                    hint:
                                        'Select Screen / Tab / Feature / CRUD...',
                                    itemLabel: (k) {
                                      final c = permByKey[k];
                                      return c == null
                                          ? k
                                          : '${c['module_name']} • ${c['label']} ($k)';
                                    },
                                    onChanged: (v) =>
                                        setState(() => _selectedPermKey = v),
                                  ),
                                ),
                                SizedBox(
                                  width: 120,
                                  child: AppSearchableDropdown<String>(
                                    value: _effect,
                                    items: SystemLookupService.instance.cachedCodes('PERMISSION_EFFECT', platformMode: ApiService.isPlatformMode, fallback: const ['allow', 'deny']),
                                    itemLabel: (e) => e.toUpperCase(),
                                    onChanged: (v) =>
                                        setState(() => _effect = v ?? 'allow'),
                                  ),
                                ),
                                SizedBox(
                                  width: 150,
                                  child: AppSearchableDropdown<String>(
                                    value: _scope,
                                    items: ApiService.isPlatformMode
                                        ? const ['PLATFORM', 'PARTNER', 'OWN']
                                        : SystemLookupService.instance.cachedCodes('DATA_ACCESS_SCOPE', platformMode: false, fallback: const ['ALL_INSTITUTES', 'INSTITUTE', 'DEPARTMENT', 'ASSIGNED', 'SELF']),
                                    itemLabel: (s) => s.replaceAll('_', ' '),
                                    onChanged: (v) => setState(
                                        () => _scope = v ?? 'INSTITUTE'),
                                  ),
                                ),
                                SizedBox(
                                  width: 210,
                                  height: 38,
                                  child: TextField(
                                    controller: _reasonCtrl,
                                    style: TextStyle(
                                        color: _textPrimary, fontSize: 12),
                                    decoration: InputDecoration(
                                      hintText: 'Reason / audit note...',
                                      hintStyle: TextStyle(
                                          color: _textSecondary,
                                          fontSize: 11.5),
                                      filled: true,
                                      fillColor: _scaffoldBg,
                                      isDense: true,
                                      border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide: BorderSide(
                                              color: _borderColor)),
                                    ),
                                  ),
                                ),
                                ElevatedButton.icon(
                                  onPressed:
                                      _isSubmitting ? null : _saveOverride,
                                  icon:
                                      const Icon(Icons.add_rounded, size: 16),
                                  label: Text(
                                      _isSubmitting
                                          ? 'Saving...'
                                          : 'Apply Override',
                                      style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.bold)),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: Theme.of(context).colorScheme.primary,
                                    foregroundColor: Colors.white,
                                  ),
                                ),
                              ],
                            );
                          },
                        ),
                        ),
                      ],
                    ),
                  ),

                  // Overrides List
                  Expanded(
                    child: _overrides.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  padding: const EdgeInsets.all(14),
                                  decoration: BoxDecoration(
                                    color: Theme.of(context).colorScheme.primary
                                        .withValues(alpha: 0.1),
                                    shape: BoxShape.circle,
                                  ),
                                  child: const Icon(
                                    Icons.person_search_rounded,
                                    size: 32,
                                    color: Color(0xFF818CF8),
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Text(
                                  'No active per-user overrides configured',
                                  style: GoogleFonts.outfit(
                                      color: _textPrimary,
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  'Use the bar above to grant temporary access or explicitly deny a permission for an individual staff member.',
                                  style: TextStyle(
                                      color: _textSecondary, fontSize: 12),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: _overrides.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 8),
                          itemBuilder: (_, idx) {
                            final o = _overrides[idx];
                            final eff =
                                (o['effect'] ?? 'allow').toString().toUpperCase();
                            final color = eff == 'ALLOW'
                                ? const Color(0xFF10B981)
                                : const Color(0xFFEF4444);
                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _scaffoldBg,
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _borderColor),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${o['user_name'] ?? o['user_email'] ?? o['user_id']} (${o['user_role'] ?? ''})',
                                          style: TextStyle(
                                              color: _textPrimary,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.bold),
                                        ),
                                        Text(
                                          '${o['permission_key']} • Scope: ${o['scope_level']}${o['reason'] != null && o['reason'].toString().isNotEmpty ? ' • "${o['reason']}"' : ''}',
                                          style: TextStyle(
                                              color: _textSecondary,
                                              fontSize: 11),
                                        ),
                                      ],
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: color.withValues(alpha: 0.14),
                                      borderRadius: BorderRadius.circular(5),
                                    ),
                                    child: Text(eff,
                                        style: TextStyle(
                                            color: color,
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold)),
                                  ),
                                  const SizedBox(width: 8),
                                  PermissionGate(
                                    anyOf: const [
                                      'roles_permissions.feature.manage_overrides',
                                      'roles_permissions.screen.main.delete',
                                    ],
                                    platformAnyOf: const [
                                      'platform.roles.feature.manage_overrides',
                                      'platform.roles.manage',
                                    ],
                                    child: IconButton(
                                      tooltip: 'Remove override',
                                      icon: const Icon(Icons.delete_outline,
                                          size: 18, color: Color(0xFFEF4444)),
                                      onPressed: () =>
                                          _deleteOverride(o['id'].toString()),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      ),
    );
  }
}

/// Modal: Clone an existing role + its full permission matrix
Future<void> showCloneRoleDialog({
  required BuildContext context,
  required Map<String, dynamic> sourceRole,
  String? selectedInstituteId,
  required VoidCallback onCloned,
}) async {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF11172E) : Colors.white;
  final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
  final textSecondary =
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  final srcName = (sourceRole['display_name'] ?? sourceRole['name']).toString();
  final nameCtrl = TextEditingController(text: '$srcName Copy');
  final codeCtrl = TextEditingController(
      text: '${(sourceRole['code'] ?? sourceRole['name']).toString().toUpperCase()}_COPY');
  final descCtrl = TextEditingController(
      text: sourceRole['description']?.toString() ?? 'Cloned from $srcName');
  bool isSaving = false;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) => AlertDialog(
        backgroundColor: dialogBg,
        insetPadding: const ResponsiveInsetPadding(),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('Clone Role: $srcName',
            style: TextStyle(
                color: textPrimary, fontSize: 15, fontWeight: FontWeight.bold)),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    controller: nameCtrl,
                    style: TextStyle(color: textPrimary, fontSize: 13),
                    decoration: const InputDecoration(
                        labelText: 'New Role Display Name *',
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: codeCtrl,
                    style: TextStyle(color: textPrimary, fontSize: 13),
                    decoration: const InputDecoration(
                        labelText: 'New Role Code *',
                        border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: descCtrl,
                    maxLines: 2,
                    style: TextStyle(color: textPrimary, fontSize: 12.5),
                    decoration: InputDecoration(
                        labelText: 'Description',
                        labelStyle: TextStyle(color: textSecondary),
                        border: const OutlineInputBorder()),
                  ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton.icon(
            onPressed: isSaving
                ? null
                : () async {
                    final dName = nameCtrl.text.trim();
                    final code = codeCtrl.text.trim().toUpperCase();
                    if (dName.isEmpty || code.isEmpty) return;
                    setModalState(() => isSaving = true);
                    try {
                      final res = await ApiService().post(
                        '/admin/institutes/roles/${sourceRole['id']}/clone',
                        {
                          'name': dName.toLowerCase().replaceAll(' ', '_'),
                          'display_name': dName,
                          'code': code,
                          'description': descCtrl.text.trim(),
                          if (selectedInstituteId != null &&
                              selectedInstituteId != 'all')
                            'institute_id': selectedInstituteId,
                        },
                      );
                      if (res['success'] == true && ctx.mounted) {
                        Navigator.pop(ctx);
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content:
                                Text('Cloned "$srcName" into "$dName"!'),
                            backgroundColor: const Color(0xFF10B981),
                          ),
                        );
                        onCloned();
                      }
                    } finally {
                      if (ctx.mounted) setModalState(() => isSaving = false);
                    }
                  },
            icon: const Icon(Icons.copy_all_rounded, size: 15),
            label: Text(isSaving ? 'Cloning...' : 'Clone Matrix'),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF6366F1),
                foregroundColor: Colors.white),
          ),
        ],
      ),
    ),
  );
}

/// Modal: Preview Exact Effective Screens, Tabs, Features, Routes & Denied Rules
Future<void> showSimulateRoleDialog({
  required BuildContext context,
  required Map<String, dynamic> role,
  String? instituteId,
}) async {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF11172E) : Colors.white;
  final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
  final textSecondary =
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  bool useDraft = true;
  String search = '';
  Map<String, dynamic>? simData;
  bool loading = true;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        Future<void> load() async {
          setModalState(() => loading = true);
          try {
            final qs =
                '?use_draft=$useDraft${instituteId != null && instituteId != 'all' ? '&institute_id=$instituteId' : ''}';
            final res = await ApiService().get(
                '/admin/institutes/roles/${role['id']}/simulate$qs',
                useCache: false);
            if (res['success'] == true && res['data'] is Map) {
              simData = Map<String, dynamic>.from(res['data']);
            }
          } catch (_) {}
          if (ctx.mounted) setModalState(() => loading = false);
        }

        if (simData == null && loading) {
          Future.microtask(load);
        }

        final routes = (simData?['routes'] as List<dynamic>? ?? [])
            .map((e) => e.toString())
            .where((r) => search.isEmpty || r.toLowerCase().contains(search))
            .toList();
        final screens = (simData?['screens'] as List<dynamic>? ?? []);
        final tabs = (simData?['tabs'] as List<dynamic>? ?? []);
        final features = (simData?['features'] as List<dynamic>? ?? []);
        final denied = (simData?['denied_keys'] as List<dynamic>? ?? []);

        return Dialog(
          backgroundColor: dialogBg,
          insetPadding: const ResponsiveInsetPadding(maxWidth: 720),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 680,
              maxHeight: (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      24)
                  .clamp(280.0, 560.0),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(Icons.visibility_rounded,
                          color: Color(0xFF6366F1)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Access Simulation: ${role['display_name'] ?? role['name']}',
                          style: TextStyle(
                              color: textPrimary,
                              fontSize: 15,
                              fontWeight: FontWeight.bold),
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Switch(
                        value: useDraft,
                        onChanged: (v) {
                          useDraft = v;
                          simData = null;
                          load();
                        },
                      ),
                      Text(useDraft ? 'Draft Preview' : 'Published Live',
                          style:
                              TextStyle(color: textSecondary, fontSize: 11.5)),
                    ],
                  ),
                const SizedBox(height: 10),
                if (loading)
                  const Expanded(
                      child: Center(
                          child: CircularProgressIndicator(
                              color: Color(0xFF6366F1))))
                else ...[
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      _statBadge(
                          '${screens.length} Screens', const Color(0xFF6366F1)),
                      _statBadge('${tabs.length} Tabs', const Color(0xFF10B981)),
                      _statBadge('${features.length} Features',
                          const Color(0xFFF59E0B)),
                      _statBadge(
                          '${routes.length} Routes', const Color(0xFF3B82F6)),
                      _statBadge('${denied.length} Explicit Denies',
                          const Color(0xFFEF4444)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    style: TextStyle(color: textPrimary, fontSize: 12),
                    decoration: const InputDecoration(
                      hintText: 'Filter resolved routes...',
                      prefixIcon: Icon(Icons.search_rounded, size: 16),
                      isDense: true,
                      border: OutlineInputBorder(),
                    ),
                    onChanged: (v) =>
                        setModalState(() => search = v.trim().toLowerCase()),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: ListView(
                      children: [
                        Text('Accessible Portal Routes (${routes.length})',
                            style: TextStyle(
                                color: textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold)),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: routes
                              .map((r) => Chip(
                                    label: Text(r,
                                        style: const TextStyle(fontSize: 11)),
                                    visualDensity: VisualDensity.compact,
                                  ))
                              .toList(),
                        ),
                        if (denied.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text('Explicitly Denied (${denied.length})',
                              style: const TextStyle(
                                  color: Color(0xFFEF4444),
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.bold)),
                          const SizedBox(height: 6),
                          for (final d in denied)
                            Text('• $d',
                                style: const TextStyle(
                                    color: Color(0xFFEF4444), fontSize: 11)),
                        ],
                      ],
                    ),
                  ),
                ],
              ],
            ),
            ),
          ),
        );
      },
    ),
  );
}

Widget _statBadge(String label, Color color) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.14),
      borderRadius: BorderRadius.circular(6),
    ),
    child: Text(label,
        style:
            TextStyle(color: color, fontSize: 11, fontWeight: FontWeight.bold)),
  );
}

/// Modal: Version History & Rollback Drawer
Future<void> showRoleVersionsDialog({
  required BuildContext context,
  required Map<String, dynamic> role,
  required VoidCallback onRolledBack,
}) async {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  final dialogBg = isDark ? const Color(0xFF11172E) : Colors.white;
  final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
  final textSecondary =
      isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569);

  List<Map<String, dynamic>> versions = [];
  bool loading = true;

  await showDialog(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setModalState) {
        Future<void> load() async {
          setModalState(() => loading = true);
          try {
            final res = await ApiService().get(
                '/admin/institutes/roles/${role['id']}/versions',
                useCache: false);
            if (res['success'] == true) {
              versions = (res['data'] as List<dynamic>? ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
            }
          } catch (_) {}
          if (ctx.mounted) setModalState(() => loading = false);
        }

        if (loading && versions.isEmpty) {
          Future.microtask(load);
        }

        return Dialog(
          backgroundColor: dialogBg,
          insetPadding: const ResponsiveInsetPadding(maxWidth: 620),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxWidth: 580,
              maxHeight: (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      24)
                  .clamp(260.0, 500.0),
            ),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.history_rounded, color: Color(0xFF6366F1)),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Permission Snapshots: ${role['display_name'] ?? role['name']}',
                        style: TextStyle(
                            color: textPrimary,
                            fontSize: 15,
                            fontWeight: FontWeight.bold),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close),
                      onPressed: () => Navigator.pop(ctx),
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                Expanded(
                  child: loading
                      ? const Center(
                          child: CircularProgressIndicator(
                              color: Color(0xFF6366F1)))
                      : versions.isEmpty
                          ? Center(
                              child: Text('No published version history yet.',
                                  style: TextStyle(color: textSecondary)))
                          : ListView.separated(
                              itemCount: versions.length,
                              separatorBuilder: (_, __) => const Divider(),
                              itemBuilder: (_, idx) {
                                final v = versions[idx];
                                return ListTile(
                                  leading: CircleAvatar(
                                    backgroundColor: const Color(0xFF6366F1)
                                        .withValues(alpha: 0.16),
                                    child: Text('v${v['version_num']}',
                                        style: const TextStyle(
                                            color: Color(0xFF818CF8),
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold)),
                                  ),
                                  title: Text(
                                    v['note']?.toString() ?? 'Published update',
                                    style: TextStyle(
                                        color: textPrimary,
                                        fontSize: 12.5,
                                        fontWeight: FontWeight.w600),
                                  ),
                                  subtitle: Text(
                                    '${v['permissions_count']} rules • By ${v['published_by_name'] ?? 'Admin'} • ${v['created_at'] ?? ''}',
                                    style: TextStyle(
                                        color: textSecondary, fontSize: 11),
                                  ),
                                  trailing: PermissionGate(
                                    anyOf: const [
                                      'roles_permissions.feature.rollback',
                                      'roles_permissions.feature.publish',
                                    ],
                                    platformAnyOf: const [
                                      'platform.roles.feature.rollback',
                                      'platform.roles.feature.publish',
                                      'platform.roles.manage',
                                    ],
                                    child: OutlinedButton(
                                      onPressed: () async {
                                        final res = await ApiService().post(
                                          '/admin/institutes/roles/${role['id']}/rollback/${v['id']}',
                                          {},
                                        );
                                        if (res['success'] == true &&
                                            ctx.mounted) {
                                          Navigator.pop(ctx);
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                              content: Text(
                                                  'Rolled back to version v${v['version_num']}'),
                                              backgroundColor:
                                                  const Color(0xFF10B981),
                                            ),
                                          );
                                          onRolledBack();
                                        }
                                      },
                                      child: const Text('Rollback',
                                          style: TextStyle(fontSize: 11)),
                                    ),
                                  ),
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
    ),
  );
}
