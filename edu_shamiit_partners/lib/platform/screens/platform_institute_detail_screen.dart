import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


import '../platform_providers.dart';

import 'platform_compliance_dialogs.dart';
import 'platform_institute_detail_dialogs.dart';

class PlatformInstituteDetailScreen extends ConsumerStatefulWidget {
  final String instituteId;
  const PlatformInstituteDetailScreen({super.key, required this.instituteId});

  @override
  ConsumerState<PlatformInstituteDetailScreen> createState() =>
      _PlatformInstituteDetailScreenState();
}

class _PlatformInstituteDetailScreenState
    extends ConsumerState<PlatformInstituteDetailScreen>
    with SingleTickerProviderStateMixin {
  late final TabController _tabCtrl;
  bool _loading = true;
  String? _error;
  Map<String, dynamic> _detail = {};
  List<Map<String, dynamic>> _instituteUsers = [];
  List<Map<String, dynamic>> _instituteDomains = [];
  bool _provisioningSsl = false;

  // Profile controllers
  final _nameCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _addressCtrl = TextEditingController();
  final _domainCtrl = TextEditingController();
  final _ownerNameCtrl = TextEditingController();
  final _ownerEmailCtrl = TextEditingController();
  final _ownerPasswordCtrl = TextEditingController();
  bool _obscureOwnerPwd = true;
  final _udiseCtrl = TextEditingController();
  final _billingEmailCtrl = TextEditingController();
  final _primaryColorCtrl = TextEditingController(text: '#10B981');
  String _board = 'CBSE';
  String _academicYear = '2026-27';

  // Configuration controllers
  final _sysNameCtrl = TextEditingController();
  final _timezoneCtrl = TextEditingController(text: '(UTC+05:30) Asia/Kolkata');
  final _dateFormatCtrl = TextEditingController(text: 'May 24, 2025 (MMM DD, YYYY)');
  final _autoLogoutCtrl = TextEditingController(text: '30');
  bool _enable2fa = true;
  bool _renewalReminders = true;
  String _featureCategory = 'All';

  static const _tabs = [
    'Overview',
    'Profile',
    'Users',
    'Subscription',
    'Usage',
    'Features',
    'Configuration',
    'Support',
    'Access History',
    'Agreements',
    'Data Management',
  ];

  @override
  void initState() {
    super.initState();
    _tabCtrl = TabController(length: _tabs.length, vsync: this);
    _load();
  }

  @override
  void dispose() {
    _tabCtrl.dispose();
    _nameCtrl.dispose();
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _addressCtrl.dispose();
    _domainCtrl.dispose();
    _ownerNameCtrl.dispose();
    _ownerEmailCtrl.dispose();
    _ownerPasswordCtrl.dispose();
    _udiseCtrl.dispose();
    _billingEmailCtrl.dispose();
    _primaryColorCtrl.dispose();
    _sysNameCtrl.dispose();
    _timezoneCtrl.dispose();
    _dateFormatCtrl.dispose();
    _autoLogoutCtrl.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _mapList(dynamic raw) {
    return (raw as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get('/platform/institutes/${widget.instituteId}', useCache: false);
      final usersRes = await ApiService().get('/platform/institute-users', query: {'institute_id': widget.instituteId, 'page_size': 100}, useCache: false);
      final domainsRes = await ApiService().get('/platform/domains', query: {'institute_id': widget.instituteId}, useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final d = Map<String, dynamic>.from(res['data'] as Map);
        final s = Map<String, dynamic>.from(d['institute'] as Map? ?? {});
        final cfg = Map<String, dynamic>.from(d['configuration'] as Map? ?? {});
        final branding = Map<String, dynamic>.from(s['branding'] as Map? ?? {});
        final acad = Map<String, dynamic>.from(s['academic_config'] as Map? ?? {});

        _nameCtrl.text = '${s['name'] ?? ''}';
        _emailCtrl.text = '${s['institute_email'] ?? ''}';
        _phoneCtrl.text = '${s['phone'] ?? ''}';
        _addressCtrl.text = '${s['address'] ?? ''}';
        _domainCtrl.text = '${s['custom_domain'] ?? ''}';
        _ownerNameCtrl.text = '${s['owner_name'] ?? ''}';
        _ownerEmailCtrl.text = '${s['owner_email'] ?? ''}';
        _board = '${s['board'] ?? 'CBSE'}';
        _academicYear = '${acad['academic_year'] ?? '2026-27'}';
        _udiseCtrl.text = '${acad['udise_affiliation'] ?? ''}';
        _billingEmailCtrl.text = '${acad['billing_email'] ?? ''}';
        _primaryColorCtrl.text = '${branding['primary_color'] ?? '#10B981'}';

        _sysNameCtrl.text = '${cfg['system_name'] ?? '${s['name'] ?? ''} ERP'}';
        _timezoneCtrl.text = '${cfg['default_timezone'] ?? '(UTC+05:30) Asia/Kolkata'}';
        _dateFormatCtrl.text = '${cfg['date_format'] ?? 'May 24, 2025 (MMM DD, YYYY)'}';
        _autoLogoutCtrl.text = '${cfg['auto_logout_minutes'] ?? 30}';
        _enable2fa = cfg['enable_two_factor'] != false;
        _renewalReminders = s['send_renewal_reminders'] != false;

        setState(() {
          _detail = d;
          _instituteUsers = _mapList(usersRes['data']?['items']);
          _instituteDomains = _mapList(domainsRes['data']?['domains']);
          _loading = false;
        });
      } else {
        setState(() {
          _error = (res['detail'] ?? 'Failed to load institute detail').toString();
          _loading = false;
        });
      }
    } catch (e) {
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  Map<String, dynamic>? _matchedDomainRecord() {
    final host = _domainCtrl.text.trim().toLowerCase();
    if (host.isEmpty) {
      return _instituteDomains.isNotEmpty ? _instituteDomains.first : null;
    }
    for (final d in _instituteDomains) {
      if ((d['domain']?.toString() ?? '').toLowerCase() == host) return d;
    }
    return _instituteDomains.isNotEmpty ? _instituteDomains.first : null;
  }

  void _showDomainProbeToast(String baseMsg, dynamic rawProbe) {
    if (!mounted) return;
    if (rawProbe is Map) {
      final p = Map<String, dynamic>.from(rawProbe);
      final dom = p['domain']?.toString() ?? _domainCtrl.text.trim();
      final tlsSt = p['tls_status']?.toString() ?? '';
      final dnsSt = p['dns_status']?.toString() ?? '';
      final err = p['last_error']?.toString() ?? '';
      if (tlsSt == 'active') {
        showPlatformToast(context, "$baseMsg Let's Encrypt SSL active at https://$dom");
        return;
      }
      if (dom.isNotEmpty) {
        showPlatformToast(
          context,
          '$baseMsg Domain $dom (${dnsSt.isEmpty ? "pending" : dnsSt})${err.isNotEmpty ? ": $err" : ""}',
          isError: dnsSt == 'error' || tlsSt == 'error',
        );
        return;
      }
    }
    showPlatformToast(context, baseMsg);
  }

  Future<void> _saveProfile() async {
    final pwd = _ownerPasswordCtrl.text.trim();
    if (pwd.isNotEmpty && pwd.length < 8) {
      showPlatformToast(context, 'Owner password must be at least 8 characters.', isError: true);
      return;
    }
    try {
      final res = await ApiService().put('/platform/institutes/${widget.instituteId}/profile', {
        'name': _nameCtrl.text.trim(),
        'institute_email': _emailCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'board': _board,
        'custom_domain': _domainCtrl.text.trim(),
        'owner_name': _ownerNameCtrl.text.trim(),
        'owner_email': _ownerEmailCtrl.text.trim(),
        if (pwd.isNotEmpty) 'owner_password': pwd,
        'branding': {'primary_color': _primaryColorCtrl.text.trim().isEmpty ? '#10B981' : _primaryColorCtrl.text.trim()},
        'academic_config': {
          'academic_year': _academicYear,
          'board': _board,
          'udise_affiliation': _udiseCtrl.text.trim(),
          'billing_email': _billingEmailCtrl.text.trim(),
        },
      });
      _ownerPasswordCtrl.clear();
      _showDomainProbeToast(
        pwd.isNotEmpty
            ? 'Institute profile, domain & owner credentials updated.'
            : 'Institute profile, branding & owner email synced.',
        res['data'] is Map ? (res['data'] as Map)['domain_probe'] : null,
      );
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _saveConfiguration() async {
    try {
      final res = await ApiService().put('/platform/institutes/${widget.instituteId}/configuration', {
        'system_name': _sysNameCtrl.text.trim(),
        'timezone': _timezoneCtrl.text.trim(),
        'date_format': _dateFormatCtrl.text.trim(),
        'enable_two_factor': _enable2fa,
        'send_renewal_reminders': _renewalReminders,
        'custom_domain': _domainCtrl.text.trim(),
        'auto_logout_minutes': int.tryParse(_autoLogoutCtrl.text.trim()) ?? 30,
      });
      _showDomainProbeToast(
        'Tenant configuration & security settings saved.',
        res['data'] is Map ? (res['data'] as Map)['domain_probe'] : null,
      );
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _applyCustomDomainSsl({bool force = false}) async {
    final host = _domainCtrl.text
        .trim()
        .toLowerCase()
        .replaceAll(RegExp(r'^https?://'), '')
        .split('/')
        .first;
    if (host.isEmpty || !host.contains('.')) {
      showPlatformToast(context, 'Enter a valid custom domain hostname first (e.g. erp.yourinstitute.com).', isError: true);
      return;
    }
    setState(() => _provisioningSsl = true);
    try {
      Map<String, dynamic>? match;
      for (final d in _instituteDomains) {
        if ((d['domain']?.toString() ?? '').toLowerCase() == host) {
          match = d;
          break;
        }
      }
      if (match == null) {
        final bindRes = await ApiService().post('/platform/domains', {
          'institute_id': widget.instituteId,
          'domain': host,
          'portal_type': 'admin',
          'enforce_https': true,
          'is_primary': true,
        });
        if (bindRes['data'] is Map) {
          match = Map<String, dynamic>.from(bindRes['data'] as Map);
        }
      }
      final domId = match?['id']?.toString();
      if (domId == null || domId.isEmpty) {
        throw Exception('Could not locate custom domain record to issue SSL.');
      }
      final sslRes = await ApiService().post('/platform/domains/$domId/provision-ssl', {'force': force});
      final probe = sslRes['data'] is Map ? Map<String, dynamic>.from(sslRes['data'] as Map) : null;
      if (mounted) {
        final tlsSt = probe?['tls_status']?.toString() ?? '';
        showPlatformToast(
          context,
          tlsSt == 'active'
              ? "Let's Encrypt SSL applied! Institute portal is live at https://$host"
              : (probe?['last_error']?.toString() ?? 'DNS check: ${probe?['dns_status'] ?? 'pending'}'),
          isError: tlsSt != 'active',
        );
      }
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _provisioningSsl = false);
    }
  }

  Widget _buildDomainSslBar(bool isDark) {
    final rec = _matchedDomainRecord();
    final tlsStatus = rec?['tls_status']?.toString() ?? 'pending';
    final dnsStatus = rec?['dns_status']?.toString() ?? 'pending';
    final err = rec?['last_error']?.toString();
    final activeSsl = tlsStatus == 'active' && dnsStatus == 'verified';
    return Container(
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: (activeSsl ? const Color(0xFF10B981) : const Color(0xFF0EA5E9)).withValues(alpha: isDark ? 0.12 : 0.06),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: (activeSsl ? const Color(0xFF10B981) : const Color(0xFF0EA5E9)).withValues(alpha: 0.3)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            activeSsl ? Icons.lock_rounded : Icons.https_rounded,
            size: 18,
            color: activeSsl ? const Color(0xFF10B981) : const Color(0xFF0EA5E9),
          ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  rec == null
                      ? "Save a custom domain to auto-configure DNS & Let's Encrypt HTTPS"
                      : (activeSsl
                          ? "Let's Encrypt SSL Active • https://${rec['domain']}"
                          : "Domain ${rec['domain']} • DNS: $dnsStatus • SSL: $tlsStatus"),
                  style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700),
                ),
                if (err != null && err.isNotEmpty)
                  Text(err, style: GoogleFonts.dmSans(fontSize: 11.5, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569))),
              ],
            ),
          ),
          if (ref.watch(platformAuthProvider).canUpdate('platform.domains.screen.main') ||
              ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main'))
            PlatformPageHeader.secondaryButton(
              context: context,
              onPressed: _provisioningSsl ? null : () => _applyCustomDomainSsl(force: activeSsl),
              icon: _provisioningSsl ? Icons.sync_rounded : Icons.https_rounded,
              label: _provisioningSsl
                  ? "Applying Let's Encrypt SSL..."
                  : (activeSsl ? "Re-apply / Renew SSL" : "Apply Let's Encrypt SSL"),
            ),
          OutlinedButton.icon(
            onPressed: () => context.go('/platform/domains?institute_id=${widget.instituteId}'),
            icon: const Icon(Icons.dns_outlined, size: 15),
            label: const Text('DNS Instructions & Logs'),
          ),
        ],
      ),
    );
  }

  Future<void> _toggleFeatureOverride(Map<String, dynamic> feat, bool newVal) async {
    try {
      await ApiService().post('/platform/subscriptions/${widget.instituteId}/feature-override', {
        'feature_key': feat['feature_key'],
        'is_enabled': newVal,
        'limit_override': feat['effective_limit'],
        'reason': 'Updated from Institute Tenant 360 Features console',
      });
      if (mounted) showPlatformToast(context, 'Feature entitlement updated.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _revertFeatureOverride(String featureKey) async {
    try {
      await ApiService().delete('/platform/subscriptions/${widget.instituteId}/feature-override/$featureKey');
      if (mounted) showPlatformToast(context, 'Reverted $featureKey to plan default.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _triggerInstituteBackup(String instituteName) async {
    final ok = await showPlatformConfirmDialog(
      context,
      title: 'Trigger Tenant Backup ($instituteName)',
      message: 'Create an encrypted tenant backup snapshot for $instituteName now?',
      confirmLabel: 'Start Backup',
      confirmColor: Theme.of(context).colorScheme.primary,
    );
    if (!ok) return;
    try {
      await ApiService().post('/platform/data-storage/backups', {
        'scope': 'single_institute',
        'institute_id': widget.instituteId,
        'backup_type': 'manual',
        'retention_days': 30,
        'notes': 'Triggered from Institute Tenant 360 console',
      });
      if (mounted) showPlatformToast(context, 'Tenant backup initiated.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _revokeInvite(String invId) async {
    try {
      await ApiService().post('/platform/institutes/${widget.instituteId}/invitations/$invId/revoke', {});
      if (mounted) showPlatformToast(context, 'Invitation revoked.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _sendComplianceReminder() async {
    try {
      final res = await ApiService().post('/platform/compliance/acceptances/remind', {'institute_id': widget.instituteId});
      final cnt = res['data']?['missing_count'] ?? 0;
      if (mounted) {
        showPlatformToast(context, cnt == 0 ? 'All mandatory agreements are already signed.' : 'Compliance reminder sent ($cnt pending doc(s)).');
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  void _exportTenantReport(Map<String, dynamic> institute, Map<String, dynamic> usage, Map<String, dynamic> plan) {
    final buf = StringBuffer();
    buf.writeln('EduSHAMIIT Tenant 360 Executive Report');
    buf.writeln('Institute,${institute['name']}');
    buf.writeln('Code,${institute['institute_code']}');
    buf.writeln('Status,${institute['subscription_status']}');
    buf.writeln('Plan,${plan['name'] ?? '-'}');
    buf.writeln('Students,${usage['students'] ?? 0}');
    buf.writeln('Teachers,${usage['teachers'] ?? 0}');
    buf.writeln('Storage Used MB,${((usage['storage']?['file_storage_mb'] as num?) ?? 0) + ((usage['storage']?['db_size_mb'] as num?) ?? 0)}');
    downloadFile(buf.toString(), 'tenant_${institute['institute_code'] ?? widget.instituteId}_360.csv');
    showPlatformToast(context, 'Tenant 360 report exported.');
  }

  static const List<Map<String, String>> _lifecycleStatuses = [
    {'code': 'active', 'label': 'Active'},
    {'code': 'trial', 'label': 'Trial'},
    {'code': 'grace_period', 'label': 'Grace Period'},
    {'code': 'suspended', 'label': 'Suspended'},
    {'code': 'inactive', 'label': 'Inactive'},
    {'code': 'archived', 'label': 'Archived (Soft Delete)'},
  ];

  Future<void> _changeStatusDialog(String currentStatus) async {
    String selectedStatus = _lifecycleStatuses.any((s) => s['code'] == currentStatus.toLowerCase())
        ? currentStatus.toLowerCase()
        : 'active';
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 460),
          title: Text('Change Institute Status', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
          content: SizedBox(
            width: 440,
            child: SingleChildScrollView(
              padding: const EdgeInsets.only(top: 10),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdownFormField<String>(
                    value: selectedStatus,
                    labelText: 'Target Lifecycle Status',
                    items: _lifecycleStatuses.map((e) => e['code']!).toList(),
                    itemLabel: (c) => _lifecycleStatuses.firstWhere((e) => e['code'] == c)['label']!,
                    onChanged: (v) {
                      if (v != null) setS(() => selectedStatus = v);
                    },
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: reasonCtrl,
                    maxLines: 2,
                    decoration: complianceInputDecoration(
                      ctx,
                      selectedStatus == 'suspended' ? 'Mandatory Audit Reason *' : 'Audit Reason / Note',
                    ),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: (selectedStatus == 'archived' || selectedStatus == 'suspended')
                    ? const Color(0xFFEF4444)
                    : Theme.of(ctx).colorScheme.primary,
                foregroundColor: Colors.white,
              ),
              child: Text(selectedStatus == 'archived' ? 'Archive Institute' : 'Apply Status'),
            ),
          ],
        ),
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService().post('/platform/institutes/${widget.instituteId}/status', {
        'action': selectedStatus,
        'reason': reasonCtrl.text.trim().isEmpty ? 'Platform admin updated status to $selectedStatus' : reasonCtrl.text.trim(),
      });
      if (mounted) showPlatformToast(context, selectedStatus == 'archived' ? 'Institute archived cleanly.' : 'Institute status updated to $selectedStatus.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _archiveInstitute(String instituteName) async {
    final confirm = await showPlatformConfirmDialog(
      context,
      title: 'Archive Institute Tenant?',
      message: 'Archive "$instituteName" and release its custom domain bindings? All records stay preserved for recovery under Status: Archived.',
      confirmLabel: 'Archive Institute',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!confirm) return;
    try {
      await ApiService().delete('/platform/institutes/${widget.instituteId}');
      if (mounted) showPlatformToast(context, 'Institute archived cleanly.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _transitionStatus(String action) async {
    final reasonCtrl = TextEditingController();
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('${action.toUpperCase()} Institute Tenant', style: GoogleFonts.outfit(fontWeight: FontWeight.w700)),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: TextField(
              controller: reasonCtrl,
              maxLines: 2,
              decoration: complianceInputDecoration(ctx, 'Mandatory Audit Reason *'),
            ),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Confirm')),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService().post('/platform/institutes/${widget.instituteId}/status', {
        'action': action,
        'reason': reasonCtrl.text.trim().isEmpty ? 'Platform admin $action' : reasonCtrl.text.trim(),
      });
      if (mounted) showPlatformToast(context, 'Institute status updated.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Color _tenantBrandColor(Map<String, dynamic> institute, Color fallback) {
    final hex = '${(institute['branding'] as Map?)?['primary_color'] ?? ''}'.trim().replaceFirst('#', '');
    if (hex.length == 6) {
      final v = int.tryParse('FF$hex', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  Future<void> _restoreInstitute() async {
    try {
      await ApiService().post('/platform/institutes/${widget.instituteId}/restore', {});
      if (mounted) showPlatformToast(context, 'Institute restored from archive.');
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  static const _tabPermKeys = [
    'platform.institutes.screen.detail.tab.overview.view',
    'platform.institutes.screen.detail.tab.overview.view',
    'platform.institutes.screen.detail.tab.users.view',
    'platform.institutes.screen.detail.tab.subscription.view',
    'platform.institutes.screen.detail.tab.overview.view',
    'platform.institutes.screen.detail.tab.modules.view',
    'platform.institutes.screen.detail.tab.config.view',
    'platform.institutes.screen.main.tab.audit.view',
    'platform.institutes.screen.main.tab.audit.view',
    'platform.institutes.screen.detail.tab.overview.view',
    'platform.institutes.screen.detail.tab.overview.view',
  ];

  @override
  Widget build(BuildContext context) {
    final lookups = ref.watch(platformLookupsProvider);
    final pAuth = ref.watch(platformAuthProvider);
    final institute = Map<String, dynamic>.from(_detail['institute'] as Map? ?? {});
    final plan = _detail['plan'] is Map ? Map<String, dynamic>.from(_detail['plan'] as Map) : null;
    final sub = _detail['subscription'] is Map ? Map<String, dynamic>.from(_detail['subscription'] as Map) : null;
    final usage = Map<String, dynamic>.from(_detail['usage'] as Map? ?? {});
    final features = (_detail['features'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final tickets = (_detail['recent_tickets'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final invoices = (_detail['invoices'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final payments = (_detail['payments'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final subEvents = (_detail['subscription_events'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final invitations = (_detail['invitations'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final auditLogs = (_detail['audit_logs'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final accessHistory = (_detail['access_history'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final agreements = (_detail['agreements'] as List<dynamic>? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    final dpdpSum = Map<String, dynamic>.from(_detail['dpdp_summary'] as Map? ?? {});
    final dataMgmt = Map<String, dynamic>.from(_detail['data_management'] as Map? ?? {});
    final onboarding = Map<String, dynamic>.from(_detail['onboarding'] as Map? ?? {});

    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final status = '${institute['status'] ?? 'active'}';
    final isSuspended = status == 'suspended';
    final instituteName = '${institute['name'] ?? 'Loading Institute...'}';
    final brandColor = _tenantBrandColor(institute, primary);
    final healthScore = (onboarding['health_score'] as num?)?.toInt() ?? 0;

    final isNarrowView = MediaQuery.sizeOf(context).width < 700;
    final visibleIndices = [
      for (int i = 0; i < _tabs.length; i++)
        if (pAuth.canViewTab(_tabPermKeys[i]) || pAuth.canViewScreen('platform.institutes.screen.detail.view')) i,
    ];
    final safeVisible = visibleIndices.isEmpty ? [0] : visibleIndices;
    final allViews = [
      _buildOverviewTab(institute, plan ?? const {}, sub ?? const {}, usage, tickets, invitations, auditLogs, dpdpSum, onboarding, primary, isDark),
      _buildProfileTab(lookups, institute, isDark, primary),
      _buildUsersTab(instituteName),
      _buildSubscriptionTab(institute, plan ?? const {}, sub ?? const {}, invoices, payments, subEvents, primary, isDark),
      _buildUsageTab(usage, plan ?? const {}, primary, isDark),
      _buildFeaturesTab(features, primary, isDark),
      _buildConfigTab(institute, primary, isDark),
      _buildSupportTab(tickets),
      _buildAccessHistoryTab(accessHistory),
      _buildAgreementsTab(institute, agreements, dpdpSum, primary),
      _buildDataManagementTab(instituteName, dataMgmt),
    ];

    return DefaultTabController(
      key: ValueKey('inst_detail_${safeVisible.join("_")}'),
      length: safeVisible.length,
      child: Builder(builder: (tabCtx) {
        final ctrl = DefaultTabController.of(tabCtx);
        return PlatformTabbedScaffold(
          padding: EdgeInsets.all(isNarrowView ? 12 : 20),
          loading: _loading && _detail.isEmpty,
          error: _detail.isEmpty ? _error : null,
          onRetry: _load,
          headerWidgets: [
            _buildHeroHeader(context, institute, plan ?? const {}, sub ?? const {}, healthScore, isSuspended, brandColor, primary, isDark),
            const SizedBox(height: 12),
          ],
          tabBar: PlatformTabBar(
            controller: ctrl,
            tabs: [for (final i in safeVisible) PlatformTabItem(_tabs[i])],
          ),
          body: TabBarView(
            controller: ctrl,
            children: [for (final i in safeVisible) allViews[i]],
          ),
        );
      }),
    );
  }

  Widget _buildHeroHeader(
    BuildContext context,
    Map<String, dynamic> institute,
    Map<String, dynamic> plan,
    Map<String, dynamic> sub,
    int healthScore,
    bool isSuspended,
    Color brandColor,
    Color primary,
    bool isDark,
  ) {
    final instituteName = '${institute['name'] ?? 'Loading Institute...'}';
    final initials = instituteName.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).take(2).map((w) => w[0].toUpperCase()).join();
    final code = '${institute['institute_code'] ?? widget.instituteId}';
    final status = '${institute['subscription_status'] ?? 'active'}';

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
      ),
      child: LayoutBuilder(
        builder: (ctx, c) {
          final isNarrow = c.maxWidth < 1050;
          final left = Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 54,
                height: 54,
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [brandColor, Color.lerp(brandColor, const Color(0xFF06B6D4), 0.35) ?? brandColor]),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Text(initials.isEmpty ? 'SC' : initials, style: GoogleFonts.outfit(color: Colors.white, fontSize: 19, fontWeight: FontWeight.w800)),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('TENANT 360', style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w800, color: primary, letterSpacing: 1.1)),
                        InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: widget.instituteId));
                            showPlatformToast(context, 'Tenant UUID copied.');
                          },
                          child: _miniPill('$code (Copy ID)', const Color(0xFF64748B)),
                        ),
                        if ('${institute['board'] ?? ''}'.isNotEmpty) _miniPill('${institute['board']}', const Color(0xFF3B82F6)),
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: (_detail['is_archived'] == true || status.toLowerCase() == 'archived')
                              ? _restoreInstitute
                              : () => _changeStatusDialog(status),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              PlatformStatusBadge(status),
                              if (!(_detail['is_archived'] == true || status.toLowerCase() == 'archived'))
                                const Icon(Icons.arrow_drop_down_rounded, size: 16, color: Color(0xFF64748B)),
                            ],
                          ),
                        ),
                        _miniPill('Health: $healthScore%', healthScore >= 80 ? const Color(0xFF10B981) : const Color(0xFFF59E0B)),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      instituteName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      'Plan: ${plan['name'] ?? sub['plan_code'] ?? '-'} (${sub['billing_cycle'] ?? '-'}) • Owner: ${institute['owner_email'] ?? '-'} • Domain: ${institute['custom_domain'] ?? 'Not configured'}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.dmSans(fontSize: 12.5, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF475569)),
                    ),
                  ],
                ),
              ),
            ],
          );

          final actions = Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ShamiitRouteLink(
                route: '/platform/institutes',
                onTapOverride: () => context.go('/platform/institutes'),
                child: PlatformPageHeader.secondaryButton(context: ctx, onPressed: () => context.go('/platform/institutes'), icon: Icons.arrow_back_rounded, label: 'Directory'),
              ),
              if (ref.watch(platformAuthProvider).canUseFeature('platform.institutes.feature.invite_admin') ||
                  ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main'))
                PlatformPageHeader.secondaryButton(
                  context: ctx,
                  onPressed: () async {
                    if (await showInviteInstituteAdminDialog(context, instituteId: widget.instituteId, instituteName: instituteName)) await _load();
                  },
                  icon: Icons.person_add_outlined,
                  label: 'Invite Admin',
                ),
              if (ref.watch(platformAuthProvider).canViewScreen('platform.support.screen.main.view'))
                ShamiitRouteLink(
                  route: '/platform/support-sessions?institute_id=${widget.instituteId}',
                  onTapOverride: () => context.go('/platform/support-sessions?institute_id=${widget.instituteId}'),
                  child: PlatformPageHeader.secondaryButton(
                    context: ctx,
                    onPressed: () => context.go('/platform/support-sessions?institute_id=${widget.instituteId}'),
                    icon: Icons.admin_panel_settings_outlined,
                    label: 'Support Session',
                  ),
                ),
              if (_detail['is_archived'] == true || status.toLowerCase() == 'archived') ...[
                if (ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main'))
                  PlatformPageHeader.primaryButton(
                    onPressed: _restoreInstitute,
                    icon: Icons.restore_from_trash_rounded,
                    label: 'Restore Institute',
                    color: const Color(0xFF10B981),
                  ),
              ] else ...[
                if (ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main')) ...[
                  PlatformPageHeader.secondaryButton(
                    context: ctx,
                    onPressed: () => _changeStatusDialog(status),
                    icon: Icons.published_with_changes_rounded,
                    label: 'Change Status',
                  ),
                  if (isSuspended)
                    PlatformPageHeader.primaryButton(
                      onPressed: () => _transitionStatus('reactivate'),
                      icon: Icons.play_arrow_rounded,
                      label: 'Reactivate',
                      color: const Color(0xFF10B981),
                    ),
                ],
                if (ref.watch(platformAuthProvider).canDelete('platform.institutes.screen.main'))
                  PlatformPageHeader.primaryButton(
                    onPressed: () => _archiveInstitute(instituteName),
                    icon: Icons.archive_outlined,
                    label: 'Archive Institute',
                    color: const Color(0xFFEF4444),
                  ),
              ],
              IconButton(
                tooltip: 'Refresh Tenant 360',
                onPressed: _loading ? null : _load,
                icon: const Icon(Icons.refresh_rounded, size: 19),
              ),
            ],
          );

          if (isNarrow) {
            return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [left, const SizedBox(height: 12), actions]);
          }
          return Row(children: [Expanded(child: left), const SizedBox(width: 14), Flexible(child: actions)]);
        },
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 0: Tenant 360 Overview
  // --------------------------------------------------------------------------
  Widget _buildOverviewTab(
    Map<String, dynamic> institute,
    Map<String, dynamic> plan,
    Map<String, dynamic> sub,
    Map<String, dynamic> usage,
    List<Map<String, dynamic>> tickets,
    List<Map<String, dynamic>> invitations,
    List<Map<String, dynamic>> auditLogs,
    Map<String, dynamic> dpdpSum,
    Map<String, dynamic> onboarding,
    Color primary,
    bool isDark,
  ) {
    final stu = (usage['students'] as num?)?.toInt() ?? 0;
    final maxStu = (plan['max_students'] as num?)?.toInt() ?? (institute['max_students'] as num?)?.toInt() ?? 500;
    final tea = (usage['teachers'] as num?)?.toInt() ?? 0;
    final maxTea = (plan['max_teachers'] as num?)?.toInt() ?? 50;
    final stgMap = Map<String, dynamic>.from(usage['storage'] as Map? ?? {});
    final usedMb = ((stgMap['file_storage_mb'] as num?) ?? 0).toDouble() + ((stgMap['db_size_mb'] as num?) ?? 0).toDouble();
    final quotaMb = ((stgMap['quota_mb'] as num?) ?? 5120).toDouble();
    final health = (onboarding['health_score'] as num?)?.toInt() ?? 0;
    final openTickets = tickets.where((t) => '${t['status']}'.toLowerCase() != 'closed').length;
    final signedMand = (dpdpSum['mandatory_signed'] as num?)?.toInt() ?? 0;
    final totalMand = (dpdpSum['mandatory_total'] as num?)?.toInt() ?? 4;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (ctx, c) {
              final cols = c.maxWidth >= 1100 ? 5 : (c.maxWidth >= 680 ? 3 : 1);
              final w = cols == 1 ? c.maxWidth : (c.maxWidth - (cols - 1) * 12) / cols;
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: [
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Students Enrolled', value: '$stu / $maxStu', sublabel: '${((stu / (maxStu > 0 ? maxStu : 1)) * 100).toStringAsFixed(1)}% capacity', icon: Icons.school_rounded, color: primary)),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Faculty & Staff', value: '${tea + ((usage['staff'] as num?)?.toInt() ?? 0)}', sublabel: '$tea teachers • ${usage['parents'] ?? 0} parents', icon: Icons.groups_rounded, color: const Color(0xFF06B6D4))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Storage Footprint', value: '${usedMb.toStringAsFixed(0)} MB', sublabel: 'of ${quotaMb.toStringAsFixed(0)} MB quota', icon: Icons.storage_rounded, color: const Color(0xFF8B5CF6))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'DPDP Compliance', value: '$signedMand / $totalMand', sublabel: '${dpdpSum['open_dsar'] ?? 0} open DSARs', icon: Icons.gavel_rounded, color: signedMand >= totalMand ? const Color(0xFF10B981) : const Color(0xFFF59E0B))),
                  SizedBox(width: w, child: PlatformKpiCard(label: 'Health & Support', value: '$health / 100', sublabel: '$openTickets open ticket(s)', icon: Icons.monitor_heart_rounded, color: openTickets > 0 ? const Color(0xFFF59E0B) : const Color(0xFF10B981))),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          LayoutBuilder(
            builder: (ctx, c) {
              final quotaCard = PlatformSectionCard(
                title: 'Quota Utilization & Go-Live Checklist',
                subtitle: 'Real-time consumption vs contracted SaaS plan bounds',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _quotaMeter('Student Seat Quota', stu.toDouble(), maxStu.toDouble(), '$stu / $maxStu seats', primary),
                    const SizedBox(height: 10),
                    _quotaMeter('Teacher License Cap', tea.toDouble(), maxTea.toDouble(), '$tea / $maxTea faculty', const Color(0xFF06B6D4)),
                    const SizedBox(height: 10),
                    _quotaMeter('Tenant Storage Vault', usedMb, quotaMb, '${usedMb.toStringAsFixed(1)} / ${quotaMb.toStringAsFixed(0)} MB', const Color(0xFF8B5CF6)),
                    const Divider(height: 22),
                    Text('Tenant Onboarding Milestones', style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        _checkChip('Active Subscription', onboarding['plan_active'] == true),
                        _checkChip('Admin Activated', onboarding['admin_activated'] == true),
                        _checkChip('DPDP Docs Signed', onboarding['mandatory_agreements_signed'] == true),
                        _checkChip('Custom Domain', onboarding['domain_configured'] == true),
                        _checkChip('Users Seeded', onboarding['users_seeded'] == true),
                      ],
                    ),
                  ],
                ),
              );

              final quickOpsCard = PlatformSectionCard(
                title: 'Tenant Lifecycle Actions & Invitations',
                subtitle: 'Execute zero-downtime operations for ${institute['name']}',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        PlatformPageHeader.primaryButton(
                          onPressed: () async {
                            if (await showChangeSubscriptionPlanDialog(context, instituteId: widget.instituteId, currentPlanCode: '${plan['code'] ?? sub['plan_code'] ?? 'premium'}', currentCycle: '${sub['billing_cycle'] ?? 'yearly'}')) {
                              await _load();
                            }
                          },
                          icon: Icons.upgrade_rounded,
                          label: 'Change Plan',
                        ),
                        PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: () async {
                            if (await showExtendTrialDialog(context, instituteId: widget.instituteId, instituteName: '${institute['name']}')) {
                              await _load();
                            }
                          },
                          icon: Icons.more_time_rounded,
                          label: 'Extend Trial',
                        ),
                        PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: _sendComplianceReminder,
                          icon: Icons.gavel_rounded,
                          label: 'Remind DPDP',
                        ),
                        PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: () => _triggerInstituteBackup('${institute['name']}'),
                          icon: Icons.backup_rounded,
                          label: 'Backup Now',
                        ),
                        PlatformPageHeader.secondaryButton(
                          context: ctx,
                          onPressed: () => _exportTenantReport(institute, usage, plan),
                          icon: Icons.download_rounded,
                          label: 'Export CSV',
                        ),
                      ],
                    ),
                    const Divider(height: 22),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Admin Invitations (${invitations.length})',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.dmSans(fontSize: 13, fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 6),
                        TextButton.icon(
                          onPressed: () async {
                            if (await showInviteInstituteAdminDialog(context, instituteId: widget.instituteId, instituteName: '${institute['name']}', prefillEmail: '${institute['owner_email'] ?? ''}', prefillName: '${institute['owner_name'] ?? ''}')) {
                              await _load();
                            }
                          },
                          icon: const Icon(Icons.add_rounded, size: 16),
                          label: const Text('Issue New'),
                        ),
                      ],
                    ),
                    if (invitations.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text('No invitations yet. Click "Issue New" to send a 72h zero-password activation link.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                      )
                    else
                      ...invitations.take(5).map((inv) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text('${inv['full_name']} (${inv['email']})', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 12.5)),
                            subtitle: Text('Expires: ${'${inv['expires_at'] ?? ''}'.split('T').first}', style: const TextStyle(fontSize: 11)),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                PlatformStatusBadge('${inv['status']}'),
                                if ('${inv['status']}' == 'pending' &&
                                    (ref.watch(platformAuthProvider).canUseFeature('platform.institutes.feature.invite_admin') ||
                                        ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main'))) ...[
                                  IconButton(
                                    tooltip: 'Resend Invite',
                                    icon: const Icon(Icons.refresh, size: 16),
                                    onPressed: () async {
                                      if (await showInviteInstituteAdminDialog(context, instituteId: widget.instituteId, instituteName: '${institute['name']}', prefillEmail: '${inv['email']}', prefillName: '${inv['full_name']}')) {
                                        await _load();
                                      }
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Revoke Invite',
                                    icon: const Icon(Icons.close, size: 16, color: Color(0xFFEF4444)),
                                    onPressed: () => _revokeInvite('${inv['id']}'),
                                  ),
                                ],
                              ],
                            ),
                          )),
                  ],
                ),
              );

              if (c.maxWidth < 980) {
                return Column(children: [quotaCard, const SizedBox(height: 14), quickOpsCard]);
              }
              return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [Expanded(child: quotaCard), const SizedBox(width: 14), Expanded(child: quickOpsCard)]);
            },
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'Recent Tenant Activity Stream (${auditLogs.length})',
            subtitle: 'Latest immutable actions recorded inside this institute partition',
            child: auditLogs.isEmpty
                ? const Text('No tenant audit activity recorded yet.')
                : Column(
                    children: auditLogs.take(8).map((a) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: Icon(Icons.history_rounded, size: 18, color: primary),
                          title: Text('${a['action']} • ${a['module'] ?? 'SYSTEM'}', style: GoogleFonts.dmSans(fontWeight: FontWeight.w600, fontSize: 12.5)),
                          subtitle: Text('Actor: ${a['actor_email'] ?? 'System'} • Resource: ${a['resource'] ?? '-'}', style: const TextStyle(fontSize: 11)),
                          trailing: Text('${a['created_at'] ?? ''}'.split('T').first, style: const TextStyle(fontSize: 11, color: Colors.grey)),
                        )).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 1: Profile & Branding Editor
  // --------------------------------------------------------------------------
  Widget _buildProfileTab(PlatformLookupsState lookups, Map<String, dynamic> institute, bool isDark, Color primary) {
    final boardOpts = resolveLookupOptions(lookups, 'INSTITUTE_BOARD', const [
      {'code': 'CBSE', 'label': 'CBSE'},
      {'code': 'ICSE', 'label': 'ICSE / ISC'},
      {'code': 'STATE_BOARD', 'label': 'State Board'},
      {'code': 'IB', 'label': 'International Baccalaureate (IB)'},
    ]);
    final yearOpts = resolveLookupOptions(lookups, 'ACADEMIC_YEAR', const [
      {'code': '2026-27', 'label': 'AY 2026-27'},
      {'code': '2025-26', 'label': 'AY 2025-26'},
      {'code': '2027-28', 'label': 'AY 2027-28'},
    ]);

    return SingleChildScrollView(
      child: PlatformSectionCard(
        title: 'Institutional Profile, Board Affiliation, Contacts & Branding',
        subtitle: 'Tenant UUID: ${widget.instituteId} • Institute Code: ${institute['institute_code'] ?? '-'}',
        trailing: [
          PlatformPageHeader.primaryButton(onPressed: _saveProfile, icon: Icons.save_rounded, label: 'Save Institute Profile'),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _rowWrap([
              _box(300, TextField(controller: _nameCtrl, decoration: complianceInputDecoration(context, 'Institute Name *'))),
              _box(210, AppSearchableDropdown<String>(
                label: 'Education Board',
                value: boardOpts.any((b) => b['code'] == _board) ? _board : boardOpts.first['code'],
                items: boardOpts.map((b) => b['code']!).toList(),
                itemLabel: (c) => labelForCode(boardOpts, c),
                compact: false,
                pinAllOption: false,
                onChanged: (v) => setState(() => _board = v ?? _board),
              )),
              _box(200, AppSearchableDropdown<String>(
                label: 'Academic Year',
                value: yearOpts.any((y) => y['code'] == _academicYear) ? _academicYear : yearOpts.first['code'],
                items: yearOpts.map((y) => y['code']!).toList(),
                itemLabel: (c) => labelForCode(yearOpts, c),
                compact: false,
                pinAllOption: false,
                onChanged: (v) => setState(() => _academicYear = v ?? _academicYear),
              )),
              _box(220, TextField(controller: _udiseCtrl, decoration: complianceInputDecoration(context, 'Affiliation / UDISE Code'))),
              _box(260, TextField(controller: _emailCtrl, decoration: complianceInputDecoration(context, 'Official Institute Email'))),
              _box(210, TextField(controller: _phoneCtrl, decoration: complianceInputDecoration(context, 'Campus Phone'))),
              _box(260, TextField(controller: _domainCtrl, decoration: complianceInputDecoration(context, 'Custom Domain / Subdomain'))),
              _box(240, TextField(controller: _ownerNameCtrl, decoration: complianceInputDecoration(context, 'Primary Owner Name'))),
              _box(260, TextField(controller: _ownerEmailCtrl, decoration: complianceInputDecoration(context, 'Primary Owner Email'))),
              _box(
                260,
                TextField(
                  controller: _ownerPasswordCtrl,
                  obscureText: _obscureOwnerPwd,
                  decoration: complianceInputDecoration(context, 'Owner Login Password (Optional)').copyWith(
                    hintText: 'Leave blank to keep existing',
                    suffixIcon: IconButton(
                      icon: Icon(_obscureOwnerPwd ? Icons.visibility_outlined : Icons.visibility_off_outlined, size: 18),
                      onPressed: () => setState(() => _obscureOwnerPwd = !_obscureOwnerPwd),
                    ),
                  ),
                ),
              ),
              _box(260, TextField(controller: _billingEmailCtrl, decoration: complianceInputDecoration(context, 'Finance / Billing Contact Email'))),
              _box(190, TextField(controller: _primaryColorCtrl, decoration: complianceInputDecoration(context, 'Brand Color Hex'))),
              _box(400, TextField(controller: _addressCtrl, decoration: complianceInputDecoration(context, 'Campus Address'))),
            ]),
            _buildDomainSslBar(Theme.of(context).brightness == Brightness.dark),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 2: Institute Users Directory (CommonGrid)
  // --------------------------------------------------------------------------
  Widget _buildUsersTab(String instituteName) {
    return CommonGrid<Map<String, dynamic>>(
      title: 'Institute Users & Administrators ($instituteName)',
      items: _instituteUsers,
      onRefresh: _load,
      searchMatcher: (u) => '${u['full_name']} ${u['email']} ${u['role']} ${u['status']}',
      extraCommandActions: [
        PlatformPageHeader.primaryButton(
          onPressed: () async {
            if (await showInviteInstituteAdminDialog(context, instituteId: widget.instituteId, instituteName: instituteName)) await _load();
          },
          icon: Icons.person_add_rounded,
          label: 'Invite Institute Admin',
        ),
      ],
      filters: [
        CommonGridFilter<Map<String, dynamic>>(
          label: 'Role',
          options: const ['admin', 'teacher', 'student', 'parent'],
          filterFn: (u, opt) => '${u['role']}'.toLowerCase() == opt,
        ),
      ],
      columns: [
        CommonGridColumn(
          label: 'User',
          width: 240,
          cellBuilder: (u) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text('${u['full_name']}', style: const TextStyle(fontWeight: FontWeight.w700)),
              Text('${u['email'] ?? '-'}', style: const TextStyle(fontSize: 11, color: Colors.grey)),
            ],
          ),
        ),
        CommonGridColumn(label: 'Role', width: 130, cellBuilder: (u) => _miniPill('${u['role']}'.toUpperCase(), const Color(0xFF3B82F6))),
        CommonGridColumn(label: 'Status', width: 120, cellBuilder: (u) => PlatformStatusBadge('${u['status'] ?? 'active'}')),
        CommonGridColumn(label: 'User UUID', width: 250, cellBuilder: (u) => Text('${u['user_id'] ?? u['id'] ?? '-'}', style: GoogleFonts.jetBrainsMono(fontSize: 11))),
      ],
      mobileCardBuilder: (ctx, u) => PlatformSectionCard(
        title: '${u['full_name']}',
        subtitle: '${u['email'] ?? '-'} • Role: ${u['role']}',
        trailing: [PlatformStatusBadge('${u['status'] ?? 'active'}')],
        child: const SizedBox.shrink(),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 3: Subscription, Lifecycle Events, Invoices & Payments
  // --------------------------------------------------------------------------
  Widget _buildSubscriptionTab(
    Map<String, dynamic> institute,
    Map<String, dynamic> plan,
    Map<String, dynamic> sub,
    List<Map<String, dynamic>> invoices,
    List<Map<String, dynamic>> payments,
    List<Map<String, dynamic>> events,
    Color primary,
    bool isDark,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformSectionCard(
          title: 'Active SaaS Contract • ${plan['name'] ?? sub['plan_code'] ?? 'Unassigned'}',
          subtitle: 'Cycle: ${'${sub['billing_cycle'] ?? '-'}'.toUpperCase()} • Unit Price: ${formatInr(sub['unit_price'] as num?)} • Grace Period: ${sub['grace_period_days'] ?? 7}d • Period End: ${'${sub['current_period_end'] ?? '-'}'.split('T').first}',
          trailing: [
            PlatformStatusBadge('${sub['status'] ?? institute['subscription_status'] ?? 'active'}'),
            PlatformPageHeader.secondaryButton(
              context: context,
              onPressed: () async {
                if (await showExtendTrialDialog(context, instituteId: widget.instituteId, instituteName: '${institute['name']}')) await _load();
              },
              icon: Icons.more_time_rounded,
              label: 'Extend Period',
            ),
            PlatformPageHeader.secondaryButton(
              context: context,
              onPressed: () async {
                if (await showIssueInstituteInvoiceDialog(context, instituteId: widget.instituteId, instituteName: '${institute['name']}', planId: plan['id']?.toString(), defaultSubtotal: ((plan['price_per_year'] as num?) ?? 9999).toDouble())) await _load();
              },
              icon: Icons.receipt_long_rounded,
              label: 'Issue Invoice',
            ),
            PlatformPageHeader.primaryButton(
              onPressed: () async {
                if (await showChangeSubscriptionPlanDialog(context, instituteId: widget.instituteId, currentPlanCode: '${plan['code'] ?? sub['plan_code'] ?? 'premium'}', currentCycle: '${sub['billing_cycle'] ?? 'yearly'}')) await _load();
              },
              icon: Icons.upgrade_rounded,
              label: 'Change / Renew Plan',
            ),
          ],
          child: events.isEmpty
              ? const Text('No subscription lifecycle events recorded yet.')
              : Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: events.take(4).map((e) => _miniPill('${e['event_type']} (${'${e['created_at'] ?? ''}'.split('T').first})', primary)).toList(),
                ),
        ),
        const SizedBox(height: 12),
        Expanded(
          child: CommonGrid<Map<String, dynamic>>(
            title: 'Institute Invoices (${invoices.length}) & Payments (${payments.length})',
            items: invoices,
            onRefresh: _load,
            searchMatcher: (i) => '${i['invoice_number']} ${i['status']}',
            columns: [
              CommonGridColumn(label: 'Invoice #', width: 160, cellBuilder: (i) => Text('${i['invoice_number']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
              CommonGridColumn(label: 'Amount', width: 130, cellBuilder: (i) => Text(formatInr(i['total_amount'] as num?), style: const TextStyle(fontWeight: FontWeight.w700))),
              CommonGridColumn(label: 'Cycle', width: 100, cellBuilder: (i) => Text('${i['billing_cycle'] ?? '-'}'.toUpperCase())),
              CommonGridColumn(label: 'Due Date', width: 130, cellBuilder: (i) => Text('${i['due_date'] ?? ''}'.split('T').first)),
              CommonGridColumn(label: 'Status', width: 120, cellBuilder: (i) => PlatformStatusBadge('${i['status']}')),
            ],
            mobileCardBuilder: (ctx, i) => PlatformSectionCard(
              title: '${i['invoice_number']}',
              subtitle: '${formatInr(i['total_amount'] as num?)} • Due: ${'${i['due_date'] ?? ''}'.split('T').first}',
              trailing: [PlatformStatusBadge('${i['status']}')],
              child: const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------------------
  // TAB 4: Usage & 30-Day Telemetry
  // --------------------------------------------------------------------------
  Widget _buildUsageTab(Map<String, dynamic> usage, Map<String, dynamic> plan, Color primary, bool isDark) {
    final stg = Map<String, dynamic>.from(usage['storage'] as Map? ?? {});
    final metrics = _mapList(usage['daily_metrics']);
    final fileMb = ((stg['file_storage_mb'] as num?) ?? 0).toDouble();
    final dbMb = ((stg['db_size_mb'] as num?) ?? 0).toDouble();
    final quotaMb = ((stg['quota_mb'] as num?) ?? 5120).toDouble();

    return SingleChildScrollView(
      child: Column(
        children: [
          PlatformSectionCard(
            title: 'Resource & Storage Breakdown',
            subtitle: 'Files: ${fileMb.toStringAsFixed(1)} MB • Postgres Row Storage: ${dbMb.toStringAsFixed(1)} MB • Quota Cap: ${quotaMb.toStringAsFixed(0)} MB',
            child: Column(
              children: [
                _quotaMeter('Total Storage Usage', fileMb + dbMb, quotaMb, '${(fileMb + dbMb).toStringAsFixed(1)} / ${quotaMb.toStringAsFixed(0)} MB', primary),
                const SizedBox(height: 12),
                _quotaMeter('Student Seats', ((usage['students'] as num?) ?? 0).toDouble(), ((plan['max_students'] as num?) ?? 500).toDouble(), '${usage['students'] ?? 0} / ${plan['max_students'] ?? 500}', const Color(0xFF06B6D4)),
              ],
            ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'Daily Usage Metrics (Latest ${metrics.length} Days)',
            child: metrics.isEmpty
                ? const Text('No daily telemetry snapshots recorded for this tenant yet.')
                : Column(
                    children: metrics.take(14).map((m) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${m['metric_date']}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Active Users: ${m['active_users_count'] ?? 0} • API Calls: ${m['api_requests_count'] ?? 0}'),
                          trailing: Text('${m['storage_mb'] ?? 0} MB'),
                        )).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 5: Feature Flags & Custom Entitlement Overrides
  // --------------------------------------------------------------------------
  Widget _buildFeaturesTab(List<Map<String, dynamic>> features, Color primary, bool isDark) {
    final cats = {'All', ...features.map((f) => '${f['category'] ?? 'General'}')}.toList();
    final filtered = _featureCategory == 'All' ? features : features.where((f) => '${f['category'] ?? 'General'}' == _featureCategory).toList();

    return SingleChildScrollView(
      child: PlatformSectionCard(
        title: 'Plan Entitlements & Per-Tenant Feature Overrides (${filtered.length})',
        subtitle: 'Distinguishes inherited plan defaults from tenant-level custom overrides & quotas.',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: cats.map((c) => ChoiceChip(selected: _featureCategory == c, label: Text(c), onSelected: (_) => setState(() => _featureCategory = c))).toList(),
            ),
            const SizedBox(height: 12),
            ...filtered.map((f) {
              final eff = f['effective_enabled'] == true;
              final overridden = f['is_overridden'] == true;
              return Container(
                margin: const EdgeInsets.only(bottom: 8),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: overridden ? primary.withValues(alpha: 0.45) : (isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0))),
                ),
                child: ListTile(
                  title: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('${f['feature_name']} (${f['feature_key']})', style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 13.5)),
                      _miniPill(overridden ? 'CUSTOM OVERRIDE' : 'PLAN DEFAULT', overridden ? primary : const Color(0xFF64748B)),
                    ],
                  ),
                  subtitle: Text('Effective Limit: ${f['effective_limit'] ?? 'Unlimited'} ${f['override_reason'] != null ? '• Note: ${f['override_reason']}' : ''}', style: const TextStyle(fontSize: 12)),
                  trailing: ref.watch(platformAuthProvider).canUpdate('platform.modules.screen.main') ||
                          ref.watch(platformAuthProvider).canUpdate('platform.institutes.screen.main')
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (overridden)
                              TextButton(
                                onPressed: () => _revertFeatureOverride('${f['feature_key']}'),
                                child: const Text('Revert'),
                              ),
                            IconButton(
                              tooltip: 'Configure Limit & Reason',
                              icon: const Icon(Icons.tune_rounded, size: 18),
                              onPressed: () async {
                                if (await showFeatureOverrideModal(context, instituteId: widget.instituteId, feature: f)) await _load();
                              },
                            ),
                            AppGradientSwitch(value: eff, onChanged: (v) => _toggleFeatureOverride(f, v)),
                          ],
                        )
                      : PlatformStatusBadge(eff ? 'enabled' : 'disabled'),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 6: Editable Environment Configuration & Custom Domain
  // --------------------------------------------------------------------------
  Widget _buildConfigTab(Map<String, dynamic> institute, Color primary, bool isDark) {
    return SingleChildScrollView(
      child: PlatformSectionCard(
        title: 'Tenant Environment, Custom Domain & Security Policy',
        subtitle: 'Overrides institute_id configuration in system_configurations & DNS mapping.',
        trailing: [
          PlatformPageHeader.secondaryButton(
            context: context,
            onPressed: () => context.go('/platform/domains?institute_id=${widget.instituteId}'),
            icon: Icons.language_rounded,
            label: 'DNS & HTTPS Setup',
          ),
          PlatformPageHeader.primaryButton(onPressed: _saveConfiguration, icon: Icons.save_rounded, label: 'Save Configuration'),
        ],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _rowWrap([
              _box(280, TextField(controller: _sysNameCtrl, decoration: complianceInputDecoration(context, 'Portal Display Title'))),
              _box(260, TextField(controller: _timezoneCtrl, decoration: complianceInputDecoration(context, 'Default Timezone'))),
              _box(260, TextField(controller: _dateFormatCtrl, decoration: complianceInputDecoration(context, 'Display Date Format'))),
              _box(260, TextField(controller: _domainCtrl, decoration: complianceInputDecoration(context, 'Custom Subdomain / CNAME Domain'))),
              _box(190, TextField(controller: _autoLogoutCtrl, keyboardType: TextInputType.number, decoration: complianceInputDecoration(context, 'Session Timeout (Min)'))),
            ]),
            _buildDomainSslBar(isDark),
            const SizedBox(height: 10),
            AppGradientSwitchListTile(
              value: _enable2fa,
              onChanged: (v) => setState(() => _enable2fa = v),
              contentPadding: EdgeInsets.zero,
              title: const Text('Enforce Two-Factor Authentication for Institute Admins'),
            ),
            AppGradientSwitchListTile(
              value: _renewalReminders,
              onChanged: (v) => setState(() => _renewalReminders = v),
              contentPadding: EdgeInsets.zero,
              title: const Text('Send Automated Subscription & DPDP Renewal Reminders'),
            ),
          ],
        ),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 7 & 8: Support & Audited Access History (CommonGrid)
  // --------------------------------------------------------------------------
  Widget _buildSupportTab(List<Map<String, dynamic>> tickets) {
    return CommonGrid<Map<String, dynamic>>(
      title: 'Institute Support Tickets (${tickets.length})',
      items: tickets,
      onRefresh: _load,
      extraCommandActions: [
        ShamiitRouteLink(
          route: '/platform/tickets',
          onTapOverride: () => context.go('/platform/tickets'),
          child: PlatformPageHeader.secondaryButton(context: context, onPressed: () => context.go('/platform/tickets'), icon: Icons.open_in_new_rounded, label: 'Open Tickets Desk'),
        ),
      ],
      columns: [
        CommonGridColumn(label: 'Code', width: 120, cellBuilder: (t) => Text('${t['ticket_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700, fontSize: 12))),
        CommonGridColumn(label: 'Subject', width: 260, cellBuilder: (t) => Text('${t['subject']}', style: const TextStyle(fontWeight: FontWeight.w600))),
        CommonGridColumn(label: 'Category', width: 130, cellBuilder: (t) => Text('${t['category']}')),
        CommonGridColumn(label: 'Priority', width: 110, cellBuilder: (t) => PlatformStatusBadge('${t['priority']}')),
        CommonGridColumn(label: 'Status', width: 120, cellBuilder: (t) => PlatformStatusBadge('${t['status']}')),
      ],
      mobileCardBuilder: (ctx, t) => PlatformSectionCard(
        title: '${t['ticket_code']} • ${t['subject']}',
        subtitle: '${t['category']} • ${t['priority']}',
        trailing: [PlatformStatusBadge('${t['status']}')],
        child: const SizedBox.shrink(),
      ),
    );
  }

  Widget _buildAccessHistoryTab(List<Map<String, dynamic>> accessHistory) {
    return CommonGrid<Map<String, dynamic>>(
      title: 'Audited Platform Engineer Support Sessions (${accessHistory.length})',
      items: accessHistory,
      onRefresh: _load,
      extraCommandActions: [
        ShamiitRouteLink(
          route: '/platform/support-sessions?institute_id=${widget.instituteId}',
          onTapOverride: () => context.go('/platform/support-sessions?institute_id=${widget.instituteId}'),
          child: PlatformPageHeader.primaryButton(
            onPressed: () => context.go('/platform/support-sessions?institute_id=${widget.instituteId}'),
            icon: Icons.admin_panel_settings_outlined,
            label: 'Request Support Session',
          ),
        ),
      ],
      columns: [
        CommonGridColumn(label: 'Session', width: 120, cellBuilder: (h) => Text('${h['session_code']}', style: GoogleFonts.jetBrainsMono(fontWeight: FontWeight.w700))),
        CommonGridColumn(label: 'Engineer', width: 220, cellBuilder: (h) => Text('${h['actor_name']} (${h['actor_email']})')),
        CommonGridColumn(label: 'Reason', width: 260, cellBuilder: (h) => Text('${h['reason']}')),
        CommonGridColumn(label: 'Started', width: 140, cellBuilder: (h) => Text('${h['started_at'] ?? '-'}'.split('T').first)),
        CommonGridColumn(label: 'Status', width: 120, cellBuilder: (h) => PlatformStatusBadge('${h['status']}')),
      ],
      mobileCardBuilder: (ctx, h) => PlatformSectionCard(
        title: '${h['session_code']} • ${h['actor_name']}',
        subtitle: '${h['reason']}',
        trailing: [PlatformStatusBadge('${h['status']}')],
        child: const SizedBox.shrink(),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 9: Legal Agreements & DPDP Readiness
  // --------------------------------------------------------------------------
  Widget _buildAgreementsTab(Map<String, dynamic> institute, List<Map<String, dynamic>> agreements, Map<String, dynamic> dpdpSum, Color primary) {
    return CommonGrid<Map<String, dynamic>>(
      title: 'Institute DPDP Legal Agreements (${dpdpSum['mandatory_signed'] ?? 0}/${dpdpSum['mandatory_total'] ?? 0} Mandatory Signed)',
      items: agreements,
      onRefresh: _load,
      extraCommandActions: [
        PlatformPageHeader.secondaryButton(context: context, onPressed: _sendComplianceReminder, icon: Icons.send_rounded, label: 'Send Compliance Reminder'),
        ShamiitRouteLink(
          route: '/platform/compliance/agreements',
          onTapOverride: () => context.go('/platform/compliance/agreements'),
          child: PlatformPageHeader.primaryButton(onPressed: () => context.go('/platform/compliance/agreements'), icon: Icons.gavel_rounded, label: 'Open DPDP Console'),
        ),
      ],
      columns: [
        CommonGridColumn(label: 'Document', width: 250, cellBuilder: (a) => Text('${a['title']}', style: const TextStyle(fontWeight: FontWeight.w700))),
        CommonGridColumn(label: 'Code', width: 170, cellBuilder: (a) => Text('${a['agreement_code'] ?? '-'}', style: GoogleFonts.jetBrainsMono(fontSize: 12))),
        CommonGridColumn(label: 'Current Ver', width: 105, cellBuilder: (a) => _miniPill('v${a['current_version'] ?? '1.0.0'}', primary)),
        CommonGridColumn(label: 'Accepted By', width: 210, cellBuilder: (a) => Text(a['accepted'] == true ? '${a['accepted_by_email'] ?? '-'}' : 'Awaiting Institute Sign-Off')),
        CommonGridColumn(label: 'Status', width: 120, cellBuilder: (a) => PlatformStatusBadge(a['accepted'] == true ? 'verified' : 'pending')),
      ],
      mobileCardBuilder: (ctx, a) => PlatformSectionCard(
        title: '${a['title']} (v${a['current_version'] ?? '1.0.0'})',
        subtitle: a['accepted'] == true ? 'Signed by ${a['accepted_by_email']}' : 'Pending institute acceptance',
        trailing: [PlatformStatusBadge(a['accepted'] == true ? 'verified' : 'pending')],
        child: const SizedBox.shrink(),
      ),
    );
  }

  // --------------------------------------------------------------------------
  // TAB 10: Backups & DPDP Data Requests
  // --------------------------------------------------------------------------
  Widget _buildDataManagementTab(String instituteName, Map<String, dynamic> dataMgmt) {
    final backups = _mapList(dataMgmt['backups']);
    final deletions = _mapList(dataMgmt['deletion_requests']);
    final accessReqs = _mapList(dataMgmt['access_requests']);

    return SingleChildScrollView(
      child: Column(
        children: [
          PlatformSectionCard(
            title: 'Backups & DPDP Data Lifecycle • $instituteName',
            subtitle: 'Recent Backups: ${backups.length} • Data Access Requests: ${accessReqs.length} • Erasure Queue: ${deletions.length}',
            trailing: [
              ShamiitRouteLink(
                route: '/platform/data-management/deletions',
                onTapOverride: () => context.go('/platform/data-management/deletions'),
                child: PlatformPageHeader.secondaryButton(context: context, onPressed: () => context.go('/platform/data-management/deletions'), icon: Icons.delete_sweep_outlined, label: 'Erasure Workflows'),
              ),
              PlatformPageHeader.primaryButton(onPressed: () => _triggerInstituteBackup(instituteName), icon: Icons.backup_rounded, label: 'Run Tenant Backup'),
            ],
            child: backups.isEmpty
                ? const Text('No tenant-specific backups logged yet. Click "Run Tenant Backup" to trigger an on-demand snapshot.')
                : Column(
                    children: backups.map((b) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text('${b['backup_type'] ?? 'manual'} • Scope: ${b['scope'] ?? '-'}', style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('Retention: ${b['retention_days'] ?? 30}d • Created: ${'${b['created_at'] ?? ''}'.split('T').first}'),
                          trailing: PlatformStatusBadge('${b['status'] ?? 'completed'}'),
                        )).toList(),
                  ),
          ),
          const SizedBox(height: 14),
          PlatformSectionCard(
            title: 'DPDP Access & Erasure Requests (${accessReqs.length + deletions.length})',
            child: (accessReqs.isEmpty && deletions.isEmpty)
                ? const Text('No data access or erasure requests open for this institute.')
                : Column(
                    children: [
                      ...accessReqs.map((ar) => ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('DSAR • ${ar['request_code']} (${ar['subject_email']})'), trailing: PlatformStatusBadge('${ar['status']}'))),
                      ...deletions.map((dr) => ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('Erasure • ${dr['request_code']} (${dr['target_scope']})'), trailing: PlatformStatusBadge('${dr['status']}'))),
                    ],
                  ),
          ),
        ],
      ),
    );
  }

  // --------------------------------------------------------------------------
  // Shared Layout Helpers
  // --------------------------------------------------------------------------
  Widget _quotaMeter(String label, double used, double cap, String rightLabel, Color color) {
    final pct = cap > 0 ? (used / cap).clamp(0.0, 1.0) : 0.0;
    final barColor = pct >= 0.9 ? const Color(0xFFEF4444) : (pct >= 0.75 ? const Color(0xFFF59E0B) : color);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.dmSans(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 8),
            Text(rightLabel, style: GoogleFonts.dmSans(fontSize: 12, fontWeight: FontWeight.w700, color: barColor)),
          ],
        ),
        const SizedBox(height: 5),
        ClipRRect(
          borderRadius: BorderRadius.circular(6),
          child: LinearProgressIndicator(value: pct, minHeight: 7, color: barColor, backgroundColor: barColor.withValues(alpha: 0.14)),
        ),
      ],
    );
  }

  Widget _checkChip(String label, bool done) => Chip(
        avatar: Icon(done ? Icons.check_circle_rounded : Icons.schedule_rounded, size: 16, color: done ? const Color(0xFF10B981) : const Color(0xFFF59E0B)),
        label: Text(label, style: GoogleFonts.dmSans(fontSize: 11.5, fontWeight: FontWeight.w600)),
      );

  Widget _miniPill(String text, Color color) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.13),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Text(text, style: GoogleFonts.dmSans(fontSize: 10.5, fontWeight: FontWeight.w700, color: color)),
      );

  Widget _box(double width, Widget child) => SizedBox(width: width, child: child);
  Widget _rowWrap(List<Widget> children) => Wrap(spacing: 14, runSpacing: 14, children: children);
}
