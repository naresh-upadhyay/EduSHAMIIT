import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class IntegrationsCenterWidget extends StatefulWidget {
  final String? instituteId;
  final bool isDark;
  final Map<String, dynamic> integrationsSettings;
  final ValueChanged<Map<String, dynamic>> onSettingsChanged;
  final VoidCallback? onStatsRefresh;

  const IntegrationsCenterWidget({
    super.key,
    required this.instituteId,
    required this.isDark,
    required this.integrationsSettings,
    required this.onSettingsChanged,
    this.onStatsRefresh,
  });

  @override
  State<IntegrationsCenterWidget> createState() =>
      _IntegrationsCenterWidgetState();
}

class _IntegrationsCenterWidgetState extends State<IntegrationsCenterWidget> {
  static const _primaryPurple = Color(0xFF7C3AED);
  bool _loading = true;
  String? _error;
  String _selectedCategory = 'All';
  final Set<String> _testingCodes = {};
  final Set<String> _testingWebhooks = {};

  String? _resolvedInstituteId;
  List<Map<String, dynamic>> _connectors = [];
  List<Map<String, dynamic>> _webhooks = [];
  List<Map<String, dynamic>> _deliveries = [];
  List<Map<String, dynamic>> _eventCatalog = [];
  Map<String, dynamic> _summary = {};

  @override
  void initState() {
    super.initState();
    _loadOverview();
  }

  @override
  void didUpdateWidget(covariant IntegrationsCenterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instituteId != widget.instituteId) {
      _loadOverview();
    }
  }

  String _sidQuery() {
    final s = widget.instituteId;
    if (s == null || s.isEmpty || s == 'All Institutions') return '';
    return '?institute_id=${Uri.encodeComponent(s)}';
  }

  Future<void> _loadOverview() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService()
          .get('/admin/system-config/integrations/overview${_sidQuery()}');
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      if (!mounted) return;
      setState(() {
        _resolvedInstituteId = data['institute_id']?.toString();
        _connectors = List<Map<String, dynamic>>.from(
            (data['connectors'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _webhooks = List<Map<String, dynamic>>.from(
            (data['webhooks'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _deliveries = List<Map<String, dynamic>>.from(
            (data['deliveries'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _eventCatalog = List<Map<String, dynamic>>.from(
            (data['event_catalog'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _summary = Map<String, dynamic>.from(data['summary'] ?? {});
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _showSnack(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(msg, style: GoogleFonts.inter(color: Colors.white)),
        backgroundColor: isError ? Colors.red.shade600 : const Color(0xFF10B981),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _toggleConnectorEnabled(
      Map<String, dynamic> c, bool enabled) async {
    final code = c['connector_code'].toString();
    try {
      await ApiService().put(
        '/admin/system-config/integrations/connectors/$code',
        {
          'institute_id': _resolvedInstituteId ?? widget.instituteId,
          'is_enabled': enabled,
          'config_json': c['config_json'] ?? {},
          'secrets': {},
        },
      );
      _showSnack('${c['display_name']} ${enabled ? 'enabled' : 'disabled'}');
      await _loadOverview();
      widget.onStatsRefresh?.call();
    } catch (e) {
      _showSnack('Failed to update connector: $e', isError: true);
    }
  }

  Future<void> _testConnector(Map<String, dynamic> c) async {
    final code = c['connector_code'].toString();
    setState(() => _testingCodes.add(code));
    try {
      final res = await ApiService().post(
        '/admin/system-config/integrations/connectors/$code/test${_sidQuery()}',
        {},
      );
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      final ok = data['health_status'] == 'healthy';
      _showSnack(
        '${c['display_name']}: ${data['message'] ?? data['health_status']} (${data['latency_ms']} ms)',
        isError: !ok,
      );
      await _loadOverview();
    } catch (e) {
      _showSnack('Connection test failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _testingCodes.remove(code));
    }
  }

  Future<void> _openConnectorConfigDialog(Map<String, dynamic> c) async {
    final code = c['connector_code'].toString();
    final cfg = Map<String, dynamic>.from(c['config_json'] ?? {});
    final hasSec = Map<String, dynamic>.from(c['has_secrets'] ?? {});
    final maskedSec = Map<String, dynamic>.from(c['masked_secrets'] ?? {});
    final cfgFields = List<Map<String, dynamic>>.from(c['config_fields'] ?? []);
    final secFields = List<Map<String, dynamic>>.from(c['secret_fields'] ?? []);

    final cfgCtrls = <String, TextEditingController>{};
    final boolVals = <String, bool>{};
    for (final f in cfgFields) {
      final key = f['key'].toString();
      if (f['type'] == 'bool') {
        boolVals[key] = cfg[key] == true;
      } else {
        cfgCtrls[key] =
            TextEditingController(text: cfg[key]?.toString() ?? '');
      }
    }
    final secCtrls = <String, TextEditingController>{
      for (final f in secFields) f['key'].toString(): TextEditingController(),
    };
    bool isEnabled = c['is_enabled'] == true;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          backgroundColor:
              widget.isDark ? const Color(0xFF1F2937) : Colors.white,
          title: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: _primaryPurple.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.extension_rounded,
                    color: _primaryPurple, size: 20),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      c['display_name']?.toString() ?? code,
                      style: GoogleFonts.poppins(
                        fontSize: 16,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    Text(
                      c['category']?.toString() ?? '',
                      style: GoogleFonts.inter(
                        fontSize: 12,
                        color: Colors.grey.shade500,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 500,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  AppGradientSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isEnabled,
                    activeThumbColor: Colors.white,
                    activeTrackColor: _primaryPurple,
                    title: Text('Connector Active',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: Text(
                      'Allow system modules to dispatch & sync with this integration.',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: Colors.grey.shade500),
                    ),
                    onChanged: (v) => setDlg(() => isEnabled = v),
                  ),
                  const Divider(height: 24),
                  ...cfgFields.map((f) {
                    final key = f['key'].toString();
                    if (f['type'] == 'bool') {
                      return CheckboxListTile(
                        contentPadding: EdgeInsets.zero,
                        value: boolVals[key] ?? false,
                        activeColor: _primaryPurple,
                        title: Text(f['label'].toString(),
                            style: GoogleFonts.inter(fontSize: 13)),
                        onChanged: (v) =>
                            setDlg(() => boolVals[key] = v ?? false),
                      );
                    }
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 12),
                      child: TextField(
                        controller: cfgCtrls[key],
                        decoration: InputDecoration(
                          labelText: f['label'].toString(),
                          hintText: f['hint']?.toString(),
                          border: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(10)),
                          isDense: true,
                        ),
                      ),
                    );
                  }),
                  if (secFields.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        const Icon(Icons.lock_rounded,
                            size: 14, color: Color(0xFF10B981)),
                        const SizedBox(width: 6),
                        Text(
                          'Encrypted Secrets Vault (leave blank to keep existing)',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: const Color(0xFF10B981),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ...secFields.map((f) {
                      final key = f['key'].toString();
                      final configured = hasSec[key] == true;
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: TextField(
                          controller: secCtrls[key],
                          obscureText: true,
                          decoration: InputDecoration(
                            labelText: f['label'].toString(),
                            hintText: configured
                                ? 'Stored: ${maskedSec[key] ?? '••••••••'}'
                                : 'Enter secret key',
                            prefixIcon: const Icon(Icons.vpn_key_outlined,
                                size: 18),
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10)),
                            isDense: true,
                          ),
                        ),
                      );
                    }),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: saving ? null : () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _primaryPurple,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: saving
                  ? null
                  : () async {
                      setDlg(() => saving = true);
                      try {
                        final outCfg = <String, dynamic>{...boolVals};
                        cfgCtrls.forEach((k, ctrl) {
                          outCfg[k] = ctrl.text.trim();
                        });
                        final outSec = <String, String>{};
                        secCtrls.forEach((k, ctrl) {
                          if (ctrl.text.trim().isNotEmpty) {
                            outSec[k] = ctrl.text.trim();
                          }
                        });
                        await ApiService().put(
                          '/admin/system-config/integrations/connectors/$code',
                          {
                            'institute_id': _resolvedInstituteId ?? widget.instituteId,
                            'is_enabled': isEnabled,
                            'config_json': outCfg,
                            'secrets': outSec,
                          },
                        );
                        if (ctx.mounted) Navigator.pop(ctx);
                        _showSnack('${c['display_name']} saved securely');
                        await _loadOverview();
                        widget.onStatsRefresh?.call();
                      } catch (e) {
                        setDlg(() => saving = false);
                        _showSnack('Save failed: $e', isError: true);
                      }
                    },
              icon: saving
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_rounded, size: 16),
              label: const Text('Save & Encrypt'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _openWebhookDialog({Map<String, dynamic>? existing}) async {
    final nameCtrl =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final urlCtrl = TextEditingController(
        text: existing?['endpoint_url']?.toString() ?? '');
    final selectedEvents = <String>{
      ...List<String>.from(existing?['subscribed_events'] ?? ['student.enrolled', 'fee.invoice_paid'])
    };
    bool isActive = existing == null ? true : existing['is_active'] == true;
    bool saving = false;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          backgroundColor:
              widget.isDark ? const Color(0xFF1F2937) : Colors.white,
          title: Text(
            existing == null
                ? 'Register Outbound Webhook'
                : 'Edit Webhook Endpoint',
            style:
                GoogleFonts.poppins(fontSize: 16, fontWeight: FontWeight.w600),
          ),
          content: SizedBox(
            width: 520,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TextField(
                    controller: nameCtrl,
                    decoration: InputDecoration(
                      labelText: 'Endpoint Name',
                      hintText: 'e.g. ERP Data Warehouse Sink',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextField(
                    controller: urlCtrl,
                    decoration: InputDecoration(
                      labelText: 'Destination URL (HTTPS / HTTP)',
                      hintText: 'https://hooks.yourinstitute.edu/edushamiit',
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(10)),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton.icon(
                      onPressed: () {
                        setDlg(() {
                          urlCtrl.text =
                              '${AppConfig.apiBaseUrl}/admin/system-config/webhooks/echo-receiver';
                          if (nameCtrl.text.trim().isEmpty) {
                            nameCtrl.text = 'Built-in HMAC Echo Verifier';
                          }
                        });
                      },
                      icon: const Icon(Icons.bolt_rounded, size: 15),
                      label: const Text('Use Built-in Test Echo Endpoint'),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text('Subscribed Events',
                      style: GoogleFonts.inter(
                          fontWeight: FontWeight.w600, fontSize: 13)),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: _eventCatalog.map((ev) {
                      final evCode = ev['event'].toString();
                      final picked = selectedEvents.contains(evCode);
                      return FilterChip(
                        label: Text(ev['label'].toString(),
                            style: GoogleFonts.inter(fontSize: 12)),
                        selected: picked,
                        selectedColor: _primaryPurple.withValues(alpha: 0.18),
                        checkmarkColor: _primaryPurple,
                        onSelected: (v) {
                          setDlg(() {
                            if (v) {
                              selectedEvents.add(evCode);
                            } else {
                              selectedEvents.remove(evCode);
                            }
                          });
                        },
                      );
                    }).toList(),
                  ),
                  const SizedBox(height: 12),
                  AppGradientSwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: isActive,
                    activeThumbColor: Colors.white,
                    activeTrackColor: _primaryPurple,
                    title: Text('Endpoint Active',
                        style: GoogleFonts.inter(fontSize: 13)),
                    onChanged: (v) => setDlg(() => isActive = v),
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
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: _primaryPurple,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: saving
                  ? null
                  : () async {
                      if (nameCtrl.text.trim().isEmpty ||
                          urlCtrl.text.trim().isEmpty) {
                        _showSnack('Name and URL are required', isError: true);
                        return;
                      }
                      setDlg(() => saving = true);
                      try {
                        if (existing == null) {
                          final res = await ApiService().post(
                            '/admin/system-config/webhooks',
                            {
                              'institute_id': _resolvedInstituteId ?? widget.instituteId,
                              'name': nameCtrl.text.trim(),
                              'endpoint_url': urlCtrl.text.trim(),
                              'subscribed_events': selectedEvents.toList(),
                              'is_active': isActive,
                            },
                          );
                          final secretOnce =
                              res['data']?['signing_secret_once']?.toString();
                          if (ctx.mounted) Navigator.pop(ctx);
                          if (secretOnce != null && mounted) {
                            await Clipboard.setData(
                                ClipboardData(text: secretOnce));
                            _showSnack(
                                'Webhook created & HMAC signing secret copied to clipboard');
                          }
                        } else {
                          await ApiService().put(
                            '/admin/system-config/webhooks/${existing['id']}${_sidQuery()}',
                            {
                              'name': nameCtrl.text.trim(),
                              'endpoint_url': urlCtrl.text.trim(),
                              'subscribed_events': selectedEvents.toList(),
                              'is_active': isActive,
                            },
                          );
                          if (ctx.mounted) Navigator.pop(ctx);
                          _showSnack('Webhook updated');
                        }
                        await _loadOverview();
                      } catch (e) {
                        setDlg(() => saving = false);
                        _showSnack('Failed to save webhook: $e', isError: true);
                      }
                    },
              child: const Text('Save Endpoint'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _testWebhook(Map<String, dynamic> w) async {
    final id = w['id'].toString();
    setState(() => _testingWebhooks.add(id));
    try {
      final res = await ApiService().post(
        '/admin/system-config/webhooks/$id/test${_sidQuery()}',
        {'event_type': 'webhook.test'},
      );
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      final ok = data['status'] == 'delivered';
      _showSnack(
        ok
            ? 'Signed delivery succeeded: HTTP ${data['status_code']} (${data['latency_ms']} ms)'
            : 'Delivery failed: ${data['error_message'] ?? data['status_code']}',
        isError: !ok,
      );
      await _loadOverview();
    } catch (e) {
      _showSnack('Webhook test error: $e', isError: true);
    } finally {
      if (mounted) setState(() => _testingWebhooks.remove(id));
    }
  }

  Future<void> _rotateWebhookSecret(Map<String, dynamic> w) async {
    try {
      final res = await ApiService().post(
        '/admin/system-config/webhooks/${w['id']}/rotate-secret${_sidQuery()}',
        {},
      );
      final newSec = res['data']?['new_secret']?.toString() ?? '';
      if (newSec.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: newSec));
      }
      _showSnack('Secret rotated (24h dual v0/v1 window) & new secret copied');
      await _loadOverview();
    } catch (e) {
      _showSnack('Failed to rotate secret: $e', isError: true);
    }
  }

  Future<void> _revealWebhookSecret(Map<String, dynamic> w) async {
    try {
      final res = await ApiService().post(
        '/admin/system-config/webhooks/${w['id']}/reveal-secret${_sidQuery()}',
        {},
      );
      final sec = res['data']?['signing_secret']?.toString() ?? '';
      if (sec.isNotEmpty) {
        await Clipboard.setData(ClipboardData(text: sec));
        _showSnack('HMAC signing secret copied to clipboard');
      }
    } catch (e) {
      _showSnack('Failed to reveal secret: $e', isError: true);
    }
  }

  Future<void> _deleteWebhook(Map<String, dynamic> w) async {
    try {
      await ApiService().delete(
        '/admin/system-config/webhooks/${w['id']}${_sidQuery()}',
      );
      _showSnack('Webhook removed');
      await _loadOverview();
    } catch (e) {
      _showSnack('Delete failed: $e', isError: true);
    }
  }

  Future<void> _replayDelivery(Map<String, dynamic> d) async {
    try {
      final res = await ApiService().post(
        '/admin/system-config/webhooks/deliveries/${d['id']}/replay${_sidQuery()}',
        {},
      );
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      _showSnack(
        data['status'] == 'delivered'
            ? 'Replay succeeded (HTTP ${data['status_code']})'
            : 'Replay failed: ${data['error_message']}',
        isError: data['status'] != 'delivered',
      );
      await _loadOverview();
    } catch (e) {
      _showSnack('Replay error: $e', isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final cardBg = widget.isDark ? const Color(0xFF1F2937) : Colors.white;
    final borderCol =
        widget.isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final textCol = widget.isDark ? Colors.white : const Color(0xFF1E293B);
    final subCol =
        widget.isDark ? Colors.grey.shade400 : const Color(0xFF64748B);

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(48),
        child: Center(child: CircularProgressIndicator(color: _primaryPurple)),
      );
    }

    if (_error != null) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.red.shade300),
        ),
        child: Column(
          children: [
            const Icon(Icons.error_outline, color: Colors.red, size: 32),
            const SizedBox(height: 8),
            Text(_error!, style: GoogleFonts.inter(color: Colors.red)),
            const SizedBox(height: 12),
            ElevatedButton(
                onPressed: _loadOverview, child: const Text('Retry')),
          ],
        ),
      );
    }

    final categories = [
      'All',
      ...{for (final c in _connectors) c['category'].toString()}
    ];
    final filteredConnectors = _selectedCategory == 'All'
        ? _connectors
        : _connectors
            .where((c) => c['category'] == _selectedCategory)
            .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. KPI Header Row
        LayoutBuilder(
          builder: (ctx, c) {
            final cols = c.maxWidth >= 820 ? 4 : 2;
            final items = [
              (
                'Active Connectors',
                '${_summary['enabled_connectors'] ?? 0} / ${_summary['total_connectors'] ?? _connectors.length}',
                Icons.extension_rounded,
                _primaryPurple
              ),
              (
                'Healthy Endpoints',
                '${_summary['healthy_connectors'] ?? 0}',
                Icons.verified_rounded,
                const Color(0xFF10B981)
              ),
              (
                'Active Webhooks',
                '${_summary['active_webhooks'] ?? _webhooks.length}',
                Icons.webhook_rounded,
                const Color(0xFF3B82F6)
              ),
              (
                'Open Circuits',
                '${_summary['open_circuits'] ?? 0}',
                Icons.warning_amber_rounded,
                (_summary['open_circuits'] ?? 0) > 0
                    ? const Color(0xFFEF4444)
                    : const Color(0xFF64748B)
              ),
            ];
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: items.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: cols == 4 ? 2.6 : 2.2,
              ),
              itemBuilder: (_, idx) {
                final it = items[idx];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderCol),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: it.$4.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(it.$3, color: it.$4, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              it.$2,
                              style: GoogleFonts.poppins(
                                fontSize: 18,
                                fontWeight: FontWeight.w700,
                                color: textCol,
                              ),
                            ),
                            Text(
                              it.$1,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  GoogleFonts.inter(fontSize: 12, color: subCol),
                            ),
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
        const SizedBox(height: 18),

        // 2. Quick Legacy Automation Toggles synced with system_configurations
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderCol),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_fix_high_rounded,
                      color: _primaryPurple, size: 20),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Automation & Sync Policy Toggles',
                      style: GoogleFonts.poppins(
                          fontSize: 15,
                          fontWeight: FontWeight.w600,
                          color: textCol),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                'Control automatic daily attendance broker ingestion and virtual classroom link provisioning.',
                style: GoogleFonts.inter(fontSize: 12, color: subCol),
              ),
              const SizedBox(height: 12),
              _buildPolicyToggle(
                title: 'Biometric Sync Broker Service',
                subtitle:
                    'Automatically ingest terminal punch logs every 15 minutes during institute hours.',
                value: widget.integrationsSettings['enable_biometric_sync'] ??
                    true,
                onChanged: (v) {
                  final next = Map<String, dynamic>.from(
                      widget.integrationsSettings);
                  next['enable_biometric_sync'] = v;
                  widget.onSettingsChanged(next);
                },
                textCol: textCol,
                subCol: subCol,
              ),
              const Divider(height: 18),
              _buildPolicyToggle(
                title: 'Zoom / Meet Auto Classroom Provisioning',
                subtitle:
                    'Auto-generate verified meeting URLs when teachers schedule online live classes.',
                value:
                    widget.integrationsSettings['enable_zoom_integration'] ??
                        false,
                onChanged: (v) {
                  final next = Map<String, dynamic>.from(
                      widget.integrationsSettings);
                  next['enable_zoom_integration'] = v;
                  widget.onSettingsChanged(next);
                },
                textCol: textCol,
                subCol: subCol,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // 3. Connectors Catalog
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderCol),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Enterprise Connectors Catalog',
                            style: GoogleFonts.poppins(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: textCol)),
                        Text(
                            'Institute-isolated credentials stored encrypted at rest with live protocol health verification.',
                            style: GoogleFonts.inter(
                                fontSize: 12, color: subCol)),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Refresh Integrations',
                    onPressed: _loadOverview,
                    icon: const Icon(Icons.refresh_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: categories.map((cat) {
                    final active = _selectedCategory == cat;
                    return Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(cat,
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: active
                                    ? FontWeight.w600
                                    : FontWeight.w500)),
                        selected: active,
                        selectedColor: _primaryPurple.withValues(alpha: 0.15),
                        onSelected: (_) =>
                            setState(() => _selectedCategory = cat),
                      ),
                    );
                  }).toList(),
                ),
              ),
              const SizedBox(height: 16),
              LayoutBuilder(
                builder: (ctx, c) {
                  final cols = c.maxWidth >= 900
                      ? 3
                      : (c.maxWidth >= 560 ? 2 : 1);
                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: filteredConnectors.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: cols,
                      crossAxisSpacing: 14,
                      mainAxisSpacing: 14,
                      mainAxisExtent: 205,
                    ),
                    itemBuilder: (_, idx) {
                      final conn = filteredConnectors[idx];
                      return _buildConnectorCard(
                          conn, cardBg, borderCol, textCol, subCol);
                    },
                  );
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // 4. Webhooks Studio
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: borderCol),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Outbound Webhooks & HMAC Studio',
                            style: GoogleFonts.poppins(
                                fontSize: 16,
                                fontWeight: FontWeight.w600,
                                color: textCol)),
                        Text(
                            'Real-time signed event push (X-EduSHAMIIT-Signature-256) with 24h dual-secret zero-downtime rotation & delivery replay.',
                            style: GoogleFonts.inter(
                                fontSize: 12, color: subCol)),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  ElevatedButton.icon(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: _primaryPurple,
                      foregroundColor: Colors.white,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(10)),
                    ),
                    onPressed: () => _openWebhookDialog(),
                    icon: const Icon(Icons.add_rounded, size: 18),
                    label: const Text('Add Endpoint'),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (_webhooks.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: widget.isDark
                        ? const Color(0xFF111827)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: borderCol),
                  ),
                  child: Column(
                    children: [
                      Icon(Icons.webhook_rounded, size: 32, color: subCol),
                      const SizedBox(height: 8),
                      Text('No webhook endpoints registered yet',
                          style: GoogleFonts.inter(
                              fontWeight: FontWeight.w600, color: textCol)),
                      const SizedBox(height: 4),
                      Text(
                        'Register an endpoint (or use our built-in HMAC Echo Verifier) to stream student, fee, exam, and backup events.',
                        textAlign: TextAlign.center,
                        style: GoogleFonts.inter(fontSize: 12, color: subCol),
                      ),
                    ],
                  ),
                )
              else
                ..._webhooks.map((w) => _buildWebhookTile(w, borderCol, textCol, subCol)),

              if (_deliveries.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text('Recent Webhook Deliveries',
                    style: GoogleFonts.poppins(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: textCol)),
                const SizedBox(height: 10),
                ..._deliveries.take(8).map((d) {
                  final ok = d['status'] == 'delivered';
                  return Container(
                    margin: const EdgeInsets.only(bottom: 8),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    decoration: BoxDecoration(
                      color: widget.isDark
                          ? const Color(0xFF111827)
                          : const Color(0xFFF8FAFC),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: borderCol),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: ok ? const Color(0xFF10B981) : Colors.red,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${d['webhook_name']} • ${d['event_type']}',
                                style: GoogleFonts.inter(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600,
                                    color: textCol),
                              ),
                              Text(
                                'HTTP ${d['status_code'] ?? '--'} • ${d['latency_ms'] ?? 0} ms • Attempt #${d['attempt_count'] ?? 1}${d['created_at'] != null ? ' • ${DateFormatter.formatDateTime(d['created_at'], withSeconds: true)}' : ''}',
                                style: GoogleFonts.inter(
                                    fontSize: 11.5, color: subCol),
                              ),
                              if (!ok &&
                                  (d['error_message']
                                          ?.toString()
                                          .trim()
                                          .isNotEmpty ??
                                      false))
                                Padding(
                                  padding: const EdgeInsets.only(top: 2),
                                  child: Text(
                                    d['error_message'].toString(),
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                        fontSize: 11,
                                        color: Colors.red.shade600),
                                  ),
                                ),
                            ],
                          ),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _replayDelivery(d),
                          icon: const Icon(Icons.replay_rounded, size: 14),
                          label: const Text('Replay',
                              style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildPolicyToggle({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
    required Color textCol,
    required Color subCol,
  }) {
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title,
                  style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      color: textCol)),
              Text(subtitle,
                  style: GoogleFonts.inter(fontSize: 12, color: subCol)),
            ],
          ),
        ),
        AppGradientSwitch(
          value: value,
          activeThumbColor: Colors.white,
          activeTrackColor: _primaryPurple,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _buildConnectorCard(Map<String, dynamic> c, Color cardBg,
      Color borderCol, Color textCol, Color subCol) {
    final code = c['connector_code'].toString();
    final health = c['health_status']?.toString() ?? 'unconfigured';
    final enabled = c['is_enabled'] == true;
    final testing = _testingCodes.contains(code);

    Color badgeCol;
    String badgeText;
    if (health == 'healthy') {
      badgeCol = const Color(0xFF10B981);
      badgeText = 'Healthy';
    } else if (health == 'degraded') {
      badgeCol = const Color(0xFFF59E0B);
      badgeText = 'Degraded';
    } else {
      badgeCol = Colors.grey;
      badgeText = 'Not Tested';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: widget.isDark ? const Color(0xFF111827) : const Color(0xFFFAFAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: enabled ? _primaryPurple.withValues(alpha: 0.45) : borderCol,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeCol.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 6,
                        height: 6,
                        decoration: BoxDecoration(
                            shape: BoxShape.circle, color: badgeCol),
                      ),
                      const SizedBox(width: 5),
                      Text(badgeText,
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: badgeCol)),
                    ],
                  ),
                ),
              ),
              Transform.scale(
                scale: 0.85,
                child: AppGradientSwitch(
                  value: enabled,
                  activeThumbColor: Colors.white,
                  activeTrackColor: _primaryPurple,
                  onChanged: (v) => _toggleConnectorEnabled(c, v),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            c['display_name']?.toString() ?? code,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.poppins(
                fontSize: 13.5, fontWeight: FontWeight.w600, color: textCol),
          ),
          const SizedBox(height: 4),
          Expanded(
            child: Text(
              c['description']?.toString() ?? '',
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 11.5, color: subCol),
            ),
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  onPressed: () => _openConnectorConfigDialog(c),
                  child:
                      const Text('Configure', style: TextStyle(fontSize: 12)),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primaryPurple,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: testing ? null : () => _testConnector(c),
                child: testing
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Test', style: TextStyle(fontSize: 12)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildWebhookTile(Map<String, dynamic> w, Color borderCol,
      Color textCol, Color subCol) {
    final id = w['id'].toString();
    final testing = _testingWebhooks.contains(id);
    final events = List<String>.from(w['subscribed_events'] ?? []);
    final circuitOpen = w['circuit_open'] == true;

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: widget.isDark ? const Color(0xFF111827) : const Color(0xFFFAFAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: circuitOpen ? Colors.red.shade400 : borderCol),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(w['name']?.toString() ?? 'Webhook',
                            style: GoogleFonts.poppins(
                                fontSize: 14,
                                fontWeight: FontWeight.w600,
                                color: textCol)),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                            color: circuitOpen
                                ? Colors.red.withValues(alpha: 0.12)
                                : (w['is_active'] == true
                                    ? const Color(0xFF10B981).withValues(alpha: 0.12)
                                    : Colors.grey.withValues(alpha: 0.15)),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            circuitOpen
                                ? 'Circuit Open'
                                : (w['is_active'] == true
                                    ? 'Active'
                                    : 'Paused'),
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w600,
                              color: circuitOpen
                                  ? Colors.red
                                  : (w['is_active'] == true
                                      ? const Color(0xFF10B981)
                                      : Colors.grey),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Text(
                      w['endpoint_url']?.toString() ?? '',
                      style: GoogleFonts.jetBrainsMono(
                          fontSize: 11.5, color: subCol),
                    ),
                  ],
                ),
              ),
              Wrap(
                spacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: testing ? null : () => _testWebhook(w),
                    icon: testing
                        ? const SizedBox(
                            width: 12,
                            height: 12,
                            child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.send_rounded, size: 14),
                    label:
                        const Text('Send Ping', style: TextStyle(fontSize: 12)),
                  ),
                  IconButton(
                    tooltip: 'Copy Signing Secret',
                    onPressed: () => _revealWebhookSecret(w),
                    icon: const Icon(Icons.key_rounded, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Rotate Signing Secret (24h dual window)',
                    onPressed: () => _rotateWebhookSecret(w),
                    icon: const Icon(Icons.autorenew_rounded, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Edit Endpoint',
                    onPressed: () => _openWebhookDialog(existing: w),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                  ),
                  IconButton(
                    tooltip: 'Delete Endpoint',
                    onPressed: () => _deleteWebhook(w),
                    icon: const Icon(Icons.delete_outline_rounded,
                        size: 18, color: Colors.red),
                  ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              Chip(
                visualDensity: VisualDensity.compact,
                label: Text(
                  'Secret: ${w['signing_secret_preview'] ?? 'whsec_••••'}',
                  style: GoogleFonts.jetBrainsMono(fontSize: 11),
                ),
              ),
              if (w['has_secondary_secret'] == true)
                Chip(
                  visualDensity: VisualDensity.compact,
                  backgroundColor: Colors.amber.withValues(alpha: 0.15),
                  label: Text('24h Dual Rotation Active',
                      style: GoogleFonts.inter(
                          fontSize: 11, color: Colors.amber.shade800)),
                ),
              ...events.map(
                (ev) => Chip(
                  visualDensity: VisualDensity.compact,
                  label: Text(ev, style: GoogleFonts.inter(fontSize: 11)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
