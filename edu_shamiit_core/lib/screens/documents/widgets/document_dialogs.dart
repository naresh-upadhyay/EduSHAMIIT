import 'dart:math' as math;
import 'package:edu_shamiit_core/theme/responsive_dialog_padding.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../../../constants/app_fonts.dart';
import '../../../models/document_model.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
// ============================================================================
// 1. UPLOAD DOCUMENT DIALOG
// ============================================================================

class DocumentUploadDialog extends StatefulWidget {
  final List<FolderModel> folders;
  final String? initialFolderId;
  final Future<bool> Function({
    required List<int> bytes,
    required String filename,
    required String title,
    String description,
    String category,
    String? folderId,
    String department,
    String tags,
    bool approvalRequired,
    String? expiryDate,
  }) onUpload;

  const DocumentUploadDialog({
    super.key,
    required this.folders,
    this.initialFolderId,
    required this.onUpload,
  });

  @override
  State<DocumentUploadDialog> createState() => _DocumentUploadDialogState();
}

class _DocumentUploadDialogState extends State<DocumentUploadDialog> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _tagsController = TextEditingController();

  PlatformFile? _pickedFile;
  String _category = 'academic';
  String? _selectedFolderId;
  String _department = 'Academics';
  bool _approvalRequired = false;
  DateTime? _expiryDate;
  bool _isUploading = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final uploadableIds =
        widget.folders.where((f) => f.canUpload).map((f) => f.id).toSet();
    _selectedFolderId = (widget.initialFolderId != null &&
            uploadableIds.contains(widget.initialFolderId))
        ? widget.initialFolderId
        : null;
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _tagsController.dispose();
    super.dispose();
  }

  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: [
          'pdf',
          'doc',
          'docx',
          'xls',
          'xlsx',
          'ppt',
          'pptx',
          'jpg',
          'jpeg',
          'png',
          'txt',
          'csv'
        ],
        withData: true,
      );
      if (result != null && result.files.isNotEmpty) {
        final f = result.files.first;
        setState(() {
          _pickedFile = f;
          if (_titleController.text.trim().isEmpty) {
            _titleController.text =
                f.name.replaceAll(RegExp(r'\.[a-zA-Z0-9]+$'), '');
          }
          _error = null;
        });
      }
    } catch (e) {
      setState(() => _error = 'File selection error: $e');
    }
  }

  Future<void> _submit() async {
    if (_pickedFile == null || _pickedFile!.bytes == null) {
      setState(() => _error = 'Please select a file to upload');
      return;
    }
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _error = 'Please enter a document title');
      return;
    }

    setState(() {
      _isUploading = true;
      _error = null;
    });

    final success = await widget.onUpload(
      bytes: _pickedFile!.bytes!,
      filename: _pickedFile!.name,
      title: title,
      description: _descController.text.trim(),
      category: _category,
      folderId: _selectedFolderId,
      department: _department,
      tags: _tagsController.text.trim(),
      approvalRequired: _approvalRequired,
      expiryDate: _expiryDate?.toIso8601String().split('T').first,
    );

    if (mounted) {
      setState(() => _isUploading = false);
      if (success) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = (MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom -
            48)
        .clamp(280.0, 720.0);
    return Dialog(
      insetPadding: const ResponsiveInsetPadding(),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: BoxConstraints(maxWidth: 580, maxHeight: maxH),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: const Color(0xFFEFF6FF),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.cloud_upload_rounded,
                            color: Theme.of(context).colorScheme.primary,
                            size: 22),
                      ),
                      const SizedBox(width: 12),
                      const Text(
                        'Upload Document',
                        style: TextStyle(
                          fontFamily: AppFonts.heading,
                          fontSize: 18,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                    ],
                  ),
                  IconButton(
                    icon: const Icon(Icons.close_rounded, size: 20),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              if (_error != null) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEE2E2),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(_error!,
                      style: const TextStyle(
                          color: Color(0xFFDC2626), fontSize: 12)),
                ),
                const SizedBox(height: 12),
              ],

              // Drop Zone / File Picker Box
              InkWell(
                onTap: _pickFile,
                borderRadius: BorderRadius.circular(12),
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(vertical: 24, horizontal: 16),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: _pickedFile != null
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFCBD5E1),
                      width: 1.5,
                      style: BorderStyle.solid,
                    ),
                  ),
                  child: Column(
                    children: [
                      Icon(
                        _pickedFile != null
                            ? Icons.check_circle_rounded
                            : Icons.upload_file_rounded,
                        size: 36,
                        color: _pickedFile != null
                            ? const Color(0xFF16A34A)
                            : Theme.of(context).colorScheme.primary,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _pickedFile != null
                            ? _pickedFile!.name
                            : 'Click to browse or drag file here',
                        style: const TextStyle(
                          fontFamily: AppFonts.heading,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFF0F172A),
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _pickedFile != null
                            ? '${(_pickedFile!.size / (1024 * 1024)).toStringAsFixed(2)} MB'
                            : 'Supported: PDF, DOCX, XLSX, PPTX, JPG, PNG, CSV, TXT (Max 50 MB)',
                        style: const TextStyle(
                            fontFamily: AppFonts.body,
                            fontSize: 11,
                            color: Color(0xFF64748B)),
                      ),
                    ],
                  ),
                ),
              ),

              const SizedBox(height: 16),

              // Title Field
              TextField(
                controller: _titleController,
                decoration: const InputDecoration(
                  labelText: 'Document Title *',
                  hintText: 'e.g. Annual Academic Calendar 2025-26',
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                ),
              ),
              const SizedBox(height: 12),

              // Description Field
              TextField(
                controller: _descController,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Description (Optional)',
                  hintText: 'Provide context or summary for this document',
                  border: OutlineInputBorder(),
                  contentPadding:
                      EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                ),
              ),
              const SizedBox(height: 12),

              // Row: Category & Folder
              LayoutBuilder(
                builder: (context, box) {
                  final isTight = box.maxWidth < 450;

                  final catField =
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                    isExpanded: true,
                    initialValue: _category,
                    decoration: const InputDecoration(
                      labelText: 'Category',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'academic',
                          child: Text('Academic',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'administration',
                          child: Text('Administration',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'student_records',
                          child: Text('Student Related',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'finance',
                          child: Text('Fee & Accounts',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'library',
                          child:
                              Text('Library', overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'transport',
                          child: Text('Transport',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'policies',
                          child: Text('Policies',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'others',
                          child:
                              Text('Others', overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (val) =>
                        setState(() => _category = val ?? 'academic'),
                  );

                  final uploadableFolders =
                      widget.folders.where((f) => f.canUpload).toList();
                  final folderField =
                      AppSearchableDropdownFormField<String?>.fromMenuItems(
                    isExpanded: true,
                    initialValue: _selectedFolderId,
                    decoration: const InputDecoration(
                      labelText: 'Folder Location',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    items: [
                      const DropdownMenuItem(
                          value: null,
                          child: Text('📁 My Drive (Root)',
                              overflow: TextOverflow.ellipsis)),
                      ...uploadableFolders.map(
                        (f) => DropdownMenuItem(
                          value: f.id,
                          child: Text(
                            '📁 ${f.name}${f.isSharedWithMe ? " (Shared • ${f.currentUserPermission})" : ""}',
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ),
                    ],
                    onChanged: (val) => setState(() => _selectedFolderId = val),
                  );

                  if (isTight) {
                    return Column(
                      children: [
                        catField,
                        const SizedBox(height: 12),
                        folderField,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: catField),
                      const SizedBox(width: 12),
                      Expanded(child: folderField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),

              // Row: Department & Tags
              LayoutBuilder(
                builder: (context, box) {
                  final isTight = box.maxWidth < 450;

                  final deptField =
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                    isExpanded: true,
                    initialValue: _department,
                    decoration: const InputDecoration(
                      labelText: 'Department',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                    ),
                    items: const [
                      DropdownMenuItem(
                          value: 'Academics',
                          child: Text('Academics',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'Administration',
                          child: Text('Administration',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'Finance',
                          child: Text('Finance & Accounts',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'HR Management',
                          child: Text('HR Management',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'Examination',
                          child: Text('Examination',
                              overflow: TextOverflow.ellipsis)),
                      DropdownMenuItem(
                          value: 'All',
                          child: Text('All Departments',
                              overflow: TextOverflow.ellipsis)),
                    ],
                    onChanged: (val) =>
                        setState(() => _department = val ?? 'Academics'),
                  );

                  final tagsField = TextField(
                    controller: _tagsController,
                    decoration: const InputDecoration(
                      labelText: 'Tags (comma separated)',
                      hintText: 'curriculum, term1, urgent',
                      border: OutlineInputBorder(),
                      contentPadding:
                          EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    ),
                  );

                  if (isTight) {
                    return Column(
                      children: [
                        deptField,
                        const SizedBox(height: 12),
                        tagsField,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: deptField),
                      const SizedBox(width: 12),
                      Expanded(child: tagsField),
                    ],
                  );
                },
              ),
              const SizedBox(height: 12),

              // Approval Toggle & Expiry
              LayoutBuilder(
                builder: (context, box) {
                  final toggle = SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Require Approval',
                        style: TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                    subtitle: const Text(
                        'Route to administrator review before publishing',
                        style: TextStyle(
                            fontSize: 10.5, color: Color(0xFF64748B))),
                    value: _approvalRequired,
                    activeThumbColor: Colors.white,
                    onChanged: (val) =>
                        setState(() => _approvalRequired = val),
                    activeTrackColor: Theme.of(context).colorScheme.primary,
                  );
                  final expiryBtn = OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 12),
                    ),
                    icon: const Icon(Icons.event_outlined, size: 16),
                    label: Text(_expiryDate != null
                        ? '${_expiryDate!.day}/${_expiryDate!.month}/${_expiryDate!.year} (Auto-Trash)'
                        : 'Set Expiry Date'),
                    onPressed: () async {
                      final now = DateTime.now();
                      final today = DateTime(now.year, now.month, now.day);
                      final picked = await showDatePicker(
                        context: context,
                        initialDate: _expiryDate ?? today,
                        firstDate: today,
                        lastDate:
                            today.add(const Duration(days: 3650)),
                      );
                      if (picked != null) setState(() => _expiryDate = picked);
                    },
                  );
                  if (box.maxWidth < 460) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        toggle,
                        const SizedBox(height: 6),
                        expiryBtn,
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(child: toggle),
                      const SizedBox(width: 8),
                      expiryBtn,
                    ],
                  );
                },
              ),
              const SizedBox(height: 20),

              // Actions
              Wrap(
                spacing: 12,
                runSpacing: 8,
                alignment: WrapAlignment.end,
                children: [
                  OutlinedButton(
                    onPressed:
                        _isUploading ? null : () => Navigator.of(context).pop(),
                    child: const Text('Cancel'),
                  ),
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 24, vertical: 12),
                    ),
                    onPressed: _isUploading ? null : _submit,
                    child: _isUploading
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                                color: Colors.white, strokeWidth: 2))
                        : const Text('Upload Document',
                            style: TextStyle(fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 2. CREATE FOLDER DIALOG
// ============================================================================

class CreateFolderDialog extends StatefulWidget {
  final List<FolderModel> folders;
  final String? initialParentId;
  final Future<bool> Function({
    required String name,
    String? description,
    String? parentId,
    String category,
    String color,
    String icon,
  }) onCreate;

  const CreateFolderDialog({
    super.key,
    required this.folders,
    this.initialParentId,
    required this.onCreate,
  });

  @override
  State<CreateFolderDialog> createState() => _CreateFolderDialogState();
}

class _CreateFolderDialogState extends State<CreateFolderDialog> {
  final _nameController = TextEditingController();
  final _descController = TextEditingController();
  String? _parentId;
  final String _category = 'Academic';
  String _color = '#2563EB';
  bool _isCreating = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final uploadableIds =
        widget.folders.where((f) => f.canUpload).map((f) => f.id).toSet();
    _parentId = (widget.initialParentId != null &&
            uploadableIds.contains(widget.initialParentId))
        ? widget.initialParentId
        : null;
  }

  @override
  void dispose() {
    _nameController.dispose();
    _descController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Please enter a folder name');
      return;
    }

    setState(() {
      _isCreating = true;
      _error = null;
    });

    final success = await widget.onCreate(
      name: name,
      description: _descController.text.trim(),
      parentId: _parentId,
      category: _category,
      color: _color,
      icon: 'folder',
    );

    if (mounted) {
      setState(() {
        _isCreating = false;
        if (!success) {
          _error =
              'Failed to create folder. A folder with this name may already exist in this location.';
        }
      });
      if (success) {
        Navigator.of(context).pop(true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final maxH = (MediaQuery.sizeOf(context).height -
            MediaQuery.viewInsetsOf(context).bottom -
            48)
        .clamp(240.0, 560.0);
    return Dialog(
      insetPadding: const ResponsiveInsetPadding(),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        constraints: BoxConstraints(maxWidth: 480, maxHeight: maxH),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
          child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Icon(Icons.create_new_folder_rounded,
                            color: Theme.of(context).colorScheme.primary,
                            size: 22),
                        const SizedBox(width: 10),
                        const Text(
                          'Create New Folder',
                          style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: Color(0xFF0F172A),
                          ),
                        ),
                      ],
                    ),
                    IconButton(
                        icon: const Icon(Icons.close_rounded, size: 20),
                        onPressed: () => Navigator.of(context).pop()),
                  ],
                ),
                const SizedBox(height: 16),

                if (_error != null) ...[
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                        color: const Color(0xFFFEE2E2),
                        borderRadius: BorderRadius.circular(8)),
                    child: Text(_error!,
                        style: const TextStyle(
                            color: Color(0xFFDC2626), fontSize: 12)),
                  ),
                  const SizedBox(height: 12),
                ],

                TextField(
                  controller: _nameController,
                  decoration: const InputDecoration(
                    labelText: 'Folder Name *',
                    hintText: 'e.g. Science Lab Manuals',
                    border: OutlineInputBorder(),
                  ),
                ),
                const SizedBox(height: 12),

                AppSearchableDropdownFormField<String?>.fromMenuItems(
                  isExpanded: true,
                  initialValue: _parentId,
                  decoration: const InputDecoration(
                      labelText: 'Parent Folder', border: OutlineInputBorder()),
                  items: [
                    const DropdownMenuItem(
                        value: null,
                        child: Text('📁 My Drive (Root)',
                            overflow: TextOverflow.ellipsis)),
                    ...widget.folders
                        .where((f) => f.canUpload)
                        .map((f) => DropdownMenuItem(
                              value: f.id,
                              child: Text(
                                '📁 ${f.name}${f.isSharedWithMe ? " (Shared)" : ""}',
                                overflow: TextOverflow.ellipsis,
                              ),
                            )),
                  ],
                  onChanged: (val) => setState(() => _parentId = val),
                ),
                const SizedBox(height: 12),

                // Color Palette Selector
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    const Text('Color Accent: ',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                    ...[
                      '#2563EB',
                      '#059669',
                      '#7C3AED',
                      '#EA580C',
                      '#D97706',
                      '#64748B'
                    ].map((cHex) {
                      final hex = cHex.replaceAll('#', '');
                      final col = Color(int.parse('FF$hex', radix: 16));
                      final isSelected = _color == cHex;
                      return GestureDetector(
                        onTap: () => setState(() => _color = cHex),
                        child: Container(
                          width: 24,
                          height: 24,
                          decoration: BoxDecoration(
                            color: col,
                            shape: BoxShape.circle,
                            border: Border.all(
                                color: isSelected
                                    ? Colors.black
                                    : Colors.transparent,
                                width: 2),
                          ),
                          child: isSelected
                              ? const Icon(Icons.check,
                                  size: 14, color: Colors.white)
                              : null,
                        ),
                      );
                    }),
                  ],
                ),

                const SizedBox(height: 20),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Cancel')),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white),
                      onPressed: _isCreating ? null : _submit,
                      child: _isCreating
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                  color: Colors.white, strokeWidth: 2))
                          : const Text('Create Folder'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      );
  }
}

// ============================================================================
// 3. SHARE DOCUMENT DIALOG
// ============================================================================

class ShareDocumentDialog extends StatefulWidget {
  final DocumentModel? document;
  final FolderModel? folder;
  final List<String>? bulkDocumentIds;
  final String? bulkTitle;
  final List<DocumentShareModel> currentShares;
  final List<Map<String, String>> availableRoles;
  final List<String> availableDepartments;
  final bool allowClassShare;
  final bool isCorporate;
  final String? Function()? onGetLastError;
  final Future<List<DocumentShareModel>> Function()? onLoadShares;
  final Future<List<Map<String, dynamic>>> Function(String query)?
      onSearchUsers;
  final Future<bool> Function({
    required String docId,
    required String shareType,
    String? targetId,
    String? targetName,
    String permissionLevel,
    bool allowDownload,
    bool allowPrint,
    String? expiryDate,
    String? message,
  }) onShare;
  final Future<bool> Function(String shareId, String docId) onRevoke;

  const ShareDocumentDialog({
    super.key,
    this.document,
    this.folder,
    this.bulkDocumentIds,
    this.bulkTitle,
    required this.currentShares,
    this.availableRoles = const [],
    this.availableDepartments = const [],
    this.allowClassShare = true,
    this.isCorporate = false,
    this.onGetLastError,
    this.onLoadShares,
    this.onSearchUsers,
    required this.onShare,
    required this.onRevoke,
  }) : assert(document != null ||
            folder != null ||
            (bulkDocumentIds != null && bulkDocumentIds.length > 0));

  bool get isFolder => folder != null;
  bool get isBulkShare =>
      bulkDocumentIds != null && bulkDocumentIds!.isNotEmpty;
  String get targetEntityId => isBulkShare
      ? bulkDocumentIds!.join(',')
      : (folder?.id ?? document?.id ?? '');
  String get targetEntityTitle => isBulkShare
      ? (bulkTitle ?? '${bulkDocumentIds!.length} Selected Documents')
      : (folder?.name ?? document?.title ?? 'Item');

  @override
  State<ShareDocumentDialog> createState() => _ShareDocumentDialogState();
}

class _ShareDocumentDialogState extends State<ShareDocumentDialog> {
  final _searchController = TextEditingController();
  final _msgController = TextEditingController();
  String _shareType = 'user'; // user, role, department (plus optional class)
  late String _permissionLevel; // Viewer, Commenter, Editor, Manager
  bool _allowDownload = true;
  bool _isSharing = false;
  bool _isSearchingUsers = false;
  String? _shareError;

  Map<String, dynamic>? _selectedUser;
  List<Map<String, dynamic>> _userSearchResults = [];

  late String _selectedRole;
  late String _selectedDepartment;
  String _selectedClass = 'Class 10-A';

  late List<DocumentShareModel> _sharesList;

  bool get _showClassShare => widget.allowClassShare && !widget.isCorporate;

  List<String> get _roleOptions {
    if (widget.availableRoles.isNotEmpty) {
      return widget.availableRoles
          .map((r) => (r['label'] ?? r['name'] ?? r['code'] ?? '').trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [
      'Teacher',
      'Student',
      'Parent',
      'Staff',
      'Admin',
      'Super Admin',
      'Accountant',
      'Principal',
      'Librarian',
      'Transport Manager',
      'Hostel Warden',
    ];
  }

  List<String> get _departmentOptions {
    if (widget.availableDepartments.isNotEmpty) {
      return widget.availableDepartments;
    }
    return const [
      'Academics',
      'Administration',
      'Finance',
      'Examination',
      'HR Management',
      'Hostel',
      'Transport',
      'Library',
      'Science',
      'Sports',
    ];
  }

  static const _availableClasses = [
    'Class 1-A',
    'Class 2-A',
    'Class 3-A',
    'Class 4-A',
    'Class 5-A',
    'Class 6-A',
    'Class 7-A',
    'Class 8-A',
    'Class 9-A',
    'Class 10-A',
    'Class 10-B',
    'Class 11-A',
    'Class 11-B',
    'Class 12-A',
    'Class 12-B',
    'All Classes',
  ];

  @override
  void initState() {
    super.initState();
    _permissionLevel = widget.isFolder ? 'Editor' : 'Viewer';
    _selectedRole = _roleOptions.isNotEmpty ? _roleOptions.first : 'Teacher';
    _selectedDepartment =
        _departmentOptions.isNotEmpty ? _departmentOptions.first : 'Academics';
    _sharesList = List.from(widget.currentShares);
    _performUserSearch('');
    _reloadShares();
  }

  Future<void> _reloadShares() async {
    if (widget.isBulkShare || widget.onLoadShares == null) return;
    try {
      final loaded = await widget.onLoadShares!();
      if (mounted) {
        setState(() => _sharesList = loaded);
      }
    } catch (_) {}
  }

  @override
  void dispose() {
    _searchController.dispose();
    _msgController.dispose();
    super.dispose();
  }

  Future<void> _performUserSearch(String q) async {
    if (widget.onSearchUsers == null) return;
    setState(() => _isSearchingUsers = true);
    try {
      final results = await widget.onSearchUsers!(q);
      if (mounted) {
        setState(() {
          _userSearchResults = results;
          _isSearchingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isSearchingUsers = false);
    }
  }

  Future<void> _share() async {
    String? targetId;
    String? targetName;

    if (_shareType == 'user') {
      if (_selectedUser != null) {
        targetId = _selectedUser!['id']?.toString();
        targetName = _selectedUser!['full_name']?.toString() ??
            _selectedUser!['email']?.toString();
      } else {
        setState(() {
          _shareError =
              'Please select a user from the list above to share with.';
        });
        return;
      }
    } else if (_shareType == 'role') {
      targetId = _selectedRole;
      targetName = _selectedRole;
    } else if (_shareType == 'department') {
      targetId = _selectedDepartment;
      targetName = _selectedDepartment;
    } else if (_shareType == 'class' && _showClassShare) {
      targetId = _selectedClass;
      targetName = _selectedClass;
    }

    if (targetId == null || targetId.isEmpty) {
      setState(() => _shareError = 'Please select a recipient before sharing.');
      return;
    }

    setState(() {
      _isSharing = true;
      _shareError = null;
    });
    final success = await widget.onShare(
      docId: widget.targetEntityId,
      shareType: _shareType,
      targetId: targetId,
      targetName: targetName,
      permissionLevel: _permissionLevel,
      allowDownload: _allowDownload,
      message: _msgController.text.trim(),
    );

    if (success) {
      await _reloadShares();
    }

    if (mounted) {
      setState(() {
        _isSharing = false;
        if (success) {
          _shareError = null;
          if (widget.onLoadShares == null && !widget.isBulkShare) {
            _sharesList.insert(
              0,
              DocumentShareModel(
                id: 'temp_${DateTime.now().millisecondsSinceEpoch}',
                documentId: widget.targetEntityId,
                shareType: _shareType,
                targetId: targetId,
                targetName: targetName,
                permissionLevel: _permissionLevel,
                allowDownload: _allowDownload,
                createdAt: DateTime.now(),
              ),
            );
          }
          _selectedUser = null;
          _searchController.clear();
          _msgController.clear();
          if (widget.isBulkShare) {
            Navigator.of(context).pop(true);
            return;
          }
        } else {
          _shareError = widget.onGetLastError?.call() ??
              'Unable to share. Verify you have Manager/Owner access.';
        }
      });
    }
  }

  Future<void> _revokeShare(String shareId) async {
    final success = await widget.onRevoke(shareId, widget.targetEntityId);
    if (success && mounted) {
      setState(() {
        _sharesList.removeWhere((s) => s.id == shareId);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderCol =
        isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxH =
        (MediaQuery.sizeOf(context).height - kbBottom - 40).clamp(260.0, 720.0);
    return Dialog(
      insetPadding: const ResponsiveInsetPadding(),
      backgroundColor: cardBg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: math.min(540.0, MediaQuery.sizeOf(context).width - 32),
        constraints: BoxConstraints(
          maxHeight: maxH,
        ),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              // Header
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(
                          widget.isBulkShare
                              ? Icons.library_add_check_outlined
                              : (widget.isFolder
                                  ? Icons.folder_shared_rounded
                                  : Icons.share_rounded),
                          color: Theme.of(context).colorScheme.primary,
                          size: 20,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            widget.isBulkShare
                                ? 'Share ${widget.targetEntityTitle}'
                                : (widget.isFolder
                                    ? 'Share Folder "${widget.targetEntityTitle}"'
                                    : 'Share "${widget.targetEntityTitle}"'),
                            style: TextStyle(
                              fontFamily: AppFonts.heading,
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: textPrimary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: Icon(Icons.close_rounded, size: 20, color: textMuted),
                    onPressed: () => Navigator.of(context).pop(),
                  ),
                ],
              ),
              if (widget.isFolder) ...[
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF5F3FF),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: const Color(0xFF7C3AED).withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(Icons.info_outline_rounded,
                          size: 16, color: Color(0xFF7C3AED)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'All documents inside this folder (including new uploads & subfolders) are visible to members. Choose Editor or Manager so collaborators can upload files here together.',
                          style: TextStyle(fontSize: 11.5, color: textPrimary),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),

              // Share Type Chips
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    _buildTypeChip('user', 'Individual User',
                        Icons.person_outline_rounded, isDark),
                    const SizedBox(width: 8),
                    _buildTypeChip(
                        'role', 'By Role', Icons.badge_outlined, isDark),
                    const SizedBox(width: 8),
                    _buildTypeChip('department', 'Department',
                        Icons.business_outlined, isDark),
                    if (_showClassShare) ...[
                      const SizedBox(width: 8),
                      _buildTypeChip('class', 'Class/Section',
                          Icons.school_outlined, isDark),
                    ],
                  ],
                ),
              ),
              if (_shareError != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFEF2F2),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          size: 16, color: Color(0xFFDC2626)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _shareError!,
                          style: const TextStyle(
                              fontSize: 12,
                              color: Color(0xFF991B1B),
                              fontWeight: FontWeight.w600),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 16),

              // Target Selector depending on Share Type
              if (_shareType == 'user') ...[
                if (_selectedUser != null)
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(
                          color: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.4)),
                    ),
                    child: Row(
                      children: [
                        CircleAvatar(
                          radius: 16,
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          child: Text(
                            (_selectedUser!['full_name'] as String? ?? 'U')[0]
                                .toUpperCase(),
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w700),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _selectedUser!['full_name'] as String? ??
                                    'User',
                                style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13,
                                    color: textPrimary),
                              ),
                              Text(
                                '${_selectedUser!['role'] ?? 'User'} • ${_selectedUser!['email'] ?? ''}',
                                style:
                                    TextStyle(fontSize: 11, color: textMuted),
                              ),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 18),
                          tooltip: 'Deselect',
                          onPressed: () => setState(() => _selectedUser = null),
                        ),
                      ],
                    ),
                  )
                else ...[
                  TextField(
                    controller: _searchController,
                    onChanged: (val) => _performUserSearch(val),
                    decoration: InputDecoration(
                      labelText: 'Search user by Name or Email',
                      hintText: 'Type to search real application users...',
                      prefixIcon: const Icon(Icons.search_rounded, size: 18),
                      suffixIcon: _isSearchingUsers
                          ? const Padding(
                              padding: EdgeInsets.all(12),
                              child: SizedBox(
                                  width: 14,
                                  height: 14,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2)),
                            )
                          : null,
                      border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: borderCol)),
                      enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(color: borderCol)),
                    ),
                    style: TextStyle(
                        fontFamily: AppFonts.body,
                        fontSize: 13,
                        color: textPrimary),
                  ),
                  if (_userSearchResults.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Container(
                      constraints: const BoxConstraints(maxHeight: 160),
                      decoration: BoxDecoration(
                        color: isDark
                            ? const Color(0xFF0F172A)
                            : const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: borderCol),
                      ),
                    child: Material(
                      type: MaterialType.transparency,
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: _userSearchResults.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: borderCol),
                        itemBuilder: (ctx, idx) {
                          final u = _userSearchResults[idx];
                          final name = u['full_name'] as String? ?? 'User';
                          final email = u['email'] as String? ?? '';
                          final role = u['role'] as String? ?? 'User';

                          return ListTile(
                            dense: true,
                            leading: CircleAvatar(
                              radius: 14,
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              child: Text(
                                name.isNotEmpty ? name[0].toUpperCase() : 'U',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            title: Text(name,
                                style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 12,
                                    color: textPrimary)),
                            subtitle: Text('$role • $email',
                                style: TextStyle(
                                    fontSize: 10.5, color: textMuted)),
                            onTap: () {
                              setState(() {
                                _selectedUser = u;
                                _searchController.text = name;
                                _userSearchResults = [];
                                _shareError = null;
                              });
                            },
                          );
                        },
                      ),
                    ),
                    ),
                  ],
                ],
              ] else if (_shareType == 'role') ...[
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  isExpanded: true,
                  initialValue: _roleOptions.contains(_selectedRole)
                      ? _selectedRole
                      : (_roleOptions.isNotEmpty ? _roleOptions.first : ''),
                  decoration: InputDecoration(
                    labelText: 'Select Role to Share With',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                  ),
                  dropdownColor: cardBg,
                  items: _roleOptions
                      .map((r) => DropdownMenuItem(
                          value: r,
                          child: Text(r, style: TextStyle(color: textPrimary))))
                      .toList(),
                  onChanged: (val) => setState(() {
                    _selectedRole = val ?? _selectedRole;
                    _shareError = null;
                  }),
                ),
              ] else if (_shareType == 'department') ...[
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  isExpanded: true,
                  initialValue: _departmentOptions.contains(_selectedDepartment)
                      ? _selectedDepartment
                      : (_departmentOptions.isNotEmpty
                          ? _departmentOptions.first
                          : ''),
                  decoration: InputDecoration(
                    labelText: 'Select Department to Share With',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                  ),
                  dropdownColor: cardBg,
                  items: _departmentOptions
                      .map((d) => DropdownMenuItem(
                          value: d,
                          child: Text(d, style: TextStyle(color: textPrimary))))
                      .toList(),
                  onChanged: (val) => setState(() {
                    _selectedDepartment = val ?? _selectedDepartment;
                    _shareError = null;
                  }),
                ),
              ] else if (_shareType == 'class' && _showClassShare) ...[
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  isExpanded: true,
                  initialValue: _selectedClass,
                  decoration: InputDecoration(
                    labelText: 'Select Class/Section to Share With',
                    border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                    enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(8),
                        borderSide: BorderSide(color: borderCol)),
                  ),
                  dropdownColor: cardBg,
                  items: _availableClasses
                      .map((c) => DropdownMenuItem(
                          value: c,
                          child: Text(c, style: TextStyle(color: textPrimary))))
                      .toList(),
                  onChanged: (val) =>
                      setState(() => _selectedClass = val ?? 'Class 10-A'),
                ),
              ],

              const SizedBox(height: 14),

              // Access Level & Permissions
              Row(
                children: [
                  Expanded(
                    child: AppSearchableDropdownFormField<String>.fromMenuItems(
                      isExpanded: true,
                      initialValue: _permissionLevel,
                      decoration: InputDecoration(
                        labelText: 'Access Level',
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: borderCol)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: borderCol)),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 10),
                      ),
                      dropdownColor: cardBg,
                      items: [
                        const DropdownMenuItem(
                            value: 'Viewer', child: Text('Viewer (View only)')),
                        const DropdownMenuItem(
                            value: 'Commenter',
                            child: Text('Commenter (View & notes)')),
                        DropdownMenuItem(
                          value: 'Editor',
                          child: Text(widget.isFolder
                              ? 'Editor (Upload & collaborate)'
                              : 'Editor (Edit & update)'),
                        ),
                        const DropdownMenuItem(
                            value: 'Manager',
                            child: Text('Manager (Full access)')),
                      ],
                      onChanged: (val) =>
                          setState(() => _permissionLevel = val ?? 'Viewer'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Download Permission Checkbox
              Row(
                children: [
                  Checkbox(
                    value: _allowDownload,
                    onChanged: (v) =>
                        setState(() => _allowDownload = v ?? true),
                    activeColor: Theme.of(context).colorScheme.primary,
                  ),
                  Expanded(
                    child: Text(
                      widget.isFolder
                          ? 'Allow recipients to download files in this folder'
                          : 'Allow recipients to download this file',
                      style: TextStyle(fontSize: 12, color: textPrimary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),

              // Send Share Button
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: _isSharing ? null : _share,
                icon: _isSharing
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : const Icon(Icons.send_rounded, size: 16),
                label: Text(_isSharing
                    ? 'Sharing...'
                    : (widget.isBulkShare
                        ? 'Share ${widget.bulkDocumentIds!.length} Files'
                        : (widget.isFolder
                            ? 'Share Folder'
                            : 'Send Share Invitation'))),
              ),

              if (!widget.isBulkShare) ...[
                const SizedBox(height: 18),
                Divider(color: borderCol),
                Text(
                  'Current Shares (${_sharesList.length})',
                style: TextStyle(
                    fontFamily: AppFonts.heading,
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: textPrimary),
              ),
              const SizedBox(height: 8),

              if (_sharesList.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    widget.isFolder
                        ? 'This folder is not currently shared with anyone.'
                        : 'This document is not currently shared with anyone.',
                    style: TextStyle(color: textMuted, fontSize: 11),
                  ),
                )
              else
                ..._sharesList.map((s) {
                  IconData sIcon = Icons.person_rounded;
                  if (s.shareType == 'role') sIcon = Icons.badge_rounded;
                  if (s.shareType == 'department')
                    sIcon = Icons.business_rounded;
                  if (s.shareType == 'class') sIcon = Icons.school_rounded;

                  Color badgeCol = const Color(0xFF2563EB);
                  if (s.permissionLevel == 'Editor')
                    badgeCol = const Color(0xFF059669);
                  if (s.permissionLevel == 'Manager')
                    badgeCol = const Color(0xFF7C3AED);

                  return ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(
                      radius: 14,
                      backgroundColor: badgeCol.withValues(alpha: 0.15),
                      child: Icon(sIcon, size: 16, color: badgeCol),
                    ),
                    title: Text(
                      s.targetName ?? s.targetId ?? 'Recipient',
                      style: TextStyle(
                          fontWeight: FontWeight.w600,
                          fontSize: 12,
                          color: textPrimary),
                    ),
                    subtitle: Text(
                      '${s.permissionLevel} • ${s.shareType.toUpperCase()}${s.allowDownload ? "" : " • Download restricted"}',
                      style: TextStyle(fontSize: 10.5, color: textMuted),
                    ),
                    trailing: IconButton(
                      icon: const Icon(Icons.remove_circle_outline,
                          color: Colors.red, size: 18),
                      tooltip: 'Revoke Access',
                      onPressed: () => _revokeShare(s.id),
                    ),
                  );
                }),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTypeChip(String type, String label, IconData icon, bool isDark) {
    final isSelected = _shareType == type;
    return ChoiceChip(
      avatar: Icon(icon,
          size: 14,
          color: isSelected
              ? Colors.white
              : Theme.of(context).colorScheme.primary),
      label: Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
          color: isSelected
              ? Colors.white
              : (isDark ? Colors.white70 : const Color(0xFF0F172A)),
        ),
      ),
      selected: isSelected,
      selectedColor: Theme.of(context).colorScheme.primary,
      backgroundColor:
          isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9),
      onSelected: (s) => setState(() => _shareType = type),
    );
  }
}

// ============================================================================
// 4. VERSION HISTORY DIALOG
// ============================================================================

class VersionHistoryDialog extends StatefulWidget {
  final DocumentModel document;
  final List<DocumentVersionModel> versions;
  final Future<bool> Function(
      {required String docId,
      required List<int> bytes,
      required String filename,
      String changeSummary}) onUploadVersion;
  final Future<bool> Function(String docId, String versionId) onRestoreVersion;

  const VersionHistoryDialog({
    super.key,
    required this.document,
    required this.versions,
    required this.onUploadVersion,
    required this.onRestoreVersion,
  });

  @override
  State<VersionHistoryDialog> createState() => _VersionHistoryDialogState();
}

class _VersionHistoryDialogState extends State<VersionHistoryDialog> {
  bool _isUploading = false;

  Future<void> _uploadNewVersion() async {
    final result = await FilePicker.platform.pickFiles(withData: true);
    if (result != null && result.files.isNotEmpty) {
      final f = result.files.first;
      setState(() => _isUploading = true);
      await widget.onUploadVersion(
        docId: widget.document.id,
        bytes: f.bytes!,
        filename: f.name,
        changeSummary: 'Updated replacement file',
      );
      if (mounted) setState(() => _isUploading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: math.min(580.0, MediaQuery.sizeOf(context).width - 32),
        constraints: BoxConstraints(
          maxHeight: MediaQuery.sizeOf(context).height * 0.86,
        ),
        padding: const EdgeInsets.all(22),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Expanded(
                  child: Row(
                    children: [
                      Icon(Icons.history_rounded,
                          color: Theme.of(context).colorScheme.primary),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Version History — ${widget.document.title}',
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontFamily: AppFonts.heading,
                              fontSize: 16,
                              fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                    icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.of(context).pop()),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Total ${widget.versions.length} versions recorded',
                    style: const TextStyle(
                        fontSize: 12, color: Color(0xFF64748B))),
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white),
                  onPressed: _isUploading ? null : _uploadNewVersion,
                  icon: const Icon(Icons.upload_file_rounded, size: 16),
                  label: const Text('Upload New Version'),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Flexible(
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: widget.versions.length,
                separatorBuilder: (_, __) => const Divider(height: 1),
                itemBuilder: (ctx, idx) {
                  final v = widget.versions[idx];
                  final isCurrent = idx == 0;
                  return ListTile(
                    leading: CircleAvatar(
                      backgroundColor: isCurrent
                          ? Theme.of(context).colorScheme.primary
                          : const Color(0xFFE2E8F0),
                      foregroundColor:
                          isCurrent ? Colors.white : const Color(0xFF0F172A),
                      radius: 16,
                      child: Text('v${v.versionNumber}',
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w800)),
                    ),
                    title: Row(
                      children: [
                        Text(v.fileName,
                            style: const TextStyle(
                                fontSize: 12.5, fontWeight: FontWeight.w700)),
                        if (isCurrent) ...[
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 6, vertical: 1.5),
                            decoration: BoxDecoration(
                                color: const Color(0xFFDCFCE7),
                                borderRadius: BorderRadius.circular(4)),
                            child: const Text('Current',
                                style: TextStyle(
                                    color: Color(0xFF16A34A),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800)),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      '${v.fileSizeLabel} • Uploaded by ${v.uploaderName} • ${v.createdAt.day}/${v.createdAt.month}/${v.createdAt.year}',
                      style: const TextStyle(
                          fontSize: 11, color: Color(0xFF64748B)),
                    ),
                    trailing: isCurrent
                        ? null
                        : TextButton(
                            onPressed: () => widget.onRestoreVersion(
                                widget.document.id, v.id),
                            child: Text('Restore',
                                style: TextStyle(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    fontWeight: FontWeight.w700)),
                          ),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// 5. DOCUMENT REQUEST DIALOG
// ============================================================================

class DocumentRequestDialog extends StatefulWidget {
  final List<Map<String, String>> availableCategories;
  final List<Map<String, String>> availableRoles;
  final List<String> availableDepartments;
  final bool isCorporate;
  final Future<List<Map<String, dynamic>>> Function(String query)?
      onSearchUsers;
  final Future<bool> Function({
    required String title,
    String? description,
    String category,
    String priority,
    String? requiredByDate,
    String targetType,
    List<String> targetRoles,
    List<String> targetDepartments,
    List<String> targetUserIds,
  }) onSubmit;

  const DocumentRequestDialog({
    super.key,
    this.availableCategories = const [],
    this.availableRoles = const [],
    this.availableDepartments = const [],
    this.isCorporate = false,
    this.onSearchUsers,
    required this.onSubmit,
  });

  @override
  State<DocumentRequestDialog> createState() => _DocumentRequestDialogState();
}

class _DocumentRequestDialogState extends State<DocumentRequestDialog> {
  final _titleController = TextEditingController();
  final _descController = TextEditingController();
  final _userSearchController = TextEditingController();
  String _category = 'Academic';
  String _priority = 'Medium';
  String _targetType = 'general'; // general | user | role | department
  final Set<String> _selectedRoles = {};
  final Set<String> _selectedDepartments = {};
  final List<Map<String, dynamic>> _selectedUsers = [];
  List<Map<String, dynamic>> _userSearchResults = [];
  bool _isSearchingUsers = false;
  DateTime? _requiredByDate;
  bool _isSubmitting = false;

  List<String> get _roleOptions {
    if (widget.availableRoles.isNotEmpty) {
      return widget.availableRoles
          .map((r) => (r['label'] ?? r['name'] ?? r['code'] ?? '').trim())
          .where((s) => s.isNotEmpty)
          .toList();
    }
    return const [
      'Admin',
      'Super Admin',
      'Principal',
      'Teacher',
      'Accountant',
      'Librarian',
      'HR Manager',
      'Staff',
    ];
  }

  List<String> get _departmentOptions {
    if (widget.availableDepartments.isNotEmpty) {
      return widget.availableDepartments;
    }
    return const [
      'Academics',
      'Administration',
      'Finance',
      'Examination',
      'HR Management',
      'Library',
      'Transport',
      'Hostel',
    ];
  }

  @override
  void initState() {
    super.initState();
    if (widget.onSearchUsers != null) {
      _searchUsers('');
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _descController.dispose();
    _userSearchController.dispose();
    super.dispose();
  }

  Future<void> _searchUsers(String q) async {
    if (widget.onSearchUsers == null) return;
    setState(() => _isSearchingUsers = true);
    try {
      final res = await widget.onSearchUsers!(q);
      if (mounted) {
        setState(() {
          _userSearchResults = res;
          _isSearchingUsers = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isSearchingUsers = false);
    }
  }

  Future<void> _submit() async {
    if (_titleController.text.trim().isEmpty) return;
    setState(() => _isSubmitting = true);
    final success = await widget.onSubmit(
      title: _titleController.text.trim(),
      description: _descController.text.trim(),
      category: _category,
      priority: _priority,
      requiredByDate: _requiredByDate?.toIso8601String().split('T').first,
      targetType: _targetType,
      targetRoles: _targetType == 'role' ? _selectedRoles.toList() : const [],
      targetDepartments:
          _targetType == 'department' ? _selectedDepartments.toList() : const [],
      targetUserIds: _targetType == 'user'
          ? _selectedUsers
              .map((u) => (u['id'] ?? '').toString())
              .where((id) => id.isNotEmpty)
              .toList()
          : const [],
    );
    if (mounted) {
      setState(() => _isSubmitting = false);
      if (success) Navigator.of(context).pop(true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
    final maxH =
        (MediaQuery.sizeOf(context).height - kbBottom - 40).clamp(280.0, 680.0);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderCol =
        isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    return Dialog(
      insetPadding: const ResponsiveInsetPadding(),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: math.min(520.0, MediaQuery.sizeOf(context).width - 32),
        constraints: BoxConstraints(
          maxHeight: maxH,
        ),
        padding: const EdgeInsets.all(20),
        child: SingleChildScrollView(
        child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Row(
                      children: [
                        Icon(Icons.assignment_turned_in_rounded),
                        SizedBox(width: 10),
                        Expanded(
                          child: Text('Request a Document',
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800)),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                      icon: const Icon(Icons.close_rounded),
                      onPressed: () => Navigator.of(context).pop()),
                ],
              ),
            const SizedBox(height: 14),
            TextField(
              controller: _titleController,
              decoration: const InputDecoration(
                  labelText: 'Request Title *',
                  hintText: 'e.g. Request Transfer Certificate',
                  border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _descController,
              maxLines: 2,
              decoration: const InputDecoration(
                  labelText: 'Purpose / Remarks', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _category,
                    decoration: const InputDecoration(
                        labelText: 'Category', border: OutlineInputBorder()),
                    items: SystemLookupService.instance.cachedOptions('DOC_CATEGORY', platformMode: false, fallback: const [SystemLookupOption(code: 'Academic', label: 'Academic'), SystemLookupOption(code: 'Finance', label: 'Fee Receipt'), SystemLookupOption(code: 'Student Records', label: 'Student Records'), SystemLookupOption(code: 'General', label: 'General')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) =>
                        setState(() => _category = v ?? 'Academic'),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: AppSearchableDropdownFormField<String>.fromMenuItems(
                    initialValue: _priority,
                    decoration: const InputDecoration(
                        labelText: 'Priority', border: OutlineInputBorder()),
                    items: SystemLookupService.instance.cachedOptions('ALERT_PRIORITY', platformMode: false, fallback: const [SystemLookupOption(code: 'Low', label: 'Low'), SystemLookupOption(code: 'Medium', label: 'Medium'), SystemLookupOption(code: 'High', label: 'High'), SystemLookupOption(code: 'Urgent', label: 'Urgent')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                    onChanged: (v) => setState(() => _priority = v ?? 'Medium'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Text(
              'Request Target Audience',
              style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: isDark ? Colors.white : const Color(0xFF0F172A),
              ),
            ),
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                ChoiceChip(
                  label: const Text('Any Admin / General',
                      style: TextStyle(fontSize: 11.5)),
                  selected: _targetType == 'general',
                  onSelected: (_) => setState(() => _targetType = 'general'),
                ),
                ChoiceChip(
                  label: const Text('Specific User(s)',
                      style: TextStyle(fontSize: 11.5)),
                  selected: _targetType == 'user',
                  onSelected: (_) {
                    setState(() => _targetType = 'user');
                    if (_userSearchResults.isEmpty) _searchUsers('');
                  },
                ),
                ChoiceChip(
                  label: const Text('By Role', style: TextStyle(fontSize: 11.5)),
                  selected: _targetType == 'role',
                  onSelected: (_) => setState(() => _targetType = 'role'),
                ),
                ChoiceChip(
                  label: const Text('By Department',
                      style: TextStyle(fontSize: 11.5)),
                  selected: _targetType == 'department',
                  onSelected: (_) =>
                      setState(() => _targetType = 'department'),
                ),
              ],
            ),
            if (_targetType == 'user') ...[
              const SizedBox(height: 10),
              if (_selectedUsers.isNotEmpty) ...[
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: _selectedUsers.map((u) {
                    final name = (u['full_name'] ?? u['email'] ?? 'User')
                        .toString();
                    return InputChip(
                      label: Text(name, style: const TextStyle(fontSize: 11.5)),
                      onDeleted: () => setState(() {
                        _selectedUsers.removeWhere(
                            (e) => e['id']?.toString() == u['id']?.toString());
                      }),
                    );
                  }).toList(),
                ),
                const SizedBox(height: 8),
              ],
              TextField(
                controller: _userSearchController,
                onChanged: _searchUsers,
                decoration: InputDecoration(
                  labelText: 'Search users to request from',
                  hintText: 'Type name or email...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  suffixIcon: _isSearchingUsers
                      ? const Padding(
                          padding: EdgeInsets.all(10),
                          child: SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2)),
                        )
                      : null,
                  border: const OutlineInputBorder(),
                ),
              ),
              if (_userSearchResults.isNotEmpty) ...[
                const SizedBox(height: 6),
                Container(
                  constraints: const BoxConstraints(maxHeight: 140),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: borderCol),
                  ),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ListView.separated(
                      shrinkWrap: true,
                      itemCount: _userSearchResults.length,
                      separatorBuilder: (_, __) =>
                          Divider(height: 1, color: borderCol),
                      itemBuilder: (ctx, idx) {
                        final u = _userSearchResults[idx];
                        final uid = (u['id'] ?? '').toString();
                        final name = (u['full_name'] ?? 'User').toString();
                        final email = (u['email'] ?? '').toString();
                        final role = (u['role'] ?? 'User').toString();
                        final picked = _selectedUsers
                            .any((s) => (s['id'] ?? '').toString() == uid);
                        return ListTile(
                          dense: true,
                          title: Text(name,
                              style: const TextStyle(
                                  fontSize: 12, fontWeight: FontWeight.w700)),
                          subtitle: Text('$role • $email',
                              style: const TextStyle(fontSize: 10.5)),
                          trailing: Icon(
                            picked
                                ? Icons.check_circle_rounded
                                : Icons.add_circle_outline_rounded,
                            size: 18,
                            color: picked
                                ? const Color(0xFF16A34A)
                                : Theme.of(context).colorScheme.primary,
                          ),
                          onTap: () {
                            setState(() {
                              if (picked) {
                                _selectedUsers.removeWhere(
                                    (s) => (s['id'] ?? '').toString() == uid);
                              } else {
                                _selectedUsers.add(u);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                ),
              ],
            ] else if (_targetType == 'role') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _roleOptions.map((r) {
                  final sel = _selectedRoles.contains(r);
                  return FilterChip(
                    label: Text(r, style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedRoles.add(r);
                      } else {
                        _selectedRoles.remove(r);
                      }
                    }),
                  );
                }).toList(),
              ),
            ] else if (_targetType == 'department') ...[
              const SizedBox(height: 10),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: _departmentOptions.map((d) {
                  final sel = _selectedDepartments.contains(d);
                  return FilterChip(
                    label: Text(d, style: const TextStyle(fontSize: 11.5)),
                    selected: sel,
                    onSelected: (v) => setState(() {
                      if (v) {
                        _selectedDepartments.add(d);
                      } else {
                        _selectedDepartments.remove(d);
                      }
                    }),
                  );
                }).toList(),
              ),
            ],
            const SizedBox(height: 18),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                OutlinedButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('Cancel')),
                const SizedBox(width: 10),
                ElevatedButton(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white),
                  onPressed: _isSubmitting ? null : _submit,
                  child: const Text('Submit Request'),
                ),
              ],
            ),
            ],
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 6. BULK ACTION BAR
// ============================================================================

class BulkActionBar extends StatelessWidget {
  final int selectedCount;
  final VoidCallback onBulkMove;
  final VoidCallback onBulkStar;
  final VoidCallback onBulkDownload;
  final VoidCallback onBulkTrash;
  final VoidCallback onClear;
  final VoidCallback? onBulkShare;
  final bool isTrashTab;
  final VoidCallback? onBulkRestore;

  const BulkActionBar({
    super.key,
    required this.selectedCount,
    required this.onBulkMove,
    required this.onBulkStar,
    required this.onBulkDownload,
    required this.onBulkTrash,
    required this.onClear,
    this.onBulkShare,
    this.isTrashTab = false,
    this.onBulkRestore,
  });

  @override
  Widget build(BuildContext context) {
    if (selectedCount == 0) return const SizedBox.shrink();

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: const Color(0xFF1E293B),
        borderRadius: BorderRadius.circular(12),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.15),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: isTrashTab
                    ? const Color(0xFFEF4444)
                    : Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '$selectedCount Selected',
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.w800),
              ),
            ),
            const SizedBox(width: 10),
            if (isTrashTab) ...[
              if (onBulkRestore != null)
                TextButton.icon(
                  style: TextButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor:
                        const Color(0xFF16A34A).withValues(alpha: 0.25),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  ),
                  icon: const Icon(Icons.restore_from_trash_rounded,
                      size: 16, color: Color(0xFF4ADE80)),
                  label: const Text('Restore Selected',
                      style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                  onPressed: onBulkRestore,
                ),
              TextButton.icon(
                style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF87171)),
                icon: const Icon(Icons.delete_forever_rounded, size: 16),
                label: const Text('Delete Permanently',
                    style:
                        TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                onPressed: onBulkTrash,
              ),
            ] else ...[
              if (onBulkShare != null)
                TextButton.icon(
                  style: TextButton.styleFrom(foregroundColor: Colors.white),
                  icon: const Icon(Icons.share_outlined, size: 16),
                  label: const Text('Share', style: TextStyle(fontSize: 12)),
                  onPressed: onBulkShare,
                ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                icon: const Icon(Icons.drive_file_move_outlined, size: 16),
                label: const Text('Move', style: TextStyle(fontSize: 12)),
                onPressed: onBulkMove,
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: Colors.white),
                icon: const Icon(Icons.star_outline_rounded, size: 16),
                label: const Text('Star', style: TextStyle(fontSize: 12)),
                onPressed: onBulkStar,
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                  foregroundColor: Colors.white,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.25),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                ),
                icon: const Icon(Icons.archive_outlined,
                    size: 16, color: Color(0xFF93C5FD)),
                label: const Text('Download ZIP',
                    style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: Colors.white)),
                onPressed: onBulkDownload,
              ),
              TextButton.icon(
                style: TextButton.styleFrom(
                    foregroundColor: const Color(0xFFF87171)),
                icon: const Icon(Icons.delete_outline_rounded, size: 16),
                label:
                    const Text('Move to Trash', style: TextStyle(fontSize: 12)),
                onPressed: onBulkTrash,
              ),
            ],
            const SizedBox(width: 8),
            IconButton(
              icon: const Icon(Icons.close_rounded,
                  color: Colors.white70, size: 18),
              tooltip: 'Clear Selection',
              onPressed: onClear,
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// 7. DOCUMENT REQUESTS MANAGEMENT DIALOG (REVIEW & FULFILL)
// ============================================================================

class DocumentRequestsManagerDialog extends StatefulWidget {
  final List<DocumentRequestModel> requests;
  final List<DocumentModel> availableDocuments;
  final List<DocumentRequestModel> Function()? onGetLatestRequests;
  final List<DocumentModel> Function()? onGetLatestDocuments;
  final Future<void> Function({String? status}) onRefresh;
  final Future<bool> Function(String requestId,
      {required String status, String? responseNotes}) onUpdateStatus;
  final Future<bool> Function(String requestId,
      {required String documentId, String? responseNotes}) onFulfill;
  final void Function(String documentId)? onPreviewDocument;
  final void Function(String documentId)? onDownloadDocument;
  final bool isDark;

  const DocumentRequestsManagerDialog({
    super.key,
    required this.requests,
    required this.availableDocuments,
    this.onGetLatestRequests,
    this.onGetLatestDocuments,
    required this.onRefresh,
    required this.onUpdateStatus,
    required this.onFulfill,
    this.onPreviewDocument,
    this.onDownloadDocument,
    this.isDark = false,
  });

  @override
  State<DocumentRequestsManagerDialog> createState() =>
      _DocumentRequestsManagerDialogState();
}

class _DocumentRequestsManagerDialogState
    extends State<DocumentRequestsManagerDialog> {
  String _selectedStatusFilter = 'All';
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() => _isLoading = true);
    await widget.onRefresh(
        status: _selectedStatusFilter == 'All' ? null : _selectedStatusFilter);
    if (mounted) {
      setState(() => _isLoading = false);
    }
  }

  Color _getPriorityColor(String priority) {
    switch (priority.toLowerCase()) {
      case 'urgent':
        return const Color(0xFFDC2626);
      case 'high':
        return const Color(0xFFEA580C);
      case 'medium':
        return Theme.of(context).colorScheme.primary;
      default:
        return const Color(0xFF64748B);
    }
  }

  Color _getStatusColor(String status) {
    switch (status.toLowerCase()) {
      case 'fulfilled':
        return const Color(0xFF16A34A);
      case 'in progress':
        return Theme.of(context).colorScheme.primary;
      case 'rejected':
        return const Color(0xFFDC2626);
      default:
        return const Color(0xFFD97706);
    }
  }

  void _showStatusDialog(DocumentRequestModel req) {
    String currentStatus = req.status;
    final notesController =
        TextEditingController(text: req.responseNotes ?? '');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Update Request Status',
              style: TextStyle(
                  fontFamily: AppFonts.heading, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Request: ${req.title}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                initialValue: currentStatus,
                decoration: const InputDecoration(
                    labelText: 'Status', border: OutlineInputBorder()),
                items: SystemLookupService.instance.cachedOptions('DOCUMENT_REQUEST_STATUS', platformMode: false, fallback: const [SystemLookupOption(code: 'Pending', label: 'Pending'), SystemLookupOption(code: 'In Progress', label: 'In Progress'), SystemLookupOption(code: 'Fulfilled', label: 'Fulfilled'), SystemLookupOption(code: 'Rejected', label: 'Rejected')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis))).toList(),
                onChanged: (val) {
                  if (val != null) setDialogState(() => currentStatus = val);
                },
              ),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Response Notes (Optional)',
                    border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
              onPressed: () async {
                Navigator.of(ctx).pop();
                await widget.onUpdateStatus(req.id,
                    status: currentStatus,
                    responseNotes: notesController.text.trim());
                await _refresh();
              },
              child: const Text('Save Status'),
            ),
          ],
        ),
      ),
    );
  }

  void _showFulfillDialog(DocumentRequestModel req) {
    final providerDocs = widget.onGetLatestDocuments?.call() ?? const [];
    final availableDocs = (providerDocs.isNotEmpty
            ? providerDocs
            : widget.availableDocuments)
        .where((d) => !d.isDeleted)
        .toList();
    String? selectedDocId =
        availableDocs.isNotEmpty ? availableDocs.first.id : null;
    final notesController = TextEditingController();

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Fulfill Document Request',
              style: TextStyle(
                  fontFamily: AppFonts.heading, fontWeight: FontWeight.w700)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Fulfill: ${req.title} for ${req.requesterName ?? "User"}',
                  style: const TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 12),
              if (availableDocs.isEmpty)
                const Text(
                    'No uploaded documents available to link. Please upload the requested file first.',
                    style: TextStyle(color: Colors.red))
              else
                AppSearchableDropdownFormField<String>.fromMenuItems(
                  isExpanded: true,
                  initialValue: selectedDocId,
                  decoration: const InputDecoration(
                      labelText: 'Select Institutional Document',
                      border: OutlineInputBorder()),
                  items: availableDocs.map((doc) {
                    return DropdownMenuItem<String>(
                      value: doc.id,
                      child: Text(
                        '${doc.title} (${doc.fileType})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    );
                  }).toList(),
                  onChanged: (val) {
                    if (val != null) setDialogState(() => selectedDocId = val);
                  },
                ),
              const SizedBox(height: 12),
              TextField(
                controller: notesController,
                maxLines: 2,
                decoration: const InputDecoration(
                    labelText: 'Fulfillment Note (Optional)',
                    border: OutlineInputBorder()),
              ),
            ],
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel')),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF16A34A),
                  foregroundColor: Colors.white),
              onPressed: selectedDocId == null
                  ? null
                  : () async {
                      Navigator.of(ctx).pop();
                      await widget.onFulfill(req.id,
                          documentId: selectedDocId!,
                          responseNotes: notesController.text.trim());
                      await _refresh();
                    },
              child: const Text('Fulfill Request'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final bg = widget.isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderCol =
        widget.isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = widget.isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted =
        widget.isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final sourceRequests =
        widget.onGetLatestRequests?.call() ?? widget.requests;

    final filteredRequests = _selectedStatusFilter == 'All'
        ? sourceRequests
        : sourceRequests.where((r) {
            final s = r.status.trim().toLowerCase();
            final f = _selectedStatusFilter.trim().toLowerCase();
            if (f == 'pending') return s == 'pending' || s == 'new';
            return s == f;
          }).toList();

    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      backgroundColor: bg,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Container(
        width: math.min(780.0, MediaQuery.sizeOf(context).width - 32),
        height: math.min(600.0, MediaQuery.sizeOf(context).height * 0.88),
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Title & Close
            Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                      color: const Color(0xFFEFF6FF),
                      borderRadius: BorderRadius.circular(8)),
                  child: Icon(Icons.assignment_turned_in_rounded,
                      color: Theme.of(context).colorScheme.primary, size: 22),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Document Requests Review & Fulfillment',
                        style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            color: textPrimary),
                      ),
                      Text(
                        'Review requests submitted across departments and fulfill them with institutional files.',
                        style: TextStyle(
                            fontFamily: AppFonts.body,
                            fontSize: 11.5,
                            color: textMuted),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  icon: Icon(Icons.refresh_rounded, color: textMuted),
                  tooltip: 'Refresh',
                  onPressed: _refresh,
                ),
                IconButton(
                  icon: Icon(Icons.close_rounded, color: textMuted),
                  tooltip: 'Close',
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Divider(height: 1, color: borderCol),
            const SizedBox(height: 12),

            // Filter Tabs
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  'All',
                  'Pending',
                  'In Progress',
                  'Fulfilled',
                  'Rejected'
                ].map((status) {
                  final isSelected = _selectedStatusFilter == status;
                  return Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(status,
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: isSelected
                                  ? FontWeight.w700
                                  : FontWeight.w500)),
                      selected: isSelected,
                      selectedColor: Theme.of(context).colorScheme.primary,
                      labelStyle: TextStyle(
                          color: isSelected ? Colors.white : textPrimary),
                      backgroundColor: widget.isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF1F5F9),
                      onSelected: (val) {
                        if (val) {
                          setState(() => _selectedStatusFilter = status);
                          _refresh();
                        }
                      },
                    ),
                  );
                }).toList(),
              ),
            ),
            const SizedBox(height: 12),

            // List of Requests
            Expanded(
              child: _isLoading
                  ? Center(
                      child: CircularProgressIndicator(
                          color: Theme.of(context).colorScheme.primary))
                  : filteredRequests.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.inbox_rounded,
                                  size: 48, color: textMuted),
                              const SizedBox(height: 8),
                              Text(
                                  'No requests found for $_selectedStatusFilter status',
                                  style: TextStyle(
                                      fontWeight: FontWeight.w600,
                                      color: textMuted)),
                            ],
                          ),
                        )
                      : ListView.separated(
                          itemCount: filteredRequests.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(height: 10),
                          itemBuilder: (ctx, idx) {
                            final req = filteredRequests[idx];
                            final priorityCol = _getPriorityColor(req.priority);
                            final statusCol = _getStatusColor(req.status);

                            return Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: widget.isDark
                                    ? const Color(0xFF0F172A)
                                    : const Color(0xFFF8FAFC),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: borderCol),
                              ),
                              child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  // Left icon
                                  Container(
                                    padding: const EdgeInsets.all(10),
                                    decoration: BoxDecoration(
                                      color:
                                          priorityCol.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Icon(Icons.description_outlined,
                                        color: priorityCol, size: 20),
                                  ),
                                  const SizedBox(width: 12),
                                  // Content
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Text(
                                              req.title,
                                              style: TextStyle(
                                                  fontFamily: AppFonts.heading,
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13,
                                                  color: textPrimary),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: priorityCol.withValues(
                                                      alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(4)),
                                              child: Text(
                                                req.priority.toUpperCase(),
                                                style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: priorityCol),
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: statusCol.withValues(
                                                      alpha: 0.15),
                                                  borderRadius:
                                                      BorderRadius.circular(4)),
                                              child: Text(
                                                req.status,
                                                style: TextStyle(
                                                    fontSize: 9.5,
                                                    fontWeight: FontWeight.w800,
                                                    color: statusCol),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          'Requested by: ${req.requesterName ?? "User"} • Category: ${req.category}'
                                          '${req.targetSummary.isNotEmpty ? " • For: ${req.targetSummary}" : ""}',
                                          style: TextStyle(
                                              fontFamily: AppFonts.body,
                                              fontSize: 11.5,
                                              color: textMuted),
                                        ),
                                        if (req.description != null &&
                                            req.description!.isNotEmpty) ...[
                                          const SizedBox(height: 2),
                                          Text(
                                            req.description!,
                                            style: TextStyle(
                                                fontFamily: AppFonts.body,
                                                fontSize: 11,
                                                color: textPrimary),
                                          ),
                                        ],
                                        if (req.fulfilledDocumentId != null &&
                                            req.fulfilledDocumentId!
                                                .isNotEmpty) ...[
                                          const SizedBox(height: 6),
                                          Wrap(
                                            spacing: 6,
                                            runSpacing: 4,
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            children: [
                                              const Icon(
                                                  Icons.check_circle_rounded,
                                                  size: 14,
                                                  color: Color(0xFF16A34A)),
                                              Text(
                                                'Fulfilled: ${req.fulfilledDocumentTitle ?? "Document Linked"}',
                                                style: const TextStyle(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w600,
                                                    color: Color(0xFF16A34A)),
                                              ),
                                              if (widget.onPreviewDocument !=
                                                  null)
                                                TextButton.icon(
                                                  style: TextButton.styleFrom(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                    minimumSize: Size.zero,
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  icon: const Icon(
                                                      Icons.visibility_outlined,
                                                      size: 14),
                                                  label: const Text('View File',
                                                      style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w700)),
                                                  onPressed: () {
                                                    Navigator.of(context).pop();
                                                    widget.onPreviewDocument!(
                                                        req.fulfilledDocumentId!);
                                                  },
                                                ),
                                              if (widget.onDownloadDocument !=
                                                  null)
                                                TextButton.icon(
                                                  style: TextButton.styleFrom(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                        horizontal: 8,
                                                        vertical: 2),
                                                    minimumSize: Size.zero,
                                                    tapTargetSize:
                                                        MaterialTapTargetSize
                                                            .shrinkWrap,
                                                  ),
                                                  icon: const Icon(
                                                      Icons.download_rounded,
                                                      size: 14),
                                                  label: const Text('Download',
                                                      style: TextStyle(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.w700)),
                                                  onPressed: () =>
                                                      widget.onDownloadDocument!(
                                                          req.fulfilledDocumentId!),
                                                ),
                                            ],
                                          ),
                                        ],
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Action buttons
                                  Column(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      OutlinedButton(
                                        style: OutlinedButton.styleFrom(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 4),
                                          side: BorderSide(color: borderCol),
                                        ),
                                        onPressed: () => _showStatusDialog(req),
                                        child: const Text('Change Status',
                                            style: TextStyle(fontSize: 11)),
                                      ),
                                      if (req.status != 'Fulfilled') ...[
                                        const SizedBox(height: 4),
                                        ElevatedButton(
                                          style: ElevatedButton.styleFrom(
                                            backgroundColor:
                                                const Color(0xFF16A34A),
                                            foregroundColor: Colors.white,
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 10, vertical: 4),
                                          ),
                                          onPressed: () =>
                                              _showFulfillDialog(req),
                                          child: const Text('Fulfill',
                                              style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700)),
                                        ),
                                      ],
                                    ],
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
            ),
          ],
        ),
      ),
    );
  }
}
