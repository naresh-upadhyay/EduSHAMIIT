import 'dart:convert';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/auth_provider.dart';
import '../providers/role_provider.dart';
import '../services/api_service.dart';
import '../theme/responsive_dialog_padding.dart';
import '../utils/download_helper.dart';

class BulkTransferEntityConfig {
  final String key;
  final String label;
  final String templateEndpoint;
  final String uploadEndpoint;
  final String? jsonImportEndpoint;
  final String? exportEndpoint;
  final String templateBaseFileName;
  final String exportBaseFileName;
  final Map<String, String> extraFormFields;
  final Map<String, dynamic> extraExportQuery;
  final String? sampleCsvText;

  const BulkTransferEntityConfig({
    required this.key,
    required this.label,
    required this.templateEndpoint,
    required this.uploadEndpoint,
    this.jsonImportEndpoint,
    this.exportEndpoint,
    required this.templateBaseFileName,
    required this.exportBaseFileName,
    this.extraFormFields = const {},
    this.extraExportQuery = const {},
    this.sampleCsvText,
  });
}

class BulkDataTransferDialog extends ConsumerStatefulWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accentColor;
  final List<BulkTransferEntityConfig> entities;
  final String? initialEntityKey;
  final String? overrideInstituteId;
  final String? overrideInstituteName;
  final VoidCallback? onImportSuccess;

  const BulkDataTransferDialog({
    super.key,
    required this.title,
    required this.subtitle,
    this.icon = Icons.swap_vert_circle_rounded,
    this.accentColor = const Color(0xFF4F46E5),
    required this.entities,
    this.initialEntityKey,
    this.overrideInstituteId,
    this.overrideInstituteName,
    this.onImportSuccess,
  });

  @override
  ConsumerState<BulkDataTransferDialog> createState() =>
      _BulkDataTransferDialogState();
}

class _BulkDataTransferDialogState
    extends ConsumerState<BulkDataTransferDialog> {
  late BulkTransferEntityConfig _activeEntity;
  int _inputMode = 0; // 0 = Upload File (.csv/.xlsx), 1 = Paste / Edit CSV
  Uint8List? _selectedFileBytes;
  String? _selectedFileName;
  final TextEditingController _pasteCtrl = TextEditingController();

  bool _isBusy = false;
  String? _errorMessage;
  Map<String, dynamic>? _previewResult;
  Map<String, dynamic>? _commitResult;

  @override
  void initState() {
    super.initState();
    _activeEntity = widget.entities.firstWhere(
      (e) => e.key == widget.initialEntityKey,
      orElse: () => widget.entities.first,
    );
    _pasteCtrl.text = _activeEntity.sampleCsvText ?? '';
  }

  @override
  void dispose() {
    _pasteCtrl.dispose();
    super.dispose();
  }

  Map<String, String>? get _instituteHeaders {
    final sid = widget.overrideInstituteId;
    if (sid != null && sid.trim().isNotEmpty) {
      return {'X-Institute-Id': sid.trim()};
    }
    return null;
  }

  String _resolvedInstituteName(AuthState auth) {
    if (widget.overrideInstituteName != null &&
        widget.overrideInstituteName!.trim().isNotEmpty) {
      return widget.overrideInstituteName!.trim();
    }
    final sName = auth.userData?['institute_name']?.toString().trim();
    if (sName != null && sName.isNotEmpty) return sName;
    final sId = auth.userData?['institute_id']?.toString().trim();
    if (sId != null && sId.isNotEmpty) return 'Institute ($sId)';
    return 'Logged-in User Institute';
  }

  Future<void> _downloadTemplate(String format) async {
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final bytes = await ApiService().getBytes(
        _activeEntity.templateEndpoint,
        query: {'format': format, ..._activeEntity.extraFormFields},
        extraHeaders: _instituteHeaders,
      );
      final filename = '${_activeEntity.templateBaseFileName}.$format';
      await getDownloadHelper().downloadBytes(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Template $filename downloaded'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Template download failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _exportData(String format) async {
    final ep = _activeEntity.exportEndpoint;
    if (ep == null) return;
    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });
    try {
      final bytes = await ApiService().getBytes(
        ep,
        query: {'format': format, ..._activeEntity.extraExportQuery},
        extraHeaders: _instituteHeaders,
      );
      final filename = '${_activeEntity.exportBaseFileName}.$format';
      await getDownloadHelper().downloadBytes(bytes, filename);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Exported $filename successfully'),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = 'Export failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _pickFile() async {
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['csv', 'xlsx'],
        withData: true,
      );
      if (res != null && res.files.isNotEmpty) {
        final f = res.files.first;
        if (f.bytes == null || f.bytes!.isEmpty) {
          setState(() => _errorMessage = 'Selected file is empty or unreadable.');
          return;
        }
        setState(() {
          _selectedFileBytes = f.bytes;
          _selectedFileName = f.name;
          _errorMessage = null;
          _previewResult = null;
          _commitResult = null;
        });
      }
    } catch (e) {
      setState(() => _errorMessage = 'Could not pick file: $e');
    }
  }

  Future<void> _runUpload({required String mode}) async {
    List<int>? fileBytes;
    String fileName;

    if (_inputMode == 0) {
      if (_selectedFileBytes == null || _selectedFileName == null) {
        setState(() => _errorMessage = 'Please select a .csv or .xlsx file first.');
        return;
      }
      fileBytes = _selectedFileBytes!;
      fileName = _selectedFileName!;
    } else {
      final txt = _pasteCtrl.text.trim();
      if (txt.isEmpty) {
        setState(() => _errorMessage = 'Please paste or edit CSV rows first.');
        return;
      }
      fileBytes = utf8.encode(txt);
      fileName = '${_activeEntity.key}_pasted.csv';
    }

    setState(() {
      _isBusy = true;
      _errorMessage = null;
    });

    try {
      final fields = <String, String>{
        'mode': mode,
        ..._activeEntity.extraFormFields,
      };
      if (widget.overrideInstituteId != null &&
          widget.overrideInstituteId!.isNotEmpty) {
        fields['institute_id'] = widget.overrideInstituteId!;
      }

      final res = await ApiService().multipartPostBytes(
        _activeEntity.uploadEndpoint,
        fileBytes,
        fileName,
        'file',
        fields: fields,
        extraHeaders: _instituteHeaders,
        timeout: const Duration(seconds: 90),
      );

      if (!mounted) return;
      if (mode == 'PREVIEW') {
        setState(() {
          _previewResult = res;
          _commitResult = null;
        });
      } else {
        setState(() {
          _commitResult = res;
        });
        widget.onImportSuccess?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = '$mode failed: $e');
      }
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _downloadErrorReport(List<dynamic> errors) async {
    final buf = StringBuffer('Row,Identifier,Error\n');
    for (final e in errors) {
      final row = e['row'] ?? e['row_number'] ?? '';
      final ident = (e['identifier'] ?? e['email'] ?? '').toString().replaceAll('"', '""');
      final err = (e['error'] ?? e['reason'] ?? '').toString().replaceAll('"', '""');
      buf.writeln('"$row","$ident","$err"');
    }
    await getDownloadHelper().downloadBytes(
      utf8.encode(buf.toString()),
      '${_activeEntity.key}_import_errors.csv',
    );
  }

  @override
  Widget build(BuildContext context) {
    final isBulkAdmin = ref.watch(isBulkAdminProvider);
    if (!isBulkAdmin) {
      return AlertDialog(
        title: const Row(
          children: [
            Icon(Icons.lock_outline_rounded, color: Color(0xFFEF4444)),
            SizedBox(width: 8),
            Text('Admin Access Required'),
          ],
        ),
        content: const Text(
          'Only Institute Admin or Super Admin accounts are permitted to perform Bulk Uploads.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Close'),
          ),
        ],
      );
    }

    final authState = ref.watch(authProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final instituteName = _resolvedInstituteName(authState);
    final cardBg = isDark ? const Color(0xFF131B2E) : Colors.white;
    final border = isDark ? const Color(0xFF26334D) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final activeResult = _commitResult ?? _previewResult;
    final summary = activeResult?['summary'] as Map<String, dynamic>? ?? {};
    final errors = (activeResult?['errors'] as List?) ?? [];
    final previewRows = (activeResult?['preview'] as List?) ?? [];
    final validCount = (summary['valid_count'] ?? activeResult?['imported'] ?? 0) as num;

    return Dialog(
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      insetPadding: const ResponsiveInsetPadding(maxWidth: 780),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 760,
          maxHeight: (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  24)
              .clamp(260.0, 720.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Header
            Container(
              padding: const EdgeInsets.fromLTRB(20, 16, 12, 14),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: border)),
              ),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(9),
                    decoration: BoxDecoration(
                      color: widget.accentColor.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(widget.icon, color: widget.accentColor, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          widget.subtitle,
                          style: TextStyle(fontSize: 12, color: textMuted),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
            ),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // Institute Tagging Banner
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: isDark ? 0.14 : 0.08),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: const Color(0xFF10B981).withValues(alpha: 0.35),
                        ),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.verified_user_rounded, color: Color(0xFF10B981), size: 18),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Auto-Tagged Institute: $instituteName — All uploaded records will be tagged to this institute.',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w600,
                                color: isDark ? const Color(0xFF6EE7B7) : const Color(0xFF065F46),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),

                    // Entity Selector (if multiple datasets exist in this module)
                    if (widget.entities.length > 1) ...[
                      Text(
                        'Select Dataset Type',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: textPrimary),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: widget.entities.map((e) {
                          final sel = e.key == _activeEntity.key;
                          return ChoiceChip(
                            label: Text(e.label, style: const TextStyle(fontSize: 12)),
                            selected: sel,
                            selectedColor: widget.accentColor,
                            labelStyle: TextStyle(
                              color: sel ? Colors.white : textPrimary,
                              fontWeight: FontWeight.w600,
                            ),
                            onSelected: (_) {
                              setState(() {
                                _activeEntity = e;
                                _selectedFileBytes = null;
                                _selectedFileName = null;
                                _previewResult = null;
                                _commitResult = null;
                                _errorMessage = null;
                                _pasteCtrl.text = e.sampleCsvText ?? '';
                              });
                            },
                          );
                        }).toList(),
                      ),
                      const SizedBox(height: 16),
                    ],

                    // Step 1: Download Template & Export
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '1. Download Editable Template or Export Existing Data',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textPrimary),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'Download a template, edit it in Excel or Google Sheets, and upload it below.',
                            style: TextStyle(fontSize: 11.5, color: textMuted),
                          ),
                          const SizedBox(height: 10),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : () => _downloadTemplate('xlsx'),
                                icon: const Icon(Icons.table_chart_outlined, size: 16),
                                label: const Text('Template (.xlsx)', style: TextStyle(fontSize: 12)),
                              ),
                              OutlinedButton.icon(
                                onPressed: _isBusy ? null : () => _downloadTemplate('csv'),
                                icon: const Icon(Icons.description_outlined, size: 16),
                                label: const Text('Template (.csv)', style: TextStyle(fontSize: 12)),
                              ),
                              if (_activeEntity.exportEndpoint != null) ...[
                                OutlinedButton.icon(
                                  onPressed: _isBusy ? null : () => _exportData('xlsx'),
                                  icon: const Icon(Icons.download_rounded, size: 16, color: Color(0xFF10B981)),
                                  label: const Text('Export Data (.xlsx)', style: TextStyle(fontSize: 12, color: Color(0xFF10B981))),
                                ),
                                OutlinedButton.icon(
                                  onPressed: _isBusy ? null : () => _exportData('csv'),
                                  icon: const Icon(Icons.file_download_outlined, size: 16, color: Color(0xFF10B981)),
                                  label: const Text('Export Data (.csv)', style: TextStyle(fontSize: 12, color: Color(0xFF10B981))),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Step 2: Upload File or Paste CSV
                    Container(
                      padding: const EdgeInsets.all(14),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: border),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                '2. Upload Filled File or Paste & Edit CSV',
                                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textPrimary),
                              ),
                              SegmentedButton<int>(
                                segments: const [
                                  ButtonSegment(value: 0, label: Text('File (.xlsx/.csv)', style: TextStyle(fontSize: 11))),
                                  ButtonSegment(value: 1, label: Text('Edit CSV Text', style: TextStyle(fontSize: 11))),
                                ],
                                selected: {_inputMode},
                                onSelectionChanged: (s) {
                                  setState(() {
                                    _inputMode = s.first;
                                    _errorMessage = null;
                                    _previewResult = null;
                                    _commitResult = null;
                                  });
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          if (_inputMode == 0)
                            Row(
                              children: [
                                ElevatedButton.icon(
                                  onPressed: _isBusy ? null : _pickFile,
                                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                                  label: const Text('Choose .csv or .xlsx', style: TextStyle(fontSize: 12)),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: widget.accentColor,
                                    foregroundColor: Colors.white,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Text(
                                    _selectedFileName ?? 'No file chosen',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: _selectedFileName != null ? FontWeight.w600 : FontWeight.normal,
                                      color: _selectedFileName != null ? const Color(0xFF10B981) : textMuted,
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            )
                          else
                            TextField(
                              controller: _pasteCtrl,
                              maxLines: 6,
                              style: TextStyle(fontFamily: 'monospace', fontSize: 12, color: textPrimary),
                              decoration: InputDecoration(
                                hintText: 'Paste CSV header and rows here...',
                                filled: true,
                                fillColor: cardBg,
                                border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
                              ),
                            ),
                        ],
                      ),
                    ),

                    if (_errorMessage != null) ...[
                      const SizedBox(height: 12),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
                        ),
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12, fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],

                    if (activeResult != null) ...[
                      const SizedBox(height: 16),
                      Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(
                                  _commitResult != null ? Icons.task_alt_rounded : Icons.fact_check_outlined,
                                  color: _commitResult != null ? const Color(0xFF10B981) : widget.accentColor,
                                  size: 18,
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  _commitResult != null
                                      ? 'Import Completed (${activeResult['institute_name'] ?? instituteName})'
                                      : 'Validation Preview (${activeResult['institute_name'] ?? instituteName})',
                                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: textPrimary),
                                ),
                              ],
                            ),
                            const SizedBox(height: 10),
                            Wrap(
                              spacing: 10,
                              runSpacing: 8,
                              children: [
                                _statPill('Total Rows', '${summary['total_rows'] ?? summary['total_processed'] ?? 0}', const Color(0xFF6366F1)),
                                _statPill(
                                  _commitResult != null ? 'Imported' : 'Valid Ready',
                                  '${_commitResult != null ? (summary['imported_count'] ?? activeResult['imported'] ?? 0) : validCount}',
                                  const Color(0xFF10B981),
                                ),
                                _statPill('Errors / Skipped', '${errors.length}', const Color(0xFFEF4444)),
                              ],
                            ),
                            if (previewRows.isNotEmpty && _commitResult == null) ...[
                              const SizedBox(height: 10),
                              Text('Valid Preview (first ${previewRows.length > 5 ? 5 : previewRows.length}):', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: textMuted)),
                              const SizedBox(height: 6),
                              ...previewRows.take(5).map((r) => Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  '• ${r is Map ? r.entries.where((kv) => kv.key != "row" && kv.value != null && kv.value.toString().isNotEmpty).take(4).map((kv) => "${kv.key}: ${kv.value}").join(" | ") : r}',
                                  style: TextStyle(fontSize: 11.5, color: textPrimary),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              )),
                            ],
                            if (errors.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  const Text('Row Validation Errors:', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFFEF4444))),
                                  TextButton.icon(
                                    onPressed: () => _downloadErrorReport(errors),
                                    icon: const Icon(Icons.download, size: 14),
                                    label: const Text('Download Errors CSV', style: TextStyle(fontSize: 11)),
                                  ),
                                ],
                              ),
                              ...errors.take(8).map((e) => Padding(
                                padding: const EdgeInsets.only(bottom: 3),
                                child: Text(
                                  'Row ${e['row'] ?? e['row_number'] ?? '-'}: [${e['identifier'] ?? e['email'] ?? ''}] ${e['error'] ?? e['reason'] ?? ''}',
                                  style: const TextStyle(fontSize: 11.5, color: Color(0xFFEF4444)),
                                ),
                              )),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: border))),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(_commitResult != null ? 'Done' : 'Cancel'),
                  ),
                  const SizedBox(width: 10),
                  if (_commitResult == null) ...[
                    OutlinedButton.icon(
                      onPressed: _isBusy ? null : () => _runUpload(mode: 'PREVIEW'),
                      icon: _isBusy
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2))
                          : const Icon(Icons.fact_check_outlined, size: 16),
                      label: const Text('Validate & Preview'),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: (_isBusy || (_previewResult != null && validCount == 0))
                          ? null
                          : () => _runUpload(mode: 'COMMIT'),
                      icon: const Icon(Icons.cloud_upload_rounded, size: 16),
                      label: const Text('Confirm & Upload'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF10B981),
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _statPill(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: color.withValues(alpha: 0.3)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label: ', style: TextStyle(fontSize: 11.5, color: color, fontWeight: FontWeight.w600)),
          Text(value, style: TextStyle(fontSize: 12.5, color: color, fontWeight: FontWeight.w800)),
        ],
      ),
    );
  }
}
