import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';


Future<bool> showTriggerBackupDialog(
  BuildContext context, {
  required List<Map<String, dynamic>> institutes,
}) async {
  String scope = 'full_platform';
  String backupType = 'manual';
  String? selectedInstituteId =
      institutes.isNotEmpty ? '${institutes.first['id']}' : null;
  final retentionCtrl = TextEditingController(text: '30');
  final notesCtrl = TextEditingController();
  bool submitting = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Row(
          children: [
            Icon(Icons.backup_rounded, color: Theme.of(ctx).colorScheme.primary),
            const SizedBox(width: 10),
            const Flexible(child: Text('Trigger Backup Snapshot')),
          ],
        ),
        content: SizedBox(
          width: 460,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSearchableDropdownFormField<String>(
                  value: scope,
                  labelText: 'Backup Scope',
                  items: SystemLookupService.instance.cachedCodes(
                    'BACKUP_SCOPE',
                    platformMode: true,
                    fallback: const ['full_platform', 'single_institute', 'schema_only'],
                  ),
                  itemLabel: (v) {
                    switch (v) {
                      case 'single_institute':
                        return 'Single Institute Tenant';
                      case 'schema_only':
                        return 'Schema & Policies Only';
                      default:
                        return 'Full Platform Cluster';
                    }
                  },
                  onChanged: (v) {
                    if (v != null) setS(() => scope = v);
                  },
                ),
                if (scope == 'single_institute' && institutes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String>(
                    value: selectedInstituteId,
                    labelText: 'Target Institute Tenant',
                    items: institutes.map((s) => '${s['id']}').toList(),
                    itemLabel: (id) {
                      final m = institutes.firstWhere(
                        (e) => '${e['id']}' == id,
                        orElse: () => {'name': id, 'institute_code': ''},
                      );
                      return '${m['name']} (${m['institute_code'] ?? ''})';
                    },
                    onChanged: (v) => setS(() => selectedInstituteId = v),
                  ),
                ],
                const SizedBox(height: 12),
                AppSearchableDropdownFormField<String>(
                  value: backupType,
                  labelText: 'Snapshot Classification',
                  items: SystemLookupService.instance.cachedCodes(
                    'BACKUP_TYPE',
                    platformMode: true,
                    fallback: const ['manual', 'pre_migration'],
                  ),
                  itemLabel: (v) => v == 'pre_migration'
                      ? 'Pre-Migration Safety Checkpoint'
                      : 'On-Demand Manual Snapshot',
                  onChanged: (v) {
                    if (v != null) setS(() => backupType = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: retentionCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Retention Window (Days)',
                    hintText: 'Minimum 7 days (e.g. 30, 90, 365)',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: notesCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Operational Notes',
                    hintText: 'Reason or release tag for audit trail...',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: submitting ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            icon: submitting
                ? const SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: Colors.white,
                    ),
                  )
                : const Icon(Icons.cloud_upload_rounded, size: 16),
            label: Text(submitting ? 'Snapshotting...' : 'Execute Snapshot'),
            onPressed: submitting
                ? null
                : () async {
                    setS(() => submitting = true);
                    try {
                      await ApiService().post('/platform/data-storage/backups', {
                        'scope': scope,
                        if (scope == 'single_institute' && selectedInstituteId != null)
                          'institute_id': selectedInstituteId,
                        'backup_type': backupType,
                        'retention_days':
                            int.tryParse(retentionCtrl.text.trim()) ?? 30,
                        'notes': notesCtrl.text.trim(),
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => submitting = false);
                      if (ctx.mounted) {
                        showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    }
                  },
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showEditBackupPolicyDialog(
  BuildContext context, {
  required Map<String, dynamic> policy,
}) async {
  bool autoBackup = policy['auto_backup_enabled'] != false;
  bool pitrEnabled = policy['pitr_wal_enabled'] != false;
  String freq = '${policy['schedule_frequency'] ?? 'daily'}';
  final timeCtrl = TextEditingController(
    text: '${policy['schedule_time_ist'] ?? '02:00 IST'}',
  );
  final rpoCtrl = TextEditingController(
    text: '${policy['rpo_target_minutes'] ?? 60}',
  );
  final rtoCtrl = TextEditingController(
    text: '${policy['rto_target_minutes'] ?? 45}',
  );
  final retentionCtrl = TextEditingController(
    text: '${policy['default_retention_days'] ?? 30}',
  );
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Row(
          children: [
            Icon(Icons.shield_rounded, color: Theme.of(ctx).colorScheme.primary),
            const SizedBox(width: 10),
            const Flexible(child: Text('Configure DR & Backup Policy')),
          ],
        ),
        content: SizedBox(
          width: 480,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Automated Scheduled Snapshots'),
                  subtitle: const Text(
                    'Run encrypted cluster snapshots on fixed cadence',
                  ),
                  value: autoBackup,
                  onChanged: (v) => setS(() => autoBackup = v),
                ),
                SwitchListTile.adaptive(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Point-in-Time Recovery (PITR WAL)'),
                  subtitle: const Text(
                    'Continuous transaction log streaming for second-level rollback',
                  ),
                  value: pitrEnabled,
                  onChanged: (v) => setS(() => pitrEnabled = v),
                ),
                const SizedBox(height: 10),
                AppSearchableDropdownFormField<String>(
                  value: freq,
                  labelText: 'Snapshot Cadence',
                  items: SystemLookupService.instance.cachedCodes(
                    'BACKUP_FREQUENCY',
                    platformMode: true,
                    fallback: const ['hourly', 'every_6h', 'daily', 'weekly'],
                  ),
                  itemLabel: (v) {
                    switch (v) {
                      case 'hourly':
                        return 'Hourly (Mission Critical)';
                      case 'every_6h':
                        return 'Every 6 Hours';
                      case 'weekly':
                        return 'Weekly Archive';
                      default:
                        return 'Daily Automated';
                    }
                  },
                  onChanged: (v) {
                    if (v != null) setS(() => freq = v);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: timeCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Preferred Window (IST)',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: rpoCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Target RPO (mins)',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: rtoCtrl,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Target RTO (mins)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: retentionCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Default Snapshot Retention (days)',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    setS(() => saving = true);
                    try {
                      await ApiService().put('/platform/data-storage/policy', {
                        'auto_backup_enabled': autoBackup,
                        'pitr_wal_enabled': pitrEnabled,
                        'schedule_frequency': freq,
                        'schedule_time_ist': timeCtrl.text.trim(),
                        'rpo_target_minutes':
                            int.tryParse(rpoCtrl.text.trim()) ?? 60,
                        'rto_target_minutes':
                            int.tryParse(rtoCtrl.text.trim()) ?? 45,
                        'default_retention_days':
                            int.tryParse(retentionCtrl.text.trim()) ?? 30,
                      });
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) {
                        showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    }
                  },
            child: Text(saving ? 'Saving...' : 'Save DR Policy'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showAdjustQuotaDialog(
  BuildContext context, {
  required Map<String, dynamic> instituteStorage,
}) async {
  final quotaCtrl = TextEditingController(
    text: '${instituteStorage['quota_mb'] ?? 5120}',
  );
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Adjust Quota • ${instituteStorage['institute_name']}'),
        content: SizedBox(
          width: 420,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'Current Usage: ${instituteStorage['used_mb'] ?? 0} MB (${instituteStorage['utilization_pct'] ?? 0}%)',
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    color: Theme.of(ctx).colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final preset in const [
                      ('2 GB', '2048'),
                      ('5 GB', '5120'),
                      ('10 GB', '10240'),
                      ('25 GB', '25600'),
                      ('50 GB', '51200'),
                    ])
                      ActionChip(
                        label: Text(preset.$1),
                        onPressed: () => setS(() => quotaCtrl.text = preset.$2),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: quotaCtrl,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'Storage Quota Limit (MB)',
                    helperText: 'Minimum allowed quota: 512 MB',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            onPressed: saving
                ? null
                : () async {
                    final parsed = double.tryParse(quotaCtrl.text.trim()) ?? 0;
                    if (parsed < 512) {
                      showPlatformToast(
                        ctx,
                        'Quota must be at least 512 MB',
                        isError: true,
                      );
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().put(
                        '/platform/data-storage/institutes/${instituteStorage['institute_id']}/quota',
                        {'quota_mb': parsed},
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) {
                        showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    }
                  },
            child: Text(saving ? 'Updating...' : 'Apply Quota'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<bool> showCreateDeletionRequestDialog(
  BuildContext context, {
  required List<Map<String, dynamic>> institutes,
}) async {
  String targetScope = 'user';
  String? selectedInstituteId =
      institutes.isNotEmpty ? '${institutes.first['id']}' : null;
  final targetEmailCtrl = TextEditingController();
  final reqNameCtrl = TextEditingController();
  final reqEmailCtrl = TextEditingController();
  final reasonCtrl = TextEditingController(
    text: 'DPDP Act Right-to-Erasure request verified by institute DPO',
  );
  bool saving = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Row(
          children: [
            Icon(Icons.delete_sweep_rounded, color: Color(0xFFEF4444)),
            SizedBox(width: 10),
            Flexible(child: Text('Create DPDP Erasure Request')),
          ],
        ),
        content: SizedBox(
          width: 470,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AppSearchableDropdownFormField<String>(
                  value: targetScope,
                  labelText: 'Erasure Scope',
                  items: SystemLookupService.instance.cachedCodes(
                    'ERASURE_SCOPE',
                    platformMode: true,
                    fallback: const ['user', 'institute_tenant', 'module_records'],
                  ),
                  itemLabel: (v) {
                    switch (v) {
                      case 'institute_tenant':
                        return 'Entire Institute Tenant Purge';
                      case 'module_records':
                        return 'Scoped Module Records';
                      default:
                        return 'Individual Data Principal (User)';
                    }
                  },
                  onChanged: (v) {
                    if (v != null) setS(() => targetScope = v);
                  },
                ),
                if (institutes.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  AppSearchableDropdownFormField<String?>(
                    value: selectedInstituteId,
                    labelText: 'Associated Institute Tenant',
                    items: [null, ...institutes.map((s) => '${s['id']}')],
                    itemLabel: (id) {
                      if (id == null) return 'Platform / Cross-Tenant';
                      final m = institutes.firstWhere(
                        (e) => '${e['id']}' == id,
                        orElse: () => {'name': id},
                      );
                      return '${m['name']} (${m['institute_code'] ?? ''})';
                    },
                    onChanged: (v) => setS(() => selectedInstituteId = v),
                  ),
                ],
                const SizedBox(height: 12),
                TextField(
                  controller: targetEmailCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Target Subject Email',
                    hintText: 'student-or-parent@institute.edu.in',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: reqNameCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Requester Name *',
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: reqEmailCtrl,
                        decoration: const InputDecoration(
                          labelText: 'Requester Email *',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: reasonCtrl,
                  maxLines: 2,
                  decoration: const InputDecoration(
                    labelText: 'Compliance Justification / Reason *',
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: saving
                ? null
                : () async {
                    if (reqNameCtrl.text.trim().isEmpty ||
                        reqEmailCtrl.text.trim().isEmpty ||
                        reasonCtrl.text.trim().isEmpty) {
                      showPlatformToast(
                        ctx,
                        'Requester name, email, and reason are required.',
                        isError: true,
                      );
                      return;
                    }
                    setS(() => saving = true);
                    try {
                      await ApiService().post(
                        '/platform/data-storage/deletion-requests',
                        {
                          if (selectedInstituteId != null)
                            'institute_id': selectedInstituteId,
                          'target_scope': targetScope,
                          if (targetEmailCtrl.text.trim().isNotEmpty)
                            'target_email': targetEmailCtrl.text.trim(),
                          'requester_name': reqNameCtrl.text.trim(),
                          'requester_email': reqEmailCtrl.text.trim(),
                          'reason': reasonCtrl.text.trim(),
                        },
                      );
                      if (ctx.mounted) Navigator.pop(ctx, true);
                    } catch (e) {
                      setS(() => saving = false);
                      if (ctx.mounted) {
                        showPlatformToast(ctx, e.toString(), isError: true);
                      }
                    }
                  },
            child: Text(saving ? 'Creating...' : 'Submit Request'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<String?> showLegalHoldReasonDialog(BuildContext context) async {
  final reasonCtrl = TextEditingController(
    text: 'Statutory tax & DPDP educational record retention hold',
  );
  return showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const ResponsiveInsetPadding(),
      title: const Row(
        children: [
          Icon(Icons.gavel_rounded, color: Color(0xFFF59E0B)),
          SizedBox(width: 10),
          Flexible(child: Text('Place Statutory Legal Hold')),
        ],
      ),
      content: SizedBox(
        width: 440,
        child: SingleChildScrollView(
          child: TextField(
            controller: reasonCtrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Legal Hold Reason / Authority',
              hintText: 'Specify statutory audit, tax, or litigation reference',
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
        ElevatedButton(
          style: ElevatedButton.styleFrom(
            backgroundColor: const Color(0xFFF59E0B),
            foregroundColor: Colors.white,
          ),
          onPressed: () => Navigator.pop(ctx, reasonCtrl.text.trim()),
          child: const Text('Freeze Erasure (Legal Hold)'),
        ),
      ],
    ),
  );
}

Future<bool> showConfirmExecuteErasureDialog(
  BuildContext context, {
  required Map<String, dynamic> req,
}) async {
  final expected = '${req['request_code'] ?? ''}';
  final confirmCtrl = TextEditingController();
  bool matches = false;

  final ok = await showDialog<bool>(
    context: context,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setS) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Row(
          children: [
            Icon(Icons.warning_amber_rounded, color: Color(0xFFEF4444)),
            SizedBox(width: 10),
            Flexible(child: Text('Execute Cryptographic Erasure')),
          ],
        ),
        content: SizedBox(
          width: 450,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  'You are about to finalize erasure for ${req['institute_name'] ?? req['target_email'] ?? expected} (${req['target_scope']}). This action issues an immutable SHA-256 erasure receipt.',
                  style: GoogleFonts.dmSans(fontSize: 13),
                ),
                const SizedBox(height: 12),
                Text(
                  'Type $expected to authorize:',
                  style: GoogleFonts.dmSans(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: confirmCtrl,
                  onChanged: (v) => setS(() => matches = v.trim() == expected),
                  decoration: InputDecoration(
                    hintText: expected,
                    prefixIcon: const Icon(Icons.security_rounded, size: 18),
                  ),
                ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFEF4444),
              foregroundColor: Colors.white,
            ),
            onPressed: matches ? () => Navigator.pop(ctx, true) : null,
            child: const Text('Confirm & Execute'),
          ),
        ],
      ),
    ),
  );
  return ok == true;
}

Future<void> showDrDrillResultDialog(
  BuildContext context, {
  required Map<String, dynamic> result,
}) async {
  final phases = (result['phases'] as List<dynamic>? ?? [])
      .whereType<Map>()
      .map((e) => Map<String, dynamic>.from(e))
      .toList();
  final rtoSec = result['rto_drill_seconds'] ?? 0;
  final targetSec = result['target_rto_seconds'] ?? 2700;
  final rtoMet = result['rto_met'] == true;

  await showDialog<void>(
    context: context,
    builder: (ctx) => AlertDialog(
      insetPadding: const ResponsiveInsetPadding(),
      title: Row(
        children: [
          Icon(
            rtoMet ? Icons.verified_rounded : Icons.warning_amber_rounded,
            color: rtoMet ? const Color(0xFF10B981) : const Color(0xFFF59E0B),
          ),
          const SizedBox(width: 10),
          Flexible(child: Text('DR Sandbox Drill • ${result['backup_code']}')),
        ],
      ),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  PlatformStatusBadge(rtoMet ? 'RTO SLA PASSED' : 'RTO WARNING'),
                  Chip(label: Text('Achieved: ${rtoSec}s')),
                  Chip(label: Text('SLA Limit: ${targetSec}s')),
                ],
              ),
              const SizedBox(height: 12),
              ...phases.map(
                (p) => ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.check_circle_rounded,
                    color: Color(0xFF10B981),
                    size: 18,
                  ),
                  title: Text(
                    '${p['phase']}',
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                  trailing: Text(
                    '${p['duration_s']}s',
                    style: GoogleFonts.jetBrainsMono(fontSize: 12),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        ElevatedButton(
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Close Scorecard'),
        ),
      ],
    ),
  );
}
