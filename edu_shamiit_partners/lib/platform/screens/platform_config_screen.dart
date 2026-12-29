import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

import '../platform_providers.dart';

import 'platform_config_dialogs.dart';

class PlatformConfigScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const PlatformConfigScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<PlatformConfigScreen> createState() =>
      _PlatformConfigScreenState();
}

class _PlatformConfigScreenState extends ConsumerState<PlatformConfigScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  bool _saving = false;
  String? _error;

  List<Map<String, dynamic>> _settings = [];
  List<Map<String, dynamic>> _versions = [];
  Map<String, dynamic> _summary = {};
  final Map<String, Map<String, dynamic>> _draftByKey = {};
  final Map<String, Map<String, TextEditingController>> _secretCtrls = {};

  String _versionFilterKey = 'ALL';
  String _selectedLookupKey = 'INSTITUTE_STATUS';

  // Partner Institute Configuration Selector & Editor
  List<Map<String, dynamic>> _institutes = [];
  String? _selectedInstituteId;
  bool _instLoading = false;
  bool _instSaving = false;
  final TextEditingController _instSysNameCtrl = TextEditingController();
  final TextEditingController _instTimezoneCtrl = TextEditingController();
  final TextEditingController _instDateFormatCtrl = TextEditingController();
  final TextEditingController _instDomainCtrl = TextEditingController();
  final TextEditingController _instAutoLogoutCtrl = TextEditingController();
  bool _inst2fa = false;
  bool _instRenewalReminders = true;

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(
      length: 6,
      vsync: this,
      initialIndex: widget.initialTab.clamp(0, 5),
    );
    _load();
  }

  @override
  void didUpdateWidget(PlatformConfigScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialTab != widget.initialTab) {
      final target = widget.initialTab.clamp(0, 5);
      if (_tabCtrl.index != target) _tabCtrl.animateTo(target);
    }
  }

  @override
  void dispose() {
    for (final m in _secretCtrls.values) {
      for (final c in m.values) {
        c.dispose();
      }
    }
    _instSysNameCtrl.dispose();
    _instTimezoneCtrl.dispose();
    _instDateFormatCtrl.dispose();
    _instDomainCtrl.dispose();
    _instAutoLogoutCtrl.dispose();
    _tabCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadInstituteConfig(String instId) async {
    if (!mounted || instId.isEmpty) return;
    setState(() {
      _selectedInstituteId = instId;
      _instLoading = true;
    });
    try {
      final res = await ApiService().get('/platform/institutes/$instId', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        final inst = d['institute'] is Map
            ? Map<String, dynamic>.from(d['institute'] as Map)
            : Map<String, dynamic>.from(d);
        final cfg = d['configuration'] is Map
            ? Map<String, dynamic>.from(d['configuration'] as Map)
            : (d['system_configuration'] is Map
                ? Map<String, dynamic>.from(d['system_configuration'] as Map)
                : <String, dynamic>{});
        if (!mounted) return;
        setState(() {
          _instSysNameCtrl.text =
              '${cfg['system_name'] ?? inst['name'] ?? ''}';
          _instTimezoneCtrl.text =
              '${cfg['default_timezone'] ?? cfg['timezone'] ?? 'Asia/Kolkata'}';
          _instDateFormatCtrl.text =
              '${cfg['date_format'] ?? 'DD/MM/YYYY'}';
          _instDomainCtrl.text = '${inst['custom_domain'] ?? ''}';
          _instAutoLogoutCtrl.text =
              '${cfg['auto_logout_minutes'] ?? 30}';
          _inst2fa = cfg['enable_two_factor'] == true;
          _instRenewalReminders = cfg['send_renewal_reminders'] != false;
          _instLoading = false;
        });
        return;
      }
    } catch (_) {}
    if (mounted) setState(() => _instLoading = false);
  }

  Future<void> _saveSelectedInstituteConfig() async {
    final instId = _selectedInstituteId;
    if (instId == null || instId.isEmpty) return;
    setState(() => _instSaving = true);
    try {
      final res = await ApiService().put('/platform/institutes/$instId/configuration', {
        'system_name': _instSysNameCtrl.text.trim(),
        'timezone': _instTimezoneCtrl.text.trim(),
        'date_format': _instDateFormatCtrl.text.trim(),
        'custom_domain': _instDomainCtrl.text.trim(),
        'auto_logout_minutes': int.tryParse(_instAutoLogoutCtrl.text.trim()) ?? 30,
        'enable_two_factor': _inst2fa,
        'send_renewal_reminders': _instRenewalReminders,
      });
      if (!mounted) return;
      if (res['success'] == true) {
        showPlatformToast(context, 'Institute configuration updated successfully.');
        await _loadInstituteConfig(instId);
      } else {
        showPlatformToast(
          context,
          '${res['detail'] ?? res['message'] ?? 'Failed to update institute configuration'}',
          isError: true,
        );
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, '$e', isError: true);
    } finally {
      if (mounted) setState(() => _instSaving = false);
    }
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get('/platform/config', useCache: false);
      await ref.read(platformLookupsProvider.notifier).load(force: true);
      if (res['success'] == true && res['data'] is Map) {
        final d = res['data'] as Map;
        final rawSettings = (d['settings'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _draftByKey.clear();
        for (final s in rawSettings) {
          final key = '${s['setting_key']}';
          _draftByKey[key] =
              Map<String, dynamic>.from(s['value_json'] as Map? ?? {});
          final masked =
              (s['secret_masked_fields'] as List<dynamic>? ?? []).map((e) => '$e');
          final mapCtrls = _secretCtrls.putIfAbsent(key, () => {});
          for (final f in masked) {
            mapCtrls.putIfAbsent(f, () => TextEditingController());
            mapCtrls[f]!.clear();
          }
        }
        if (!mounted) return;
        setState(() {
          _settings = rawSettings;
          _versions = (d['versions'] as List<dynamic>? ?? [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          _summary = Map<String, dynamic>.from(d['summary'] as Map? ?? {});
          _loading = false;
        });
        try {
          final instRes = await ApiService().get(
            '/platform/institutes',
            query: {'page_size': '100'},
            useCache: false,
          );
          final rawInsts = (instRes['data']?['items'] ??
                  instRes['items'] ??
                  instRes['data'] ??
                  []) as List<dynamic>;
          final instList = rawInsts
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
          if (mounted) {
            setState(() => _institutes = instList);
            if (instList.isNotEmpty) {
              final targetId = (_selectedInstituteId != null &&
                      instList.any((i) => '${i['id']}' == _selectedInstituteId))
                  ? _selectedInstituteId!
                  : '${instList.first['id']}';
              await _loadInstituteConfig(targetId);
            }
          }
        } catch (_) {}
      } else {
        if (!mounted) return;
        setState(() {
          _loading = false;
          _error = 'Unexpected configuration response.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  Map<String, dynamic>? _settingMeta(String key) {
    for (final s in _settings) {
      if ('${s['setting_key']}' == key) return s;
    }
    return null;
  }

  Map<String, dynamic> _draft(String key) =>
      _draftByKey.putIfAbsent(key, () => <String, dynamic>{});

  Future<void> _saveNamespace(
    String key, {
    String? defaultNote,
  }) async {
    setState(() => _saving = true);
    try {
      final payload = Map<String, dynamic>.from(_draft(key));
      final secCtrls = _secretCtrls[key] ?? {};
      secCtrls.forEach((field, ctrl) {
        final v = ctrl.text.trim();
        if (v.isNotEmpty) {
          payload[field] = v;
        }
      });
      await ApiService().put('/platform/config/$key', {
        'value_json': payload,
        'change_note': defaultNote ?? 'Updated $key via Global Control Plane',
      });
      if (mounted) {
        showPlatformToast(context, '$key saved & committed to version history.');
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _testProvider(String key) async {
    setState(() => _saving = true);
    try {
      final res = await ApiService().post('/platform/config/$key/test-connection', {});
      final data = Map<String, dynamic>.from(res['data'] as Map? ?? {});
      if (mounted) {
        await showProviderTestResultDialog(context, result: data);
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _rollbackVersion(Map<String, dynamic> ver) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Rollback ${ver['setting_key']} to v${ver['version']}?',
      message:
          'Creates a new active revision restoring the configuration snapshot from v${ver['version']}.',
      confirmLabel: 'Confirm Rollback',
      confirmColor: Theme.of(context).colorScheme.primary,
    );
    if (!confirm) return;
    setState(() => _saving = true);
    try {
      await ApiService().post(
        '/platform/config/${ver['setting_key']}/rollback/${ver['version']}',
        {},
      );
      if (mounted) showPlatformToast(context, 'Configuration rolled back.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void _exportJsonSnapshot() {
    final snap = const JsonEncoder.withIndent('  ').convert({
      'summary': _summary,
      'settings': _settings,
    });
    downloadFile(snap, 'edushamiit_global_config_snapshot.json');
    showPlatformToast(context, 'Global configuration JSON exported.');
  }

  Color _parseHexColor(String? hex, Color fallback) {
    final clean = (hex ?? '').replaceAll('#', '').trim();
    if (clean.length == 6) {
      final v = int.tryParse('FF$clean', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  static const _tabPermKeys = [
    'platform.configuration.screen.main.tab.general_branding.view',
    'platform.configuration.screen.main.tab.security_api.view',
    'platform.configuration.screen.main.tab.providers_gateways.view',
    'platform.configuration.screen.main.tab.operations_flags.view',
    'platform.configuration.screen.main.tab.version_history.view',
    'platform.configuration.screen.main.tab.lookups.view',
  ];

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;
    final lookups = ref.watch(platformLookupsProvider);
    final pAuth = ref.watch(platformAuthProvider);
    final canUpdate = pAuth.canUpdate('platform.configuration.screen.main');

    final nsCount = _summary['total_namespaces'] ?? _settings.length;
    final revCount = _summary['total_versions'] ?? _versions.length;
    final maintEnabled = _summary['maintenance_enabled'] == true ||
        _draft('maintenance_mode')['enabled'] == true;
    final mfaEnforced = _summary['mfa_enforced'] == true ||
        _draft('security_defaults')['enforce_platform_mfa'] == true;
    final ffEnabled = _summary['feature_flags_enabled'] ?? 0;
    final ffTotal = _summary['feature_flags_total'] ?? 0;

    final visibleIndices = [
      for (int i = 0; i < _tabPermKeys.length; i++)
        if (pAuth.canViewTab(_tabPermKeys[i])) i,
    ];
    if (visibleIndices.isEmpty) {
      return const PlatformEmptyState(
        title: 'Access Restricted',
        subtitle: 'No Global Configuration tabs are enabled for your role.',
        icon: Icons.lock_outline_rounded,
      );
    }
    final activeOrigIdx = visibleIndices.contains(_tabCtrl.index)
        ? _tabCtrl.index
        : visibleIndices.first;
    final initialVisiblePos = visibleIndices.indexOf(activeOrigIdx);

    return DefaultTabController(
      key: ValueKey('config_${visibleIndices.join("_")}_$initialVisiblePos'),
      length: visibleIndices.length,
      initialIndex: initialVisiblePos >= 0 ? initialVisiblePos : 0,
      child: Builder(builder: (tabCtx) {
        final tabController = DefaultTabController.of(tabCtx);
        const allTabItems = [
          PlatformTabItem('General & Branding', icon: Icons.palette_outlined),
          PlatformTabItem('Security & API', icon: Icons.shield_outlined),
          PlatformTabItem('Providers & Gateways', icon: Icons.hub_outlined),
          PlatformTabItem('Operations & Flags', icon: Icons.toggle_on_outlined),
          PlatformTabItem('Version History', icon: Icons.history_rounded),
          PlatformTabItem('Lookups', icon: Icons.list_alt_rounded),
        ];
        final allTabViews = [
          _buildBrandingAndDefaultsTab(primary),
          _buildSecurityAndApiTab(primary),
          _buildProvidersTab(primary),
          _buildOperationsAndFlagsTab(primary),
          _buildVersionsTab(primary),
          _buildLookupsTab(lookups),
        ];

        return PlatformTabbedScaffold(
      loading: _loading && _summary.isEmpty,
      error: _summary.isEmpty ? _error : null,
      onRetry: _load,
      headerWidgets: [
                PlatformPageHeader(
                  eyebrow: 'Platform Governance',
                  title: 'Global Configuration & Control Plane',
                  subtitle:
                      'White-label branding, Zero-Trust security, provider diagnostics, kill-switches, and instant snapshot rollback.',
                  icon: Icons.tune_rounded,
                  isLoading: _loading || _saving,
                  onRefresh: _load,
                  actions: [
                    PlatformPageHeader.secondaryButton(
                      context: context,
                      onPressed: _exportJsonSnapshot,
                      icon: Icons.download_rounded,
                      label: 'Export JSON',
                    ),
                    if (visibleIndices.contains(4))
                      PlatformPageHeader.primaryButton(
                        onPressed: () {
                          final pos = visibleIndices.indexOf(4);
                          if (pos >= 0) tabController.animateTo(pos);
                        },
                        icon: Icons.history_rounded,
                        label: 'Audit & Rollback',
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                LayoutBuilder(
                  builder: (ctx, c) {
                    final w = c.maxWidth;
                    final cols = w >= 1200 ? 5 : (w >= 760 ? 3 : 2);
                    final cardW = (w - (cols - 1) * 10) / cols;
                    return Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: [
                        SizedBox(
                          width: cardW,
                          child: PlatformKpiCard(
                            label: 'Config Namespaces',
                            value: '$nsCount Active',
                            sublabel: '$revCount version snapshots',
                            icon: Icons.layers_rounded,
                            color: primary,
                          ),
                        ),
                        SizedBox(
                          width: cardW,
                          child: PlatformKpiCard(
                            label: 'Platform Status',
                            value: maintEnabled ? 'MAINTENANCE' : 'OPERATIONAL',
                            sublabel: maintEnabled
                                ? 'Tenant traffic gated'
                                : 'All tenant cells live',
                            icon: maintEnabled
                                ? Icons.engineering_rounded
                                : Icons.check_circle_rounded,
                            color: maintEnabled
                                ? const Color(0xFFF59E0B)
                                : const Color(0xFF10B981),
                          ),
                        ),
                        SizedBox(
                          width: cardW,
                          child: PlatformKpiCard(
                            label: 'Zero-Trust Auth',
                            value: mfaEnforced ? 'MFA Enforced' : 'Standard',
                            sublabel:
                                '${_draft('security_defaults')['rate_limit_rpm'] ?? 120} RPM API guard',
                            icon: Icons.security_rounded,
                            color: mfaEnforced
                                ? const Color(0xFF10B981)
                                : const Color(0xFF3B82F6),
                          ),
                        ),
                        SizedBox(
                          width: cardW,
                          child: PlatformKpiCard(
                            label: 'Feature Kill-Switches',
                            value: '$ffEnabled / $ffTotal Live',
                            sublabel: 'Global SaaS capability flags',
                            icon: Icons.toggle_on_rounded,
                            color: const Color(0xFF8B5CF6),
                          ),
                        ),
                        SizedBox(
                          width: cardW,
                          child: PlatformKpiCard(
                            label: 'Gateway & Vault',
                            value: '${_summary['payment_mode'] ?? 'TEST'} Mode',
                            sublabel:
                                '${_summary['vault_secrets_count'] ?? 0} vault secrets active',
                            icon: Icons.vpn_key_rounded,
                            color: const Color(0xFF0EA5E9),
                          ),
                        ),
                      ],
                    );
                  },
                ),
                const SizedBox(height: 12),
      ],
      tabBar: PlatformTabBar(
        controller: tabController,
        onTap: (pos) {
          if (pos >= 0 && pos < visibleIndices.length) {
            final orig = visibleIndices[pos];
            if (_tabCtrl.index != orig) _tabCtrl.animateTo(orig);
            syncAdminTabUrl('/platform/config', orig);
            context.go('/platform/config?tab=$orig');
          }
        },
        tabs: [for (final orig in visibleIndices) allTabItems[orig]],
      ),
      body: Builder(
        builder: (ctx) {
          final showRail = MediaQuery.sizeOf(ctx).width >= 1220;
          final tabView = TabBarView(
            controller: tabController,
            children: [for (final orig in visibleIndices) allTabViews[orig]],
          );
          if (!showRail) {
            return tabView;
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 7, child: tabView),
              const SizedBox(width: 16),
              SizedBox(
                width: 330,
                child: SingleChildScrollView(
                  child: _buildControlPlaneSideRail(primary, canUpdate: canUpdate),
                ),
              ),
            ],
          );
        },
      ),
    );
      }),
    );
  }

  Widget _buildBrandingAndDefaultsTab(Color primary) {
    final branding = _draft('branding');
    final acad = _draft('academic_defaults');
    final brandColor = _parseHexColor('${branding['primary_color']}', primary);
    final accentColor =
        _parseHexColor('${branding['accent_color']}', const Color(0xFF06B6D4));

    return SingleChildScrollView(
      child: Column(
        children: [
          if (_institutes.isNotEmpty) ...[
            PlatformSectionCard(
              title: 'Institute Configuration & Domain Overrides',
              subtitle:
                  'Select any owned institute to configure portal title, timezone, security policy, and custom domain directly.',
              trailing: [
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: () => context.go('/platform/website'),
                  icon: Icons.public_rounded,
                  label: 'Public Website CMS',
                ),
                if (_selectedInstituteId != null)
                  PlatformPageHeader.secondaryButton(
                    context: context,
                    onPressed: () =>
                        context.go('/platform/institutes/$_selectedInstituteId'),
                    icon: Icons.open_in_new_rounded,
                    label: 'Full Institute Console',
                  ),
                PlatformPageHeader.primaryButton(
                  onPressed: _instSaving || _instLoading
                      ? null
                      : _saveSelectedInstituteConfig,
                  icon: Icons.save_rounded,
                  label: _instSaving ? 'Saving...' : 'Save Institute Config',
                ),
              ],
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      SizedBox(
                        width: 300,
                        child: AppSearchableDropdownFormField<String>(
                          value: _selectedInstituteId,
                          labelText: 'Select Institute',
                          items: _institutes.map((i) => '${i['id']}').toList(),
                          itemLabel: (id) {
                            final match = _institutes.firstWhere(
                              (e) => '${e['id']}' == id,
                              orElse: () => const {},
                            );
                            final name = '${match['name'] ?? id}';
                            final code = '${match['code'] ?? ''}'.trim();
                            return code.isEmpty ? name : '$name ($code)';
                          },
                          onChanged: (v) {
                            if (v != null && v != _selectedInstituteId) {
                              _loadInstituteConfig(v);
                            }
                          },
                        ),
                      ),
                      SizedBox(
                        width: 240,
                        child: TextField(
                          controller: _instSysNameCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Institute Portal Title',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 210,
                        child: TextField(
                          controller: _instTimezoneCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Institute Timezone',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _instDateFormatCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Date Format',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 250,
                        child: TextField(
                          controller: _instDomainCtrl,
                          decoration: const InputDecoration(
                            labelText: 'Custom Domain / Subdomain',
                          ),
                        ),
                      ),
                      SizedBox(
                        width: 170,
                        child: TextField(
                          controller: _instAutoLogoutCtrl,
                          keyboardType: TextInputType.number,
                          decoration: const InputDecoration(
                            labelText: 'Auto Logout (Min)',
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 18,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppGradientSwitch(
                            value: _inst2fa,
                            onChanged: (v) => setState(() => _inst2fa = v),
                          ),
                          const Text('Enforce 2FA for Institute Admins',
                              style: TextStyle(fontSize: 13)),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          AppGradientSwitch(
                            value: _instRenewalReminders,
                            onChanged: (v) =>
                                setState(() => _instRenewalReminders = v),
                          ),
                          const Text('Automated Renewal Reminders',
                              style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],
          PlatformSectionCard(
            title: 'White-Label Brand Identity',
            subtitle:
                'Version v${_settingMeta('branding')?['version'] ?? 1} • Applied across Cloud Console, Email headers, and Onboarding portals',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed: _saving ? null : () => _saveNamespace('branding'),
                  icon: Icons.save_rounded,
                  label: 'Save Branding',
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _fieldBox(
                      label: 'Platform Name',
                      initial: '${branding['platform_name'] ?? 'EduSHAMIIT Cloud'}',
                      width: 260,
                      onChanged: (v) => branding['platform_name'] = v,
                    ),
                    _fieldBox(
                      label: 'Support Email',
                      initial:
                          '${branding['support_email'] ?? 'support@edushamiit.com'}',
                      width: 260,
                      onChanged: (v) => branding['support_email'] = v,
                    ),
                    _fieldBox(
                      label: 'Platform Tagline',
                      initial:
                          '${branding['tagline'] ?? 'Enterprise Multi-Tenant Institute ERP SaaS'}',
                      width: 360,
                      onChanged: (v) => branding['tagline'] = v,
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    _fieldBox(
                      label: 'Primary Hex (#)',
                      initial: '${branding['primary_color'] ?? '#10B981'}',
                      width: 170,
                      onChanged: (v) => setState(() => branding['primary_color'] = v),
                    ),
                    _fieldBox(
                      label: 'Accent Hex (#)',
                      initial: '${branding['accent_color'] ?? '#06B6D4'}',
                      width: 170,
                      onChanged: (v) => setState(() => branding['accent_color'] = v),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [brandColor, accentColor]),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Text(
                        'Live Brand Gradient Preview',
                        style: TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w700,
                            fontSize: 12),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'Regional Locale & Onboarding Defaults',
            subtitle:
                'Version v${_settingMeta('academic_defaults')?['version'] ?? 1} • Default settings provisioned to newly onboarded institutes',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('academic_defaults'),
                  icon: Icons.save_rounded,
                  label: 'Save Defaults',
                ),
            ],
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                SizedBox(
                  width: 240,
                  child: AppSearchableDropdownFormField<String>(
                    value: '${acad['default_timezone'] ?? 'Asia/Kolkata'}',
                    labelText: 'Default Timezone',
                    items: ref.watch(platformLookupsProvider).codesFor(
                      'TIMEZONE',
                      fallback: const [
                        'Asia/Kolkata',
                        'UTC',
                        'Asia/Singapore',
                        'Asia/Dubai',
                        'America/New_York',
                      ],
                    ),
                    onChanged: (v) {
                      if (v != null) setState(() => acad['default_timezone'] = v);
                    },
                  ),
                ),
                SizedBox(
                  width: 210,
                  child: AppSearchableDropdownFormField<String>(
                    value: '${acad['default_date_format'] ?? 'DD/MM/YYYY'}',
                    labelText: 'Date Format',
                    items: ref.watch(platformLookupsProvider).codesFor(
                      'DATE_FORMAT',
                      fallback: const [
                        'DD/MM/YYYY',
                        'YYYY-MM-DD',
                        'MM/DD/YYYY',
                      ],
                    ),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => acad['default_date_format'] = v);
                      }
                    },
                  ),
                ),
                _fieldBox(
                  label: 'Default Academic Year',
                  initial: '${acad['default_academic_year'] ?? '2026-2027'}',
                  width: 190,
                  onChanged: (v) => acad['default_academic_year'] = v,
                ),
                _fieldBox(
                  label: 'Default Trial (Days)',
                  initial: '${acad['default_trial_days'] ?? 14}',
                  width: 170,
                  keyboardType: TextInputType.number,
                  onChanged: (v) =>
                      acad['default_trial_days'] = int.tryParse(v) ?? 14,
                ),
                _fieldBox(
                  label: 'Grace Period (Days)',
                  initial: '${acad['default_grace_days'] ?? 7}',
                  width: 170,
                  keyboardType: TextInputType.number,
                  onChanged: (v) =>
                      acad['default_grace_days'] = int.tryParse(v) ?? 7,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSecurityAndApiTab(Color primary) {
    final sec = _draft('security_defaults');
    final api = _draft('api_settings');

    return SingleChildScrollView(
      child: Column(
        children: [
          PlatformSectionCard(
            title: 'Zero-Trust Authentication & Support Session Guardrails',
            subtitle:
                'Version v${_settingMeta('security_defaults')?['version'] ?? 1} • Enforced across all Platform Owners, Admins & Support Engineers',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('security_defaults'),
                  icon: Icons.save_rounded,
                  label: 'Save Security Policy',
                ),
            ],
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enforce Mandatory MFA for Platform Users'),
                  subtitle: const Text(
                      'Require TOTP 2FA challenge on every platform login'),
                  value: sec['enforce_platform_mfa'] == true,
                  onChanged: (v) =>
                      setState(() => sec['enforce_platform_mfa'] = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                      'Require Institute Approval for Sensitive Support Sessions'),
                  subtitle: const Text(
                      'Institute Admins must explicitly grant access before viewing sensitive tenant records'),
                  value: sec['require_approval_for_sensitive'] != false,
                  onChanged: (v) => setState(
                      () => sec['require_approval_for_sensitive'] = v),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _fieldBox(
                      label: 'Max Failed Logins',
                      initial: '${sec['max_failed_logins'] ?? 5}',
                      width: 175,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          sec['max_failed_logins'] = int.tryParse(v) ?? 5,
                    ),
                    _fieldBox(
                      label: 'Lockout Duration (mins)',
                      initial: '${sec['lockout_minutes'] ?? 15}',
                      width: 190,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          sec['lockout_minutes'] = int.tryParse(v) ?? 15,
                    ),
                    _fieldBox(
                      label: 'API Rate Limit (RPM)',
                      initial: '${sec['rate_limit_rpm'] ?? 120}',
                      width: 185,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          sec['rate_limit_rpm'] = int.tryParse(v) ?? 120,
                    ),
                    _fieldBox(
                      label: 'Support Session Default (m)',
                      initial:
                          '${sec['support_session_default_minutes'] ?? 30}',
                      width: 205,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => sec['support_session_default_minutes'] =
                          int.tryParse(v) ?? 30,
                    ),
                    _fieldBox(
                      label: 'Support Session Max (m)',
                      initial: '${sec['support_session_max_minutes'] ?? 120}',
                      width: 200,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => sec['support_session_max_minutes'] =
                          int.tryParse(v) ?? 120,
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'API Gateway & Audit Retention Policy',
            subtitle:
                'Version v${_settingMeta('api_settings')?['version'] ?? 1} • CORS rules, webhook retries & telemetry log retention',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed: _saving ? null : () => _saveNamespace('api_settings'),
                  icon: Icons.save_rounded,
                  label: 'Save API Policy',
                ),
            ],
            child: Column(
              children: [
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Strict Origin CORS Enforcement'),
                  subtitle: const Text(
                      'Block unknown browser origins from calling control-plane APIs'),
                  value: api['cors_strict'] == true,
                  onChanged: (v) => setState(() => api['cors_strict'] = v),
                ),
                const SizedBox(height: 10),
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _fieldBox(
                      label: 'API Version Tag',
                      initial: '${api['api_version'] ?? 'v1'}',
                      width: 160,
                      onChanged: (v) => api['api_version'] = v,
                    ),
                    _fieldBox(
                      label: 'Webhook Retry Attempts',
                      initial: '${api['webhook_retry_attempts'] ?? 3}',
                      width: 200,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          api['webhook_retry_attempts'] = int.tryParse(v) ?? 3,
                    ),
                    _fieldBox(
                      label: 'Audit Log Retention (Days)',
                      initial: '${api['audit_retention_days'] ?? 365}',
                      width: 210,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          api['audit_retention_days'] = int.tryParse(v) ?? 365,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildProvidersTab(Color primary) {
    final pay = _draft('payment_gateway');
    final mail = _draft('email_provider');
    final sms = _draft('sms_provider');
    final ai = _draft('ai_provider');

    return SingleChildScrollView(
      child: Column(
        children: [
          PlatformSectionCard(
            title: 'Payment Gateway (Razorpay / Stripe Billing)',
            subtitle:
                'Version v${_settingMeta('payment_gateway')?['version'] ?? 1} • SaaS invoice checkout, UPI AutoPay & GST configuration',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main')) ...[
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: _saving ? null : () => _testProvider('payment_gateway'),
                  icon: Icons.bolt_rounded,
                  label: 'Test Connection',
                ),
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('payment_gateway'),
                  icon: Icons.save_rounded,
                  label: 'Save Gateway',
                ),
              ],
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    SizedBox(
                      width: 180,
                      child: AppSearchableDropdownFormField<String>(
                        value: '${pay['provider'] ?? 'RAZORPAY'}',
                        labelText: 'Gateway Provider',
                        items: ref.watch(platformLookupsProvider).codesFor(
                          'PAYMENT_GATEWAY',
                          fallback: const ['RAZORPAY', 'STRIPE', 'CASHFREE'],
                        ),
                        onChanged: (v) {
                          if (v != null) setState(() => pay['provider'] = v);
                        },
                      ),
                    ),
                    SizedBox(
                      width: 150,
                      child: AppSearchableDropdownFormField<String>(
                        value: '${pay['mode'] ?? 'test'}',
                        labelText: 'Environment Mode',
                        items: ref.watch(platformLookupsProvider).codesFor(
                          'GATEWAY_ENV_MODE',
                          fallback: const ['test', 'live'],
                        ),
                        onChanged: (v) {
                          if (v != null) setState(() => pay['mode'] = v);
                        },
                      ),
                    ),
                    _fieldBox(
                      label: 'Currency Code',
                      initial: '${pay['currency'] ?? 'INR'}',
                      width: 140,
                      onChanged: (v) => pay['currency'] = v.toUpperCase(),
                    ),
                    _fieldBox(
                      label: 'Default GST / Tax %',
                      initial: '${pay['tax_percent'] ?? 18}',
                      width: 160,
                      keyboardType: TextInputType.number,
                      onChanged: (v) =>
                          pay['tax_percent'] = double.tryParse(v) ?? 18.0,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable UPI AutoPay & Instant QR Settlement'),
                  value: pay['upi_enabled'] != false,
                  onChanged: (v) => setState(() => pay['upi_enabled'] = v),
                ),
                _secretFieldsRow('payment_gateway', pay),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'Email Delivery Relay (SMTP / Transactional Mail)',
            subtitle:
                'Version v${_settingMeta('email_provider')?['version'] ?? 1} • Institute invitations, DPDP alerts & invoice dunning dispatch',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main')) ...[
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: _saving ? null : () => _testProvider('email_provider'),
                  icon: Icons.bolt_rounded,
                  label: 'Test Relay',
                ),
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('email_provider'),
                  icon: Icons.save_rounded,
                  label: 'Save Email',
                ),
              ],
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _fieldBox(
                      label: 'SMTP Host',
                      initial: '${mail['host'] ?? 'mail.shamiit.com'}',
                      width: 240,
                      onChanged: (v) => mail['host'] = v,
                    ),
                    _fieldBox(
                      label: 'Port',
                      initial: '${mail['port'] ?? 465}',
                      width: 110,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => mail['port'] = int.tryParse(v) ?? 465,
                    ),
                    _fieldBox(
                      label: 'Sender Name',
                      initial: '${mail['sender_name'] ?? 'EduSHAMIIT'}',
                      width: 220,
                      onChanged: (v) => mail['sender_name'] = v,
                    ),
                    _fieldBox(
                      label: 'Sender Email',
                      initial:
                          '${mail['sender_email'] ?? 'support@shamiit.com'}',
                      width: 240,
                      onChanged: (v) => mail['sender_email'] = v,
                    ),
                  ],
                ),
                const SizedBox(height: 10),
                _secretFieldsRow('email_provider', mail),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'SMS & Shami AI Assistant Providers',
            subtitle:
                'DLT SMS Gateway routing + Gemini / Vertex AI model configuration',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main')) ...[
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: _saving ? null : () => _testProvider('ai_provider'),
                  icon: Icons.psychology_rounded,
                  label: 'Test Shami AI',
                ),
                PlatformPageHeader.primaryButton(
                  onPressed: _saving
                      ? null
                      : () async {
                          await _saveNamespace('sms_provider');
                          await _saveNamespace('ai_provider');
                        },
                  icon: Icons.save_rounded,
                  label: 'Save SMS & AI',
                ),
              ],
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  children: [
                    _fieldBox(
                      label: 'SMS Gateway Provider',
                      initial: '${sms['provider'] ?? 'SHAMIIT_SMS_GATEWAY'}',
                      width: 220,
                      onChanged: (v) => sms['provider'] = v,
                    ),
                    _fieldBox(
                      label: 'DLT Sender ID',
                      initial: '${sms['sender_id'] ?? 'EDUSHM'}',
                      width: 150,
                      onChanged: (v) => sms['sender_id'] = v,
                    ),
                    SizedBox(
                      width: 210,
                      child: AppSearchableDropdownFormField<String>(
                        value: '${ai['model'] ?? 'gemini-2.5-flash'}',
                        labelText: 'Shami AI Default Model',
                        items: ref.watch(platformLookupsProvider).codesFor(
                          'AI_MODEL',
                          fallback: const [
                            'gemini-2.5-flash',
                            'gemini-2.5-pro',
                            'gemini-2.0-flash',
                          ],
                        ),
                        onChanged: (v) {
                          if (v != null) setState(() => ai['model'] = v);
                        },
                      ),
                    ),
                    _fieldBox(
                      label: 'RAG Top-K Chunks',
                      initial: '${ai['rag_top_k'] ?? 8}',
                      width: 160,
                      keyboardType: TextInputType.number,
                      onChanged: (v) => ai['rag_top_k'] = int.tryParse(v) ?? 8,
                    ),
                  ],
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('SMS Dispatch Gateway Enabled'),
                  value: sms['enabled'] != false,
                  onChanged: (v) => setState(() => sms['enabled'] = v),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOperationsAndFlagsTab(Color primary) {
    final maint = _draft('maintenance_mode');
    final flags = _draft('feature_flags');
    final maintOn = maint['enabled'] == true;

    const flagLabels = {
      'ai_assistant_enabled': (
        'Shami AI Assistant & RAG Copilot',
        'Enable live AI intelligence chat & platform analytics copilot'
      ),
      'live_classes_enabled': (
        'Live WebRTC Classes & Recording',
        'Global kill-switch for real-time audio/video virtual classrooms'
      ),
      'gps_tracking_enabled': (
        'Fleet & Live Bus Telemetry',
        'Enable institute bus live tracking streams across transport tenants'
      ),
      'upi_autopay_enabled': (
        'Automated UPI Payment Bridge',
        'Allow QR & mandate fee settlements on institute billing portals'
      ),
      'multi_sim_sms_enabled': (
        'Multi-SIM Hardware SMS Relay',
        'Route transactional alerts through tenant-paired SIM gateways'
      ),
      'custom_reports_enabled': (
        'Report Studio & Custom Templates',
        'Allow tenants to compile dynamic mark-sheets & certificates'
      ),
      'self_serve_onboarding': (
        'Self-Serve Trial Onboarding',
        'Permit public institute signups and trial activation links'
      ),
      'beta_dpdp_automation': (
        'Automated DPDP Erasure Engine',
        'Enable dependency scanning and automated DSAR timers'
      ),
    };

    return SingleChildScrollView(
      child: Column(
        children: [
          PlatformSectionCard(
            title: 'Global Maintenance Mode & Incident Banner',
            subtitle:
                'Safely gate institute tenant traffic during planned database migrations or emergency maintenance',
            trailing: [
              PlatformStatusBadge(maintOn ? 'maintenance' : 'healthy'),
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('maintenance_mode'),
                  icon: Icons.save_rounded,
                  label: 'Apply Maintenance',
                ),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (maintOn)
                  Container(
                    padding: const EdgeInsets.all(12),
                    margin: const EdgeInsets.only(bottom: 12),
                    decoration: BoxDecoration(
                      color: const Color(0xFFF59E0B).withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFFF59E0B).withValues(alpha: 0.45),
                      ),
                    ),
                    child: Text(
                      'ACTIVE BANNER: ${maint['message'] ?? 'Scheduled platform maintenance is underway.'}',
                      style: const TextStyle(fontWeight: FontWeight.w600),
                    ),
                  ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable Global Maintenance Mode'),
                  subtitle: const Text(
                      'Returns structured 503 maintenance notice to tenant ERP traffic'),
                  value: maintOn,
                  onChanged: (v) => setState(() => maint['enabled'] = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Allow Platform Owners Bypass'),
                  subtitle: const Text(
                      'Permit Platform Owners & Super Admins to inspect tenants during maintenance'),
                  value: maint['allow_platform_owners'] != false,
                  onChanged: (v) =>
                      setState(() => maint['allow_platform_owners'] = v),
                ),
                const SizedBox(height: 8),
                TextFormField(
                  initialValue: '${maint['message'] ?? ''}',
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Public 503 Maintenance Notice & ETR',
                  ),
                  onChanged: (v) => maint['message'] = v,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'Global Feature Flags & Capability Kill-Switches',
            subtitle:
                'Instant fleet-wide capability toggles across all EduSHAMIIT tenant instances',
            trailing: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed:
                      _saving ? null : () => _saveNamespace('feature_flags'),
                  icon: Icons.save_rounded,
                  label: 'Save Feature Flags',
                ),
            ],
            child: Column(
              children: flagLabels.entries.map((e) {
                final on = flags[e.key] != false;
                return SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    e.value.$1,
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(e.value.$2),
                  value: on,
                  onChanged: (v) => setState(() => flags[e.key] = v),
                );
              }).toList(),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildVersionsTab(Color primary) {
    final keys = ['ALL', ..._settings.map((s) => '${s['setting_key']}')];
    final filtered = _versions.where((v) {
      if (_versionFilterKey == 'ALL') return true;
      return '${v['setting_key']}' == _versionFilterKey;
    }).toList();

    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 240,
                child: AppSearchableDropdown<String>(
                  value: keys.contains(_versionFilterKey)
                      ? _versionFilterKey
                      : 'ALL',
                  label: 'Filter Namespace',
                  items: keys,
                  onChanged: (v) {
                    if (v != null) setState(() => _versionFilterKey = v);
                  },
                ),
              ),
              Text(
                'Showing ${filtered.length} revision(s)',
                style: TextStyle(
                    fontSize: 12.5,
                    color: Theme.of(context).colorScheme.onSurfaceVariant),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: filtered.length,
            separatorBuilder: (_, __) => const SizedBox(height: 8),
            itemBuilder: (ctx, i) {
              final v = filtered[i];
              return PlatformSectionCard(
                title: '${v['setting_key']} • v${v['version']}',
                subtitle:
                    '${v['change_note'] ?? 'Revision snapshot'} • By: ${v['changed_by_email'] ?? v['changed_by_name'] ?? 'System'} • ${'${v['created_at'] ?? ''}'.split('.').first}',
                trailing: [
                  OutlinedButton.icon(
                    icon: const Icon(Icons.compare_arrows_rounded, size: 16),
                    label: const Text('Inspect Diff'),
                    onPressed: () async {
                      final doRollback = await showVersionDiffDialog(
                        context,
                        versionEntry: v,
                        currentSetting: _settingMeta('${v['setting_key']}'),
                      );
                      if (doRollback) {
                        await _rollbackVersion(v);
                      }
                    },
                  ),
                  if (ref.watch(platformAuthProvider).canUpdate('platform.configuration.screen.main'))
                    TextButton(
                      onPressed: () => _rollbackVersion(v),
                      child: const Text('Rollback'),
                    ),
                ],
                child: const SizedBox.shrink(),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildLookupsTab(PlatformLookupsState lookups) {
    final keyList = lookups.byKey.keys.toList()..sort();
    final activeValues = lookups.optionsFor(_selectedLookupKey);

    return Column(
      children: [
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (keyList.isNotEmpty)
              SizedBox(
                width: 280,
                child: AppSearchableDropdown<String>(
                  value: keyList.contains(_selectedLookupKey)
                      ? _selectedLookupKey
                      : keyList.first,
                  label: 'Lookup Key',
                  items: keyList,
                  onChanged: (v) {
                    if (v != null) setState(() => _selectedLookupKey = v);
                  },
                ),
              ),
            ShamiitRouteLink(
              route: '/platform/lookups',
              onTapOverride: () => context.go('/platform/lookups'),
              child: PlatformPageHeader.secondaryButton(
                context: context,
                onPressed: () => context.go('/platform/lookups'),
                icon: Icons.open_in_new_rounded,
                label: 'Full Lookup Console',
              ),
            ),
            PlatformPageHeader.primaryButton(
              onPressed: () async {
                final ok = await showAddLookupOptionDialog(
                  context,
                  lookupKey: _selectedLookupKey,
                );
                if (ok && mounted) {
                  showPlatformToast(context, 'Lookup value added.');
                  await _load();
                }
              },
              icon: Icons.add,
              label: 'Add Option',
            ),
          ],
        ),
        const SizedBox(height: 12),
        Expanded(
          child: ListView.separated(
            itemCount: activeValues.length,
            separatorBuilder: (_, __) => const SizedBox(height: 6),
            itemBuilder: (ctx, i) {
              final v = activeValues[i];
              return Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  title: Text(v.label,
                      style: const TextStyle(fontWeight: FontWeight.w600)),
                  subtitle: Text('Code: ${v.code} • Sort Order: ${v.sortOrder}'),
                  trailing: const PlatformStatusBadge('active'),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildControlPlaneSideRail(Color primary, {bool canUpdate = true}) {
    final maintOn = _summary['maintenance_enabled'] == true;
    return Column(
      children: [
        PlatformSectionCard(
          title: 'Control Plane Status',
          subtitle: 'Live cluster enforcement & secret bindings',
          child: Column(
            children: [
              _railRow('Traffic State', maintOn ? 'MAINTENANCE' : 'OPERATIONAL',
                  maintOn ? const Color(0xFFF59E0B) : const Color(0xFF10B981)),
              _railRow('Gateway Mode', '${_summary['payment_mode'] ?? 'TEST'}',
                  const Color(0xFF3B82F6)),
              _railRow(
                  'Vault Bindings',
                  '${_summary['vault_secrets_count'] ?? 0} Keys',
                  primary),
            ],
          ),
        ),
        const SizedBox(height: 14),
        PlatformSectionCard(
          title: 'Quick Provider Diagnostics',
          subtitle: 'Verify external relays without modifying live state',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final p in const [
                ('email_provider', 'Test Email SMTP Relay', Icons.mail_outline),
                ('payment_gateway', 'Test Payment Gateway', Icons.payment),
                ('sms_provider', 'Test DLT SMS Gateway', Icons.sms_outlined),
                ('ai_provider', 'Test Shami AI Model', Icons.psychology),
              ])
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: OutlinedButton.icon(
                    onPressed: (!canUpdate || _saving) ? null : () => _testProvider(p.$1),
                    icon: Icon(p.$3, size: 16),
                    label: Align(
                      alignment: Alignment.centerLeft,
                      child: Text(p.$2),
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        PlatformSectionCard(
          title: 'Active Namespaces',
          child: Column(
            children: _settings.map((s) {
              return ListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '${s['setting_key']}',
                  style: GoogleFonts.jetBrainsMono(
                      fontSize: 12, fontWeight: FontWeight.w600),
                ),
                trailing: Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text('v${s['version']}'),
                ),
                onTap: () {
                  final k = '${s['setting_key']}';
                  if (k == 'branding' || k == 'academic_defaults') {
                    _tabCtrl.animateTo(0);
                  } else if (k == 'security_defaults' || k == 'api_settings') {
                    _tabCtrl.animateTo(1);
                  } else if (k == 'maintenance_mode' || k == 'feature_flags') {
                    _tabCtrl.animateTo(3);
                  } else {
                    _tabCtrl.animateTo(2);
                  }
                },
              );
            }).toList(),
          ),
        ),
      ],
    );
  }

  Widget _railRow(String label, String val, Color color) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Text(
              val,
              style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700, color: color),
            ),
          ),
        ],
      ),
    );
  }

  Widget _fieldBox({
    required String label,
    required String initial,
    required double width,
    required ValueChanged<String> onChanged,
    TextInputType? keyboardType,
  }) {
    return SizedBox(
      width: width,
      child: TextFormField(
        key: ValueKey('$label::$initial'),
        initialValue: initial,
        keyboardType: keyboardType,
        decoration: InputDecoration(labelText: label),
        onChanged: onChanged,
      ),
    );
  }

  Widget _secretFieldsRow(String settingKey, Map<String, dynamic> draft) {
    final ctrls = _secretCtrls[settingKey] ?? {};
    if (ctrls.isEmpty) return const SizedBox.shrink();
    final hasSecret = draft['has_api_secret'] == true ||
        draft['has_webhook_secret'] == true;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        children: ctrls.entries.map((e) {
          return SizedBox(
            width: 240,
            child: TextField(
              controller: e.value,
              obscureText: true,
              decoration: InputDecoration(
                labelText: e.key,
                hintText: hasSecret
                    ? 'Configured (leave blank to keep)'
                    : 'Enter secret value...',
                suffixIcon: Icon(
                  hasSecret ? Icons.lock_rounded : Icons.lock_open_rounded,
                  size: 16,
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }
}
