import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class DockerContainerConfigDialog extends StatefulWidget {
  final String containerName;
  final Map<String, dynamic>? initialSummary;
  final String apiPrefix;

  const DockerContainerConfigDialog({
    super.key,
    required this.containerName,
    this.initialSummary,
    this.apiPrefix = '/admin/institutes/infra/containers',
  });

  static Future<bool> show(
    BuildContext context, {
    required String containerName,
    Map<String, dynamic>? initialSummary,
    String apiPrefix = '/admin/institutes/infra/containers',
  }) async {
    final res = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => DockerContainerConfigDialog(
        containerName: containerName,
        initialSummary: initialSummary,
        apiPrefix: apiPrefix,
      ),
    );
    return res == true;
  }

  @override
  State<DockerContainerConfigDialog> createState() =>
      _DockerContainerConfigDialogState();
}

class _DockerContainerConfigDialogState
    extends State<DockerContainerConfigDialog> {
  bool _loading = true;
  bool _saving = false;
  String? _error;

  Map<String, dynamic> _info = {};
  Map<String, dynamic> _hostLimits = {};
  Map<String, dynamic> _liveUsage = {};
  Map<String, dynamic>? _savedConfig;
  String _syncStatus = 'default';

  // Form controllers
  final _memCtrl = TextEditingController(text: '0');
  final _memResCtrl = TextEditingController(text: '0');
  final _memSwapCtrl = TextEditingController(text: '0');
  final _cpuCtrl = TextEditingController(text: '0');
  final _cpuSharesCtrl = TextEditingController(text: '0');
  final _pidsCtrl = TextEditingController(text: '-1');
  final _blkioCtrl = TextEditingController(text: '0');
  final _maxRetryCtrl = TextEditingController(text: '3');
  final _notesCtrl = TextEditingController();

  bool _unlimitedMem = true;
  bool _unlimitedCpu = true;
  String _swapMode = 'default'; // default | unlimited | custom
  String _restartPolicy = 'unless-stopped';
  bool _oomKillDisable = false;
  bool _saveProfile = true;

  int get _hostNcpu => math.max(1, ((_hostLimits['ncpu'] as num?) ?? 1).toInt());
  int get _hostMemMb => ((_hostLimits['mem_total_mb'] as num?) ?? 4096).toInt();
  int get _maxAllowedMemMb {
    final rec = ((_hostLimits['max_recommended_mem_mb'] as num?) ?? 0).toInt();
    return rec > 64 ? rec : math.max(512, (_hostMemMb * 0.95).round());
  }

  String get _cgroupVersion => '${_hostLimits['cgroup_version'] ?? '2'}';
  double get _curMemUsageMb =>
      ((_liveUsage['memory_mb'] as num?) ??
              (widget.initialSummary?['memory_mb'] as num?) ??
              0)
          .toDouble();
  double get _curCpuUsagePct =>
      ((_liveUsage['cpu_pct'] as num?) ??
              (widget.initialSummary?['cpu_pct'] as num?) ??
              0)
          .toDouble();
  int get _curPids =>
      ((_liveUsage['pids'] as num?) ??
              (widget.initialSummary?['pids'] as num?) ??
              0)
          .toInt();

  @override
  void initState() {
    super.initState();
    _loadConfig();
  }

  @override
  void dispose() {
    _memCtrl.dispose();
    _memResCtrl.dispose();
    _memSwapCtrl.dispose();
    _cpuCtrl.dispose();
    _cpuSharesCtrl.dispose();
    _pidsCtrl.dispose();
    _blkioCtrl.dispose();
    _maxRetryCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  String get _endpoint =>
      '${widget.apiPrefix}/${Uri.encodeComponent(widget.containerName)}/config';

  Future<void> _loadConfig() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await ApiService().get(_endpoint, useCache: false);
      if (res['success'] == true && res['data'] is Map) {
        final d = Map<String, dynamic>.from(res['data'] as Map);
        final live = Map<String, dynamic>.from(d['live_config'] as Map? ?? {});
        final saved = d['saved_config'] is Map
            ? Map<String, dynamic>.from(d['saved_config'] as Map)
            : null;
        if (!mounted) return;
        setState(() {
          _info = d;
          _hostLimits =
              Map<String, dynamic>.from(d['host_limits'] as Map? ?? {});
          _liveUsage =
              Map<String, dynamic>.from(d['live_usage'] as Map? ?? {});
          _savedConfig = saved;
          _syncStatus = '${d['sync_status'] ?? 'default'}';
          _hydrateForm(live, saved);
          _loading = false;
        });
      } else {
        throw Exception(res['detail'] ?? 'Failed to inspect container config');
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _loading = false;
        });
      }
    }
  }

  void _hydrateForm(
      Map<String, dynamic> live, Map<String, dynamic>? saved) {
    final memMb = ((live['memory_mb'] as num?) ?? 0).toInt();
    final memResMb = ((live['memory_reservation_mb'] as num?) ?? 0).toInt();
    final swapMb = ((live['memory_swap_mb'] as num?) ?? 0).toInt();
    final cpus = ((live['cpus'] as num?) ?? 0).toDouble();
    final cpuShares = ((live['cpu_shares'] as num?) ?? 0).toInt();
    final pids = ((live['pids_limit'] as num?) ?? -1).toInt();
    final blkio = ((live['blkio_weight'] as num?) ?? 0).toInt();
    final rp = '${live['restart_policy'] ?? 'unless-stopped'}'.toLowerCase();
    final retries = ((live['restart_max_retry'] as num?) ?? 0).toInt();

    _unlimitedMem = memMb <= 0;
    _memCtrl.text = memMb > 0 ? '$memMb' : '0';
    _memResCtrl.text = '$memResMb';
    if (swapMb == -1) {
      _swapMode = 'unlimited';
      _memSwapCtrl.text = '-1';
    } else if (swapMb > 0) {
      _swapMode = 'custom';
      _memSwapCtrl.text = '$swapMb';
    } else {
      _swapMode = 'default';
      _memSwapCtrl.text = '0';
    }

    _unlimitedCpu = cpus <= 0;
    _cpuCtrl.text = cpus > 0 ? cpus.toStringAsFixed(2) : '0';
    _cpuSharesCtrl.text = '$cpuShares';
    _pidsCtrl.text = '$pids';
    _blkioCtrl.text = '$blkio';
    _restartPolicy = const {'no', 'on-failure', 'always', 'unless-stopped'}
            .contains(rp)
        ? rp
        : 'unless-stopped';
    _maxRetryCtrl.text = retries > 0 ? '$retries' : '3';
    _oomKillDisable = live['oom_kill_disable'] == true;
    _notesCtrl.text = '${saved?['notes'] ?? ''}';
  }

  void _applyPreset(String label) {
    setState(() {
      _error = null;
      if (label == 'unlimited') {
        _unlimitedMem = true;
        _memCtrl.text = '0';
        _memResCtrl.text = '0';
        _swapMode = 'default';
        _memSwapCtrl.text = '0';
        _unlimitedCpu = true;
        _cpuCtrl.text = '0';
        return;
      }
      final presets = <String, (double, int)>{
        'light': (0.5, 256),
        'standard': (1.0, 512),
        'balanced': (2.0, 1536),
        'heavy': (4.0, 3072),
      };
      final p = presets[label];
      if (p == null) return;
      final effCpu = math.min(p.$1, _hostNcpu.toDouble());
      final effMem = math.min(p.$2, _maxAllowedMemMb);
      _unlimitedCpu = false;
      _cpuCtrl.text = effCpu.toStringAsFixed(2);
      _unlimitedMem = false;
      _memCtrl.text = '$effMem';
      _memResCtrl.text = '${(effMem * 0.5).round().clamp(16, effMem)}';
      if (_swapMode == 'custom') {
        _memSwapCtrl.text = '${effMem * 2}';
      }
    });
  }

  Future<void> _submit() async {
    final memMb = _unlimitedMem ? 0 : (int.tryParse(_memCtrl.text.trim()) ?? -1);
    final memResMb = int.tryParse(_memResCtrl.text.trim()) ?? 0;
    final swapMb = _swapMode == 'unlimited'
        ? -1
        : (_swapMode == 'default'
            ? 0
            : (int.tryParse(_memSwapCtrl.text.trim()) ?? -2));
    final cpus =
        _unlimitedCpu ? 0.0 : (double.tryParse(_cpuCtrl.text.trim()) ?? -1.0);
    final cpuShares = int.tryParse(_cpuSharesCtrl.text.trim()) ?? 0;
    final pids = int.tryParse(_pidsCtrl.text.trim()) ?? -1;
    final blkio = int.tryParse(_blkioCtrl.text.trim()) ?? 0;
    final retries = int.tryParse(_maxRetryCtrl.text.trim()) ?? 0;

    if (!_unlimitedMem && (memMb < 32 || memMb > _maxAllowedMemMb)) {
      setState(() => _error =
          'Memory limit must be between 32 MB and $_maxAllowedMemMb MB (or toggle Unlimited).');
      return;
    }
    if (memResMb > 0 && memMb > 0 && memResMb > memMb) {
      setState(() => _error =
          'Soft memory reservation ($memResMb MB) cannot exceed hard memory limit ($memMb MB).');
      return;
    }
    if (_swapMode == 'custom' &&
        (swapMb <= 0 || (memMb > 0 && swapMb < memMb))) {
      setState(() => _error =
          'Custom Memory + Swap must be at least ${memMb > 0 ? memMb : 32} MB.');
      return;
    }
    if (!_unlimitedCpu && (cpus < 0.05 || cpus > _hostNcpu)) {
      setState(() => _error =
          'CPU limit must be between 0.05 and $_hostNcpu cores (or toggle Unlimited).');
      return;
    }
    if (cpuShares != 0 && (cpuShares < 2 || cpuShares > 262144)) {
      setState(() =>
          _error = 'CPU Shares must be 0 (default) or between 2 and 262144.');
      return;
    }
    if (pids != -1 && pids != 0 && (pids < 16 || pids > 65536)) {
      setState(() =>
          _error = 'PIDs Limit must be -1 (unlimited) or between 16 and 65536.');
      return;
    }
    if (blkio != 0 && (blkio < 10 || blkio > 1000)) {
      setState(() =>
          _error = 'Block I/O Weight must be 0 (default) or between 10 and 1000.');
      return;
    }

    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final payload = <String, dynamic>{
        'memory_mb': memMb,
        'memory_reservation_mb': memResMb,
        'memory_swap_mb': swapMb,
        'cpus': cpus,
        'cpu_shares': cpuShares,
        'pids_limit': pids == 0 ? -1 : pids,
        'blkio_weight': blkio,
        'restart_policy': _restartPolicy,
        'restart_max_retry': _restartPolicy == 'on-failure' ? retries : 0,
        if (_cgroupVersion == '1') 'oom_kill_disable': _oomKillDisable,
        'notes': _notesCtrl.text.trim(),
        'save_profile': _saveProfile,
      };
      final res = await ApiService().put(_endpoint, payload);
      if (!mounted) return;
      if (res['success'] == true) {
        final data = res['data'] as Map?;
        final warnings = (data?['warnings'] as List?) ?? const [];
        final msg = res['message']?.toString() ??
            'Container resource limits updated live.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(warnings.isEmpty
                ? msg
                : '$msg (Warnings: ${warnings.join('; ')})'),
            backgroundColor: warnings.isEmpty
                ? const Color(0xFF10B981)
                : const Color(0xFFF59E0B),
          ),
        );
        Navigator.pop(context, true);
      } else {
        setState(() {
          _error =
              res['detail']?.toString() ?? res['error']?.toString() ?? 'Update failed.';
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _saving = false;
        });
      }
    }
  }

  Future<void> _clearSavedProfile() async {
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      final res = await ApiService().delete(_endpoint);
      if (!mounted) return;
      if (res['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cleared saved resource profile.')),
        );
        Navigator.pop(context, true);
      } else {
        setState(() {
          _error = res['detail']?.toString() ?? 'Failed to clear profile.';
          _saving = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e.toString().replaceFirst('Exception: ', '');
          _saving = false;
        });
      }
    }
  }

  Color _syncColor(String s) {
    switch (s) {
      case 'synced':
        return const Color(0xFF10B981);
      case 'drifted':
        return const Color(0xFFF59E0B);
      case 'failed':
        return const Color(0xFFEF4444);
      default:
        return const Color(0xFF64748B);
    }
  }

  String _syncLabel(String s) {
    switch (s) {
      case 'synced':
        return 'Saved & Synced';
      case 'drifted':
        return 'Drifted from Saved';
      case 'failed':
        return 'Last Apply Failed';
      default:
        return 'Compose / Default';
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;
    final parsedMem = _unlimitedMem ? 0 : (int.tryParse(_memCtrl.text.trim()) ?? 0);
    final parsedCpu =
        _unlimitedCpu ? 0.0 : (double.tryParse(_cpuCtrl.text.trim()) ?? 0.0);
    final oomRisk =
        !_unlimitedMem && parsedMem > 0 && parsedMem < (_curMemUsageMb * 1.1);

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 20),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680, maxHeight: 780),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              decoration: BoxDecoration(
                color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(16)),
                border: Border(
                  bottom: BorderSide(
                    color: theme.dividerColor.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: cs.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.tune_rounded, color: cs.primary, size: 20),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(
                          spacing: 8,
                          runSpacing: 4,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            Text(
                              widget.containerName,
                              style: const TextStyle(
                                fontWeight: FontWeight.w800,
                                fontSize: 15,
                              ),
                            ),
                            if (!_loading)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: _syncColor(_syncStatus)
                                      .withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(999),
                                ),
                                child: Text(
                                  _syncLabel(_syncStatus),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    color: _syncColor(_syncStatus),
                                  ),
                                ),
                              ),
                          ],
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Live Docker Resource Limits • Zero-Downtime Update',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: cs.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Close',
                    onPressed: _saving ? null : () => Navigator.pop(context, false),
                    icon: const Icon(Icons.close_rounded),
                  ),
                ],
              ),
            ),

            // Body
            Flexible(
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(48),
                      child: Center(child: CircularProgressIndicator()),
                    )
                  : SingleChildScrollView(
                      padding: const EdgeInsets.all(20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_error != null) ...[
                            Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: const Color(0xFFEF4444)
                                    .withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: const Color(0xFFEF4444)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.error_outline_rounded,
                                      size: 18, color: Color(0xFFEF4444)),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      _error!,
                                      style: const TextStyle(
                                        fontSize: 12,
                                        color: Color(0xFFEF4444),
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                          ],

                          // Host & live usage summary
                          Container(
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: Wrap(
                              spacing: 16,
                              runSpacing: 8,
                              children: [
                                _pillStat('Host',
                                    '$_hostNcpu vCPU • ${(_hostMemMb / 1024).toStringAsFixed(1)} GB RAM',
                                    Icons.dns_rounded, cs.primary),
                                _pillStat('Live Usage',
                                    '${_curCpuUsagePct.toStringAsFixed(1)}% CPU • ${_curMemUsageMb.toStringAsFixed(0)} MB RAM • $_curPids PIDs',
                                    Icons.speed_rounded, const Color(0xFF10B981)),
                                _pillStat('Runtime',
                                    'Cgroup v$_cgroupVersion • ${_info['state'] ?? '-'}',
                                    Icons.layers_rounded, const Color(0xFF6366F1)),
                              ],
                            ),
                          ),
                          const SizedBox(height: 14),

                          // Quick presets
                          Text(
                            'Quick Resource Presets',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              ActionChip(
                                label: const Text('Light (0.5C / 256M)'),
                                onPressed: () => _applyPreset('light'),
                              ),
                              ActionChip(
                                label: const Text('Standard (1C / 512M)'),
                                onPressed: () => _applyPreset('standard'),
                              ),
                              ActionChip(
                                label: const Text('Balanced (2C / 1.5G)'),
                                onPressed: () => _applyPreset('balanced'),
                              ),
                              ActionChip(
                                label: const Text('Heavy (4C / 3G)'),
                                onPressed: () => _applyPreset('heavy'),
                              ),
                              ActionChip(
                                label: const Text('Unlimited'),
                                onPressed: () => _applyPreset('unlimited'),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),

                          // Memory Section
                          _sectionTitle('Memory (RAM & Swap)', Icons.memory_rounded),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _memCtrl,
                                  enabled: !_unlimitedMem,
                                  keyboardType: TextInputType.number,
                                  inputFormatters: [
                                    FilteringTextInputFormatter.digitsOnly
                                  ],
                                  decoration: InputDecoration(
                                    labelText: 'Hard Memory Limit (MB)',
                                    helperText:
                                        'Min 32 MB • Max $_maxAllowedMemMb MB',
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilterChip(
                                label: const Text('Unlimited'),
                                selected: _unlimitedMem,
                                onSelected: (sel) => setState(() {
                                  _unlimitedMem = sel;
                                  if (sel) {
                                    _memCtrl.text = '0';
                                  } else if ((int.tryParse(_memCtrl.text) ?? 0) < 32) {
                                    _memCtrl.text =
                                        '${math.min(512, _maxAllowedMemMb)}';
                                  }
                                }),
                              ),
                            ],
                          ),
                          if (!_unlimitedMem) ...[
                            Slider(
                              value: parsedMem
                                  .toDouble()
                                  .clamp(32.0, _maxAllowedMemMb.toDouble()),
                              min: 32,
                              max: _maxAllowedMemMb.toDouble(),
                              divisions: math.min(
                                  100, math.max(10, (_maxAllowedMemMb - 32) ~/ 64)),
                              label: '$parsedMem MB',
                              onChanged: (v) {
                                final snapped = ((v / 32).round() * 32)
                                    .clamp(32, _maxAllowedMemMb);
                                setState(() => _memCtrl.text = '$snapped');
                              },
                            ),
                          ],
                          if (oomRisk)
                            Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Text(
                                'Warning: New limit ($parsedMem MB) is close to or below current RAM usage (${_curMemUsageMb.toStringAsFixed(0)} MB) and may trigger an OOM kill.',
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Color(0xFFD97706),
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          const SizedBox(height: 8),
                          LayoutBuilder(
                            builder: (ctx, c) {
                              final narrow = c.maxWidth < 460;
                              final resField = TextField(
                                controller: _memResCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: const InputDecoration(
                                  labelText: 'Soft Reservation (MB)',
                                  helperText: '0 = unset (must be ≤ hard limit)',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              );
                              final swapModeField = DropdownButtonFormField<String>(
                                value: _swapMode,
                                decoration: const InputDecoration(
                                  labelText: 'Swap Limit Mode',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'default',
                                      child: Text('Auto / Docker Default')),
                                  DropdownMenuItem(
                                      value: 'unlimited',
                                      child: Text('Unlimited Swap (-1)')),
                                  DropdownMenuItem(
                                      value: 'custom',
                                      child: Text('Custom Total (RAM + Swap)')),
                                ],
                                onChanged: (v) {
                                  if (v == null) return;
                                  setState(() {
                                    _swapMode = v;
                                    if (v == 'custom' &&
                                        (int.tryParse(_memSwapCtrl.text) ?? 0) <= 0) {
                                      final base = parsedMem > 0 ? parsedMem : 512;
                                      _memSwapCtrl.text = '${base * 2}';
                                    }
                                  });
                                },
                              );
                              if (narrow) {
                                return Column(
                                  children: [
                                    resField,
                                    const SizedBox(height: 10),
                                    swapModeField,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: resField),
                                  const SizedBox(width: 12),
                                  Expanded(child: swapModeField),
                                ],
                              );
                            },
                          ),
                          if (_swapMode == 'custom') ...[
                            const SizedBox(height: 10),
                            TextField(
                              controller: _memSwapCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Total Memory + Swap (MB)',
                                helperText:
                                    'Must be ≥ Hard Memory Limit (e.g. 2× RAM)',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],

                          const SizedBox(height: 18),
                          // CPU Section
                          _sectionTitle('CPU Allocation', Icons.developer_board_rounded),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _cpuCtrl,
                                  enabled: !_unlimitedCpu,
                                  keyboardType:
                                      const TextInputType.numberWithOptions(
                                          decimal: true),
                                  decoration: InputDecoration(
                                    labelText: 'CPU Core Limit',
                                    helperText:
                                        'Min 0.05 • Max $_hostNcpu cores (e.g. 0.5, 1.5)',
                                    isDense: true,
                                    border: const OutlineInputBorder(),
                                  ),
                                  onChanged: (_) => setState(() {}),
                                ),
                              ),
                              const SizedBox(width: 12),
                              FilterChip(
                                label: const Text('Unlimited'),
                                selected: _unlimitedCpu,
                                onSelected: (sel) => setState(() {
                                  _unlimitedCpu = sel;
                                  if (sel) {
                                    _cpuCtrl.text = '0';
                                  } else if ((double.tryParse(_cpuCtrl.text) ??
                                          0) <
                                      0.05) {
                                    _cpuCtrl.text = '1.00';
                                  }
                                }),
                              ),
                            ],
                          ),
                          if (!_unlimitedCpu) ...[
                            Slider(
                              value: parsedCpu.clamp(
                                  0.05, _hostNcpu.toDouble()),
                              min: 0.05,
                              max: _hostNcpu.toDouble(),
                              divisions: math.max(1, (_hostNcpu * 4) - 1),
                              label: '${parsedCpu.toStringAsFixed(2)} CPU',
                              onChanged: (v) {
                                final snapped =
                                    ((v * 20).round() / 20.0).clamp(0.05, _hostNcpu.toDouble());
                                setState(() =>
                                    _cpuCtrl.text = snapped.toStringAsFixed(2));
                              },
                            ),
                          ],
                          const SizedBox(height: 8),
                          LayoutBuilder(
                            builder: (ctx, c) {
                              final narrow = c.maxWidth < 460;
                              final sharesField = TextField(
                                controller: _cpuSharesCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: const InputDecoration(
                                  labelText: 'CPU Shares (Weight)',
                                  helperText: 'Default 1024 • Range 2–262144',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              );
                              final pidsField = TextField(
                                controller: _pidsCtrl,
                                keyboardType:
                                    const TextInputType.numberWithOptions(
                                        signed: true),
                                decoration: const InputDecoration(
                                  labelText: 'PIDs Limit',
                                  helperText: '-1 = unlimited • or 16–65536',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              );
                              if (narrow) {
                                return Column(
                                  children: [
                                    sharesField,
                                    const SizedBox(height: 10),
                                    pidsField,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: sharesField),
                                  const SizedBox(width: 12),
                                  Expanded(child: pidsField),
                                ],
                              );
                            },
                          ),

                          const SizedBox(height: 18),
                          // Lifecycle & I/O
                          _sectionTitle(
                              'Restart Policy & Block I/O', Icons.restart_alt_rounded),
                          const SizedBox(height: 8),
                          LayoutBuilder(
                            builder: (ctx, c) {
                              final narrow = c.maxWidth < 460;
                              final rpField = DropdownButtonFormField<String>(
                                value: _restartPolicy,
                                decoration: const InputDecoration(
                                  labelText: 'Restart Policy',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                                items: const [
                                  DropdownMenuItem(
                                      value: 'unless-stopped',
                                      child: Text('unless-stopped')),
                                  DropdownMenuItem(
                                      value: 'always', child: Text('always')),
                                  DropdownMenuItem(
                                      value: 'on-failure',
                                      child: Text('on-failure')),
                                  DropdownMenuItem(
                                      value: 'no', child: Text('no')),
                                ],
                                onChanged: (v) {
                                  if (v != null) {
                                    setState(() => _restartPolicy = v);
                                  }
                                },
                              );
                              final blkioField = TextField(
                                controller: _blkioCtrl,
                                keyboardType: TextInputType.number,
                                inputFormatters: [
                                  FilteringTextInputFormatter.digitsOnly
                                ],
                                decoration: const InputDecoration(
                                  labelText: 'Block I/O Weight',
                                  helperText: '0 = default • Range 10–1000',
                                  isDense: true,
                                  border: OutlineInputBorder(),
                                ),
                              );
                              if (narrow) {
                                return Column(
                                  children: [
                                    rpField,
                                    const SizedBox(height: 10),
                                    blkioField,
                                  ],
                                );
                              }
                              return Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Expanded(child: rpField),
                                  const SizedBox(width: 12),
                                  Expanded(child: blkioField),
                                ],
                              );
                            },
                          ),
                          if (_restartPolicy == 'on-failure') ...[
                            const SizedBox(height: 10),
                            TextField(
                              controller: _maxRetryCtrl,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Max Restart Retries (on-failure)',
                                helperText: '0–100 retries',
                                isDense: true,
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ],
                          if (_cgroupVersion == '1') ...[
                            const SizedBox(height: 6),
                            SwitchListTile(
                              contentPadding: EdgeInsets.zero,
                              title: const Text('Disable OOM Killer',
                                  style: TextStyle(fontSize: 13)),
                              subtitle: const Text(
                                'Only available on cgroup v1 hosts; use with caution.',
                                style: TextStyle(fontSize: 11),
                              ),
                              value: _oomKillDisable,
                              onChanged: (v) =>
                                  setState(() => _oomKillDisable = v),
                            ),
                          ],

                          const SizedBox(height: 12),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            title: const Text(
                              'Save profile to database',
                              style: TextStyle(
                                  fontSize: 13, fontWeight: FontWeight.w600),
                            ),
                            subtitle: const Text(
                              'Tracks drift after container recreation and enables one-click Re-apply Saved.',
                              style: TextStyle(fontSize: 11),
                            ),
                            value: _saveProfile,
                            onChanged: (v) => setState(() => _saveProfile = v),
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _notesCtrl,
                            maxLines: 2,
                            decoration: const InputDecoration(
                              labelText: 'Notes / Change Reason (optional)',
                              hintText:
                                  'e.g. Increased RAM for peak exam traffic window',
                              isDense: true,
                              border: OutlineInputBorder(),
                            ),
                          ),
                          if (_savedConfig != null &&
                              _savedConfig!['updated_by_email'] != null) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Last saved by ${_savedConfig!['updated_by_email']} at ${_savedConfig!['updated_at'] ?? ''}',
                              style: TextStyle(
                                  fontSize: 11, color: cs.onSurfaceVariant),
                            ),
                          ],
                        ],
                      ),
                    ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: theme.dividerColor.withValues(alpha: 0.4),
                  ),
                ),
              ),
              child: Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (_savedConfig != null)
                    TextButton.icon(
                      onPressed: _saving ? null : _clearSavedProfile,
                      icon: const Icon(Icons.delete_outline_rounded,
                          size: 16, color: Color(0xFFEF4444)),
                      label: const Text(
                        'Clear Saved Profile',
                        style: TextStyle(color: Color(0xFFEF4444)),
                      ),
                    )
                  else
                    const SizedBox.shrink(),
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextButton(
                        onPressed: _saving
                            ? null
                            : () => Navigator.pop(context, false),
                        child: const Text('Cancel'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(
                        onPressed: (_loading || _saving) ? null : _submit,
                        icon: _saving
                            ? const SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2, color: Colors.white),
                              )
                            : const Icon(Icons.check_rounded, size: 17),
                        label: Text(_saving ? 'Applying...' : 'Apply Live'),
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
  }

  Widget _sectionTitle(String text, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 6),
        Text(
          text,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
        ),
      ],
    );
  }

  Widget _pillStat(String label, String value, IconData icon, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 15, color: color),
        const SizedBox(width: 6),
        Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(label,
                style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                    color: color)),
            Text(value,
                style: const TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w600)),
          ],
        ),
      ],
    );
  }
}
