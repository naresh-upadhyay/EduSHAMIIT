import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class AdvancedSystemCenterWidget extends StatefulWidget {
  final String? instituteId;
  final bool isDark;
  final bool maintenanceMode;
  final Map<String, dynamic> advancedSettings;
  final ValueChanged<bool> onMaintenanceChanged;
  final ValueChanged<Map<String, dynamic>> onSettingsChanged;
  final Future<void> Function() onSaveAll;
  final VoidCallback? onStatsRefresh;

  const AdvancedSystemCenterWidget({
    super.key,
    required this.instituteId,
    required this.isDark,
    required this.maintenanceMode,
    required this.advancedSettings,
    required this.onMaintenanceChanged,
    required this.onSettingsChanged,
    required this.onSaveAll,
    this.onStatsRefresh,
  });

  @override
  State<AdvancedSystemCenterWidget> createState() =>
      _AdvancedSystemCenterWidgetState();
}

class _AdvancedSystemCenterWidgetState
    extends State<AdvancedSystemCenterWidget> {
  static const _primaryPurple = Color(0xFF7C3AED);

  bool _loadingTelemetry = true;
  bool _runningCacheFlush = false;
  bool _runningHealthCheck = false;
  bool _runningIntegrityScan = false;
  Map<String, dynamic> _telemetry = {};
  Map<String, dynamic>? _integrityReport;

  late final TextEditingController _maintMsgCtrl;
  late final TextEditingController _rateLimitCtrl;
  late final TextEditingController _maxUploadMbCtrl;
  late final TextEditingController _ipAllowlistCtrl;
  late final TextEditingController _auditRetentionCtrl;

  @override
  void initState() {
    super.initState();
    _maintMsgCtrl = TextEditingController(
      text: widget.advancedSettings['maintenance_message']?.toString() ??
          'Platform is undergoing scheduled maintenance. Please check back in a few minutes.',
    );
    _rateLimitCtrl = TextEditingController(
      text: '${widget.advancedSettings['api_rate_limit_rpm'] ?? 300}',
    );
    _maxUploadMbCtrl = TextEditingController(
      text: '${widget.advancedSettings['max_upload_mb'] ?? 100}',
    );
    _ipAllowlistCtrl = TextEditingController(
      text: widget.advancedSettings['admin_ip_allowlist']?.toString() ?? '',
    );
    _auditRetentionCtrl = TextEditingController(
      text: '${widget.advancedSettings['audit_retention_days'] ?? 365}',
    );
    _loadTelemetry();
  }

  @override
  void didUpdateWidget(covariant AdvancedSystemCenterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instituteId != widget.instituteId) {
      _loadTelemetry();
    }
  }

  @override
  void dispose() {
    _maintMsgCtrl.dispose();
    _rateLimitCtrl.dispose();
    _maxUploadMbCtrl.dispose();
    _ipAllowlistCtrl.dispose();
    _auditRetentionCtrl.dispose();
    super.dispose();
  }

  String _sidQuery() {
    final s = widget.instituteId;
    if (s == null || s.isEmpty || s == 'All Institutions') return '';
    return '?institute_id=${Uri.encodeComponent(s)}';
  }

  void _updateAdvancedKey(String key, dynamic value) {
    final next = Map<String, dynamic>.from(widget.advancedSettings);
    next[key] = value;
    widget.onSettingsChanged(next);
  }

  Future<void> _loadTelemetry() async {
    if (!mounted) return;
    setState(() => _loadingTelemetry = true);
    try {
      final res = await ApiService()
          .get('/admin/system-config/advanced/telemetry${_sidQuery()}');
      if (!mounted) return;
      setState(() {
        _telemetry = Map<String, dynamic>.from(res['data'] ?? {});
        _loadingTelemetry = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() => _loadingTelemetry = false);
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

  Future<void> _flushRedisCache() async {
    setState(() => _runningCacheFlush = true);
    try {
      final res = await ApiService()
          .post('/admin/system-config/maintenance/clear-cache', {});
      _showSnack(res['message']?.toString() ?? 'Cache purged');
      await _loadTelemetry();
    } catch (e) {
      _showSnack('Cache flush failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _runningCacheFlush = false);
    }
  }

  Future<void> _runHealthCheck() async {
    setState(() => _runningHealthCheck = true);
    try {
      final res = await ApiService()
          .post('/admin/system-config/maintenance/health-check', {});
      final d = Map<String, dynamic>.from(res['data'] ?? {});
      _showSnack(
        'DB: ${d['database']} (${d['db_latency_ms'] ?? '--'} ms) • Redis: ${d['redis']} (${d['redis_latency_ms'] ?? '--'} ms)',
        isError: d['services'] != 'healthy',
      );
      await _loadTelemetry();
    } catch (e) {
      _showSnack('Health check failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _runningHealthCheck = false);
    }
  }

  Future<void> _runIntegrityScan() async {
    setState(() => _runningIntegrityScan = true);
    try {
      final res = await ApiService()
          .post('/admin/system-config/advanced/integrity-scan${_sidQuery()}', {});
      setState(() {
        _integrityReport = Map<String, dynamic>.from(res['data'] ?? {});
      });
      _showSnack(
        'Integrity Scan: ${_integrityReport?['overall_status'] == 'healthy' ? 'All checks passed' : 'Attention required'}',
        isError: _integrityReport?['overall_status'] != 'healthy',
      );
    } catch (e) {
      _showSnack('Integrity scan failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _runningIntegrityScan = false);
    }
  }

  String _formatBytes(dynamic raw) {
    final b = double.tryParse('$raw') ?? 0;
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    if (b < 1024 * 1024 * 1024) {
      return '${(b / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    return '${(b / (1024 * 1024 * 1024)).toStringAsFixed(2)} GB';
  }

  @override
  Widget build(BuildContext context) {
    final cardBg = widget.isDark ? const Color(0xFF1F2937) : Colors.white;
    final borderCol =
        widget.isDark ? Colors.grey.shade800 : Colors.grey.shade200;
    final textCol = widget.isDark ? Colors.white : const Color(0xFF1E293B);
    final subCol =
        widget.isDark ? Colors.grey.shade400 : const Color(0xFF64748B);

    final db = Map<String, dynamic>.from(_telemetry['database'] ?? {});
    final redis = Map<String, dynamic>.from(_telemetry['redis'] ?? {});
    final storage = Map<String, dynamic>.from(_telemetry['storage'] ?? {});

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Live Infrastructure Telemetry Strip
        Row(
          children: [
            Expanded(
              child: Text('Live Infrastructure Telemetry',
                  style: GoogleFonts.poppins(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: textCol)),
            ),
            IconButton(
              tooltip: 'Refresh Telemetry',
              onPressed: _loadTelemetry,
              icon: _loadingTelemetry
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2))
                  : const Icon(Icons.refresh_rounded),
            ),
          ],
        ),
        const SizedBox(height: 8),
        LayoutBuilder(
          builder: (ctx, c) {
            final cols = c.maxWidth >= 820 ? 4 : 2;
            final tiles = [
              (
                'PostgreSQL Engine',
                db['online'] == true
                    ? '${db['latency_ms']} ms • ${db['active_connections']} conns'
                    : 'Offline',
                '${_formatBytes(db['database_size_bytes'] ?? 0)} • ${db['public_tables'] ?? 0} tables',
                Icons.dns_rounded,
                db['online'] == true ? const Color(0xFF10B981) : Colors.red
              ),
              (
                'Redis Cache',
                redis['online'] == true
                    ? '${redis['latency_ms']} ms • ${redis['keys_count']} keys'
                    : 'Offline',
                'Memory: ${redis['used_memory_human'] ?? '0B'}',
                Icons.memory_rounded,
                redis['online'] == true
                    ? const Color(0xFF3B82F6)
                    : Colors.amber
              ),
              (
                'Storage & DR Vault',
                '${storage['disk_used_gb'] ?? 0} / ${storage['disk_total_gb'] ?? 0} GB',
                'Vault: ${_formatBytes(storage['backup_vault_bytes'] ?? 0)}',
                Icons.sd_storage_rounded,
                _primaryPurple
              ),
              (
                'Runtime & Crypto',
                '${_telemetry['environment'] ?? 'dev'}'.toUpperCase(),
                'Uptime: ${_telemetry['uptime'] ?? '--'}',
                Icons.speed_rounded,
                const Color(0xFF6366F1)
              ),
            ];
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: tiles.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: cols == 4 ? 2.25 : 1.9,
              ),
              itemBuilder: (_, idx) {
                final t = tiles[idx];
                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: cardBg,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: borderCol),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Row(
                        children: [
                          Icon(t.$4, color: t.$5, size: 17),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(t.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.w600,
                                    color: subCol)),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(t.$2,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.poppins(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: textCol)),
                      Text(t.$3,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              GoogleFonts.inter(fontSize: 11, color: subCol)),
                    ],
                  ),
                );
              },
            );
          },
        ),
        const SizedBox(height: 18),

        // 2. Maintenance Mode & Emergency Lockout Banner
        Container(
          padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: widget.maintenanceMode
                  ? Colors.red.shade400
                  : borderCol,
              width: widget.maintenanceMode ? 1.5 : 1,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: (widget.maintenanceMode
                              ? Colors.red
                              : Colors.amber.shade700)
                          .withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.engineering_rounded,
                        color: widget.maintenanceMode
                            ? Colors.red
                            : Colors.amber.shade700,
                        size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Maintenance Mode & Access Gate',
                            style: GoogleFonts.poppins(
                                fontSize: 15.5,
                                fontWeight: FontWeight.w600,
                                color: textCol)),
                        Text(
                            'When active, returns HTTP 503 for non-admin traffic while keeping Super Admin & System Config accessible.',
                            style:
                                GoogleFonts.inter(fontSize: 12, color: subCol)),
                      ],
                    ),
                  ),
                  AppGradientSwitch(
                    value: widget.maintenanceMode,
                    activeThumbColor: Colors.white,
                    activeTrackColor: Colors.red,
                    onChanged: widget.onMaintenanceChanged,
                  ),
                ],
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _maintMsgCtrl,
                onChanged: (v) =>
                    _updateAdvancedKey('maintenance_message', v),
                decoration: InputDecoration(
                  labelText: 'Public Maintenance Notice Message',
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                  isDense: true,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // 3. API Gateway, Security & Retention Controls
        LayoutBuilder(
          builder: (ctx, c) {
            final twoCol = c.maxWidth >= 860;
            final gwCard = _buildGatewayCard(cardBg, borderCol, textCol, subCol);
            final opsCard = _buildOpsCard(cardBg, borderCol, textCol, subCol);
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: gwCard),
                  const SizedBox(width: 16),
                  Expanded(child: opsCard),
                ],
              );
            }
            return Column(
              children: [
                gwCard,
                const SizedBox(height: 16),
                opsCard,
              ],
            );
          },
        ),

        if (_integrityReport != null) ...[
          const SizedBox(height: 18),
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
                Text(
                  'Tenant Security & Integrity Audit (${DateFormatter.formatDateTime(_integrityReport!['scanned_at'], withSeconds: true)})',
                  style: GoogleFonts.poppins(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: textCol),
                ),
                const SizedBox(height: 10),
                ...List<Map<String, dynamic>>.from(
                        (_integrityReport!['checks'] as List? ?? [])
                            .map((e) => Map<String, dynamic>.from(e as Map)))
                    .map((chk) {
                  final st = chk['status']?.toString() ?? 'pass';
                  final col = st == 'pass'
                      ? const Color(0xFF10B981)
                      : (st == 'warn' ? Colors.amber.shade700 : Colors.red);
                  final icon = st == 'pass'
                      ? Icons.check_circle_rounded
                      : (st == 'warn'
                          ? Icons.warning_amber_rounded
                          : Icons.error_rounded);
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(
                      children: [
                        Icon(icon, color: col, size: 18),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(chk['check']?.toString() ?? '',
                                  style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: textCol)),
                              Text(chk['detail']?.toString() ?? '',
                                  style: GoogleFonts.inter(
                                      fontSize: 12, color: subCol)),
                            ],
                          ),
                        ),
                      ],
                    ),
                  );
                }),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildGatewayCard(
      Color cardBg, Color borderCol, Color textCol, Color subCol) {
    return Container(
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
              const Icon(Icons.tune_rounded, color: _primaryPurple, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('API Gateway & Governance Policies',
                    style: GoogleFonts.poppins(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: textCol)),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _rateLimitCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (v) => _updateAdvancedKey(
                      'api_rate_limit_rpm', int.tryParse(v) ?? 300),
                  decoration: InputDecoration(
                    labelText: 'API Rate Limit (req/min)',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: TextField(
                  controller: _maxUploadMbCtrl,
                  keyboardType: TextInputType.number,
                  onChanged: (v) => _updateAdvancedKey(
                      'max_upload_mb', int.tryParse(v) ?? 100),
                  decoration: InputDecoration(
                    labelText: 'Max Upload Size (MB)',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10)),
                    isDense: true,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _auditRetentionCtrl,
            keyboardType: TextInputType.number,
            onChanged: (v) => _updateAdvancedKey(
                'audit_retention_days', int.tryParse(v) ?? 365),
            decoration: InputDecoration(
              labelText: 'Compliance Audit Log Retention (Days)',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              isDense: true,
            ),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _ipAllowlistCtrl,
            onChanged: (v) => _updateAdvancedKey('admin_ip_allowlist', v.trim()),
            decoration: InputDecoration(
              labelText: 'Admin IP Allowlist CIDRs (optional CSV)',
              hintText: 'e.g. 103.21.14.0/24, 192.168.1.0/24',
              border:
                  OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              isDense: true,
            ),
          ),
          const SizedBox(height: 10),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: widget.advancedSettings['enable_verbose_api_audit'] ?? true,
            activeThumbColor: Colors.white,
            activeTrackColor: _primaryPurple,
            title: Text('Verbose API Request Telemetry',
                style: GoogleFonts.inter(fontSize: 13)),
            onChanged: (v) =>
                _updateAdvancedKey('enable_verbose_api_audit', v),
          ),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: widget.advancedSettings['enable_debug_diagnostics'] ?? false,
            activeThumbColor: Colors.white,
            activeTrackColor: _primaryPurple,
            title: Text('Diagnostic Trace Headers',
                style: GoogleFonts.inter(fontSize: 13)),
            onChanged: (v) =>
                _updateAdvancedKey('enable_debug_diagnostics', v),
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: _primaryPurple,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: widget.onSaveAll,
              icon: const Icon(Icons.save_rounded, size: 17),
              label: const Text('Apply & Persist Advanced Policies'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOpsCard(
      Color cardBg, Color borderCol, Color textCol, Color subCol) {
    return Container(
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
              const Icon(Icons.build_circle_outlined,
                  color: Color(0xFF3B82F6), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('System Diagnostics & Operations Toolkit',
                    style: GoogleFonts.poppins(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: textCol)),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Execute live infrastructure cache maintenance, database/Redis probes, and RLS tenant isolation audits.',
            style: GoogleFonts.inter(fontSize: 12, color: subCol),
          ),
          const SizedBox(height: 16),
          _opTile(
            icon: Icons.cleaning_services_rounded,
            color: const Color(0xFFF59E0B),
            title: 'Purge Redis Runtime Cache',
            subtitle: 'Clears cached config & lookup keys immediately',
            loading: _runningCacheFlush,
            onTap: _flushRedisCache,
            borderCol: borderCol,
            textCol: textCol,
            subCol: subCol,
          ),
          const SizedBox(height: 10),
          _opTile(
            icon: Icons.monitor_heart_rounded,
            color: const Color(0xFF10B981),
            title: 'Deep DB & Redis Latency Probe',
            subtitle: 'Measures real query & memory store round-trip ms',
            loading: _runningHealthCheck,
            onTap: _runHealthCheck,
            borderCol: borderCol,
            textCol: textCol,
            subCol: subCol,
          ),
          const SizedBox(height: 10),
          _opTile(
            icon: Icons.security_rounded,
            color: _primaryPurple,
            title: 'Run RLS & Tenant Isolation Scan',
            subtitle: 'Audits policy coverage, vault files & webhook circuits',
            loading: _runningIntegrityScan,
            onTap: _runIntegrityScan,
            borderCol: borderCol,
            textCol: textCol,
            subCol: subCol,
          ),
        ],
      ),
    );
  }

  Widget _opTile({
    required IconData icon,
    required Color color,
    required String title,
    required String subtitle,
    required bool loading,
    required VoidCallback onTap,
    required Color borderCol,
    required Color textCol,
    required Color subCol,
  }) {
    return InkWell(
      onTap: loading ? null : onTap,
      borderRadius: BorderRadius.circular(12),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: widget.isDark
              ? const Color(0xFF111827)
              : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: borderCol),
        ),
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: color.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(9),
              ),
              child: Icon(icon, color: color, size: 18),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: textCol)),
                  Text(subtitle,
                      style: GoogleFonts.inter(fontSize: 11.5, color: subCol)),
                ],
              ),
            ),
            loading
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.chevron_right_rounded, size: 20),
          ],
        ),
      ),
    );
  }
}
