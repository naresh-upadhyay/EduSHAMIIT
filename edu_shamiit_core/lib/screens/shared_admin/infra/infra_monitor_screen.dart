import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:google_fonts/google_fonts.dart';
import 'docker_container_config_dialog.dart';


class AdminInfraMonitorScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const AdminInfraMonitorScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<AdminInfraMonitorScreen> createState() =>
      _AdminInfraMonitorScreenState();
}

class _AdminInfraMonitorScreenState extends ConsumerState<AdminInfraMonitorScreen>
    with SingleTickerProviderStateMixin {
  bool _canControlInfra(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canUseFeature('platform.infra.feature.control_services')
      : rbac.canUpdate('infra_monitor.screen.main');

  bool _canViewInfraTab(UnifiedRbacAccessor rbac, int idx) {
    if (rbac.isPlatformMode) {
      return rbac.canViewScreen('platform.infra.screen.main.view');
    }
    const adminKeys = [
      'infra_monitor.screen.main.view',
      'infra_monitor.screen.main.tab.services.view',
      'infra_monitor.screen.main.tab.metrics.view',
      'infra_monitor.screen.main.tab.console.view',
    ];
    if (idx < 0 || idx >= adminKeys.length) return false;
    return idx == 0 ? rbac.hasPermission(adminKeys[0]) : rbac.canViewTab(adminKeys[idx]);
  }
  final ScrollController _scrollController = ScrollController();
  final ScrollController _terminalScrollController = ScrollController();
  final TextEditingController _terminalInputController = TextEditingController();

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _livePolling = true;
  String? _error;

  Map<String, dynamic> _data = {};
  Map<String, dynamic> _metrics = {};
  Map<String, dynamic> _healthSummary = {};
  Map<String, dynamic> _gauges = {};
  Map<String, dynamic> _dockerInfo = {};
  Map<String, dynamic> _pgHealth = {};
  Map<String, dynamic> _redisHealth = {};
  Map<String, dynamic> _backupsHealth = {};
  List<Map<String, dynamic>> _containers = [];
  List<Map<String, dynamic>> _servers = [];
  List<Map<String, dynamic>> _alerts = [];
  List<Map<String, dynamic>> _institutions = [];
  List<Map<String, dynamic>> _dailyChart = [];
  List<Map<String, dynamic>> _hourlyChart = [];
  List<Map<String, dynamic>> _services = [];
  List<Map<String, dynamic>> _topEndpoints = [];
  List<Map<String, dynamic>> _recentErrors = [];
  List<Map<String, dynamic>> _activeQueries = [];

  // UI & Filter State
  late int _activeTab;
  late final TabController _tabController;
  bool _showHourlyChart = false;
  String _selectedStack = 'All Stacks';
  String _containerSearch = '';
  String _containerHealthFilter = 'All Status';
  String _instSearch = '';
  String _instStatusFilter = 'All Status';
  String _cSortBy = 'name';
  String _cSortDir = 'ASC';
  String _epSortBy = 'hits';
  String _epSortDir = 'DESC';
  String _instSortBy = 'requests_24h';
  String _instSortDir = 'DESC';

  int? get _cSortColIdx => switch (_cSortBy) {
        'name' => 0,
        'project' => 1,
        'state' => 2,
        'cpu_pct' => 3,
        'memory_pct' => 4,
        'net_rx_mb' => 5,
        _ => null,
      };

  int? get _epSortColIdx => switch (_epSortBy) {
        'method' => 0,
        'path' => 1,
        'hits' => 2,
        'err_5xx' => 3,
        'avg_ms' => 4,
        'p95_ms' => 5,
        _ => null,
      };

  int? get _instSortColIdx => switch (_instSortBy) {
        'name' => 0,
        'status' => 1,
        'uptime' => 2,
        'response_ms' => 3,
        'requests_24h' => 4,
        'active_users_15m' => 5,
        'storage_mb' => 6,
        'alerts' => 7,
        _ => null,
      };

  void _onSortInfra(String table, String sortKey, bool ascending) {
    setState(() {
      if (table == 'container') {
        if (_cSortBy == sortKey) {
          _cSortDir = _cSortDir == 'ASC' ? 'DESC' : 'ASC';
        } else {
          _cSortBy = sortKey;
          _cSortDir = ascending ? 'ASC' : 'DESC';
        }
      } else if (table == 'endpoint') {
        if (_epSortBy == sortKey) {
          _epSortDir = _epSortDir == 'ASC' ? 'DESC' : 'ASC';
        } else {
          _epSortBy = sortKey;
          _epSortDir = ascending ? 'ASC' : 'DESC';
        }
      } else if (table == 'inst') {
        if (_instSortBy == sortKey) {
          _instSortDir = _instSortDir == 'ASC' ? 'DESC' : 'ASC';
        } else {
          _instSortBy = sortKey;
          _instSortDir = ascending ? 'ASC' : 'DESC';
        }
      }
    });
    _fetchStats(showLoading: false);
  }

  // Node / Container Inspector & Terminal
  Map<String, dynamic>? _selectedNode;
  final List<double> _selectedCpuHistory = [];
  final List<double> _selectedRamHistory = [];
  String _activeInspectorTab = 'Metrics';
  List<String> _inspectorLogs = [];
  bool _loadingInspectorLogs = false;
  final Set<String> _busyContainers = {};

  final List<String> _terminalOutput = [
    "EduSHAMIIT Live SRE Shell ready. Type 'help' or click a quick probe below.",
  ];
  bool _runningCommand = false;
  Timer? _refreshTimer;
  StreamSubscription<Map<String, dynamic>>? _infraRealtimeSub;

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 3);
    _tabController = TabController(length: 4, vsync: this, initialIndex: _activeTab);
    _fetchStats(showLoading: true);
    RealtimeEventService.instance.subscribeTopic('infra:stats');
    unawaited(RealtimeEventService.instance.ensureConnected());
    _infraRealtimeSub =
        RealtimeEventService.instance.onPrefix('infra.').listen((event) {
      if (!mounted || !_livePolling || !PageVisibilityService.instance.isVisible) {
        return;
      }
      final raw = event['data'];
      if (raw is Map && _selectedStack == 'All Stacks') {
        _applyInfraSnapshot(Map<String, dynamic>.from(raw));
      } else if (!_isRefreshing) {
        _fetchStats(showLoading: false);
      }
    });
    _refreshTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (!mounted ||
          !_livePolling ||
          _isRefreshing ||
          RealtimeEventService.instance.isConnected ||
          !PageVisibilityService.instance.isVisible) {
        return;
      }
      _fetchStats(showLoading: false);
    });
  }

  @override
  void dispose() {
    RealtimeEventService.instance.unsubscribeTopic('infra:stats');
    _infraRealtimeSub?.cancel();
    _refreshTimer?.cancel();
    _tabController.dispose();
    _scrollController.dispose();
    _terminalScrollController.dispose();
    _terminalInputController.dispose();
    super.dispose();
  }

  List<Map<String, dynamic>> _asMapList(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map>().map((m) => Map<String, dynamic>.from(m)).toList();
  }

  void _applyInfraSnapshot(Map<String, dynamic> d) {
    if (!mounted) return;
    setState(() {
      _data = d;
      _metrics = Map<String, dynamic>.from(d['metrics'] as Map? ?? {});
      _healthSummary =
          Map<String, dynamic>.from(d['health_summary'] as Map? ?? {});
      _gauges = Map<String, dynamic>.from(d['gauges'] as Map? ?? {});
      _dockerInfo = Map<String, dynamic>.from(d['docker_info'] as Map? ?? {});
      _pgHealth = Map<String, dynamic>.from(d['pg_health'] as Map? ?? {});
      _redisHealth = Map<String, dynamic>.from(d['redis_health'] as Map? ?? {});
      _backupsHealth =
          Map<String, dynamic>.from(d['backups_health'] as Map? ?? {});
      _containers = _asMapList(d['containers']);
      _servers = _asMapList(d['servers']);
      _alerts = _asMapList(d['alerts']);
      _institutions =
          _asMapList(d['institutions_overview'] ?? d['institutions']);
      _dailyChart = _asMapList(d['response_time_chart'] ?? d['chart_data']);
      _hourlyChart = _asMapList(d['hourly_chart']);
      _services = _asMapList(d['services_status'] ?? d['services']);
      _topEndpoints = _asMapList(d['top_endpoints']);
      _recentErrors = _asMapList(d['recent_errors']);
      _activeQueries = _asMapList(d['active_queries']);
      _isLoading = false;
      _error = null;

      if (_selectedNode != null) {
        final targetName = _selectedNode!['name'];
        final updated = _containers.firstWhere(
          (c) => c['name'] == targetName,
          orElse: () => _servers.firstWhere(
            (s) => s['name'] == targetName,
            orElse: () => _selectedNode!,
          ),
        );
        _selectedNode = updated;
        final cpu = _num(updated['cpu_pct'] ?? updated['cpu_usage']);
        final ram = _num(updated['memory_pct'] ?? updated['memory_usage']);
        _selectedCpuHistory.add(cpu);
        _selectedRamHistory.add(ram);
        if (_selectedCpuHistory.length > 16) _selectedCpuHistory.removeAt(0);
        if (_selectedRamHistory.length > 16) _selectedRamHistory.removeAt(0);
      }
    });
  }

  Future<void> _fetchStats({bool showLoading = true, bool force = false}) async {
    if (showLoading) {
      setState(() {
        if (_data.isEmpty) {
          _isLoading = true;
        } else {
          _isRefreshing = true;
        }
        _error = null;
      });
    } else {
      setState(() => _isRefreshing = true);
    }

    try {
      final params = <String>[
        'c_sort_by=$_cSortBy',
        'c_sort_dir=$_cSortDir',
        'ep_sort_by=$_epSortBy',
        'ep_sort_dir=$_epSortDir',
        'inst_sort_by=$_instSortBy',
        'inst_sort_dir=$_instSortDir',
      ];
      if (_selectedStack != 'All Stacks') {
        params.add('stack=${Uri.encodeQueryComponent(_selectedStack)}');
      }
      if (force) params.add('refresh=true');
      final q = params.isEmpty ? '' : '?${params.join('&')}';
      final res = await ApiService().get('/admin/institutes/infra/stats$q', useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        _applyInfraSnapshot(Map<String, dynamic>.from(res['data'] as Map));
      } else {
        throw Exception(res['detail'] ?? res['message'] ?? 'Failed to load telemetry');
      }
    } catch (e) {
      if (!mounted) return;
      if (_data.isEmpty) {
        setState(() => _error = e.toString());
      } else if (showLoading) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Telemetry sync failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
        });
      }
    }
  }

  double _num(dynamic v, [double fallback = 0.0]) {
    if (v is num) return v.toDouble();
    return double.tryParse(v?.toString() ?? '') ?? fallback;
  }

  int _intVal(dynamic v, [int fallback = 0]) {
    if (v is int) return v;
    if (v is num) return v.toInt();
    return int.tryParse(v?.toString() ?? '') ?? fallback;
  }

  Color _healthColor(String health) {
    switch (health.toLowerCase()) {
      case 'critical':
      case 'exited':
      case 'stopped':
      case 'dead':
        return const Color(0xFFEF4444);
      case 'warning':
      case 'restarting':
      case 'degraded':
      case 'paused':
        return const Color(0xFFF59E0B);
      default:
        return const Color(0xFF10B981);
    }
  }

  String _formatRefreshedAt() {
    final raw = _data['refreshed_at']?.toString();
    if (raw == null || raw.isEmpty) return 'Live';
    return DateFormatter.formatTime(raw, withSeconds: true, fallback: 'Live');
  }

  void _selectNode(Map<String, dynamic> node) {
    final matchingContainer = _containers.firstWhere(
      (c) => c['name'] == node['name'],
      orElse: () => node,
    );
    setState(() {
      _selectedNode = matchingContainer;
      _selectedCpuHistory.clear();
      _selectedRamHistory.clear();
      final cVal = _num(matchingContainer['cpu_pct'] ?? matchingContainer['cpu_usage']);
      final mVal = _num(matchingContainer['memory_pct'] ?? matchingContainer['memory_usage']);
      _selectedCpuHistory.add(cVal);
      _selectedRamHistory.add(mVal);
      _inspectorLogs = [];
    });
    if (_activeInspectorTab == 'Logs') {
      _loadInspectorLogs('${matchingContainer['name']}');
    }
  }

  Future<void> _loadInspectorLogs(String containerName) async {
    setState(() => _loadingInspectorLogs = true);
    try {
      final res = await ApiService().get(
        '/admin/institutes/infra/containers/${Uri.encodeComponent(containerName)}/logs?tail=100',
        useCache: false,
      );
      if (!mounted) return;
      if (res['success'] == true && res['data'] is Map) {
        final rawLines = (res['data']['lines'] as List? ?? []).map((e) => e.toString()).toList();
        setState(() {
          _inspectorLogs = rawLines.isEmpty ? ['(No log output returned)'] : rawLines;
        });
      } else {
        setState(() => _inspectorLogs = ['Logs unavailable: ${res['detail'] ?? 'Unknown error'}']);
      }
    } catch (e) {
      if (mounted) setState(() => _inspectorLogs = ['Failed to stream logs: $e']);
    } finally {
      if (mounted) setState(() => _loadingInspectorLogs = false);
    }
  }

  Future<void> _showLogsModal(String containerName) async {
    List<String> modalLines = ['Loading logs for $containerName...'];
    bool loading = true;

    Future<void> fetchModal(StateSetter setDlgState) async {
      setDlgState(() => loading = true);
      try {
        final res = await ApiService().get(
          '/admin/institutes/infra/containers/${Uri.encodeComponent(containerName)}/logs?tail=150',
          useCache: false,
        );
        if (res['success'] == true && res['data'] is Map) {
          final lines = (res['data']['lines'] as List? ?? []).map((e) => e.toString()).toList();
          setDlgState(() {
            modalLines = lines.isEmpty ? ['(Container log stream is empty)'] : lines;
            loading = false;
          });
        } else {
          setDlgState(() {
            modalLines = ['Error: ${res['detail'] ?? 'Logs unavailable'}'];
            loading = false;
          });
        }
      } catch (e) {
        setDlgState(() {
          modalLines = ['Failed to load logs: $e'];
          loading = false;
        });
      }
    }

    if (!mounted) return;
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool started = false;
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            if (!started) {
              started = true;
              Future.microtask(() => fetchModal(setDlgState));
            }
            final size = MediaQuery.sizeOf(ctx);
            return AlertDialog(
              insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
              title: Row(
                children: [
                  const Icon(Icons.article_outlined, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Logs • $containerName',
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.w700),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Copy all logs',
                    icon: const Icon(Icons.copy_rounded, size: 18),
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: modalLines.join('\n')));
                      ScaffoldMessenger.of(ctx).showSnackBar(
                        const SnackBar(content: Text('Logs copied to clipboard')),
                      );
                    },
                  ),
                  IconButton(
                    tooltip: 'Refresh logs',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: loading ? null : () => fetchModal(setDlgState),
                  ),
                ],
              ),
              content: SizedBox(
                width: math.min(820.0, size.width - 48),
                height: math.min(460.0, size.height * 0.65),
                child: Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0B1120),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: loading
                      ? const Center(child: CircularProgressIndicator())
                      : SelectionArea(
                          child: ListView.builder(
                            itemCount: modalLines.length,
                            itemBuilder: (_, idx) => Padding(
                              padding: const EdgeInsets.symmetric(vertical: 1.5),
                              child: Text(
                                modalLines[idx],
                                style: GoogleFonts.jetBrainsMono(
                                  fontSize: 11,
                                  color: const Color(0xFF34D399),
                                ),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            );
          },
        );
      },
    );
  }

  bool get _isPartnerScope => '${_data['scope'] ?? ''}' == 'partner';

  Future<void> _openContainerConfig(Map<String, dynamic> ct) async {
    final name = '${ct['name'] ?? ''}';
    if (name.isEmpty) return;
    final updated = await DockerContainerConfigDialog.show(
      context,
      containerName: name,
      initialSummary: ct,
      apiPrefix: '/admin/institutes/infra/containers',
    );
    if (updated && mounted) {
      await _fetchStats(showLoading: false, force: true);
    }
  }

  Future<void> _reapplySavedConfigs() async {
    setState(() => _isRefreshing = true);
    try {
      final res = await ApiService().post(
        '/admin/institutes/infra/containers/apply-saved',
        {},
      );
      if (!mounted) return;
      final ok = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            res['message']?.toString() ??
                (ok ? 'Saved container configs re-applied.' : 'Re-apply failed.'),
          ),
          backgroundColor: ok ? const Color(0xFF10B981) : const Color(0xFFEF4444),
        ),
      );
      await _fetchStats(showLoading: false, force: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Re-apply error: $e'),
            backgroundColor: const Color(0xFFEF4444),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isRefreshing = false);
    }
  }

  Future<void> _controlContainer(String containerName, String action) async {
    if (action == 'stop') {
      final confirm = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text('Stop Container `$containerName`?'),
          content: const Text(
            'Stopping a live service container will interrupt active workloads bound to it.',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444), foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Stop Container'),
            ),
          ],
        ),
      );
      if (confirm != true || !mounted) return;
    }

    setState(() => _busyContainers.add(containerName));
    try {
      final res = await ApiService().post('/admin/institutes/infra/services/control', {
        'container_name': containerName,
        'service_name': containerName,
        'action': action,
      });
      if (!mounted) return;
      final ok = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ?? (ok ? 'Action applied' : 'Action failed')),
          backgroundColor: ok ? null : const Color(0xFFEF4444),
        ),
      );
      await _fetchStats(showLoading: false, force: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Container control error: $e'), backgroundColor: const Color(0xFFEF4444)),
        );
      }
    } finally {
      if (mounted) setState(() => _busyContainers.remove(containerName));
    }
  }

  Future<void> _openDdosShieldDialog() async {
    final ipCtrl = TextEditingController();
    final reasonCtrl = TextEditingController(text: 'Manual block from Infra Monitor');
    int durationSec = 3600;
    bool loading = true;
    String? error;
    Map<String, dynamic> statusData = {};

    Future<void> load(StateSetter setLocal) async {
      setLocal(() {
        loading = true;
        error = null;
      });
      try {
        final res = await ApiService().get('/platform/security/ddos-status', useCache: false);
        statusData = (res['data'] is Map) ? Map<String, dynamic>.from(res['data'] as Map) : {};
      } catch (e) {
        error = e.toString();
      } finally {
        setLocal(() => loading = false);
      }
    }

    await showDialog<void>(
      context: context,
      builder: (ctx) {
        bool started = false;
        return StatefulBuilder(
          builder: (ctx, setLocal) {
            if (!started) {
              started = true;
              Future.microtask(() => load(setLocal));
            }
            final bansRaw = statusData['active_bans'] ?? statusData['bans'];
            final bans = (bansRaw is List) ? bansRaw : const [];
            final redisOk = statusData['redis_connected'] == true;

            return AlertDialog(
              title: Row(
                children: [
                  const Icon(Icons.shield_rounded, color: Color(0xFF10B981)),
                  const SizedBox(width: 8),
                  const Expanded(child: Text('DDoS Shield & IP Bans')),
                  IconButton(
                    tooltip: 'Refresh',
                    icon: const Icon(Icons.refresh_rounded, size: 18),
                    onPressed: loading ? null : () => load(setLocal),
                  ),
                ],
              ),
              content: SizedBox(
                width: 560,
                child: loading
                    ? const Padding(
                        padding: EdgeInsets.all(24),
                        child: Center(child: CircularProgressIndicator()),
                      )
                    : SingleChildScrollView(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            if (error != null)
                              Padding(
                                padding: const EdgeInsets.only(bottom: 12),
                                child: Text(error!, style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12.5)),
                              ),
                            Wrap(
                              spacing: 8,
                              runSpacing: 8,
                              children: [
                                Chip(
                                  avatar: Icon(
                                    redisOk ? Icons.check_circle_rounded : Icons.warning_amber_rounded,
                                    size: 16,
                                    color: redisOk ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                                  ),
                                  label: Text(redisOk ? 'Redis Connected' : 'In-Memory Fallback'),
                                ),
                                Chip(label: Text('Active Bans: ${bans.length}')),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  flex: 2,
                                  child: TextField(
                                    controller: ipCtrl,
                                    decoration: const InputDecoration(
                                      labelText: 'IP Address to Ban',
                                      hintText: 'e.g. 203.0.113.42',
                                      isDense: true,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: DropdownButtonFormField<int>(
                                    initialValue: durationSec,
                                    decoration: const InputDecoration(labelText: 'Duration', isDense: true),
                                    items: const [
                                      DropdownMenuItem(value: 900, child: Text('15m')),
                                      DropdownMenuItem(value: 3600, child: Text('1h')),
                                      DropdownMenuItem(value: 86400, child: Text('24h')),
                                      DropdownMenuItem(value: 604800, child: Text('7d')),
                                    ],
                                    onChanged: (v) => setLocal(() => durationSec = v ?? 3600),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: reasonCtrl,
                                    decoration: const InputDecoration(labelText: 'Reason', isDense: true),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: const Color(0xFFEF4444),
                                    foregroundColor: Colors.white,
                                  ),
                                  icon: const Icon(Icons.block_rounded, size: 16),
                                  label: const Text('Ban IP'),
                                  onPressed: () async {
                                    final ip = ipCtrl.text.trim();
                                    if (ip.isEmpty) return;
                                    try {
                                      await ApiService().post('/platform/security/ddos-ban', {
                                        'ip': ip,
                                        'duration_sec': durationSec,
                                        'reason': reasonCtrl.text.trim().isEmpty ? 'Manual ban' : reasonCtrl.text.trim(),
                                      });
                                      ipCtrl.clear();
                                      await load(setLocal);
                                    } catch (e) {
                                      setLocal(() => error = e.toString());
                                    }
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            if (bans.isEmpty)
                              const Text('No active IP bans.', style: TextStyle(fontSize: 12.5, color: Color(0xFF64748B)))
                            else
                              ...bans.take(40).map((b) {
                                final item = b is Map ? Map<String, dynamic>.from(b) : <String, dynamic>{'ip': '$b'};
                                final ip = (item['ip'] ?? item['subject'] ?? '').toString();
                                final reason = (item['reason'] ?? 'blocked').toString();
                                final ttl = item['ttl_sec'] ?? item['remaining_sec'] ?? '';
                                return ListTile(
                                  dense: true,
                                  contentPadding: EdgeInsets.zero,
                                  leading: const Icon(Icons.gpp_bad_rounded, color: Color(0xFFEF4444), size: 18),
                                  title: Text(ip, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                                  subtitle: Text('$reason${ttl.toString().isNotEmpty ? ' • ${ttl}s left' : ''}', style: const TextStyle(fontSize: 11.5)),
                                  trailing: TextButton(
                                    onPressed: () async {
                                      try {
                                        await ApiService().post('/platform/security/ddos-unban', {'ip': ip});
                                        await load(setLocal);
                                      } catch (e) {
                                        setLocal(() => error = e.toString());
                                      }
                                    },
                                    child: const Text('Unban'),
                                  ),
                                );
                              }),
                          ],
                        ),
                      ),
              ),
              actions: [
                TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
              ],
            );
          },
        );
      },
    );
    ipCtrl.dispose();
    reasonCtrl.dispose();
  }

  Future<void> _acknowledgeAlert(String alertId) async {
    try {
      final res = await ApiService().post('/admin/institutes/infra/alerts/$alertId/ack', {});
      if (!mounted) return;
      if (res['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Alert acknowledged and cleared.')),
        );
        _fetchStats(showLoading: false, force: true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Acknowledge failed: $e')),
        );
      }
    }
  }

  Future<void> _executeTerminalCommand(String cmd) async {
    final cleanCmd = cmd.trim();
    if (cleanCmd.isEmpty) return;
    final lowerCmd = cleanCmd.toLowerCase();

    setState(() {
      _terminalOutput.add("sre@edushamiit:~# $cleanCmd");
    });
    _terminalInputController.clear();
    _scrollTerminalToBottom();

    if (lowerCmd == 'clear') {
      setState(() => _terminalOutput.clear());
      return;
    }

    setState(() => _runningCommand = true);
    try {
      final res = await ApiService().post('/admin/institutes/infra/terminal/run', {
        'server_name': _selectedNode?['name'] ?? 'edushamiit-api',
        'command': cleanCmd,
      });
      final out = (res['output'] ?? res['data']?['output'] ?? res['message'] ?? '').toString();
      if (!mounted) return;
      setState(() {
        _terminalOutput.addAll(out.split('\n'));
      });
    } catch (e) {
      if (mounted) {
        setState(() => _terminalOutput.add("API Error: $e"));
      }
    } finally {
      if (mounted) setState(() => _runningCommand = false);
      _scrollTerminalToBottom();
    }
  }

  void _scrollTerminalToBottom() {
    Future.delayed(const Duration(milliseconds: 60), () {
      if (_terminalScrollController.hasClients) {
        _terminalScrollController.animateTo(
          _terminalScrollController.position.maxScrollExtent,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final cs = theme.colorScheme;
    final stacks = <String>[
      'All Stacks',
      ...((_dockerInfo['stacks'] as List? ?? []).map((e) => e.toString())),
    ];
    if (!stacks.contains(_selectedStack)) {
      _selectedStack = 'All Stacks';
    }

    return Scaffold(
      backgroundColor: theme.scaffoldBackgroundColor,
      body: Scrollbar(
        controller: _scrollController,
        thumbVisibility: EduShamiitScrollBehavior.isDesktopScreen(context),
        child: SingleChildScrollView(
          controller: _scrollController,
          physics: const AlwaysScrollableScrollPhysics(),
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              PlatformPageHeader(
                eyebrow: 'REAL-TIME SRE OBSERVABILITY & DOCKER CONTROL PLANE',
                title: 'Infra Monitor',
                subtitle:
                    'Live Docker Engine (${_dockerInfo['containers_running'] ?? 0}/${_dockerInfo['containers_total'] ?? _containers.length} running), PostgreSQL, Redis & multi-tenant HTTP RED telemetry.',
                icon: Icons.monitor_heart_rounded,
                isLoading: _isRefreshing,
                onRefresh: () => _fetchStats(showLoading: true, force: true),
                actions: [
                  OutlinedButton.icon(
                    onPressed: _openDdosShieldDialog,
                    icon: const Icon(Icons.shield_rounded, size: 15),
                    label: const Text('DDoS Shield'),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                    ),
                  ),
                  InkWell(
                    onTap: () => setState(() => _livePolling = !_livePolling),
                    borderRadius: BorderRadius.circular(10),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                      decoration: BoxDecoration(
                        color: (_livePolling ? const Color(0xFF10B981) : const Color(0xFFF59E0B))
                            .withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: (_livePolling ? const Color(0xFF10B981) : const Color(0xFFF59E0B))
                              .withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: _livePolling ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _livePolling ? 'LIVE • ${_formatRefreshedAt()}' : 'PAUSED',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: _livePolling ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 150,
                    child: AppSearchableDropdown<String>(
                      value: _selectedStack,
                      label: 'Stack',
                      items: stacks,
                      onChanged: (val) {
                        if (val != null) {
                          setState(() => _selectedStack = val);
                          _fetchStats(showLoading: true, force: true);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              if (_isLoading && _data.isEmpty)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: 64),
                  child: Center(child: CircularProgressIndicator()),
                )
              else if (_error != null && _data.isEmpty)
                PlatformErrorState(
                  message: _error!,
                  onRetry: () => _fetchStats(showLoading: true, force: true),
                )
              else ...[
                _buildKpiGrid(isDark, theme, cs),
                const SizedBox(height: 16),
                Builder(builder: (ctx) {
                  final rbac = UnifiedRbacAccessor.watch(ref);
                  final visible = [
                    for (int i = 0; i < 4; i++)
                      if (_canViewInfraTab(rbac, i)) i,
                  ];
                  final safeVisible = visible.isEmpty ? [0] : visible;
                  if (!safeVisible.contains(_activeTab)) {
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (mounted) setState(() => _activeTab = safeVisible.first);
                    });
                  }
                  final allTabs = <int, PlatformTabItem>{
                    0: const PlatformTabItem('Overview & Topology', icon: Icons.hub_outlined),
                    1: PlatformTabItem(
                      'Docker & Services (${_containers.isNotEmpty ? _containers.length : _services.length})',
                      icon: Icons.layers_outlined,
                    ),
                    2: const PlatformTabItem('DB, Redis & API RED', icon: Icons.speed_rounded),
                    3: PlatformTabItem(
                      'Institutions (${_institutions.length}) & Console',
                      icon: Icons.terminal_rounded,
                    ),
                  };
                  final pos = safeVisible.indexOf(_activeTab);
                  return DefaultTabController(
                    key: ValueKey('infra_${safeVisible.join("_")}_$pos'),
                    length: safeVisible.length,
                    initialIndex: pos >= 0 ? pos : 0,
                    child: Builder(
                      builder: (tabCtx) => PlatformTabBar(
                        controller: DefaultTabController.of(tabCtx),
                        onTap: (vPos) {
                          if (vPos >= 0 && vPos < safeVisible.length) {
                            final orig = safeVisible[vPos];
                            setState(() => _activeTab = orig);
                            syncAdminTabUrl(
                              rbac.isPlatformMode ? '/platform/infra' : '/admin/infra',
                              orig,
                            );
                          }
                        },
                        tabs: [for (final orig in safeVisible) allTabs[orig]!],
                      ),
                    ),
                  );
                }),
                const SizedBox(height: 16),
                if (_activeTab == 0) _buildOverviewTab(isDark, theme, cs),
                if (_activeTab == 1) _buildDockerServicesTab(isDark, theme, cs),
                if (_activeTab == 2) _buildDeepObservabilityTab(isDark, theme, cs),
                if (_activeTab == 3) _buildInstitutionsAndConsoleTab(isDark, theme, cs),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildKpiGrid(bool isDark, ThemeData theme, ColorScheme cs) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        final cols = w >= 1220 ? 6 : (w >= 780 ? 3 : (w >= 460 ? 2 : 1));
        const spacing = 12.0;
        final cardW = ((w - (cols - 1) * spacing) / cols).floorToDouble();

        final totalInst = _intVal(_metrics['total_institutions'], _institutions.length);
        final activeInst = _intVal(_metrics['active_institutions'], totalInst);
        final totalSys = _intVal(_metrics['total_systems'], _containers.length);
        final healthySys = _intVal(_metrics['healthy_systems']);
        final warnSys = _intVal(_metrics['warning_systems']);
        final critSys = _intVal(_metrics['critical_systems']);
        final errRate = _num(_metrics['error_rate_pct']);
        final rpm = _num(_metrics['rpm']);
        final avgMs = _num(_metrics['avg_response_ms']);
        final p95Ms = _num(_metrics['p95_response_ms']);
        final pgConns = _intVal(_pgHealth['numbackends']);
        final pgMax = math.max(1, _intVal(_pgHealth['max_connections'], 100));
        final pgHit = _num(_pgHealth['cache_hit_ratio_pct'], 100.0);
        final incidents = _intVal(_metrics['incidents'], _alerts.length);

        final sysSub = (critSys > 0 || warnSys > 0)
            ? '$healthySys healthy • $warnSys warn • $critSys down'
            : '$healthySys healthy • All nominal';

        final items = [
          (
            label: 'Total Institutions',
            value: '$totalInst',
            sub: 'Active: $activeInst / $totalInst',
            icon: Icons.apartment_rounded,
            color: cs.primary,
            good: activeInst >= totalInst,
          ),
          (
            label: 'Docker Containers',
            value: '$healthySys / $totalSys',
            sub: sysSub,
            icon: Icons.view_in_ar_rounded,
            color: critSys > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
            good: critSys == 0 && warnSys == 0,
          ),
          (
            label: 'HTTP Traffic (24h)',
            value: '${_metrics['total_requests'] ?? '0'}',
            sub: '${rpm.toStringAsFixed(1)} RPM • ${errRate.toStringAsFixed(2)}% 5xx',
            icon: Icons.stacked_line_chart_rounded,
            color: const Color(0xFF3B82F6),
            good: errRate < 1.0,
          ),
          (
            label: 'Latency (Avg / P95)',
            value: '${avgMs.toStringAsFixed(0)}ms',
            sub: 'P95: ${p95Ms.toStringAsFixed(0)}ms • Tx ${_metrics['data_transfer'] ?? '0 MB'}',
            icon: Icons.bolt_rounded,
            color: p95Ms > 1200 ? const Color(0xFFF59E0B) : const Color(0xFF8B5CF6),
            good: p95Ms <= 1200,
          ),
          (
            label: 'PostgreSQL Pool',
            value: '$pgConns / $pgMax',
            sub: '${pgHit.toStringAsFixed(2)}% cache hit • ${_pgHealth['db_size_pretty'] ?? '-'}',
            icon: Icons.storage_rounded,
            color: const Color(0xFF0EA5E9),
            good: (pgConns / pgMax) < 0.8,
          ),
          (
            label: 'Active Incidents',
            value: '$incidents',
            sub: incidents == 0 ? 'Zero active incidents' : '$incidents unresolved alert(s)',
            icon: Icons.notifications_active_outlined,
            color: incidents == 0 ? const Color(0xFF10B981) : const Color(0xFFEF4444),
            good: incidents == 0,
          ),
        ];

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: items
              .map(
                (it) => SizedBox(
                  width: cardW,
                  child: Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: theme.cardColor,
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: isDark ? Colors.white10 : const Color(0xFFE2E8F0),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(
                              child: Text(
                                it.label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.all(6),
                              decoration: BoxDecoration(
                                color: it.color.withValues(alpha: 0.12),
                                shape: BoxShape.circle,
                              ),
                              child: Icon(it.icon, size: 15, color: it.color),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Text(
                          it.value,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.outfit(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: isDark ? Colors.white : const Color(0xFF0F172A),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          it.sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w600,
                            color: it.good ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              )
              .toList(),
        );
      },
    );
  }

  // =========================================================================
  // TAB 0: OVERVIEW, LIVE ARCHITECTURE TOPOLOGY, HOST GAUGES, TRAFFIC & ALERTS
  // =========================================================================
  Widget _buildOverviewTab(bool isDark, ThemeData theme, ColorScheme cs) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (ctx, c) {
          final twoCol = c.maxWidth >= 980;
          final topoCard = _buildLiveArchitectureCard(isDark, theme, cs);
          final rightCard = _selectedNode != null
              ? _buildContainerInspectorCard(isDark, theme, cs)
              : _buildResourceUtilizationCard(isDark, theme, cs);
          if (twoCol) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: topoCard),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: rightCard),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [topoCard, const SizedBox(height: 16), rightCard],
          );
        }),
        const SizedBox(height: 16),
        LayoutBuilder(builder: (ctx, c) {
          final twoCol = c.maxWidth >= 980;
          final chartCard = _buildTrafficAndLatencyChartCard(isDark, theme, cs);
          final alertsCard = _buildActiveAlertsCard(isDark, theme, cs);
          if (twoCol) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(flex: 3, child: chartCard),
                const SizedBox(width: 16),
                Expanded(flex: 2, child: alertsCard),
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [chartCard, const SizedBox(height: 16), alertsCard],
          );
        }),
      ],
    );
  }

  Widget _buildLiveArchitectureCard(bool isDark, ThemeData theme, ColorScheme cs) {
    final nodes = _servers.isNotEmpty ? _servers : _containers;
    return PlatformSectionCard(
      title: 'Live Service & Container Mesh',
      subtitle: 'Click any live node to inspect real-time CPU/RAM, stream Docker logs, or run actions',
      trailing: [
        _legendBadge('Healthy', _intVal(_healthSummary['healthy']), const Color(0xFF10B981)),
        _legendBadge('Warning', _intVal(_healthSummary['warning']), const Color(0xFFF59E0B)),
        _legendBadge('Critical', _intVal(_healthSummary['critical']), const Color(0xFFEF4444)),
        if (_selectedNode != null)
          TextButton.icon(
            onPressed: () => setState(() => _selectedNode = null),
            icon: const Icon(Icons.close_rounded, size: 15),
            label: const Text('Reset View'),
          ),
      ],
      child: nodes.isEmpty
          ? const PlatformEmptyState(
              title: 'No nodes available',
              subtitle: 'No containers matched the active filter.',
              icon: Icons.dns_outlined,
            )
          : LayoutBuilder(builder: (ctx, c) {
              final cols = c.maxWidth >= 680 ? 3 : (c.maxWidth >= 420 ? 2 : 1);
              const spacing = 10.0;
              final itemW = ((c.maxWidth - (cols - 1) * spacing) / cols).floorToDouble();
              return Wrap(
                spacing: spacing,
                runSpacing: spacing,
                children: nodes.take(12).map((n) {
                  final name = '${n['name'] ?? 'node'}';
                  final health = '${n['status'] ?? n['health'] ?? 'healthy'}';
                  final color = _healthColor(health);
                  final isSel = _selectedNode?['name'] == name;
                  final cpu = _num(n['cpu_usage'] ?? n['cpu_pct']);
                  final ram = _num(n['memory_usage'] ?? n['memory_pct']);
                  final memMb = _num(n['memory_mb']);
                  final stateTxt = '${n['status_text'] ?? n['state'] ?? health}';
                  return InkWell(
                    onTap: () => _selectNode(n),
                    borderRadius: BorderRadius.circular(12),
                    child: Container(
                      width: itemW,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: isSel
                            ? cs.primary.withValues(alpha: 0.1)
                            : (isDark ? const Color(0xFF1E293B).withValues(alpha: 0.45) : const Color(0xFFF8FAFC)),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: isSel ? cs.primary : color.withValues(alpha: 0.35),
                          width: isSel ? 1.6 : 1.0,
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 8,
                                height: 8,
                                decoration: BoxDecoration(color: color, shape: BoxShape.circle),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  name,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.dmSans(fontWeight: FontWeight.w700, fontSize: 12.5),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 4),
                          Text(
                            stateTxt,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 10.5, color: color, fontWeight: FontWeight.w600),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text('CPU ${cpu.toStringAsFixed(1)}%', style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600)),
                              Text(
                                memMb > 0 ? '${memMb.toStringAsFixed(0)} MB' : 'RAM ${ram.toStringAsFixed(0)}%',
                                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                }).toList(),
              );
            }),
    );
  }

  Widget _legendBadge(String label, int count, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 5),
          Text('$label: $count', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: color)),
        ],
      ),
    );
  }

  Widget _buildResourceUtilizationCard(bool isDark, ThemeData theme, ColorScheme cs) {
    final cpu = _num(_gauges['cpu'] ?? _gauges['cpu_usage']);
    final mem = _num(_gauges['memory'] ?? _gauges['memory_usage']);
    final disk = _num(_gauges['disk'] ?? _gauges['disk_usage']);
    final net = _num(_gauges['network'] ?? _gauges['network_io']);
    final memDetail = _gauges['memory_detail']?.toString() ?? '${mem.toStringAsFixed(1)}%';
    final diskDetail = _gauges['disk_detail']?.toString() ?? '${disk.toStringAsFixed(1)}%';
    final netDetail = _gauges['network_detail']?.toString() ?? '${net.toStringAsFixed(1)}%';
    final ncpu = _intVal(_dockerInfo['ncpu']);

    return PlatformSectionCard(
      title: 'Host & Docker Resource Telemetry',
      subtitle: ncpu > 0
          ? 'Live across $ncpu vCPUs • Docker v${_dockerInfo['server_version'] ?? ''}'
          : 'Live host & container engine gauges',
      child: LayoutBuilder(builder: (ctx, c) {
        final cols = c.maxWidth >= 340 ? 2 : 1;
        final itemW = ((c.maxWidth - (cols - 1) * 12) / cols).floorToDouble();
        return Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            SizedBox(width: itemW, child: _buildGaugeTile('CPU Load', cpu, ncpu > 0 ? '$ncpu vCPU pool' : 'Host CPU', Icons.memory, cs.primary, isDark)),
            SizedBox(width: itemW, child: _buildGaugeTile('Cluster RAM', mem, memDetail, Icons.storage_outlined, const Color(0xFF0284C7), isDark)),
            SizedBox(width: itemW, child: _buildGaugeTile('Storage / DF', disk, diskDetail, Icons.disc_full_outlined, const Color(0xFF8B5CF6), isDark)),
            SizedBox(width: itemW, child: _buildGaugeTile('Network I/O', net, netDetail, Icons.wifi_tethering_rounded, const Color(0xFFF59E0B), isDark)),
          ],
        );
      }),
    );
  }

  Widget _buildGaugeTile(String label, double pct, String detail, IconData icon, Color accent, bool isDark) {
    final clamped = pct.clamp(0.0, 100.0);
    final sevColor = clamped >= 85 ? const Color(0xFFEF4444) : (clamped >= 70 ? const Color(0xFFF59E0B) : accent);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 50,
            height: 50,
            child: Stack(
              alignment: Alignment.center,
              children: [
                CircularProgressIndicator(
                  value: clamped / 100.0,
                  strokeWidth: 5.5,
                  backgroundColor: sevColor.withValues(alpha: 0.15),
                  valueColor: AlwaysStoppedAnimation<Color>(sevColor),
                ),
                Text('${clamped.toStringAsFixed(0)}%', style: GoogleFonts.outfit(fontSize: 12, fontWeight: FontWeight.w800)),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(icon, size: 14, color: sevColor),
                    const SizedBox(width: 4),
                    Expanded(
                      child: Text(label, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                Text(detail, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B))),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildContainerInspectorCard(bool isDark, ThemeData theme, ColorScheme cs) {
    final node = _selectedNode!;
    final name = '${node['name'] ?? 'node'}';
    final health = '${node['health'] ?? node['status'] ?? 'healthy'}';
    final color = _healthColor(health);
    final isStopped = '${node['state'] ?? ''}'.toLowerCase() == 'exited' || '${node['state'] ?? ''}'.toLowerCase() == 'stopped';
    final isBusy = _busyContainers.contains(name);

    return PlatformSectionCard(
      title: name,
      subtitle: '${node['project'] ?? 'edushamiit'} • ${node['status_text'] ?? node['region'] ?? ''}',
      trailing: [
        PlatformStatusBadge(health.toUpperCase()),
        IconButton(
          tooltip: 'Close Inspector',
          icon: const Icon(Icons.close_rounded, size: 18),
          onPressed: () => setState(() => _selectedNode = null),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: ['Metrics', 'Logs', 'Actions'].map((t) {
              final sel = _activeInspectorTab == t;
              return ChoiceChip(
                label: Text(t),
                selected: sel,
                onSelected: (_) {
                  setState(() => _activeInspectorTab = t);
                  if (t == 'Logs' && _inspectorLogs.isEmpty) {
                    _loadInspectorLogs(name);
                  }
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          if (_activeInspectorTab == 'Metrics') ...[
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _miniMetric('CPU', '${_num(node['cpu_pct'] ?? node['cpu_usage']).toStringAsFixed(1)}%', const Color(0xFFEF4444)),
                _miniMetric('RAM', '${_num(node['memory_mb']).toStringAsFixed(0)} MB (${_num(node['memory_pct'] ?? node['memory_usage']).toStringAsFixed(1)}%)', const Color(0xFF3B82F6)),
                _miniMetric('Net RX/TX', '${_num(node['net_rx_mb']).toStringAsFixed(1)} / ${_num(node['net_tx_mb']).toStringAsFixed(1)} MB', const Color(0xFF10B981)),
              ],
            ),
            const SizedBox(height: 12),
            SizedBox(
              height: 140,
              child: _selectedCpuHistory.isEmpty
                  ? const Center(child: Text('Collecting live samples...'))
                  : Padding(
                      padding: const EdgeInsets.only(right: 12, top: 8),
                      child: LineChart(
                        LineChartData(
                          minY: 0,
                          maxY: 100,
                          gridData: const FlGridData(show: true, horizontalInterval: 25),
                          titlesData: FlTitlesData(
                            rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            bottomTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            leftTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                interval: 25,
                                reservedSize: 38,
                                getTitlesWidget: (v, meta) => SideTitleWidget(
                                  axisSide: meta.axisSide,
                                  child: Text(
                                    '${v.toInt()}%',
                                    maxLines: 1,
                                    softWrap: false,
                                    style: const TextStyle(fontSize: 10),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          borderData: FlBorderData(show: false),
                          lineBarsData: [
                            LineChartBarData(
                              spots: [for (int i = 0; i < _selectedCpuHistory.length; i++) FlSpot(i.toDouble(), _selectedCpuHistory[i])],
                              color: const Color(0xFFEF4444),
                              isCurved: true,
                              preventCurveOverShooting: true,
                              barWidth: 2.5,
                              dotData: const FlDotData(show: false),
                            ),
                            LineChartBarData(
                              spots: [for (int i = 0; i < _selectedRamHistory.length; i++) FlSpot(i.toDouble(), _selectedRamHistory[i])],
                              color: const Color(0xFF3B82F6),
                              isCurved: true,
                              preventCurveOverShooting: true,
                              barWidth: 2.5,
                              dotData: const FlDotData(show: false),
                            ),
                          ],
                        ),
                      ),
                    ),
            ),
          ] else if (_activeInspectorTab == 'Logs') ...[
            Container(
              height: 185,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFF0B1120),
                borderRadius: BorderRadius.circular(10),
              ),
              child: _loadingInspectorLogs
                  ? const Center(child: CircularProgressIndicator())
                  : ListView.builder(
                      itemCount: _inspectorLogs.length,
                      itemBuilder: (_, idx) => Text(
                        _inspectorLogs[idx],
                        style: GoogleFonts.jetBrainsMono(fontSize: 10.5, color: const Color(0xFF34D399)),
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Wrap(
                spacing: 8,
                children: [
                  TextButton.icon(
                    onPressed: () => _loadInspectorLogs(name),
                    icon: const Icon(Icons.refresh_rounded, size: 15),
                    label: const Text('Reload'),
                  ),
                  OutlinedButton.icon(
                    onPressed: () => _showLogsModal(name),
                    icon: const Icon(Icons.open_in_full_rounded, size: 14),
                    label: const Text('Expand Logs'),
                  ),
                ],
              ),
            ),
          ] else ...[
            Text('Image: ${node['image'] ?? '-'}', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Text('Ports: ${((node['ports'] as List?) ?? []).join(', ').isEmpty ? 'Internal network only' : (node['ports'] as List).join(', ')}', style: const TextStyle(fontSize: 12)),
            const SizedBox(height: 4),
            Text('PIDs: ${_intVal(node['pids'])} • State: ${node['state'] ?? health}', style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (_canControlInfra(UnifiedRbacAccessor.read(ref))) ...[
                  ElevatedButton.icon(
                    onPressed: isBusy ? null : () => _controlContainer(name, 'restart'),
                    icon: isBusy
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.restart_alt_rounded, size: 16),
                    label: const Text('Restart'),
                  ),
                  if (isStopped)
                    OutlinedButton.icon(
                      onPressed: isBusy ? null : () => _controlContainer(name, 'start'),
                      icon: const Icon(Icons.play_arrow_rounded, size: 16, color: Color(0xFF10B981)),
                      label: const Text('Start'),
                    )
                  else
                    OutlinedButton.icon(
                      onPressed: isBusy ? null : () => _controlContainer(name, 'stop'),
                      icon: const Icon(Icons.stop_circle_outlined, size: 16, color: Color(0xFFEF4444)),
                      label: const Text('Stop'),
                    ),
                  if (!_isPartnerScope)
                    OutlinedButton.icon(
                      onPressed: () => _openContainerConfig(node),
                      icon: const Icon(Icons.tune_rounded, size: 16),
                      label: const Text('Resources'),
                    ),
                ],
                OutlinedButton.icon(
                  onPressed: () => _showLogsModal(name),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label: const Text('Stream Logs'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }

  Widget _miniMetric(String label, String val, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.25)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: color)),
          Text(val, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
        ],
      ),
    );
  }

  Widget _buildTrafficAndLatencyChartCard(bool isDark, ThemeData theme, ColorScheme cs) {
    final series = _showHourlyChart ? _hourlyChart : _dailyChart;
    return PlatformSectionCard(
      title: 'Live API Request Volume & Latency (${_showHourlyChart ? '24h Hourly' : '7-Day Daily'})',
      subtitle: 'Aggregated directly from `api_request_logs` (${_metrics['requests_7d'] ?? 0} reqs in 7d)',
      trailing: [
        SegmentedButton<bool>(
          segments: const [
            ButtonSegment<bool>(value: false, label: Text('7 Days')),
            ButtonSegment<bool>(value: true, label: Text('24h Hourly')),
          ],
          selected: {_showHourlyChart},
          onSelectionChanged: (s) => setState(() => _showHourlyChart = s.first),
        ),
      ],
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 14,
            runSpacing: 6,
            children: [
              _legendBadge('Avg Response ms', _intVal(_metrics['avg_response_ms']), cs.primary),
              _legendBadge('P95 Response ms', _intVal(_metrics['p95_response_ms']), const Color(0xFFF59E0B)),
              _legendBadge('5xx Errors (24h)', _intVal(_metrics['err_5xx_24h']), const Color(0xFFEF4444)),
            ],
          ),
          const SizedBox(height: 14),
          Builder(
            builder: (context) {
              if (series.isEmpty) {
                return const SizedBox(
                  height: 220,
                  child: Center(child: Text('No logged API requests in selected window')),
                );
              }
              double rawMax = 200.0;
              for (final pt in series) {
                rawMax = math.max(rawMax, _num(pt['avg_response_ms']));
                rawMax = math.max(rawMax, _num(pt['p95_response_ms']));
              }
              double yInterval;
              if (rawMax <= 400) {
                yInterval = 100;
              } else if (rawMax <= 1000) {
                yInterval = 250;
              } else if (rawMax <= 2500) {
                yInterval = 500;
              } else if (rawMax <= 5000) {
                yInterval = 1000;
              } else {
                yInterval = 2000;
              }
              final double cleanMaxY =
                  ((rawMax / yInterval).ceil() * yInterval).toDouble();

              return SizedBox(
                height: 230,
                child: Padding(
                  padding: const EdgeInsets.only(right: 18, top: 8, bottom: 4),
                  child: LineChart(
                    LineChartData(
                      minY: 0,
                      maxY: cleanMaxY,
                      gridData: FlGridData(
                        show: true,
                        horizontalInterval: yInterval,
                      ),
                      borderData: FlBorderData(show: false),
                      lineTouchData: LineTouchData(
                        touchTooltipData: LineTouchTooltipData(
                          getTooltipItems: (spots) => spots.map((s) {
                            final idx = s.spotIndex;
                            final row = (idx >= 0 && idx < series.length)
                                ? series[idx]
                                : const <String, dynamic>{};
                            final label = _showHourlyChart
                                ? '${row['hour'] ?? ''}'
                                : '${row['label'] ?? row['date'] ?? ''}';
                            final isP95 = s.barIndex == 1;
                            final prefix = isP95 ? 'P95' : 'Avg';
                            final reqs = _intVal(row['requests']);
                            return LineTooltipItem(
                              isP95
                                  ? '$prefix: ${s.y.toStringAsFixed(0)}ms\nReqs: $reqs'
                                  : '$label\n$prefix: ${s.y.toStringAsFixed(0)}ms',
                              TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                              ),
                            );
                          }).toList(),
                        ),
                      ),
                      titlesData: FlTitlesData(
                        topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                        leftTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            interval: yInterval,
                            reservedSize: 58,
                            getTitlesWidget: (v, meta) {
                              final label = v >= 1000
                                  ? '${(v / 1000).toStringAsFixed(v % 1000 == 0 ? 0 : 1)}s'
                                  : '${v.toInt()}ms';
                              return SideTitleWidget(
                                axisSide: meta.axisSide,
                                space: 8,
                                child: Text(
                                  label,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                              );
                            },
                          ),
                        ),
                        bottomTitles: AxisTitles(
                          sideTitles: SideTitles(
                            showTitles: true,
                            interval: _showHourlyChart ? 4 : 1,
                            reservedSize: 28,
                            getTitlesWidget: (v, meta) {
                              final idx = v.toInt();
                              if ((v - idx).abs() > 0.05 || idx < 0 || idx >= series.length) {
                                return const SizedBox.shrink();
                              }
                              final lbl = _showHourlyChart
                                  ? '${series[idx]['hour'] ?? ''}'
                                  : '${series[idx]['label'] ?? series[idx]['date'] ?? ''}';
                              return SideTitleWidget(
                                axisSide: meta.axisSide,
                                space: 6,
                                child: Text(
                                  lbl,
                                  maxLines: 1,
                                  softWrap: false,
                                  style: const TextStyle(fontSize: 10.5),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                      lineBarsData: [
                        LineChartBarData(
                          spots: [
                            for (int i = 0; i < series.length; i++)
                              FlSpot(i.toDouble(), _num(series[i]['avg_response_ms'])),
                          ],
                          color: cs.primary,
                          isCurved: true,
                          preventCurveOverShooting: true,
                          barWidth: 2.8,
                          dotData: const FlDotData(show: true),
                          belowBarData: BarAreaData(show: true, color: cs.primary.withValues(alpha: 0.12)),
                        ),
                        LineChartBarData(
                          spots: [
                            for (int i = 0; i < series.length; i++)
                              FlSpot(i.toDouble(), _num(series[i]['p95_response_ms'])),
                          ],
                          color: const Color(0xFFF59E0B),
                          isCurved: true,
                          preventCurveOverShooting: true,
                          barWidth: 2.2,
                          dotData: const FlDotData(show: true),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildActiveAlertsCard(bool isDark, ThemeData theme, ColorScheme cs) {
    return PlatformSectionCard(
      title: 'Live Incidents & Anomalies (${_alerts.length})',
      subtitle: 'Auto-detected Docker/Redis issues + active tenant operational alerts',
      child: _alerts.isEmpty
          ? const PlatformEmptyState(
              title: 'All Systems Nominal',
              subtitle: 'Zero active container failures or operational incidents.',
              icon: Icons.verified_user_outlined,
            )
          : Column(
              children: _alerts.map((a) {
                final sev = '${a['severity'] ?? 'warning'}'.toLowerCase();
                final color = sev == 'critical' ? const Color(0xFFEF4444) : const Color(0xFFF59E0B);
                final canAck = a['acknowledgable'] == true;
                final cname = a['container_name']?.toString();
                return Container(
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: color.withValues(alpha: 0.25)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        sev == 'critical' ? Icons.error_outline_rounded : Icons.warning_amber_rounded,
                        color: color,
                        size: 18,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              '${a['title'] ?? 'Incident'}',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              '${a['institute'] ?? a['institute_name'] ?? 'Platform Cluster'} • ${a['source'] ?? 'system'}',
                              style: TextStyle(fontSize: 11, color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (canAck)
                        TextButton.icon(
                          onPressed: () => _acknowledgeAlert('${a['id']}'),
                          icon: const Icon(Icons.check_circle_outline, size: 15),
                          label: const Text('Ack'),
                        )
                      else if (cname != null && cname.isNotEmpty)
                        TextButton.icon(
                          onPressed: _busyContainers.contains(cname) ? null : () => _controlContainer(cname, 'restart'),
                          icon: const Icon(Icons.restart_alt_rounded, size: 15),
                          label: const Text('Restart'),
                        ),
                    ],
                  ),
                );
              }).toList(),
            ),
    );
  }

  // =========================================================================
  // TAB 1: DOCKER CONTAINERS FLEET & CORE SERVICES
  // =========================================================================
  Widget _buildDockerServicesTab(bool isDark, ThemeData theme, ColorScheme cs) {
    final filteredContainers = _containers.where((c) {
      final q = _containerSearch.trim().toLowerCase();
      if (q.isNotEmpty) {
        final hay = '${c['name']} ${c['image']} ${c['project']} ${c['service']}'.toLowerCase();
        if (!hay.contains(q)) return false;
      }
      if (_containerHealthFilter != 'All Status' &&
          '${c['health']}'.toLowerCase() != _containerHealthFilter.toLowerCase()) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformSectionCard(
          title: 'Live Docker Container Fleet (${filteredContainers.length} / ${_containers.length})',
          subtitle: _dockerInfo['available'] == true
              ? 'Docker Engine v${_dockerInfo['server_version']} • ${_dockerInfo['ncpu']} CPUs • ${_dockerInfo['mem_used_gb']} / ${_dockerInfo['mem_total_gb']} GB RAM used'
              : 'Docker daemon socket telemetry',
          trailing: [
            SizedBox(
              width: 210,
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search container or image...',
                  prefixIcon: Icon(Icons.search_rounded, size: 16),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _containerSearch = v),
              ),
            ),
            SizedBox(
              width: 150,
              child: AppSearchableDropdown<String>(
                value: _containerHealthFilter,
                label: 'Health',
                items: SystemLookupService.instance.cachedLabels('HEALTH_STATUS_FILTER', platformMode: false, includeAll: true, allLabel: 'All Status', fallback: const ['Healthy', 'Warning', 'Critical']),
                onChanged: (v) {
                  if (v != null) setState(() => _containerHealthFilter = v);
                },
              ),
            ),
            if (!_isPartnerScope &&
                _containers.any((c) => c['has_saved_config'] == true))
              OutlinedButton.icon(
                onPressed: _isRefreshing ? null : _reapplySavedConfigs,
                icon: const Icon(Icons.sync_rounded, size: 16),
                label: Text(
                  _containers.any((c) => c['sync_status'] == 'drifted')
                      ? 'Re-apply Drifted'
                      : 'Re-apply Saved',
                ),
              ),
          ],
          child: filteredContainers.isEmpty
              ? const PlatformEmptyState(
                  title: 'No matching containers',
                  subtitle: 'Adjust stack or health filters to view running services.',
                  icon: Icons.layers_clear_outlined,
                )
              : LayoutBuilder(
                  builder: (ctx, c) {
                    if (c.maxWidth < 860) {
                      return Column(
                        children: filteredContainers.map((ct) {
                          final name = '${ct['name']}';
                          final color = _healthColor('${ct['health']}');
                          final isBusy = _busyContainers.contains(name);
                          final stopped = '${ct['state']}' == 'exited' || '${ct['state']}' == 'stopped';
                          return Card(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13)),
                                      ),
                                      PlatformStatusBadge('${ct['state']}'),
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Text('${ct['project']} • ${ct['image']}', style: const TextStyle(fontSize: 11), overflow: TextOverflow.ellipsis),
                                  const SizedBox(height: 4),
                                  Text(
                                    'CPU ${_num(ct['cpu_pct']).toStringAsFixed(1)}% • RAM ${_num(ct['memory_mb']).toStringAsFixed(1)} MB • ${ct['status_text']}',
                                    style: TextStyle(fontSize: 11, color: color, fontWeight: FontWeight.w600),
                                  ),
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    children: [
                                      if (!_isPartnerScope && _canControlInfra(UnifiedRbacAccessor.read(ref)))
                                        OutlinedButton.icon(
                                          onPressed: () => _openContainerConfig(ct),
                                          icon: const Icon(Icons.tune_rounded, size: 14),
                                          label: const Text('Config'),
                                        ),
                                      OutlinedButton.icon(
                                        onPressed: () => _showLogsModal(name),
                                        icon: const Icon(Icons.article_outlined, size: 14),
                                        label: const Text('Logs'),
                                      ),
                                      if (_canControlInfra(UnifiedRbacAccessor.read(ref))) ...[
                                        OutlinedButton.icon(
                                          onPressed: isBusy ? null : () => _controlContainer(name, 'restart'),
                                          icon: const Icon(Icons.restart_alt_rounded, size: 14),
                                          label: const Text('Restart'),
                                        ),
                                        if (stopped)
                                          OutlinedButton.icon(
                                            onPressed: isBusy ? null : () => _controlContainer(name, 'start'),
                                            icon: const Icon(Icons.play_arrow_rounded, size: 14),
                                            label: const Text('Start'),
                                          ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      );
                    }

                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(minWidth: c.maxWidth),
                        child: ResizableDataTable(
                          sortColumnIndex: _cSortColIdx,
                          sortAscending: _cSortDir == 'ASC',
                          columns: [
                            DataColumn(
                              label: const Text('Container'),
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'name', asc),
                            ),
                            DataColumn(
                              label: const Text('Stack'),
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'project', asc),
                            ),
                            DataColumn(
                              label: const Text('State / Uptime'),
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'state', asc),
                            ),
                            DataColumn(
                              label: const Text('CPU'),
                              numeric: true,
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'cpu_pct', asc),
                            ),
                            DataColumn(
                              label: const Text('Memory'),
                              numeric: true,
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'memory_pct', asc),
                            ),
                            DataColumn(
                              label: const Text('Net RX / TX'),
                              numeric: true,
                              onSort: (_, asc) =>
                                  _onSortInfra('container', 'net_rx_mb', asc),
                            ),
                            const DataColumn(label: Text('Actions')),
                          ],
                          rows: filteredContainers.map((ct) {
                            final name = '${ct['name']}';
                            final health = '${ct['health']}';
                            final color = _healthColor(health);
                            final isBusy = _busyContainers.contains(name);
                            final stopped = '${ct['state']}' == 'exited' || '${ct['state']}' == 'stopped';
                            return DataRow(
                              cells: [
                                DataCell(
                                  InkWell(
                                    onTap: () {
                                      _selectNode(ct);
                                      _tabController.animateTo(0);
                                      setState(() => _activeTab = 0);
                                    },
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      mainAxisAlignment: MainAxisAlignment.center,
                                      children: [
                                        Text(name, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                                        Text('${ct['image']}', style: const TextStyle(fontSize: 10.5, color: Colors.grey), overflow: TextOverflow.ellipsis),
                                      ],
                                    ),
                                  ),
                                ),
                                DataCell(PlatformStatusBadge('${ct['project']}')),
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Container(width: 7, height: 7, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
                                      const SizedBox(width: 6),
                                      Text('${ct['status_text']}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: color)),
                                    ],
                                  ),
                                ),
                                DataCell(Text(
                                  _num(ct['cpus_limit']) > 0
                                      ? '${_num(ct['cpu_pct']).toStringAsFixed(1)}% / ${_num(ct['cpus_limit']).toStringAsFixed(1)}C'
                                      : '${_num(ct['cpu_pct']).toStringAsFixed(1)}%',
                                )),
                                DataCell(
                                  Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Text(
                                        _num(ct['memory_limit_configured_mb']) > 0
                                            ? '${_num(ct['memory_mb']).toStringAsFixed(0)} / ${_num(ct['memory_limit_configured_mb']).toStringAsFixed(0)} MB'
                                            : '${_num(ct['memory_mb']).toStringAsFixed(0)} MB (${_num(ct['memory_pct']).toStringAsFixed(1)}%)',
                                      ),
                                      if (!_isPartnerScope &&
                                          (ct['sync_status'] == 'drifted' ||
                                              ct['sync_status'] == 'synced'))
                                        Text(
                                          ct['sync_status'] == 'drifted'
                                              ? 'Config drifted'
                                              : 'Custom saved',
                                          style: TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w700,
                                            color: ct['sync_status'] == 'drifted'
                                                ? const Color(0xFFF59E0B)
                                                : const Color(0xFF10B981),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                DataCell(Text('${_num(ct['net_rx_mb']).toStringAsFixed(1)} / ${_num(ct['net_tx_mb']).toStringAsFixed(1)} MB')),
                                DataCell(
                                  Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      if (!_isPartnerScope && _canControlInfra(UnifiedRbacAccessor.read(ref)))
                                        IconButton(
                                          tooltip: 'Configure CPU / RAM / Limits',
                                          icon: const Icon(Icons.tune_rounded, size: 17),
                                          onPressed: () => _openContainerConfig(ct),
                                        ),
                                      IconButton(
                                        tooltip: 'View Live Logs',
                                        icon: const Icon(Icons.article_outlined, size: 17),
                                        onPressed: () => _showLogsModal(name),
                                      ),
                                      if (_canControlInfra(UnifiedRbacAccessor.read(ref))) ...[
                                        IconButton(
                                          tooltip: 'Restart Container',
                                          icon: isBusy
                                              ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                                              : const Icon(Icons.restart_alt_rounded, size: 17),
                                          onPressed: isBusy ? null : () => _controlContainer(name, 'restart'),
                                        ),
                                        if (stopped)
                                          IconButton(
                                            tooltip: 'Start Container',
                                            icon: const Icon(Icons.play_arrow_rounded, size: 18, color: Color(0xFF10B981)),
                                            onPressed: isBusy ? null : () => _controlContainer(name, 'start'),
                                          )
                                        else
                                          IconButton(
                                            tooltip: 'Stop Container',
                                            icon: const Icon(Icons.stop_circle_outlined, size: 17, color: Color(0xFFEF4444)),
                                            onPressed: isBusy ? null : () => _controlContainer(name, 'stop'),
                                          ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            );
                          }).toList(),
                        ),
                      ),
                    );
                  },
                ),
        ),
        const SizedBox(height: 16),
        PlatformSectionCard(
          title: 'Core EduSHAMIIT Pipeline Topology',
          subtitle: 'Live health mapped directly from container engine, Postgres, and Redis probes',
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              children: [
                for (int i = 0; i < _services.length; i++) ...[
                  _buildServicePipeNode(_services[i], isDark, cs),
                  if (i < _services.length - 1)
                    const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 6),
                      child: Icon(Icons.arrow_forward_rounded, size: 15, color: Colors.grey),
                    ),
                ],
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildServicePipeNode(Map<String, dynamic> srv, bool isDark, ColorScheme cs) {
    final st = '${srv['status'] ?? 'operational'}';
    final color = _healthColor(st == 'operational' ? 'healthy' : st);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? Colors.white.withValues(alpha: 0.03) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: color.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${srv['name'] ?? ''}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
              Text(
                'Port ${srv['port'] ?? '-'} • ${_num(srv['memory_mb']).toStringAsFixed(0)} MB',
                style: const TextStyle(fontSize: 10, color: Colors.grey),
              ),
            ],
          ),
        ],
      ),
    );
  }

  // =========================================================================
  // TAB 2: POSTGRESQL, REDIS & HTTP RED ENDPOINT OBSERVABILITY
  // =========================================================================
  Widget _buildDeepObservabilityTab(bool isDark, ThemeData theme, ColorScheme cs) {
    final pgConns = _intVal(_pgHealth['numbackends']);
    final pgMax = math.max(1, _intVal(_pgHealth['max_connections'], 100));
    final pgRatio = (pgConns / pgMax).clamp(0.0, 1.0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(builder: (ctx, c) {
          final twoCol = c.maxWidth >= 900;
          final pgCard = PlatformSectionCard(
            title: 'PostgreSQL Primary Cluster (`${_pgHealth['db_name'] ?? 'postgres'}`)',
            subtitle: 'Live `pg_stat_database` & `pg_stat_activity` introspection',
            trailing: [
              PlatformStatusBadge(_pgHealth.isEmpty ? 'UNKNOWN' : 'HEALTHY'),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _miniMetric('Database Size', '${_pgHealth['db_size_pretty'] ?? '-'}', cs.primary),
                    _miniMetric('Cache Hit Ratio', '${_num(_pgHealth['cache_hit_ratio_pct']).toStringAsFixed(2)}%', const Color(0xFF10B981)),
                    _miniMetric('Active / Idle Conns', '${_intVal(_pgHealth['active_connections'])} / ${_intVal(_pgHealth['idle_connections'])}', const Color(0xFF0284C7)),
                    _miniMetric('Deadlocks', '${_intVal(_pgHealth['deadlocks'])}', _intVal(_pgHealth['deadlocks']) > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981)),
                    _miniMetric('Commits / Rollbacks', '${_intVal(_pgHealth['xact_commit'])} / ${_intVal(_pgHealth['xact_rollback'])}', const Color(0xFF8B5CF6)),
                  ],
                ),
                const SizedBox(height: 12),
                Text('Connection Pool Saturation ($pgConns / $pgMax connections)', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
                const SizedBox(height: 6),
                ClipRRect(
                  borderRadius: BorderRadius.circular(6),
                  child: LinearProgressIndicator(
                    value: pgRatio,
                    minHeight: 8,
                    color: pgRatio > 0.8 ? const Color(0xFFEF4444) : cs.primary,
                  ),
                ),
                if (_activeQueries.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('Active Running Queries', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(height: 6),
                  ..._activeQueries.take(4).map((q) => Padding(
                        padding: const EdgeInsets.only(bottom: 4),
                        child: Text(
                          'PID ${q['pid']} • ${_num(q['duration_ms']).toStringAsFixed(1)}ms • ${q['query_preview']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.jetBrainsMono(fontSize: 10.5),
                        ),
                      )),
                ],
              ],
            ),
          );

          final redisConnected = _redisHealth['connected'] == true;
          final rdCard = PlatformSectionCard(
            title: 'Redis Cache & Pub/Sub Store',
            subtitle: redisConnected
                ? 'Redis v${_redisHealth['version']} • Latency ${_redisHealth['ping_ms']}ms'
                : 'Redis telemetry probe',
            trailing: [
              PlatformStatusBadge(redisConnected ? 'CONNECTED' : 'DOWN'),
            ],
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    _miniMetric('Memory Used', '${_redisHealth['used_memory_human'] ?? '0B'}', cs.primary),
                    _miniMetric('Keyspace Hit Rate', '${_num(_redisHealth['hit_rate_pct']).toStringAsFixed(1)}%', const Color(0xFF10B981)),
                    _miniMetric('Connected Clients', '${_intVal(_redisHealth['connected_clients'])}', const Color(0xFF0284C7)),
                    _miniMetric('Ops / Sec', '${_intVal(_redisHealth['ops_per_sec'])}', const Color(0xFFF59E0B)),
                    _miniMetric('Total Keys', '${_intVal(_redisHealth['dbsize_keys'])}', const Color(0xFF8B5CF6)),
                  ],
                ),
                const SizedBox(height: 14),
                const Divider(),
                const SizedBox(height: 8),
                Text(
                  'Backup DR Status: ${'${_backupsHealth['last_status'] ?? 'none'}'.toUpperCase()} • Last Snapshot: ${_num(_backupsHealth['last_size_mb']).toStringAsFixed(1)} MB (${_intVal(_backupsHealth['total_backups'])} total)',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
                ),
              ],
            ),
          );

          if (twoCol) {
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [Expanded(child: pgCard), const SizedBox(width: 16), Expanded(child: rdCard)],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [pgCard, const SizedBox(height: 16), rdCard],
          );
        }),
        const SizedBox(height: 16),
        PlatformSectionCard(
          title: 'Top API Routes by Volume & Latency (Last 24h)',
          subtitle: 'Live RED breakdown computed from `api_request_logs`',
          child: _topEndpoints.isEmpty
              ? const PlatformEmptyState(
                  title: 'No endpoint telemetry',
                  subtitle: 'HTTP traffic will populate here automatically.',
                  icon: Icons.api_rounded,
                )
              : LayoutBuilder(
                  builder: (ctx, c) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: c.maxWidth),
                      child: ResizableDataTable(
                        sortColumnIndex: _epSortColIdx,
                        sortAscending: _epSortDir == 'ASC',
                        columns: [
                          DataColumn(
                            label: const Text('Method'),
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'method', asc),
                          ),
                          DataColumn(
                            label: const Text('Endpoint Path'),
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'path', asc),
                          ),
                          DataColumn(
                            label: const Text('24h Hits'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'hits', asc),
                          ),
                          DataColumn(
                            label: const Text('5xx Errors'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'err_5xx', asc),
                          ),
                          DataColumn(
                            label: const Text('Avg ms'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'avg_ms', asc),
                          ),
                          DataColumn(
                            label: const Text('P95 ms'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('endpoint', 'p95_ms', asc),
                          ),
                        ],
                        rows: _topEndpoints.map((ep) {
                          final e5 = _intVal(ep['err_5xx']);
                          final p95 = _num(ep['p95_ms']);
                          return DataRow(cells: [
                            DataCell(PlatformStatusBadge('${ep['method'] ?? 'GET'}')),
                            DataCell(Text('${ep['path']}', style: GoogleFonts.jetBrainsMono(fontSize: 11.5))),
                            DataCell(Text('${_intVal(ep['hits'])}')),
                            DataCell(
                              Text(
                                '$e5',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: e5 > 0 ? const Color(0xFFEF4444) : const Color(0xFF10B981),
                                ),
                              ),
                            ),
                            DataCell(Text('${_num(ep['avg_ms']).toStringAsFixed(1)}ms')),
                            DataCell(
                              Text(
                                '${p95.toStringAsFixed(1)}ms',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: p95 > 1000 ? const Color(0xFFF59E0B) : null,
                                ),
                              ),
                            ),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
        if (_recentErrors.isNotEmpty) ...[
          const SizedBox(height: 16),
          PlatformSectionCard(
            title: 'Recent HTTP 5xx Error Traces (Last 24h)',
            subtitle: 'Latest server failures logged across tenant requests',
            child: Column(
              children: _recentErrors.map((er) => ListTile(
                    dense: true,
                    leading: PlatformStatusBadge('${er['status_code']}'),
                    title: Text('${er['method']} ${er['path']}', style: GoogleFonts.jetBrainsMono(fontSize: 12)),
                    subtitle: Text('${er['response_time_ms']}ms • ${er['created_at']}'),
                  )).toList(),
            ),
          ),
        ],
      ],
    );
  }

  // =========================================================================
  // TAB 3: MULTI-TENANT INSTITUTIONS + LIVE SRE DIAGNOSTIC CONSOLE
  // =========================================================================
  Widget _buildInstitutionsAndConsoleTab(bool isDark, ThemeData theme, ColorScheme cs) {
    final filteredInsts = _institutions.where((inst) {
      final q = _instSearch.trim().toLowerCase();
      if (q.isNotEmpty && !'${inst['name']}'.toLowerCase().contains(q)) {
        return false;
      }
      if (_instStatusFilter != 'All Status' &&
          '${inst['status']}'.toLowerCase() != _instStatusFilter.toLowerCase()) {
        return false;
      }
      return true;
    }).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        PlatformSectionCard(
          title: 'Multi-Tenant Institutions Health & Saturation (${filteredInsts.length})',
          subtitle: 'Live 24h requests, active users (15m), P95 latency, 5xx errors & real storage footprint',
          trailing: [
            SizedBox(
              width: 210,
              child: TextField(
                decoration: const InputDecoration(
                  hintText: 'Search institute...',
                  prefixIcon: Icon(Icons.search_rounded, size: 16),
                  isDense: true,
                ),
                onChanged: (v) => setState(() => _instSearch = v),
              ),
            ),
            SizedBox(
              width: 150,
              child: AppSearchableDropdown<String>(
                value: _instStatusFilter,
                label: 'Status',
                items: SystemLookupService.instance.cachedLabels('HEALTH_STATUS_FILTER', platformMode: false, includeAll: true, allLabel: 'All Status', fallback: const ['Healthy', 'Warning', 'Critical']),
                onChanged: (v) {
                  if (v != null) setState(() => _instStatusFilter = v);
                },
              ),
            ),
          ],
          child: filteredInsts.isEmpty
              ? const PlatformEmptyState(
                  title: 'No institutes matched',
                  subtitle: 'Try clearing the institution search filter.',
                  icon: Icons.apartment_outlined,
                )
              : LayoutBuilder(
                  builder: (ctx, c) => SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(minWidth: c.maxWidth),
                      child: ResizableDataTable(
                        sortColumnIndex: _instSortColIdx,
                        sortAscending: _instSortDir == 'ASC',
                        columns: [
                          DataColumn(
                            label: const Text('Institution'),
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'name', asc),
                          ),
                          DataColumn(
                            label: const Text('Health'),
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'status', asc),
                          ),
                          DataColumn(
                            label: const Text('Uptime'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'uptime', asc),
                          ),
                          DataColumn(
                            label: const Text('Avg / P95'),
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'response_ms', asc),
                          ),
                          DataColumn(
                            label: const Text('Requests (24h)'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'requests_24h', asc),
                          ),
                          DataColumn(
                            label: const Text('Active (15m)'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'active_users_15m', asc),
                          ),
                          DataColumn(
                            label: const Text('Storage'),
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'storage_mb', asc),
                          ),
                          DataColumn(
                            label: const Text('Alerts'),
                            numeric: true,
                            onSort: (_, asc) =>
                                _onSortInfra('inst', 'alerts', asc),
                          ),
                        ],
                        rows: filteredInsts.map((inst) {
                          final aCnt = _intVal(inst['alerts']);
                          return DataRow(cells: [
                            DataCell(Text('${inst['name']}', style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5))),
                            DataCell(PlatformStatusBadge('${inst['status'] ?? 'Healthy'}')),
                            DataCell(Text('${inst['uptime'] ?? '100.00%'}')),
                            DataCell(Text('${inst['response_time'] ?? 'Idle'} / ${inst['p95_time'] ?? '-'}')),
                            DataCell(Text('${inst['requests'] ?? '0'}')),
                            DataCell(Text('${_intVal(inst['active_users_15m'])}')),
                            DataCell(Text('${inst['storage'] ?? '0 MB'}')),
                            DataCell(
                              Text(
                                '$aCnt',
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  color: aCnt > 0 ? const Color(0xFFEF4444) : Colors.grey,
                                ),
                              ),
                            ),
                          ]);
                        }).toList(),
                      ),
                    ),
                  ),
                ),
        ),
        const SizedBox(height: 16),
        PlatformSectionCard(
          title: 'Live SRE Diagnostic Console',
          subtitle: 'Audited, allowlisted real diagnostics over Docker Engine, PostgreSQL, Redis & HTTP stats',
          trailing: [
            TextButton.icon(
              onPressed: () => setState(() => _terminalOutput.clear()),
              icon: const Icon(Icons.clear_all_rounded, size: 16),
              label: const Text('Clear'),
            ),
          ],
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final qcmd in const [
                    'health',
                    'docker ps',
                    'docker stats',
                    'pg stat',
                    'redis info',
                    'api top',
                    'df',
                    'free',
                    'docker logs edushamiit-api 25',
                  ])
                    ActionChip(
                      label: Text(qcmd, style: GoogleFonts.jetBrainsMono(fontSize: 11)),
                      onPressed: _runningCommand ? null : () => _executeTerminalCommand(qcmd),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Container(
                height: 240,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0B1120),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: SelectionArea(
                  child: ListView.builder(
                    controller: _terminalScrollController,
                    itemCount: _terminalOutput.length,
                    itemBuilder: (_, idx) => Padding(
                      padding: const EdgeInsets.symmetric(vertical: 1.5),
                      child: Text(
                        _terminalOutput[idx],
                        style: GoogleFonts.jetBrainsMono(
                          fontSize: 11.5,
                          color: const Color(0xFF34D399),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _terminalInputController,
                      style: GoogleFonts.jetBrainsMono(fontSize: 12),
                      decoration: const InputDecoration(
                        hintText: 'Run command (e.g. health, docker ps, pg stat, redis info, docker logs <name>)',
                        isDense: true,
                      ),
                      onSubmitted: _executeTerminalCommand,
                    ),
                  ),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                    onPressed: _runningCommand ? null : () => _executeTerminalCommand(_terminalInputController.text),
                    icon: _runningCommand
                        ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                        : const Icon(Icons.play_arrow_rounded, size: 16),
                    label: const Text('Run'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
