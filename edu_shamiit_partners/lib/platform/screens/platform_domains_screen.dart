import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:url_launcher/url_launcher.dart';
import '../platform_providers.dart';


/// Centralized Multi-Institute Custom Domain & Dynamic DNS Control Plane (`/platform/domains`).
class PlatformDomainsScreen extends ConsumerStatefulWidget {
  final String? preselectedInstituteId;
  const PlatformDomainsScreen({super.key, this.preselectedInstituteId});

  @override
  ConsumerState<PlatformDomainsScreen> createState() =>
      _PlatformDomainsScreenState();
}

class _PlatformDomainsScreenState extends ConsumerState<PlatformDomainsScreen> {
  bool _loading = true;
  bool _verifyingId = false;
  bool _provisioningSsl = false;
  Map<String, dynamic> _hostingInfo = {};
  Map<String, dynamic> _stats = {};
  List<Map<String, dynamic>> _institutes = [];
  List<Map<String, dynamic>> _domains = [];
  Map<String, dynamic>? _selected;

  String _search = '';
  String _statusFilter = 'all';
  String _instituteFilter = 'all';
  final TextEditingController _searchCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    if (widget.preselectedInstituteId != null &&
        widget.preselectedInstituteId!.isNotEmpty) {
      _instituteFilter = widget.preselectedInstituteId!;
    }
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
      final res = await ApiService().get(
        '/platform/domains',
        query: {
          if (_instituteFilter != 'all') 'institute_id': _instituteFilter,
          if (_statusFilter != 'all') 'status': _statusFilter,
          if (_search.trim().isNotEmpty) 'search': _search.trim(),
        },
        useCache: false,
      );
      if (res['success'] == true && res['data'] is Map) {
        final d = Map<String, dynamic>.from(res['data'] as Map);
        final list = (d['domains'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        final institutesList = (d['institutes'] as List<dynamic>? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();

        Map<String, dynamic>? nextSel;
        if (list.isNotEmpty) {
          final prevId = _selected?['id']?.toString();
          nextSel = prevId != null
              ? list.firstWhere((x) => x['id']?.toString() == prevId,
                  orElse: () => list.first)
              : list.first;
        }

        if (mounted) {
          setState(() {
            _hostingInfo =
                Map<String, dynamic>.from(d['hosting_info'] as Map? ?? {});
            _stats = Map<String, dynamic>.from(d['stats'] as Map? ?? {});
            _institutes = institutesList;
            _domains = list;
            _selected = nextSel;
            _loading = false;
          });
        }
        return;
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
    if (mounted) setState(() => _loading = false);
  }

  void _copyValue(String label, String value) {
    Clipboard.setData(ClipboardData(text: value));
    showPlatformToast(context, 'Copied $label: $value');
  }

  Future<void> _verifyDomain(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    setState(() => _verifyingId = true);
    try {
      final res = await ApiService().post('/platform/domains/$id/verify', {});
      if (res['success'] == true && res['data'] is Map) {
        final updated = Map<String, dynamic>.from(res['data'] as Map);
        if (mounted) {
          setState(() {
            _selected = updated;
            final idx = _domains.indexWhere((x) => x['id']?.toString() == id);
            if (idx >= 0) _domains[idx] = updated;
          });
          final dnsSt = updated['dns_status']?.toString() ?? 'pending';
          final tlsSt = updated['tls_status']?.toString() ?? 'pending';
          showPlatformToast(
            context,
            dnsSt == 'verified'
                ? 'DNS verified ($tlsSt HTTPS) for ${updated['domain']}'
                : (updated['last_error']?.toString() ??
                    'DNS check completed: $dnsSt'),
            isError: dnsSt == 'error',
          );
        }
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _verifyingId = false);
    }
  }

  Future<void> _provisionSsl(
    Map<String, dynamic> item, {
    bool force = false,
  }) async {
    final id = item['id']?.toString();
    if (id == null || id.isEmpty) return;
    setState(() => _provisioningSsl = true);
    try {
      final res = await ApiService().post(
        '/platform/domains/$id/provision-ssl',
        {'force': force},
      );
      if (res['success'] == true && res['data'] is Map) {
        final updated = Map<String, dynamic>.from(res['data'] as Map);
        if (mounted) {
          setState(() {
            _selected = updated;
            final idx = _domains.indexWhere((x) => x['id']?.toString() == id);
            if (idx >= 0) _domains[idx] = updated;
          });
          final dnsSt = updated['dns_status']?.toString() ?? 'pending';
          final tlsSt = updated['tls_status']?.toString() ?? 'pending';
          showPlatformToast(
            context,
            tlsSt == 'active'
                ? "Let's Encrypt SSL active at https://${updated['domain']}"
                : (updated['last_error']?.toString() ??
                    'DNS: $dnsSt • SSL: $tlsSt'),
            isError: tlsSt != 'active',
          );
        }
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    } finally {
      if (mounted) setState(() => _provisioningSsl = false);
    }
  }

  Future<void> _toggleDomainFlag(
    Map<String, dynamic> item, {
    bool? enforceHttps,
    bool? isActive,
    String? portalType,
  }) async {
    final id = item['id']?.toString();
    if (id == null) return;
    try {
      final res = await ApiService().put('/platform/domains/$id', {
        if (enforceHttps != null) 'enforce_https': enforceHttps,
        if (isActive != null) 'is_active': isActive,
        if (portalType != null) 'portal_type': portalType,
      });
      if (res['success'] == true && res['data'] is Map) {
        final updated = Map<String, dynamic>.from(res['data'] as Map);
        if (mounted) {
          setState(() {
            _selected = updated;
            final idx = _domains.indexWhere((x) => x['id']?.toString() == id);
            if (idx >= 0) _domains[idx] = updated;
          });
          showPlatformToast(context, 'Updated settings for ${updated['domain']}');
        }
      }
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _deleteDomain(Map<String, dynamic> item) async {
    final id = item['id']?.toString();
    final dom = item['domain']?.toString() ?? '';
    if (id == null) return;
    final ok = await showPlatformConfirmDialog(
      context,
      title: 'Remove Custom Domain',
      message:
          'Unbind "$dom" from ${item['institute_name']}? Users will no longer be able to access or log in through $dom.',
      confirmLabel: 'Remove Domain',
      confirmColor: const Color(0xFFEF4444),
    );
    if (!ok) return;
    try {
      await ApiService().delete('/platform/domains/$id');
      if (mounted) showPlatformToast(context, 'Removed domain $dom');
      _selected = null;
      await _load();
    } catch (e) {
      if (mounted) showPlatformToast(context, e.toString(), isError: true);
    }
  }

  Future<void> _showBindDialog({Map<String, dynamic>? existing}) async {
    if (_institutes.isEmpty) {
      showPlatformToast(context, 'No active institutes available.', isError: true);
      return;
    }
    String selectedInstituteId = existing?['institute_id']?.toString() ??
        (_instituteFilter != 'all' &&
                _institutes.any((s) => s['id']?.toString() == _instituteFilter)
            ? _instituteFilter
            : _institutes.first['id'].toString());
    final domainCtrl =
        TextEditingController(text: existing?['domain']?.toString() ?? '');
    String portalType = existing?['portal_type']?.toString() ?? 'admin';
    bool enforceHttps = existing?['enforce_https'] ?? true;
    bool isPrimary = existing?['is_primary'] ?? true;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) {
          final isEdit = existing != null;
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
            title: Text(
              isEdit ? 'Edit Custom Domain' : 'Bind Institute Custom Domain',
              style: GoogleFonts.outfit(fontWeight: FontWeight.w700),
            ),
            content: SizedBox(
              width: 500,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (!isEdit)
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        value: selectedInstituteId,
                        labelText: 'Select Institution',
                        items: _institutes
                            .map((s) => DropdownMenuItem<String>(
                                  value: s['id'].toString(),
                                  child: Text(
                                      '${s['name']} (${s['institute_code'] ?? ''})'),
                                ))
                            .toList(),
                        onChanged: (v) {
                          if (v != null) setS(() => selectedInstituteId = v);
                        },
                      ),
                    const SizedBox(height: 14),
                    TextField(
                      controller: domainCtrl,
                      decoration: _domainInputDecoration(
                        context,
                        'Domain Name',
                        hint: 'e.g. mips.edu.shamiit.com or portal.institute.edu',
                      ),
                    ),
                    const SizedBox(height: 14),
                    AppSearchableDropdownFormField<String>.fromMenuItems(
                      value: portalType,
                      labelText: 'Portal Mode',
                      items: (() {
                        final opts = ref
                            .read(platformLookupsProvider)
                            .optionsFor('DOMAIN_PORTAL_TYPE');
                        if (opts.isNotEmpty) {
                          return opts
                              .where((e) => e.code == 'admin' || e.code == 'academic' || e.code == 'partner')
                              .map((e) => DropdownMenuItem(value: e.code, child: Text(e.label)))
                              .toList();
                        }
                        return const [
                          DropdownMenuItem(
                              value: 'admin',
                              child: Text('Unified Institute Portal (Admin, Staff, Students & Parents)')),
                          DropdownMenuItem(
                              value: 'academic',
                              child: Text('Student / Secondary Alias Domain (Unified Portal)')),
                        ];
                      })(),
                      onChanged: (v) {
                        if (v != null) setS(() => portalType = v);
                      },
                    ),
                    const SizedBox(height: 10),
                    AppGradientSwitchListTile(
                      value: isPrimary,
                      onChanged: (v) => setS(() => isPrimary = v),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Primary Portal Domain'),
                      subtitle: const Text(
                          'Sets this domain as the institute default link'),
                    ),
                    AppGradientSwitchListTile(
                      value: enforceHttps,
                      onChanged: (v) => setS(() => enforceHttps = v),
                      contentPadding: EdgeInsets.zero,
                      title: const Text('Enforce HTTPS (Auto SSL Certificate)'),
                      subtitle: const Text(
                          'Automatically issues & renews TLS via edge gateway'),
                    ),
                  ],
                ),
              ),
            ),
            actions: [
              TextButton(
                onPressed: saving ? null : () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              PlatformPageHeader.primaryButton(
                onPressed: saving
                    ? null
                    : () async {
                        final rawInput = domainCtrl.text.trim();
                        if (rawInput.isEmpty) {
                          showPlatformToast(ctx, 'Enter a domain name',
                              isError: true);
                          return;
                        }
                        var rawDom = rawInput.toLowerCase();
                        if (rawDom.contains('://')) {
                          final parsed = Uri.tryParse(rawDom);
                          if (parsed != null && parsed.host.isNotEmpty) {
                            rawDom = parsed.host;
                          } else {
                            rawDom = rawDom.split('://').last;
                          }
                        }
                        rawDom = rawDom.split('/').first.split('?').first.trim();
                        if (rawDom.contains(':') && !rawDom.startsWith('[')) {
                          rawDom = rawDom.split(':').first;
                        }
                        rawDom = rawDom.replaceAll(RegExp(r'\.+$'), '');
                        if (rawDom.isEmpty) {
                          showPlatformToast(ctx, 'Enter a valid domain hostname',
                              isError: true);
                          return;
                        }
                        setS(() => saving = true);
                        try {
                          Map<String, dynamic> res;
                          if (isEdit) {
                            res = await ApiService().put(
                              '/platform/domains/${existing['id']}',
                              {
                                'domain': rawDom,
                                'portal_type': portalType,
                                'is_primary': isPrimary,
                                'enforce_https': enforceHttps,
                              },
                            );
                          } else {
                            res = await ApiService().post('/platform/domains', {
                              'institute_id': selectedInstituteId,
                              'domain': rawDom,
                              'portal_type': portalType,
                              'is_primary': isPrimary,
                              'enforce_https': enforceHttps,
                            });
                          }
                          Map<String, dynamic>? saved;
                          if (res['success'] == true && res['data'] is Map) {
                            saved = Map<String, dynamic>.from(
                                res['data'] as Map);
                            _selected = saved;
                          }
                          if (ctx.mounted) Navigator.pop(ctx);
                          await _load();
                          if (mounted) {
                            final tls = saved?['tls_status']?.toString() ?? '';
                            final dns = saved?['dns_status']?.toString() ?? '';
                            final dName = saved?['domain']?.toString() ?? rawDom;
                            final sslMsg = saved?['ssl_message']?.toString() ?? '';
                            final errMsg = saved?['last_error']?.toString() ?? '';
                            if (tls == 'active') {
                              showPlatformToast(
                                context,
                                'Domain LIVE & SSL active at https://$dName',
                              );
                            } else if (dns == 'verified' && sslMsg.isNotEmpty) {
                              showPlatformToast(context, sslMsg);
                            } else if (dns == 'error' && errMsg.isNotEmpty) {
                              showPlatformToast(
                                context,
                                'Domain saved! $errMsg',
                              );
                            } else {
                              showPlatformToast(
                                context,
                                'Domain saved! Configure DNS records shown on the right.',
                              );
                            }
                          }
                        } catch (e) {
                          setS(() => saving = false);
                          if (ctx.mounted) {
                            showPlatformToast(ctx, e.toString(), isError: true);
                          }
                        }
                      },
                icon: Icons.check_rounded,
                label: saving
                    ? 'Saving...'
                    : (isEdit ? 'Save Changes' : 'Save & Activate'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final primary = Theme.of(context).colorScheme.primary;
    final serverIp = _hostingInfo['server_public_ip']?.toString() ?? 'Detecting...';
    final platformHost = _hostingInfo['platform_host']?.toString() ?? '-';
    final cnameTarget = _hostingInfo['cname_target']?.toString() ?? '-';

    return SingleChildScrollView(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          PlatformPageHeader(
            eyebrow: 'White-Label Multi-Tenant Edge',
            title: 'Custom Domains & Instant SSL',
            subtitle:
                'Configure custom institute websites across all institutes from one console with live hosting detection, DNS guidance, and automatic HTTPS.',
            icon: Icons.language_rounded,
            isLoading: _loading,
            onRefresh: _load,
            actions: [
              if (ref.watch(platformAuthProvider).canCreate('platform.domains.screen.main'))
                PlatformPageHeader.primaryButton(
                  onPressed: () => _showBindDialog(),
                  icon: Icons.add_link_rounded,
                  label: 'Bind Institute Domain',
                ),
            ],
          ),
          const SizedBox(height: 16),

          // Live Hosting Coordinate Strip (100% dynamic from current server/domain)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: primary.withValues(alpha: isDark ? 0.35 : 0.25)),
            ),
            child: Wrap(
              spacing: 20,
              runSpacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.dns_rounded, size: 18, color: primary),
                    const SizedBox(width: 8),
                    Flexible(
                      child: Text(
                        'Live Server Hosting Targets',
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.outfit(
                          fontWeight: FontWeight.w700,
                          fontSize: 13.5,
                          color: isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                      ),
                    ),
                  ],
                ),
                _hostingChip('Active Console Host', platformHost, isDark, primary),
                _hostingChip('Server Public IP (A Record)', serverIp, isDark, primary),
                _hostingChip('CNAME Target', cnameTarget, isDark, primary),
              ],
            ),
          ),
          const SizedBox(height: 16),

          // KPI Strip
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth >= 1000
                  ? 5
                  : (constraints.maxWidth >= 600 ? 3 : 2);
              final cardW =
                  (constraints.maxWidth - (12 * (cols - 1))) / cols;
              final cards = [
                PlatformKpiCard(
                  label: 'Total Domains',
                  value: '${_stats['total'] ?? _domains.length}',
                  icon: Icons.public_rounded,
                  color: primary,
                ),
                PlatformKpiCard(
                  label: 'DNS Verified',
                  value: '${_stats['verified'] ?? 0}',
                  icon: Icons.verified_rounded,
                  color: const Color(0xFF10B981),
                ),
                PlatformKpiCard(
                  label: 'HTTPS Active',
                  value: '${_stats['https_active'] ?? 0}',
                  icon: Icons.lock_rounded,
                  color: const Color(0xFF0EA5E9),
                ),
                PlatformKpiCard(
                  label: 'Pending / Checking',
                  value: '${_stats['pending'] ?? 0}',
                  icon: Icons.schedule_rounded,
                  color: const Color(0xFFF59E0B),
                ),
                PlatformKpiCard(
                  label: 'Institutes Connected',
                  value: '${_stats['institutes_with_domains'] ?? 0}',
                  icon: Icons.apartment_rounded,
                  color: const Color(0xFF8B5CF6),
                ),
              ];
              return Wrap(
                spacing: 12,
                runSpacing: 12,
                children: cards
                    .map((c) => SizedBox(width: cardW, child: c))
                    .toList(),
              );
            },
          ),
          const SizedBox(height: 18),

          // Responsive Split Pane: Left Domains Directory | Right GitHub-Pages DNS Inspector
          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 980;
              final directory = _buildDomainsDirectory(isDark, primary);
              final inspector = _buildDnsInspector(isDark, primary);
              if (isWide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(flex: 3, child: directory),
                    const SizedBox(width: 16),
                    Expanded(flex: 2, child: inspector),
                  ],
                );
              }
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  directory,
                  const SizedBox(height: 16),
                  inspector,
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _hostingChip(
      String label, String value, bool isDark, Color primary) {
    return InkWell(
      onTap: () => _copyValue(label, value),
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
              color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
        ),
        child: Wrap(
          spacing: 4,
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(
              '$label:',
              style: GoogleFonts.dmSans(
                fontSize: 11.5,
                color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              ),
            ),
            Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.jetBrainsMono(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: primary,
              ),
            ),
            Icon(Icons.copy_rounded, size: 13, color: primary),
          ],
        ),
      ),
    );
  }

  Widget _buildDomainsDirectory(bool isDark, Color primary) {
    return PlatformSectionCard(
      title: 'Registered Institute Domains (${_domains.length})',
      subtitle: 'Select any domain to view live DNS records and HTTPS status',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              SizedBox(
                width: 220,
                child: TextField(
                  controller: _searchCtrl,
                  decoration: _domainInputDecoration(
                    context,
                    'Search domain or institute',
                    hint: 'e.g. mips or Greenfield',
                  ),
                  onChanged: (v) {
                    _search = v;
                    _load();
                  },
                ),
              ),
              SizedBox(
                width: 220,
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: _institutes.any((s) => s['id']?.toString() == _instituteFilter)
                      ? _instituteFilter
                      : 'all',
                  labelText: 'Institution Filter',
                  items: [
                    const DropdownMenuItem(
                        value: 'all', child: Text('All Institutions')),
                    ..._institutes.map((s) => DropdownMenuItem(
                          value: s['id'].toString(),
                          child: Text(s['name']?.toString() ?? 'Institute'),
                        )),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _instituteFilter = v);
                      _load();
                    }
                  },
                ),
              ),
              SizedBox(
                width: 150,
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: _statusFilter,
                  labelText: 'DNS Status',
                  items: [
                    const DropdownMenuItem(value: 'all', child: Text('All Statuses')),
                    ...ref.watch(platformLookupsProvider).optionsFor('DOMAIN_DNS_STATUS').isNotEmpty
                        ? ref
                            .watch(platformLookupsProvider)
                            .optionsFor('DOMAIN_DNS_STATUS')
                            .map((o) => DropdownMenuItem(value: o.code, child: Text(o.label)))
                        : const [
                            DropdownMenuItem(value: 'verified', child: Text('Verified')),
                            DropdownMenuItem(value: 'pending', child: Text('Pending')),
                            DropdownMenuItem(value: 'error', child: Text('Needs Fix')),
                          ],
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      setState(() => _statusFilter = v);
                      _load();
                    }
                  },
                ),
              ),
              if (_search.isNotEmpty || _instituteFilter != 'all' || _statusFilter != 'all')
                TextButton.icon(
                  onPressed: () {
                    _searchCtrl.clear();
                    setState(() {
                      _search = '';
                      _instituteFilter = 'all';
                      _statusFilter = 'all';
                    });
                    _load();
                  },
                  icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                  label: const Text('Clear Filters'),
                ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Padding(
              padding: EdgeInsets.all(32),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_domains.isEmpty)
            Container(
              padding: const EdgeInsets.all(28),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E293B).withValues(alpha: 0.4)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                children: [
                  Icon(Icons.language_rounded,
                      size: 36,
                      color: isDark
                          ? const Color(0xFF64748B)
                          : const Color(0xFF94A3B8)),
                  const SizedBox(height: 10),
                  Text(
                    'No custom domains matched',
                    style: GoogleFonts.outfit(
                        fontSize: 15, fontWeight: FontWeight.w600),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    'Click "Bind Institute Domain" to map an institution portal to its own domain.',
                    textAlign: TextAlign.center,
                    style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                  ),
                ],
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _domains.length,
              separatorBuilder: (_, __) => const SizedBox(height: 8),
              itemBuilder: (ctx, idx) {
                final item = _domains[idx];
                final isSelected =
                    _selected?['id']?.toString() == item['id']?.toString();
                final dom = item['domain']?.toString() ?? '';
                final instituteName = item['institute_name']?.toString() ?? '';
                final portal =
                    (item['portal_type']?.toString() ?? 'admin').toUpperCase();
                final dnsStatus = item['dns_status']?.toString() ?? 'pending';
                final tlsStatus = item['tls_status']?.toString() ?? 'pending';

                return InkWell(
                  onTap: () => setState(() => _selected = item),
                  borderRadius: BorderRadius.circular(12),
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? primary.withValues(alpha: isDark ? 0.14 : 0.08)
                          : (isDark
                              ? const Color(0xFF1E293B).withValues(alpha: 0.45)
                              : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: isSelected
                            ? primary
                            : (isDark
                                ? const Color(0xFF334155)
                                : const Color(0xFFE2E8F0)),
                        width: isSelected ? 1.5 : 1,
                      ),
                    ),
                    child: LayoutBuilder(
                      builder: (ctx, c) {
                        final actions = Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            PlatformStatusBadge(dnsStatus),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: (tlsStatus == 'active'
                                        ? const Color(0xFF10B981)
                                        : const Color(0xFF64748B))
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    tlsStatus == 'active'
                                        ? Icons.lock_rounded
                                        : Icons.lock_open_rounded,
                                    size: 11,
                                    color: tlsStatus == 'active'
                                        ? const Color(0xFF10B981)
                                        : const Color(0xFF64748B),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    tlsStatus == 'active' ? 'HTTPS' : 'SSL WAIT',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: tlsStatus == 'active'
                                          ? const Color(0xFF10B981)
                                          : const Color(0xFF64748B),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (ref.watch(platformAuthProvider).canUpdate('platform.domains.screen.main')) ...[
                              IconButton(
                                tooltip: 'Verify DNS Now',
                                icon: const Icon(Icons.verified_outlined,
                                    size: 17, color: Color(0xFF10B981)),
                                onPressed: _verifyingId || _provisioningSsl
                                    ? null
                                    : () => _verifyDomain(item),
                              ),
                              IconButton(
                                tooltip: "Apply Let's Encrypt SSL",
                                icon: const Icon(Icons.https_rounded,
                                    size: 17, color: Color(0xFF0EA5E9)),
                                onPressed: _verifyingId || _provisioningSsl
                                    ? null
                                    : () => _provisionSsl(
                                          item,
                                          force: tlsStatus == 'active',
                                        ),
                              ),
                              IconButton(
                                tooltip: 'Edit domain',
                                icon: const Icon(Icons.edit_outlined, size: 17),
                                onPressed: () => _showBindDialog(existing: item),
                              ),
                            ],
                            if (ref.watch(platformAuthProvider).canDelete('platform.domains.screen.main'))
                              IconButton(
                                tooltip: 'Remove domain',
                                icon: const Icon(Icons.delete_outline_rounded,
                                    size: 17, color: Color(0xFFEF4444)),
                                onPressed: () => _deleteDomain(item),
                              ),
                          ],
                        );
                        final info = Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    dom,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.outfit(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: primary.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    portal == 'ACADEMIC' ? 'ALIAS' : 'UNIFIED',
                                    style: GoogleFonts.dmSans(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w700,
                                      color: primary,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(
                              instituteName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.dmSans(
                                fontSize: 12,
                                color: isDark
                                    ? const Color(0xFF94A3B8)
                                    : const Color(0xFF475569),
                              ),
                            ),
                          ],
                        );

                        if (c.maxWidth < 540) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              info,
                              const SizedBox(height: 8),
                              Wrap(spacing: 6, runSpacing: 6, children: [actions]),
                            ],
                          );
                        }
                        return Row(
                          children: [
                            Expanded(child: info),
                            const SizedBox(width: 10),
                            actions,
                          ],
                        );
                      },
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildDnsInspector(bool isDark, Color primary) {
    final sel = _selected;
    if (sel == null) {
      return PlatformSectionCard(
        title: 'DNS & HTTPS Setup Guide',
        subtitle: 'Select an institute domain on the left to inspect DNS records',
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 28),
          child: Center(
            child: Text(
              'Bind a domain for any institution to get dynamic CNAME / A / TXT records automatically.',
              textAlign: TextAlign.center,
              style: GoogleFonts.dmSans(
                fontSize: 13,
                color: isDark
                    ? const Color(0xFF94A3B8)
                    : const Color(0xFF64748B),
              ),
            ),
          ),
        ),
      );
    }

    final dom = sel['domain']?.toString() ?? '';
    final dnsStatus = sel['dns_status']?.toString() ?? 'pending';
    final tlsStatus = sel['tls_status']?.toString() ?? 'pending';
    final enforceHttps = sel['enforce_https'] == true;
    final isActive = sel['is_active'] != false;
    final dnsInstr =
        Map<String, dynamic>.from(sel['dns_instructions'] as Map? ?? {});
    final records = (dnsInstr['records'] as List<dynamic>? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
    final lastError = sel['last_error']?.toString();
    final resolvedIps = (sel['last_resolved_ips'] as List<dynamic>? ?? [])
        .map((e) => e.toString())
        .toList();
    final instituteId = sel['institute_id']?.toString() ?? '';

    final bool isVerified = dnsStatus == 'verified';
    final Color bannerColor = isVerified
        ? const Color(0xFF10B981)
        : (dnsStatus == 'error'
            ? const Color(0xFFEF4444)
            : const Color(0xFFF59E0B));

    return PlatformSectionCard(
      title: dom,
      subtitle: 'Bound to ${sel['institute_name'] ?? 'Institution'}',
      trailing: [
        ShamiitRouteLink(
          route: instituteId.isEmpty ? '/platform/institutes' : '/platform/institutes/$instituteId',
          onTapOverride: instituteId.isEmpty
              ? null
              : () => context.go('/platform/institutes/$instituteId'),
          child: OutlinedButton.icon(
            onPressed: instituteId.isEmpty
                ? null
                : () => context.go('/platform/institutes/$instituteId'),
            icon: const Icon(Icons.open_in_new_rounded, size: 15),
            label: const Text('Institute 360'),
          ),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Live status banner (just like GitHub Pages Custom domain status)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: bannerColor.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: bannerColor.withValues(alpha: 0.35)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(
                      isVerified
                          ? Icons.check_circle_rounded
                          : (dnsStatus == 'error'
                              ? Icons.error_outline_rounded
                              : Icons.hourglass_top_rounded),
                      size: 18,
                      color: bannerColor,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        isVerified
                            ? (tlsStatus == 'active'
                                ? 'Site live & TLS encrypted at https://$dom'
                                : 'DNS verified — provisioning SSL certificate')
                            : (dnsStatus == 'error'
                                ? 'DNS check failed'
                                : 'DNS check in progress'),
                        style: GoogleFonts.dmSans(
                          fontWeight: FontWeight.w700,
                          fontSize: 13,
                          color: bannerColor,
                        ),
                      ),
                    ),
                  ],
                ),
                if (lastError != null && lastError.isNotEmpty) ...[
                  const SizedBox(height: 6),
                  Text(
                    lastError,
                    style: GoogleFonts.dmSans(
                      fontSize: 12,
                      color: isDark
                          ? const Color(0xFFE2E8F0)
                          : const Color(0xFF334155),
                    ),
                  ),
                ],
                if (resolvedIps.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    'Current DNS IPs: ${resolvedIps.join(', ')}',
                    style: GoogleFonts.jetBrainsMono(
                      fontSize: 11,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (ref.watch(platformAuthProvider).canUpdate('platform.domains.screen.main')) ...[
                PlatformPageHeader.primaryButton(
                  onPressed: _verifyingId || _provisioningSsl
                      ? null
                      : () => _verifyDomain(sel),
                  icon: _verifyingId
                      ? Icons.sync_rounded
                      : Icons.verified_user_rounded,
                  label: _verifyingId
                      ? 'Checking DNS & TLS...'
                      : 'Check DNS & Activate HTTPS',
                ),
                PlatformPageHeader.secondaryButton(
                  context: context,
                  onPressed: _verifyingId || _provisioningSsl
                      ? null
                      : () => _provisionSsl(sel, force: tlsStatus == 'active'),
                  icon: _provisioningSsl
                      ? Icons.sync_rounded
                      : Icons.https_rounded,
                  label: _provisioningSsl
                      ? "Issuing Let's Encrypt SSL..."
                      : (tlsStatus == 'active'
                          ? "Renew / Re-apply Let's Encrypt SSL"
                          : "Apply Let's Encrypt SSL"),
                ),
              ],
              OutlinedButton.icon(
                onPressed: () async {
                  final url = Uri.parse(
                      '${enforceHttps ? 'https' : 'http'}://$dom/login');
                  if (await canLaunchUrl(url)) {
                    await launchUrl(url, mode: LaunchMode.externalApplication);
                  }
                },
                icon: const Icon(Icons.launch_rounded, size: 15),
                label: const Text('Visit Portal'),
              ),
            ],
          ),
          const SizedBox(height: 12),

          AppGradientSwitchListTile(
            value: enforceHttps,
            onChanged: ref.watch(platformAuthProvider).canUpdate('platform.domains.screen.main')
                ? (v) => _toggleDomainFlag(sel, enforceHttps: v)
                : null,
            contentPadding: EdgeInsets.zero,
            title: Text('Enforce HTTPS',
                style: GoogleFonts.dmSans(
                    fontWeight: FontWeight.w600, fontSize: 13)),
            subtitle: Text(
              tlsStatus == 'active'
                  ? 'Automatic Let\'s Encrypt certificate active'
                  : 'Will auto-activate once DNS points to server',
              style: GoogleFonts.dmSans(fontSize: 11.5),
            ),
          ),
          AppGradientSwitchListTile(
            value: isActive,
            onChanged: ref.watch(platformAuthProvider).canUpdate('platform.domains.screen.main')
                ? (v) => _toggleDomainFlag(sel, isActive: v)
                : null,
            contentPadding: EdgeInsets.zero,
            title: Text('Domain Enabled (Tenant Login Gate)',
                style: GoogleFonts.dmSans(
                    fontWeight: FontWeight.w600, fontSize: 13)),
            subtitle: Text(
              'Only users belonging to ${sel['institute_name']} can sign in via $dom',
              style: GoogleFonts.dmSans(fontSize: 11.5),
            ),
          ),
          const Divider(height: 22),

          Text(
            'Required DNS Records (Configure at Institute Registrar)',
            style: GoogleFonts.outfit(
              fontSize: 14,
              fontWeight: FontWeight.w700,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'These values are computed live from your current hosting server (${_hostingInfo['server_public_ip'] ?? '-'}). If you move your platform server or domain later, instructions update automatically.',
            style: GoogleFonts.dmSans(
              fontSize: 11.5,
              color: isDark
                  ? const Color(0xFF94A3B8)
                  : const Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 10),

          ...records.map((rec) {
            final rType = rec['type']?.toString() ?? 'CNAME';
            final rName = rec['name']?.toString() ?? '@';
            final rVal = rec['value']?.toString() ?? '';
            final rNote = rec['note']?.toString() ?? '';
            final rRole = rec['role']?.toString() ?? '';
            final isPrimaryRec = rRole == 'primary';
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: isDark
                    ? const Color(0xFF1E293B).withValues(alpha: 0.5)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: isPrimaryRec
                      ? primary.withValues(alpha: 0.45)
                      : (isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0)),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                          color: primary.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          rType,
                          style: GoogleFonts.jetBrainsMono(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        'Host / Name: ',
                        style: GoogleFonts.dmSans(
                            fontSize: 11.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                      ),
                      Expanded(
                        child: Text(
                          rName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.jetBrainsMono(
                              fontSize: 12, fontWeight: FontWeight.w700),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy Host/Name',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        onPressed: () => _copyValue('$rType Host', rName),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Text(
                        'Value / Target: ',
                        style: GoogleFonts.dmSans(
                            fontSize: 11.5,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                      ),
                      Expanded(
                        child: Text(
                          rVal,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.jetBrainsMono(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: primary),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Copy Value',
                        visualDensity: VisualDensity.compact,
                        icon: const Icon(Icons.copy_rounded, size: 14),
                        onPressed: () => _copyValue('$rType Value', rVal),
                      ),
                    ],
                  ),
                  if (rNote.isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      rNote,
                      style: GoogleFonts.dmSans(
                        fontSize: 11,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  InputDecoration _domainInputDecoration(
    BuildContext context,
    String label, {
    String? hint,
  }) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return InputDecoration(
      labelText: label,
      hintText: hint,
      isDense: true,
      filled: true,
      fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: BorderSide(
          color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
        ),
      ),
    );
  }
}
