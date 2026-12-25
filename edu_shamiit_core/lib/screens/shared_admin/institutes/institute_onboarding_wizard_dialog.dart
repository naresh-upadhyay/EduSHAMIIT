import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:google_fonts/google_fonts.dart';

class InstituteOnboardingWizardDialog extends ConsumerStatefulWidget {
  final List<dynamic> plans;
  final List<dynamic> existingInstitutes;
  final VoidCallback onCompleted;

  const InstituteOnboardingWizardDialog({
    super.key,
    required this.plans,
    required this.existingInstitutes,
    required this.onCompleted,
  });

  @override
  ConsumerState<InstituteOnboardingWizardDialog> createState() =>
      _InstituteOnboardingWizardDialogState();
}

class _InstituteOnboardingWizardDialogState
    extends ConsumerState<InstituteOnboardingWizardDialog> {
  int _step = 0; // 0: Create/Select Institute, 1: Bulk Data Onboarding, 2: Summary
  final _formKey = GlobalKey<FormState>();

  final _nameCtrl = TextEditingController();
  final _boardCtrl = TextEditingController(text: 'CBSE');
  final _addressCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _adminNameCtrl = TextEditingController();
  final _adminEmailCtrl = TextEditingController();
  final _adminPassCtrl = TextEditingController(text: 'Welcome@123');
  final _adminPhoneCtrl = TextEditingController();

  String _instituteType = 'SCHOOL';
  List<SystemLookupOption> _instituteTypeOptions = const [
    SystemLookupOption(code: 'SCHOOL', label: 'School'),
    SystemLookupOption(code: 'INSTITUTE', label: 'Institute'),
    SystemLookupOption(code: 'COLLEGE', label: 'College'),
    SystemLookupOption(code: 'UNIVERSITY', label: 'University'),
  ];
  String _selectedTier = 'premium';
  bool _enableMailServer = false;

  String? _targetInstituteId;
  String? _targetInstituteName;
  String? _existingChoiceId;

  bool _isBusy = false;
  String? _errorMsg;
  List<int>? _workbookBytes;
  String? _workbookName;
  Map<String, dynamic>? _workbookResult;

  @override
  void initState() {
    super.initState();
    if (widget.plans.isNotEmpty) {
      _selectedTier = (widget.plans.first['code'] ?? 'premium').toString();
    }
    final authUser = ref.read(authProvider).userData;
    _existingChoiceId = authUser?['institute_id']?.toString();
    _loadInstituteTypes();
  }

  Future<void> _loadInstituteTypes() async {
    final opts = await SystemLookupService.instance.getOptions(
      'INSTITUTE_TYPE',
      fallback: _instituteTypeOptions,
      platformMode: true,
    );
    if (!mounted || opts.isEmpty) return;
    setState(() {
      _instituteTypeOptions = opts;
      if (!opts.any((o) => o.code == _instituteType || o.label == _instituteType)) {
        _instituteType = opts.first.code;
      }
    });
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    _boardCtrl.dispose();
    _addressCtrl.dispose();
    _phoneCtrl.dispose();
    _adminNameCtrl.dispose();
    _adminEmailCtrl.dispose();
    _adminPassCtrl.dispose();
    _adminPhoneCtrl.dispose();
    super.dispose();
  }

  Future<void> _createInstituteAndProceed() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() {
      _isBusy = true;
      _errorMsg = null;
    });
    try {
      final res = await ApiService().post('/admin/institutes/onboard-complete', {
        'name': _nameCtrl.text.trim(),
        'institute_type': _instituteType,
        'board': _boardCtrl.text.trim(),
        'address': _addressCtrl.text.trim(),
        'phone': _phoneCtrl.text.trim(),
        'subscription_tier': _selectedTier,
        'subscription_status': 'active',
        'admin_full_name': _adminNameCtrl.text.trim(),
        'admin_email': _adminEmailCtrl.text.trim(),
        'admin_password': _adminPassCtrl.text,
        'admin_phone': _adminPhoneCtrl.text.trim(),
        'enable_mail_server': _enableMailServer,
      });
      if (res['success'] == true && res['data'] is Map) {
        final data = res['data'] as Map;
        setState(() {
          _targetInstituteId = data['institute_id']?.toString();
          _targetInstituteName = data['institute_name']?.toString() ?? _nameCtrl.text.trim();
          _step = 1;
        });
        widget.onCompleted();
      } else {
        setState(() => _errorMsg = res['detail']?.toString() ?? 'Failed to onboard institute');
      }
    } catch (e) {
      setState(() => _errorMsg = '$e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _useExistingInstitute() {
    if (_existingChoiceId == null || _existingChoiceId!.isEmpty) {
      setState(() => _errorMsg = 'Please choose an institute first.');
      return;
    }
    final match = widget.existingInstitutes.firstWhere(
      (s) => s['id']?.toString() == _existingChoiceId,
      orElse: () => null,
    );
    setState(() {
      _targetInstituteId = _existingChoiceId;
      _targetInstituteName = match?['name']?.toString() ?? 'Selected Institute';
      _errorMsg = null;
      _step = 1;
    });
  }

  Future<void> _downloadMasterWorkbook() async {
    setState(() {
      _isBusy = true;
      _errorMsg = null;
    });
    try {
      final bytes = await ApiService().getBytes('/admin/institutes/onboarding-template');
      await getDownloadHelper().downloadBytes(
        bytes,
        'EduSHAMIIT_Master_Institute_Onboarding_Workbook.xlsx',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Master Onboarding Workbook (.xlsx) downloaded!'),
            backgroundColor: Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      setState(() => _errorMsg = 'Download failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  Future<void> _pickAndRunWorkbook(String mode) async {
    if (_workbookBytes == null || _workbookName == null) {
      setState(() => _errorMsg = 'Please select your filled .xlsx Master Workbook first.');
      return;
    }
    setState(() {
      _isBusy = true;
      _errorMsg = null;
    });
    try {
      final res = await ApiService().multipartPostBytes(
        '/admin/institutes/onboard-workbook',
        _workbookBytes!,
        _workbookName!,
        'file',
        fields: {
          'mode': mode,
          if (_targetInstituteId != null) 'institute_id': _targetInstituteId!,
        },
        timeout: const Duration(seconds: 120),
      );
      setState(() {
        _workbookResult = res;
        if (mode == 'COMMIT') {
          _step = 2;
        }
      });
      if (mode == 'COMMIT') widget.onCompleted();
    } catch (e) {
      setState(() => _errorMsg = 'Workbook processing failed: $e');
    } finally {
      if (mounted) setState(() => _isBusy = false);
    }
  }

  void _openModuleUploader({
    required String title,
    required String subtitle,
    required IconData icon,
    required Color color,
    required List<BulkTransferEntityConfig> entities,
  }) {
    showDialog(
      context: context,
      builder: (_) => BulkDataTransferDialog(
        title: title,
        subtitle: subtitle,
        icon: icon,
        accentColor: color,
        entities: entities,
        overrideInstituteId: _targetInstituteId,
        overrideInstituteName: _targetInstituteName,
        onImportSuccess: widget.onCompleted,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF131B2E) : Colors.white;
    final border = isDark ? const Color(0xFF26334D) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    return Dialog(
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      insetPadding: const ResponsiveInsetPadding(maxWidth: 820),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 820,
          maxHeight: (MediaQuery.sizeOf(context).height -
                  MediaQuery.viewInsetsOf(context).bottom -
                  32)
              .clamp(280.0, 740.0),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Header
            Container(
              padding: const EdgeInsets.fromLTRB(22, 16, 12, 14),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: border))),
              child: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(Icons.rocket_launch_rounded, color: Theme.of(context).colorScheme.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Quick Institute Onboarding Wizard',
                          style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold, color: textPrimary),
                        ),
                        Text(
                          'Launch a new School, Institute, or College and bulk-seed all 7 modules in minutes.',
                          style: GoogleFonts.dmSans(fontSize: 12, color: textMuted),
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

            // Stepper Strip
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _stepChip(0, '1. Institute & Admin', textPrimary),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.chevron_right, size: 16)),
                    _stepChip(1, '2. Bulk Data Setup', textPrimary),
                    const Padding(padding: EdgeInsets.symmetric(horizontal: 8), child: Icon(Icons.chevron_right, size: 16)),
                    _stepChip(2, '3. Ready to Launch', textPrimary),
                  ],
                ),
              ),
            ),

            // Body
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(22),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_errorMsg != null) ...[
                      Container(
                        padding: const EdgeInsets.all(10),
                        margin: const EdgeInsets.only(bottom: 14),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
                        ),
                        child: Text(_errorMsg!, style: const TextStyle(color: Color(0xFFEF4444), fontSize: 12, fontWeight: FontWeight.w600)),
                      ),
                    ],
                    if (_step == 0) _buildStep0(isDark, border, textPrimary, textMuted),
                    if (_step == 1) _buildStep1(isDark, border, textPrimary, textMuted),
                    if (_step == 2) _buildStep2(isDark, border, textPrimary, textMuted),
                  ],
                ),
              ),
            ),

            // Footer
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 14),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: border))),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _isBusy ? null : () => Navigator.of(context).pop(),
                    child: Text(_step == 2 ? 'Close' : 'Cancel'),
                  ),
                  if (_step == 0) ...[
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: _isBusy ? null : _createInstituteAndProceed,
                      icon: _isBusy
                          ? const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Icon(Icons.arrow_forward_rounded, size: 16),
                      label: const Text('Create Institute & Continue'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                      ),
                    ),
                  ] else if (_step == 1) ...[
                    const SizedBox(width: 10),
                    ElevatedButton.icon(
                      onPressed: () => setState(() => _step = 2),
                      icon: const Icon(Icons.check_circle_outline, size: 16),
                      label: const Text('Finish Onboarding'),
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

  Widget _stepChip(int idx, String label, Color textPrimary) {
    final active = _step == idx;
    final done = _step > idx;
    final c = done ? const Color(0xFF10B981) : (active ? const Color(0xFF4F46E5) : Colors.grey);
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        CircleAvatar(
          radius: 11,
          backgroundColor: c,
          child: Text(done ? '✓' : '${idx + 1}', style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.bold)),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 12, fontWeight: active ? FontWeight.bold : FontWeight.w500, color: active ? textPrimary : Colors.grey)),
      ],
    );
  }

  Widget _buildStep0(bool isDark, Color border, Color textPrimary, Color textMuted) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final stack = constraints.maxWidth < 500;
        Widget pair(Widget a, Widget b, {int flexA = 1, int flexB = 1}) => stack
            ? Column(
                mainAxisSize: MainAxisSize.min,
                children: [a, const SizedBox(height: 12), b],
              )
            : Row(
                children: [
                  Expanded(flex: flexA, child: a),
                  const SizedBox(width: 12),
                  Expanded(flex: flexB, child: b),
                ],
              );
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (widget.existingInstitutes.isNotEmpty) ...[
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: border),
                ),
                child: Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: 200,
                        maxWidth: stack ? double.infinity : constraints.maxWidth - 180,
                      ),
                      child: AppSearchableDropdownFormField<String>.fromMenuItems(
                        isExpanded: true,
                        initialValue: widget.existingInstitutes.any((s) => s['id']?.toString() == _existingChoiceId)
                            ? _existingChoiceId
                            : widget.existingInstitutes.first['id']?.toString(),
                        decoration: const InputDecoration(
                          labelText: 'Or Jump to Existing Institute for Bulk Setup',
                          border: OutlineInputBorder(),
                          isDense: true,
                        ),
                        items: widget.existingInstitutes
                            .map((s) => DropdownMenuItem<String>(
                                  value: s['id'].toString(),
                                  child: Text(s['name'].toString()),
                                ))
                            .toList(),
                        onChanged: (v) => setState(() => _existingChoiceId = v),
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _useExistingInstitute,
                      child: const Text('Use Existing →'),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 16),
            ],
            Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('New Institution Details', style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: textPrimary)),
                  const SizedBox(height: 10),
                  pair(
                    TextFormField(
                      controller: _nameCtrl,
                      decoration: const InputDecoration(labelText: 'Institute Name *', border: OutlineInputBorder()),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Institute name is required' : null,
                    ),
                    AppSearchableDropdownFormField<String>.fromMenuItems(
                      initialValue: _instituteTypeOptions.any((o) => o.code == _instituteType)
                          ? _instituteType
                          : _instituteTypeOptions.first.code,
                      decoration: const InputDecoration(labelText: 'Type', border: OutlineInputBorder()),
                      items: _instituteTypeOptions
                          .map((t) => DropdownMenuItem<String>(value: t.code, child: Text(t.label)))
                          .toList(),
                      onChanged: (v) => setState(() => _instituteType = v ?? _instituteTypeOptions.first.code),
                    ),
                    flexA: 2,
                    flexB: 1,
                  ),
                  const SizedBox(height: 12),
                  pair(
                    TextFormField(
                      controller: _boardCtrl,
                      decoration: const InputDecoration(labelText: 'Board / Affiliation (e.g. CBSE, UGC)', border: OutlineInputBorder()),
                    ),
                    TextFormField(
                      controller: _phoneCtrl,
                      decoration: const InputDecoration(labelText: 'Institute Phone', border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _addressCtrl,
                    decoration: const InputDecoration(labelText: 'Campus Address', border: OutlineInputBorder()),
                  ),
                  const SizedBox(height: 18),
                  Text('Primary Institute Admin Account', style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: textPrimary)),
                  const SizedBox(height: 10),
                  pair(
                    TextFormField(
                      controller: _adminNameCtrl,
                      decoration: const InputDecoration(labelText: 'Admin Full Name *', border: OutlineInputBorder()),
                      validator: (v) => (v == null || v.trim().isEmpty) ? 'Required' : null,
                    ),
                    TextFormField(
                      controller: _adminPhoneCtrl,
                      decoration: const InputDecoration(labelText: 'Admin Phone', border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(height: 12),
                  pair(
                    TextFormField(
                      controller: _adminEmailCtrl,
                      decoration: const InputDecoration(labelText: 'Admin Login Email *', border: OutlineInputBorder()),
                      validator: (v) => (v == null || !v.contains('@')) ? 'Valid email required' : null,
                    ),
                    TextFormField(
                      controller: _adminPassCtrl,
                      decoration: const InputDecoration(labelText: 'Initial Password (min 8 chars) *', border: OutlineInputBorder()),
                      validator: (v) => (v == null || v.length < 8) ? 'Min 8 chars' : null,
                    ),
                  ),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Enable Institutional Mail Server Subscription', style: TextStyle(fontSize: 13)),
                    value: _enableMailServer,
                    onChanged: (v) => setState(() => _enableMailServer = v),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStep1(bool isDark, Color border, Color textPrimary, Color textMuted) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: const Color(0xFF10B981).withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: const Color(0xFF10B981).withValues(alpha: 0.35)),
          ),
          child: Row(
            children: [
              const Icon(Icons.verified_rounded, color: Color(0xFF10B981)),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Active Onboarding Target: ${_targetInstituteName ?? ''} — All uploads below will automatically tag to this institute.',
                  style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: Color(0xFF059669)),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Option A: Master Multi-Sheet Workbook
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Option A: 1-Click Master Excel Workbook (All 7 Modules in One File)',
                  style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: textPrimary)),
              const SizedBox(height: 4),
              Text(
                'Download a single multi-sheet .xlsx workbook containing Users, Campus, Fee Structures, Salary Structures, Library Books, Inventory, and Attendance.',
                style: TextStyle(fontSize: 12, color: textMuted),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: _isBusy ? null : _downloadMasterWorkbook,
                    icon: const Icon(Icons.download_rounded, size: 16),
                    label: const Text('Download Master Workbook (.xlsx)'),
                  ),
                  ElevatedButton.icon(
                    onPressed: _isBusy
                        ? null
                        : () async {
                            final res = await FilePicker.platform.pickFiles(
                              type: FileType.custom,
                              allowedExtensions: ['xlsx'],
                              withData: true,
                            );
                            if (res != null && res.files.isNotEmpty) {
                              setState(() {
                                _workbookBytes = res.files.first.bytes;
                                _workbookName = res.files.first.name;
                                _workbookResult = null;
                              });
                            }
                          },
                    icon: const Icon(Icons.upload_file_rounded, size: 16),
                    label: Text(_workbookName ?? 'Select Filled Workbook (.xlsx)'),
                    style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF4F46E5), foregroundColor: Colors.white),
                  ),
                  if (_workbookBytes != null) ...[
                    OutlinedButton(
                      onPressed: _isBusy ? null : () => _pickAndRunWorkbook('PREVIEW'),
                      child: const Text('Validate Workbook'),
                    ),
                    ElevatedButton(
                      onPressed: _isBusy ? null : () => _pickAndRunWorkbook('COMMIT'),
                      style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF10B981), foregroundColor: Colors.white),
                      child: const Text('Upload All Sheets'),
                    ),
                  ],
                ],
              ),
              if (_workbookResult != null) ...[
                const SizedBox(height: 10),
                Text(
                  'Workbook ${_workbookResult!['mode']}: Imported ${_workbookResult!['total_imported'] ?? 0}, Failed ${_workbookResult!['total_failed'] ?? 0}',
                  style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Color(0xFF10B981)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Option B: Individual Module Launchers
        Text('Option B: Upload Individual Modules', style: GoogleFonts.outfit(fontSize: 14, fontWeight: FontWeight.bold, color: textPrimary)),
        const SizedBox(height: 10),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _moduleTile('Users (Students & Staff)', Icons.people_alt_rounded, const Color(0xFF6366F1), () {
              _openModuleUploader(
                title: 'Onboard Users',
                subtitle: 'Upload Students, Teachers, Admins, and Staff',
                icon: Icons.people_alt_rounded,
                color: const Color(0xFF6366F1),
                entities: const [
                  BulkTransferEntityConfig(
                    key: 'users',
                    label: 'Users',
                    templateEndpoint: '/auth/users/template',
                    uploadEndpoint: '/auth/bulk-import/upload',
                    exportEndpoint: '/auth/users/export',
                    templateBaseFileName: 'user_bulk_upload_template',
                    exportBaseFileName: 'users_export',
                    extraFormFields: {'role': 'student'},
                  ),
                ],
              );
            }),
            _moduleTile('Campus (Buildings/Rooms)', Icons.domain_rounded, const Color(0xFF2563EB), () {
              _openModuleUploader(
                title: 'Onboard Campus Infrastructure',
                subtitle: 'Buildings, Floors, Rooms & Facilities',
                icon: Icons.domain_rounded,
                color: const Color(0xFF2563EB),
                entities: const [
                  BulkTransferEntityConfig(key: 'buildings', label: 'Buildings', templateEndpoint: '/campus/template', uploadEndpoint: '/campus/bulk-import/upload', exportEndpoint: '/campus/export', templateBaseFileName: 'campus_buildings_template', exportBaseFileName: 'campus_buildings_export', extraFormFields: {'entity': 'buildings'}, extraExportQuery: {'export_type': 'buildings'}),
                  BulkTransferEntityConfig(key: 'floors', label: 'Floors', templateEndpoint: '/campus/template', uploadEndpoint: '/campus/bulk-import/upload', exportEndpoint: '/campus/export', templateBaseFileName: 'campus_floors_template', exportBaseFileName: 'campus_floors_export', extraFormFields: {'entity': 'floors'}, extraExportQuery: {'export_type': 'floors'}),
                  BulkTransferEntityConfig(key: 'rooms', label: 'Rooms', templateEndpoint: '/campus/template', uploadEndpoint: '/campus/bulk-import/upload', exportEndpoint: '/campus/export', templateBaseFileName: 'campus_rooms_template', exportBaseFileName: 'campus_rooms_export', extraFormFields: {'entity': 'rooms'}, extraExportQuery: {'export_type': 'rooms'}),
                  BulkTransferEntityConfig(key: 'facilities', label: 'Facilities', templateEndpoint: '/campus/template', uploadEndpoint: '/campus/bulk-import/upload', exportEndpoint: '/campus/export', templateBaseFileName: 'campus_facilities_template', exportBaseFileName: 'campus_facilities_export', extraFormFields: {'entity': 'facilities'}, extraExportQuery: {'export_type': 'facilities'}),
                ],
              );
            }),
            _moduleTile('Student Fees', Icons.school_rounded, const Color(0xFF0EA5E9), () {
              _openModuleUploader(
                title: 'Onboard Student Fees',
                subtitle: 'Fee Structures & Invoices',
                icon: Icons.school_rounded,
                color: const Color(0xFF0EA5E9),
                entities: const [
                  BulkTransferEntityConfig(key: 'structures', label: 'Fee Structures', templateEndpoint: '/payment-management/student-fees/template', uploadEndpoint: '/payment-management/student-fees/bulk-import/upload', exportEndpoint: '/payment-management/student-fees/export', templateBaseFileName: 'student_fee_structures_template', exportBaseFileName: 'student_fee_structures_export', extraFormFields: {'entity': 'structures'}, extraExportQuery: {'entity': 'structures'}),
                  BulkTransferEntityConfig(key: 'invoices', label: 'Student Invoices', templateEndpoint: '/payment-management/student-fees/template', uploadEndpoint: '/payment-management/student-fees/bulk-import/upload', exportEndpoint: '/payment-management/student-fees/export', templateBaseFileName: 'student_fee_invoices_template', exportBaseFileName: 'student_fee_invoices_export', extraFormFields: {'entity': 'invoices'}, extraExportQuery: {'entity': 'invoices'}),
                ],
              );
            }),
            _moduleTile('Staff Salary', Icons.payments_rounded, const Color(0xFF16A34A), () {
              _openModuleUploader(
                title: 'Onboard Staff Salary',
                subtitle: 'Salary Structures & Payouts',
                icon: Icons.payments_rounded,
                color: const Color(0xFF16A34A),
                entities: const [
                  BulkTransferEntityConfig(key: 'structures', label: 'Salary Structures', templateEndpoint: '/payment-management/staff-salary/template', uploadEndpoint: '/payment-management/staff-salary/bulk-import/upload', exportEndpoint: '/payment-management/staff-salary/export', templateBaseFileName: 'staff_salary_structures_template', exportBaseFileName: 'staff_salary_structures_export', extraFormFields: {'entity': 'structures'}, extraExportQuery: {'entity': 'structures'}),
                  BulkTransferEntityConfig(key: 'payouts', label: 'Monthly Payouts', templateEndpoint: '/payment-management/staff-salary/template', uploadEndpoint: '/payment-management/staff-salary/bulk-import/upload', exportEndpoint: '/payment-management/staff-salary/export', templateBaseFileName: 'staff_salary_payouts_template', exportBaseFileName: 'staff_salary_roster_export', extraFormFields: {'entity': 'payouts'}, extraExportQuery: {'entity': 'roster'}),
                ],
              );
            }),
            _moduleTile('Library Books', Icons.menu_book_rounded, const Color(0xFF8B5CF6), () {
              _openModuleUploader(
                title: 'Onboard Library Books',
                subtitle: 'Book Catalogue & Physical Copies',
                icon: Icons.menu_book_rounded,
                color: const Color(0xFF8B5CF6),
                entities: const [
                  BulkTransferEntityConfig(key: 'books', label: 'Library Books', templateEndpoint: '/library/books/template', uploadEndpoint: '/library/books/import/upload', exportEndpoint: '/library/books/export', templateBaseFileName: 'library_books_template', exportBaseFileName: 'library_books_export'),
                ],
              );
            }),
            _moduleTile('Inventory', Icons.inventory_2_rounded, const Color(0xFFF59E0B), () {
              _openModuleUploader(
                title: 'Onboard Inventory',
                subtitle: 'Stores & Opening Stock Items',
                icon: Icons.inventory_2_rounded,
                color: const Color(0xFFF59E0B),
                entities: const [
                  BulkTransferEntityConfig(key: 'items', label: 'Inventory Items', templateEndpoint: '/inventory/template', uploadEndpoint: '/inventory/bulk-import/upload', exportEndpoint: '/inventory/export/items', templateBaseFileName: 'inventory_items_template', exportBaseFileName: 'inventory_items_report', extraFormFields: {'entity': 'items'}),
                  BulkTransferEntityConfig(key: 'stores', label: 'Stores', templateEndpoint: '/inventory/template', uploadEndpoint: '/inventory/bulk-import/upload', exportEndpoint: '/inventory/export/stores', templateBaseFileName: 'inventory_stores_template', exportBaseFileName: 'inventory_stores_report', extraFormFields: {'entity': 'stores'}),
                ],
              );
            }),
            _moduleTile('Attendance', Icons.fact_check_rounded, const Color(0xFFEC4899), () {
              _openModuleUploader(
                title: 'Onboard Attendance',
                subtitle: 'Student & Staff Attendance Logs',
                icon: Icons.fact_check_rounded,
                color: const Color(0xFFEC4899),
                entities: const [
                  BulkTransferEntityConfig(key: 'student', label: 'Student Attendance', templateEndpoint: '/attendance/template', uploadEndpoint: '/attendance/bulk-import/upload', exportEndpoint: '/attendance/export/all', templateBaseFileName: 'student_attendance_template', exportBaseFileName: 'student_attendance_export', extraFormFields: {'entity': 'student'}, extraExportQuery: {'entity': 'student'}),
                  BulkTransferEntityConfig(key: 'staff', label: 'Staff Attendance', templateEndpoint: '/attendance/template', uploadEndpoint: '/attendance/bulk-import/upload', exportEndpoint: '/attendance/export/all', templateBaseFileName: 'staff_attendance_template', exportBaseFileName: 'staff_attendance_export', extraFormFields: {'entity': 'staff'}, extraExportQuery: {'entity': 'staff'}),
                ],
              );
            }),
          ],
        ),
      ],
    );
  }

  Widget _moduleTile(String label, IconData icon, Color color, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minWidth: 200, maxWidth: 245),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withValues(alpha: 0.35)),
            color: color.withValues(alpha: 0.06),
          ),
          child: Row(
            children: [
              Icon(icon, color: color, size: 20),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: color))),
              Icon(Icons.arrow_forward_ios_rounded, size: 13, color: color),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStep2(bool isDark, Color border, Color textPrimary, Color textMuted) {
    final modules = (_workbookResult?['modules'] as Map?) ?? {};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        const SizedBox(height: 12),
        const Icon(Icons.celebration_rounded, color: Color(0xFF10B981), size: 56),
        const SizedBox(height: 12),
        Text(
          '${_targetInstituteName ?? 'Institute'} is Ready!',
          style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.bold, color: textPrimary),
        ),
        const SizedBox(height: 6),
        Text(
          'All uploaded users, campus entities, fee structures, salary structures, library books, inventory, and attendance have been tagged to this institute.',
          textAlign: TextAlign.center,
          style: TextStyle(fontSize: 13, color: textMuted),
        ),
        if (modules.isNotEmpty) ...[
          const SizedBox(height: 18),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: modules.entries.map((e) {
                final m = e.value as Map? ?? {};
                final imp = m['imported'] ?? m['imported_count'] ?? 0;
                final fail = m['failed'] ?? m['failed_count'] ?? 0;
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(e.key.toString().toUpperCase(), style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                      Text('Imported: $imp  |  Failed: $fail', style: TextStyle(fontSize: 12, color: fail > 0 ? Colors.orange : const Color(0xFF10B981))),
                    ],
                  ),
                );
              }).toList(),
            ),
          ),
        ],
      ],
    );
  }
}
