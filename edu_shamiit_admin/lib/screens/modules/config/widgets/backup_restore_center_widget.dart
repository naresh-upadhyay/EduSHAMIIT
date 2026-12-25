import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/core/file_download_helper.dart';

class BackupRestoreCenterWidget extends StatefulWidget {
  final String? instituteId;
  final bool isDark;
  final Map<String, dynamic> backupSettings;
  final ValueChanged<Map<String, dynamic>> onSettingsChanged;
  final Future<void> Function()? onRefreshAll;

  const BackupRestoreCenterWidget({
    super.key,
    required this.instituteId,
    required this.isDark,
    required this.backupSettings,
    required this.onSettingsChanged,
    this.onRefreshAll,
  });

  @override
  State<BackupRestoreCenterWidget> createState() =>
      _BackupRestoreCenterWidgetState();
}

class _BackupRestoreCenterWidgetState extends State<BackupRestoreCenterWidget> {
  static const _primaryPurple = Color(0xFF7C3AED);

  bool _loading = true;
  bool _creatingBackup = false;
  bool _savingSchedule = false;
  bool _inspectingFile = false;
  bool _restoringFile = false;
  String? _error;

  String? _activeInstituteId;
  Map<String, dynamic> _instituteInfo = {};
  List<Map<String, dynamic>> _availableInstitutes = [];
  List<Map<String, dynamic>> _archives = [];
  Map<String, dynamic> _summary = {};
  Map<String, dynamic> _liveStorageStats = {};
  String _storageDir = '';
  bool _cryptoAvailable = true;

  // Instant Backup Form
  String _contentMode = 'full_bundle'; // full_bundle | database_only | documents_only
  String _scope = 'full';
  String _destinationMode = 'both';
  final Set<String> _selectedSections = {
    'config',
    'users',
    'academics',
    'finance',
  };
  bool _includeAllStorage = false;
  bool _encryptManual = false;
  final _passphraseCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  // Schedule Form
  bool _schedEnabled = false;
  String _schedFrequency = 'daily';
  int _schedHourUtc = 2;
  int _schedMinuteUtc = 0;
  int _retentionCount = 10;
  int _retentionDays = 30;
  String _schedDest = 'both';
  bool _schedEncrypt = false;
  bool _schedAutoVerify = true;
  final _notifyEmailsCtrl = TextEditingController();
  Map<String, dynamic> _scheduleMeta = {};

  // Cross-Server Upload Restore Wizard State
  Uint8List? _pickedBytes;
  String? _pickedFileName;
  final _restorePassphraseCtrl = TextEditingController();
  Map<String, dynamic>? _inspectResult;
  String _restoreMode = 'replace_institute';
  String _restoreContentScope = 'auto';
  bool _createSafetySnapshot = true;
  Map<String, dynamic>? _lastRestoreReport;

  @override
  void initState() {
    super.initState();
    _activeInstituteId = (widget.instituteId != null &&
            widget.instituteId != 'All Institutions' &&
            widget.instituteId!.isNotEmpty)
        ? widget.instituteId
        : null;
    _loadOverview();
  }

  @override
  void didUpdateWidget(covariant BackupRestoreCenterWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.instituteId != widget.instituteId) {
      _activeInstituteId = (widget.instituteId != null &&
              widget.instituteId != 'All Institutions' &&
              widget.instituteId!.isNotEmpty)
          ? widget.instituteId
          : null;
      _loadOverview();
    }
  }

  @override
  void dispose() {
    _passphraseCtrl.dispose();
    _notesCtrl.dispose();
    _notifyEmailsCtrl.dispose();
    _restorePassphraseCtrl.dispose();
    super.dispose();
  }

  String _sidQuery() {
    final s = _activeInstituteId;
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
          .get('/admin/system-config/backups/overview${_sidQuery()}');
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      final sched = Map<String, dynamic>.from(data['schedule'] ?? {});
      if (!mounted) return;
      setState(() {
        _instituteInfo = Map<String, dynamic>.from(data['institute'] ?? {});
        _activeInstituteId = _instituteInfo['id']?.toString() ?? _activeInstituteId;
        _availableInstitutes = List<Map<String, dynamic>>.from(
            (data['available_institutes'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _archives = List<Map<String, dynamic>>.from(
            (data['archives'] as List? ?? [])
                .map((e) => Map<String, dynamic>.from(e as Map)));
        _summary = Map<String, dynamic>.from(data['summary'] ?? {});
        _liveStorageStats =
            Map<String, dynamic>.from(data['live_storage_stats'] ?? {});
        _storageDir = data['storage_dir']?.toString() ?? '';
        _cryptoAvailable = data['crypto_available'] != false;

        _scheduleMeta = sched;
        _schedEnabled = sched['is_enabled'] == true;
        _schedFrequency = sched['frequency']?.toString() ?? 'daily';
        _schedHourUtc = int.tryParse('${sched['run_hour_utc'] ?? 2}') ?? 2;
        _schedMinuteUtc = int.tryParse('${sched['run_minute_utc'] ?? 0}') ?? 0;
        _retentionCount = int.tryParse('${sched['retention_count'] ?? 10}') ?? 10;
        _retentionDays = int.tryParse('${sched['retention_days'] ?? 30}') ?? 30;
        _schedDest = sched['destination_mode']?.toString() ?? 'both';
        _schedEncrypt = sched['encrypt_backups'] == true;
        _schedAutoVerify = sched['auto_verify_checksum'] != false;
        final emails = List<String>.from(sched['notify_emails'] ?? []);
        _notifyEmailsCtrl.text = emails.join(', ');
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

  String _formatBytes(dynamic raw) {
    final b = double.tryParse('$raw') ?? 0;
    if (b < 1024) return '${b.toInt()} B';
    if (b < 1024 * 1024) return '${(b / 1024).toStringAsFixed(1)} KB';
    return '${(b / (1024 * 1024)).toStringAsFixed(2)} MB';
  }

  InputDecoration _fieldDeco(String label, {Color? fillColor}) {
    return InputDecoration(
      labelText: label,
      filled: fillColor != null,
      fillColor: fillColor,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
      isDense: true,
    );
  }

  Future<void> _createBackup({required bool alsoDownload}) async {
    setState(() => _creatingBackup = true);
    try {
      final sections = _scope == 'full'
          ? ['all']
          : (_scope == 'config' ? ['config'] : _selectedSections.toList());
      final res = await ApiService().post(
        '/admin/system-config/backups/create',
        {
          'institute_id': _activeInstituteId,
          'scope': _scope,
          'include_sections': sections,
          'content_mode': _contentMode,
          'include_all_storage': _includeAllStorage,
          'destination_mode': _destinationMode,
          'encrypt': _encryptManual,
          if (_encryptManual && _passphraseCtrl.text.trim().isNotEmpty)
            'passphrase': _passphraseCtrl.text.trim(),
          if (_notesCtrl.text.trim().isNotEmpty) 'notes': _notesCtrl.text.trim(),
        },
      );
      final rec = Map<String, dynamic>.from(res['data'] ?? {});
      if (alsoDownload && rec['id'] != null) {
        await _downloadArchive(rec);
      }
      final mf = Map<String, dynamic>.from(rec['manifest_json'] ?? {});
      final docCnt = mf['storage_total_files'] ?? 0;
      _showSnack(
        'Backup ${rec['backup_code']} created (${rec['total_rows']} DB rows, $docCnt files)',
      );
      _notesCtrl.clear();
      await _loadOverview();
      await widget.onRefreshAll?.call();
    } catch (e) {
      _showSnack('Backup creation failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _creatingBackup = false);
    }
  }

  Future<void> _downloadArchive(Map<String, dynamic> rec) async {
    try {
      final bytes = await ApiService().getBytes(
        '/admin/system-config/backups/${rec['id']}/download${_sidQuery()}',
      );
      final fname =
          rec['file_name']?.toString() ?? 'institute_backup.edubkp.json.gz';
      downloadBytes(
        bytes,
        fname,
        mimeType:
            fname.endsWith('.enc') ? 'application/octet-stream' : 'application/gzip',
      );
      _showSnack('Downloaded $fname (${_formatBytes(bytes.length)})');
    } catch (e) {
      _showSnack('Download failed: $e', isError: true);
    }
  }

  Future<void> _verifyArchive(Map<String, dynamic> rec) async {
    try {
      final res = await ApiService().post(
        '/admin/system-config/backups/${rec['id']}/verify${_sidQuery()}',
        {'institute_id': _activeInstituteId},
      );
      final data = Map<String, dynamic>.from(res['data'] ?? {});
      final ok = data['verified'] == true;
      _showSnack(
        ok
            ? 'SHA-256 Verified OK (${rec['backup_code']})'
            : 'Checksum verification FAILED!',
        isError: !ok,
      );
      await _loadOverview();
    } catch (e) {
      _showSnack('Verification error: $e', isError: true);
    }
  }

  Future<void> _deleteArchive(Map<String, dynamic> rec) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Backup Archive?'),
        content: Text(
          'Permanently delete ${rec['backup_code']} (${rec['file_name']}) from server vault?',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.red),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      await ApiService().delete(
        '/admin/system-config/backups/${rec['id']}${_sidQuery()}',
      );
      _showSnack('Backup archive deleted');
      await _loadOverview();
    } catch (e) {
      _showSnack('Delete failed: $e', isError: true);
    }
  }

  Future<void> _saveSchedule() async {
    setState(() => _savingSchedule = true);
    try {
      final emails = _notifyEmailsCtrl.text
          .split(',')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();
      await ApiService().put(
        '/admin/system-config/backups/schedule',
        {
          'institute_id': _activeInstituteId,
          'is_enabled': _schedEnabled,
          'frequency': _schedFrequency,
          'run_hour_utc': _schedHourUtc,
          'run_minute_utc': _schedMinuteUtc,
          'retention_count': _retentionCount,
          'retention_days': _retentionDays,
          'destination_mode': _schedDest,
          'encrypt_backups': _schedEncrypt,
          'backup_scope': 'full',
          'include_sections': ['all'],
          'auto_verify_checksum': _schedAutoVerify,
          'notify_emails': emails,
        },
      );
      final nextSettings = Map<String, dynamic>.from(widget.backupSettings);
      nextSettings['auto_backup_enabled'] = _schedEnabled;
      nextSettings['backup_frequency'] = _schedFrequency;
      nextSettings['retention_days'] = _retentionDays;
      widget.onSettingsChanged(nextSettings);

      _showSnack('Automated schedule & retention policy saved');
      await _loadOverview();
      await widget.onRefreshAll?.call();
    } catch (e) {
      _showSnack('Schedule save failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _savingSchedule = false);
    }
  }

  Future<void> _restoreStoredArchive(Map<String, dynamic> rec) async {
    String mode = 'replace_institute';
    String contentScope = 'auto';
    bool safetySnap = true;
    final passCtrl = TextEditingController();
    final mf = Map<String, dynamic>.from(rec['manifest_json'] ?? {});
    final fileCnt = mf['storage_total_files'] ?? 0;

    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
          title: Row(
            children: [
              const Icon(Icons.restore_page_rounded, color: Colors.orange),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Restore ${rec['backup_code']}',
                  style: GoogleFonts.poppins(
                      fontSize: 16, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          content: SizedBox(
            width: 480,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Archive contains ${rec['total_rows']} DB rows across ${rec['total_tables']} tables and $fileCnt storage documents strictly isolated to ${_instituteInfo['name'] ?? 'this institute'}.',
                  style: GoogleFonts.inter(fontSize: 13),
                ),
                const SizedBox(height: 14),
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: contentScope,
                  decoration: _fieldDeco('Restore Layer'),
                  items: const [
                    DropdownMenuItem(
                      value: 'auto',
                      child: Text('Complete Migration (Database + Storage Documents)'),
                    ),
                    DropdownMenuItem(
                      value: 'database_only',
                      child: Text('Database Tables Only (Keep Current Files)'),
                    ),
                    DropdownMenuItem(
                      value: 'documents_only',
                      child: Text('Documents & Storage Only (Keep Current DB)'),
                    ),
                  ],
                  onChanged: (v) => setDlg(() => contentScope = v ?? 'auto'),
                ),
                const SizedBox(height: 12),
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: mode,
                  decoration: _fieldDeco('Restore Strategy'),
                  items: const [
                    DropdownMenuItem(
                      value: 'replace_institute',
                      child: Text('Full Disaster Recovery (Replace Institute Data)'),
                    ),
                    DropdownMenuItem(
                      value: 'merge_upsert',
                      child: Text('Non-Destructive Merge (Upsert Records)'),
                    ),
                  ],
                  onChanged: (v) => setDlg(() => mode = v ?? 'replace_institute'),
                ),
                const SizedBox(height: 10),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  value: safetySnap,
                  activeColor: _primaryPurple,
                  title: const Text('Take auto safety DB snapshot before restore'),
                  onChanged: (v) => setDlg(() => safetySnap = v ?? true),
                ),
                if (rec['is_encrypted'] == true) ...[
                  const SizedBox(height: 8),
                  TextField(
                    controller: passCtrl,
                    obscureText: true,
                    decoration: _fieldDeco('Decryption Passphrase (if custom set)'),
                  ),
                ],
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Colors.orange.shade700,
                  foregroundColor: Colors.white),
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Execute Transactional Restore'),
            ),
          ],
        ),
      ),
    );
    if (ok != true) return;

    setState(() => _restoringFile = true);
    try {
      final res = await ApiService().post(
        '/admin/system-config/backups/restore',
        {
          'institute_id': _activeInstituteId,
          'backup_id': rec['id'],
          'restore_mode': mode,
          'restore_content_scope': contentScope,
          if (passCtrl.text.trim().isNotEmpty) 'passphrase': passCtrl.text.trim(),
          'create_safety_snapshot': safetySnap,
        },
      );
      final report = Map<String, dynamic>.from(res['data'] ?? {});
      setState(() => _lastRestoreReport = report);
      final st = Map<String, dynamic>.from(report['storage_restored'] ?? {});
      _showSnack(
        'Restore verified! ${report['total_rows_restored']} DB rows + ${(st['storage_objects_restored'] ?? 0) + (st['local_assets_restored'] ?? 0)} files restored cleanly.',
      );
      await _loadOverview();
      await widget.onRefreshAll?.call();
    } catch (e) {
      _showSnack('Restore failed (rolled back cleanly): $e', isError: true);
    } finally {
      if (mounted) setState(() => _restoringFile = false);
    }
  }

  Future<void> _pickAndInspectArchive() async {
    final result = await FilePicker.platform.pickFiles(
      withData: true,
      type: FileType.any,
    );
    if (result == null || result.files.isEmpty) return;
    final f = result.files.first;
    if (f.bytes == null) {
      _showSnack('Could not read file bytes from picker', isError: true);
      return;
    }
    setState(() {
      _pickedBytes = f.bytes;
      _pickedFileName = f.name;
      _inspectResult = null;
    });
    await _runPreflightInspect();
  }

  Future<void> _runPreflightInspect() async {
    if (_pickedBytes == null || _pickedFileName == null) return;
    setState(() => _inspectingFile = true);
    try {
      final res = await ApiService().multipartPostBytes(
        '/admin/system-config/backups/inspect',
        _pickedBytes!,
        _pickedFileName!,
        'file',
        fields: {
          if (_activeInstituteId != null) 'institute_id': _activeInstituteId!,
          if (_restorePassphraseCtrl.text.trim().isNotEmpty)
            'passphrase': _restorePassphraseCtrl.text.trim(),
        },
        extraHeaders: {
          if (_activeInstituteId != null) 'X-Institute-Id': _activeInstituteId!,
        },
        timeout: const Duration(minutes: 5),
      );
      setState(() {
        _inspectResult = Map<String, dynamic>.from(res['data'] ?? {});
      });
      if (_inspectResult?['requires_passphrase'] == true) {
        _showSnack('Archive is AES-256 encrypted — enter passphrase & re-inspect');
      } else {
        _showSnack('Archive verified: SHA-256 integrity confirmed');
      }
    } catch (e) {
      _showSnack('Inspection failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _inspectingFile = false);
    }
  }

  Future<void> _executeUploadRestore() async {
    if (_pickedBytes == null || _pickedFileName == null) return;
    setState(() => _restoringFile = true);
    try {
      final res = await ApiService().multipartPostBytes(
        '/admin/system-config/backups/restore-upload',
        _pickedBytes!,
        _pickedFileName!,
        'file',
        fields: {
          if (_activeInstituteId != null) 'institute_id': _activeInstituteId!,
          'restore_mode': _restoreMode,
          'restore_content_scope': _restoreContentScope,
          'create_safety_snapshot': _createSafetySnapshot.toString(),
          if (_restorePassphraseCtrl.text.trim().isNotEmpty)
            'passphrase': _restorePassphraseCtrl.text.trim(),
        },
        extraHeaders: {
          if (_activeInstituteId != null) 'X-Institute-Id': _activeInstituteId!,
        },
        timeout: const Duration(minutes: 5),
      );
      final report = Map<String, dynamic>.from(res['data'] ?? {});
      setState(() => _lastRestoreReport = report);
      final st = Map<String, dynamic>.from(report['storage_restored'] ?? {});
      _showSnack(
        'Disaster Recovery Complete: ${report['total_rows_restored']} DB rows & ${(st['storage_objects_restored'] ?? 0) + (st['local_assets_restored'] ?? 0)} files restored!',
      );
      await _loadOverview();
      await widget.onRefreshAll?.call();
    } catch (e) {
      _showSnack('Upload restore failed (rolled back): $e', isError: true);
    } finally {
      if (mounted) setState(() => _restoringFile = false);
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
            border: Border.all(color: Colors.red.shade300)),
        child: Column(
          children: [
            Text(_error!, style: const TextStyle(color: Colors.red)),
            const SizedBox(height: 12),
            ElevatedButton(onPressed: _loadOverview, child: const Text('Retry')),
          ],
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Strict Institute Isolation Context Banner
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: widget.isDark
                  ? [const Color(0xFF2E1065), const Color(0xFF1E1B4B)]
                  : [const Color(0xFFF5F3FF), const Color(0xFFEEF2FF)],
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: _primaryPurple.withValues(alpha: 0.35)),
          ),
          child: Wrap(
            spacing: 16,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            alignment: WrapAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: _primaryPurple,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.shield_rounded,
                        color: Colors.white, size: 22),
                  ),
                  const SizedBox(width: 14),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Institute-Isolated Disaster Recovery Vault',
                        style: GoogleFonts.poppins(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: textCol),
                      ),
                      Text(
                        'Tenant: ${_instituteInfo['name'] ?? 'Institute'} (${_instituteInfo['code'] ?? _activeInstituteId ?? ''}) • Portable .edubkp bundles all tables, catalogs, auth accounts & storage files',
                        style: GoogleFonts.inter(fontSize: 12, color: subCol),
                      ),
                    ],
                  ),
                ],
              ),
              if (_availableInstitutes.isNotEmpty)
                SizedBox(
                  width: 280,
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    value: _activeInstituteId,
                    decoration:
                        _fieldDeco('Backup Scope Institute', fillColor: cardBg),
                    items: _availableInstitutes
                        .map((s) => DropdownMenuItem(
                              value: s['id'].toString(),
                              child: Text(
                                  '${s['name']} (${s['code'] ?? ''})',
                                  overflow: TextOverflow.ellipsis),
                            ))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        setState(() => _activeInstituteId = v);
                        _loadOverview();
                      }
                    },
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 2. KPI Strip
        LayoutBuilder(
          builder: (ctx, c) {
            final cols = c.maxWidth >= 820 ? 4 : 2;
            final kpis = [
              (
                'Total Snapshots',
                '${_summary['total_archives'] ?? 0}',
                Icons.inventory_2_rounded,
                _primaryPurple
              ),
              (
                'SHA-256 Verified',
                '${_summary['verified_archives'] ?? 0}',
                Icons.verified_user_rounded,
                const Color(0xFF10B981)
              ),
              (
                'Storage Docs Live',
                '${_liveStorageStats['objects'] ?? 0} files (${_formatBytes(_liveStorageStats['bytes'] ?? 0)})',
                Icons.folder_copy_rounded,
                const Color(0xFF3B82F6)
              ),
              (
                'Auto-Backup',
                _schedEnabled ? _schedFrequency.toUpperCase() : 'PAUSED',
                Icons.schedule_rounded,
                _schedEnabled ? const Color(0xFF10B981) : Colors.amber.shade700
              ),
            ];
            return GridView.builder(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: kpis.length,
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                crossAxisSpacing: 12,
                mainAxisSpacing: 12,
                childAspectRatio: cols == 4 ? 2.6 : 2.2,
              ),
              itemBuilder: (_, i) {
                final it = kpis[i];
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
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color: it.$4.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(it.$3, color: it.$4, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(it.$2,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.poppins(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w700,
                                    color: textCol)),
                            Text(it.$1,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 11.5, color: subCol)),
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

        // 3. Instant Snapshot & Download + Automated Scheduler
        LayoutBuilder(
          builder: (ctx, c) {
            final twoCol = c.maxWidth >= 860;
            final createCard =
                _buildCreateBackupCard(cardBg, borderCol, textCol, subCol);
            final schedCard =
                _buildScheduleCard(cardBg, borderCol, textCol, subCol);
            if (twoCol) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: createCard),
                  const SizedBox(width: 16),
                  Expanded(child: schedCard),
                ],
              );
            }
            return Column(
              children: [
                createCard,
                const SizedBox(height: 16),
                schedCard,
              ],
            );
          },
        ),
        const SizedBox(height: 18),

        // 4. Backup Vault History
        _buildArchivesHistoryCard(cardBg, borderCol, textCol, subCol),
        const SizedBox(height: 18),

        // 5. Cross-Server / Crash Upload Restore Wizard
        _buildUploadRestoreCard(cardBg, borderCol, textCol, subCol),
      ],
    );
  }

  Widget _buildCreateBackupCard(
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
              const Icon(Icons.backup_rounded, color: _primaryPurple, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Instant Snapshot & Migration Export',
                    style: GoogleFonts.poppins(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: textCol)),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Choose Database, Documents/Storage, or Complete Server Migration bundle strictly isolated to this institute.',
            style: GoogleFonts.inter(fontSize: 12, color: subCol),
          ),
          const SizedBox(height: 14),
          AppSearchableDropdownFormField<String>.fromMenuItems(
            value: _contentMode,
            decoration: _fieldDeco('Backup Layer (Database vs Documents)'),
            items: const [
              DropdownMenuItem(
                  value: 'full_bundle',
                  child: Text('Complete Migration (Database + Documents & Storage)')),
              DropdownMenuItem(
                  value: 'database_only',
                  child: Text('Database Level Only (All Tables, Catalogs & Auth)')),
              DropdownMenuItem(
                  value: 'documents_only',
                  child: Text('Documents & Storage Only (Supabase Buckets & Files)')),
            ],
            onChanged: (v) =>
                setState(() => _contentMode = v ?? 'full_bundle'),
          ),
          const SizedBox(height: 12),
          if (_contentMode != 'documents_only') ...[
            AppSearchableDropdownFormField<String>.fromMenuItems(
              value: _scope,
              decoration: _fieldDeco('Database Scope'),
              items: const [
                DropdownMenuItem(
                    value: 'full',
                    child: Text('All Institute Tables + Reference Catalogs + Auth')),
                DropdownMenuItem(
                    value: 'config',
                    child: Text('Configuration & Policies Only')),
                DropdownMenuItem(
                    value: 'selective', child: Text('Custom Selected Modules')),
              ],
              onChanged: (v) => setState(() => _scope = v ?? 'full'),
            ),
            if (_scope == 'selective') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  'config',
                  'users',
                  'academics',
                  'finance',
                  'communication',
                  'operations'
                ]
                    .map((sec) => FilterChip(
                          label: Text(sec[0].toUpperCase() + sec.substring(1)),
                          selected: _selectedSections.contains(sec),
                          onSelected: (v) => setState(() {
                            if (v) {
                              _selectedSections.add(sec);
                            } else if (_selectedSections.length > 1) {
                              _selectedSections.remove(sec);
                            }
                          }),
                        ))
                    .toList(),
              ),
            ],
            const SizedBox(height: 12),
          ],
          if (_contentMode != 'database_only') ...[
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              value: _includeAllStorage,
              activeColor: _primaryPurple,
              title: Text(
                'Include all shared Supabase Storage & disk assets (recommended for server migration)',
                style: GoogleFonts.inter(fontSize: 12.5),
              ),
              onChanged: (v) =>
                  setState(() => _includeAllStorage = v ?? false),
            ),
          ],
          AppSearchableDropdownFormField<String>.fromMenuItems(
            value: _destinationMode,
            decoration: _fieldDeco('Storage Destination'),
            items: const [
              DropdownMenuItem(
                  value: 'both', child: Text('Server Disk + Cloud S3 Mirror')),
              DropdownMenuItem(
                  value: 'server', child: Text('Server Persistent Volume Only')),
              DropdownMenuItem(
                  value: 'local_download',
                  child: Text('Direct Local Computer Download')),
            ],
            onChanged: (v) => setState(() => _destinationMode = v ?? 'both'),
          ),
          const SizedBox(height: 10),
          if (_cryptoAvailable)
            AppGradientSwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _encryptManual,
              activeThumbColor: Colors.white,
              activeTrackColor: _primaryPurple,
              title: Text('Encrypt Archive (AES-256 Fernet)',
                  style: GoogleFonts.inter(
                      fontSize: 13, fontWeight: FontWeight.w600)),
              subtitle: Text('Creates portable encrypted .edubkp.enc archive',
                  style: GoogleFonts.inter(fontSize: 11.5, color: subCol)),
              onChanged: (v) => setState(() => _encryptManual = v),
            ),
          if (_encryptManual) ...[
            const SizedBox(height: 6),
            TextField(
              controller: _passphraseCtrl,
              obscureText: true,
              decoration: _fieldDeco('Custom Encryption Passphrase (optional)'),
            ),
          ],
          const SizedBox(height: 10),
          TextField(
            controller: _notesCtrl,
            decoration: _fieldDeco('Snapshot Note (Optional)'),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primaryPurple,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _creatingBackup
                    ? null
                    : () => _createBackup(alsoDownload: true),
                icon: _creatingBackup
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.download_for_offline_rounded, size: 18),
                label: const Text('Create & Download (.edubkp)'),
              ),
              OutlinedButton.icon(
                style: OutlinedButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _creatingBackup
                    ? null
                    : () => _createBackup(alsoDownload: false),
                icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                label: const Text('Save Snapshot Only'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildScheduleCard(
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
              const Icon(Icons.auto_mode_rounded,
                  color: Color(0xFF10B981), size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text('Automated Schedule & Retention',
                    style: GoogleFonts.poppins(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w600,
                        color: textCol)),
              ),
              AppGradientSwitch(
                value: _schedEnabled,
                activeThumbColor: Colors.white,
                activeTrackColor: _primaryPurple,
                onChanged: (v) => setState(() => _schedEnabled = v),
              ),
            ],
          ),
          Text(
            'Vault path: $_storageDir',
            style: GoogleFonts.jetBrainsMono(fontSize: 11, color: subCol),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<String>.fromMenuItems(
                  value: _schedFrequency,
                  decoration: _fieldDeco('Frequency'),
                  items: const [
                    DropdownMenuItem(value: 'hourly', child: Text('Hourly')),
                    DropdownMenuItem(value: 'daily', child: Text('Daily')),
                    DropdownMenuItem(value: 'weekly', child: Text('Weekly')),
                    DropdownMenuItem(value: 'monthly', child: Text('Monthly')),
                  ],
                  onChanged: (v) =>
                      setState(() => _schedFrequency = v ?? 'daily'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<int>.fromMenuItems(
                  value: _schedHourUtc,
                  decoration: _fieldDeco('Run Hour (UTC)'),
                  items: List.generate(
                    24,
                    (h) => DropdownMenuItem(
                        value: h,
                        child: Text('${h.toString().padLeft(2, '0')}:00 UTC')),
                  ),
                  onChanged: (v) => setState(() => _schedHourUtc = v ?? 2),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdownFormField<int>.fromMenuItems(
                  value: _retentionCount,
                  decoration: _fieldDeco('Keep Latest Count'),
                  items: [5, 10, 15, 30, 60]
                      .map((n) => DropdownMenuItem(
                          value: n, child: Text('$n archives')))
                      .toList(),
                  onChanged: (v) => setState(() => _retentionCount = v ?? 10),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: AppSearchableDropdownFormField<int>.fromMenuItems(
                  value: _retentionDays,
                  decoration: _fieldDeco('Retention Days'),
                  items: [7, 14, 30, 90, 180, 365]
                      .map((d) =>
                          DropdownMenuItem(value: d, child: Text('$d days')))
                      .toList(),
                  onChanged: (v) => setState(() => _retentionDays = v ?? 30),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _schedEncrypt,
            activeColor: _primaryPurple,
            title: Text('Encrypt Scheduled Snapshots (Server Vault Key)',
                style: GoogleFonts.inter(fontSize: 13)),
            onChanged: (v) => setState(() => _schedEncrypt = v ?? false),
          ),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _schedAutoVerify,
            activeColor: _primaryPurple,
            title: Text('Auto-verify SHA-256 checksum after write',
                style: GoogleFonts.inter(fontSize: 13)),
            onChanged: (v) => setState(() => _schedAutoVerify = v ?? true),
          ),
          TextField(
            controller: _notifyEmailsCtrl,
            decoration: _fieldDeco('Alert Emails (comma separated)'),
          ),
          if (_scheduleMeta['last_run_at'] != null) ...[
            const SizedBox(height: 8),
            Text(
              'Last run: ${DateFormatter.formatDateTime(_scheduleMeta['last_run_at'])} • Status: ${_scheduleMeta['last_status']}',
              style: GoogleFonts.inter(fontSize: 11.5, color: subCol),
            ),
          ],
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF10B981),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
              ),
              onPressed: _savingSchedule ? null : _saveSchedule,
              icon: _savingSchedule
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white))
                  : const Icon(Icons.save_rounded, size: 18),
              label: const Text('Save Automated Schedule & Policy'),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildArchivesHistoryCard(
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
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Backup Vault History (${_archives.length})',
                        style: GoogleFonts.poppins(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w600,
                            color: textCol)),
                    Text(
                        'Every snapshot includes manifest SHA-256, schema metadata, DB rows & storage documents.',
                        style: GoogleFonts.inter(fontSize: 12, color: subCol)),
                  ],
                ),
              ),
              IconButton(
                  tooltip: 'Refresh Vault',
                  onPressed: _loadOverview,
                  icon: const Icon(Icons.refresh_rounded)),
            ],
          ),
          const SizedBox(height: 12),
          if (_archives.isEmpty)
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: widget.isDark
                    ? const Color(0xFF111827)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                'No snapshots recorded yet. Click "Create & Download (.edubkp)" above to generate your first portable backup.',
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(fontSize: 13, color: subCol),
              ),
            )
          else
            ..._archives.map((a) {
              final verified =
                  a['verified_at'] != null || a['status'] == 'verified';
              final encrypted = a['is_encrypted'] == true;
              final mf = Map<String, dynamic>.from(a['manifest_json'] ?? {});
              final docCnt = mf['storage_total_files'] ?? 0;
              final scannedTbls =
                  mf['total_tables_scanned'] ?? a['total_tables'] ?? 0;
              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: widget.isDark
                      ? const Color(0xFF111827)
                      : const Color(0xFFFAFAFC),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: borderCol),
                ),
                child: Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              a['backup_code']?.toString() ?? '',
                              style: GoogleFonts.poppins(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: textCol),
                            ),
                            const SizedBox(width: 8),
                            _badge(
                              (a['scope'] ?? a['backup_type'] ?? 'FULL')
                                  .toString()
                                  .toUpperCase(),
                              _primaryPurple,
                            ),
                            if (encrypted) ...[
                              const SizedBox(width: 6),
                              _badge('AES-256', Colors.indigo),
                            ],
                            if (verified) ...[
                              const SizedBox(width: 6),
                              _badge('SHA-256 OK', const Color(0xFF10B981)),
                            ],
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${a['total_rows'] ?? 0} DB rows • ${a['total_tables'] ?? 0}/$scannedTbls tables • $docCnt files • ${_formatBytes(a['size_bytes'])} • ${DateFormatter.formatDateTime(a['created_at'], withSeconds: true)}',
                          style:
                              GoogleFonts.inter(fontSize: 12, color: subCol),
                        ),
                        if (a['notes'] != null &&
                            a['notes'].toString().isNotEmpty)
                          Text(a['notes'].toString(),
                              style: GoogleFonts.inter(
                                  fontSize: 11.5, color: subCol)),
                      ],
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: () => _downloadArchive(a),
                          icon: const Icon(Icons.download_rounded, size: 15),
                          label: const Text('Download',
                              style: TextStyle(fontSize: 12)),
                        ),
                        OutlinedButton.icon(
                          onPressed: () => _verifyArchive(a),
                          icon: const Icon(Icons.verified_outlined, size: 15),
                          label: const Text('Verify',
                              style: TextStyle(fontSize: 12)),
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange.shade700,
                            foregroundColor: Colors.white,
                          ),
                          onPressed: _restoringFile
                              ? null
                              : () => _restoreStoredArchive(a),
                          icon: const Icon(Icons.restore_rounded, size: 15),
                          label: const Text('Restore',
                              style: TextStyle(fontSize: 12)),
                        ),
                        IconButton(
                          tooltip: 'Delete Snapshot',
                          onPressed: () => _deleteArchive(a),
                          icon: const Icon(Icons.delete_outline,
                              color: Colors.red, size: 18),
                        ),
                      ],
                    ),
                  ],
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildUploadRestoreCard(
      Color cardBg, Color borderCol, Color textCol, Color subCol) {
    final manifest =
        Map<String, dynamic>.from(_inspectResult?['manifest'] ?? {});
    final storageSummary =
        Map<String, dynamic>.from(_inspectResult?['storage_summary'] ?? {});
    final breakdown = List<Map<String, dynamic>>.from(
        (_inspectResult?['table_breakdown'] as List? ?? [])
            .map((e) => Map<String, dynamic>.from(e as Map)));

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.orange.withValues(alpha: 0.45)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.cloud_sync_rounded,
                  color: Colors.orange, size: 22),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Cross-Server / Post-Crash Upload & Restore Wizard',
                  style: GoogleFonts.poppins(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      color: textCol),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            'Upload any downloaded .edubkp.json.gz or .edubkp.enc backup archive from your computer to recover after server crashes or migrate DB + Storage onto a fresh deployment.',
            style: GoogleFonts.inter(fontSize: 12, color: subCol),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: _primaryPurple,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
                onPressed: _inspectingFile ? null : _pickAndInspectArchive,
                icon: _inspectingFile
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Icon(Icons.upload_file_rounded, size: 18),
                label: Text(_pickedFileName == null
                    ? 'Select .edubkp Archive File'
                    : 'Selected: $_pickedFileName'),
              ),
              SizedBox(
                width: 240,
                child: TextField(
                  controller: _restorePassphraseCtrl,
                  obscureText: true,
                  decoration: _fieldDeco('Passphrase (if encrypted)'),
                ),
              ),
              if (_pickedBytes != null)
                OutlinedButton(
                  onPressed: _inspectingFile ? null : _runPreflightInspect,
                  child: const Text('Re-Inspect File'),
                ),
            ],
          ),
          if (_inspectResult != null) ...[
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: widget.isDark
                    ? const Color(0xFF111827)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: _inspectResult?['checksum_valid'] == true
                      ? const Color(0xFF10B981)
                      : Colors.amber,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    children: [
                      _badge(
                        _inspectResult?['checksum_valid'] == true
                            ? 'SHA-256 CHECKSUM VALID'
                            : (_inspectResult?['requires_passphrase'] == true
                                ? 'ENCRYPTED — PASSPHRASE NEEDED'
                                : 'CHECKSUM MISMATCH'),
                        _inspectResult?['checksum_valid'] == true
                            ? const Color(0xFF10B981)
                            : Colors.red,
                      ),
                      if (manifest['institute_name'] != null)
                        _badge('Source: ${manifest['institute_name']}',
                            _primaryPurple),
                      _badge('${manifest['total_rows'] ?? 0} DB Rows',
                          Colors.blue),
                      _badge(
                          '${manifest['non_empty_tables'] ?? 0}/${manifest['total_tables_scanned'] ?? 0} Tables',
                          Colors.teal),
                      _badge(
                          '${storageSummary['total_files'] ?? 0} Storage Files (${_formatBytes(storageSummary['total_bytes'] ?? 0)})',
                          Colors.indigo),
                    ],
                  ),
                  if (breakdown.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text(
                      'Tables in Archive (Archive vs Live DB):',
                      style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: textCol),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: breakdown.take(14).map((b) {
                        return Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${b['table'].toString().replaceFirst('public.', '')}: ${b['archive_rows']} (live: ${b['current_live_rows'] ?? '-'})',
                            style: GoogleFonts.inter(fontSize: 11),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                  if (_inspectResult?['requires_passphrase'] != true) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 14,
                      runSpacing: 12,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 310,
                          child: AppSearchableDropdownFormField<String>
                              .fromMenuItems(
                            value: _restoreMode,
                            decoration: _fieldDeco('Transactional Restore Strategy'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'replace_institute',
                                  child: Text('Full Replace Institute Data')),
                              DropdownMenuItem(
                                  value: 'merge_upsert',
                                  child: Text('Merge / Upsert Only')),
                            ],
                            onChanged: (v) => setState(
                                () => _restoreMode = v ?? 'replace_institute'),
                          ),
                        ),
                        SizedBox(
                          width: 310,
                          child: AppSearchableDropdownFormField<String>
                              .fromMenuItems(
                            value: _restoreContentScope,
                            decoration: _fieldDeco('Restore Layer'),
                            items: const [
                              DropdownMenuItem(
                                  value: 'auto',
                                  child: Text('Everything in Archive (DB + Docs)')),
                              DropdownMenuItem(
                                  value: 'database_only',
                                  child: Text('Database Tables Only')),
                              DropdownMenuItem(
                                  value: 'documents_only',
                                  child: Text('Documents & Storage Files Only')),
                            ],
                            onChanged: (v) => setState(
                                () => _restoreContentScope = v ?? 'auto'),
                          ),
                        ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Checkbox(
                              value: _createSafetySnapshot,
                              activeColor: _primaryPurple,
                              onChanged: (v) => setState(
                                  () => _createSafetySnapshot = v ?? true),
                            ),
                            Text('Pre-Restore Safety Backup',
                                style: GoogleFonts.inter(fontSize: 12.5)),
                          ],
                        ),
                        ElevatedButton.icon(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: Colors.orange.shade700,
                            foregroundColor: Colors.white,
                            padding: const EdgeInsets.symmetric(
                                horizontal: 18, vertical: 12),
                          ),
                          onPressed:
                              _restoringFile ? null : _executeUploadRestore,
                          icon: _restoringFile
                              ? const SizedBox(
                                  width: 15,
                                  height: 15,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.white))
                              : const Icon(Icons.restore_rounded, size: 18),
                          label: const Text('Restore Institute Atomically'),
                        ),
                      ],
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (_lastRestoreReport != null) ...[
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: const Color(0xFF10B981).withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: const Color(0xFF10B981)),
              ),
              child: Builder(
                builder: (_) {
                  final st = Map<String, dynamic>.from(
                      _lastRestoreReport!['storage_restored'] ?? {});
                  final fCnt = (st['storage_objects_restored'] ?? 0) +
                      (st['local_assets_restored'] ?? 0);
                  return Text(
                    'Last Restore Completed: ${_lastRestoreReport!['total_rows_restored']} DB rows across ${_lastRestoreReport!['tables_restored']} tables + $fCnt storage files (${_lastRestoreReport!['restore_mode']}) • Safety snapshot: ${_lastRestoreReport!['safety_snapshot_code'] ?? 'Skipped'}',
                    style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: const Color(0xFF065F46)),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _badge(String text, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        text,
        style: GoogleFonts.inter(
            fontSize: 10.5, fontWeight: FontWeight.w700, color: color),
      ),
    );
  }
}
