import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screen 6 — Institute-wide Media Library (`/admin/website/media`).
class WebsiteCmsMediaLibraryScreen extends ConsumerStatefulWidget {
  const WebsiteCmsMediaLibraryScreen({super.key});

  @override
  ConsumerState<WebsiteCmsMediaLibraryScreen> createState() => _WebsiteCmsMediaLibraryScreenState();
}

class _WebsiteCmsMediaLibraryScreenState extends ConsumerState<WebsiteCmsMediaLibraryScreen> {
  bool _initialLoading = true;
  bool _fetching = false;
  bool _uploading = false;
  bool _gridView = true;
  String? _error;

  String _mediaGroup = 'all';
  String _selectedFolderId = 'all';
  String _campusId = 'all';
  String _search = '';

  Map<String, dynamic> _summary = {};
  List<Map<String, dynamic>> _folders = [];
  List<Map<String, dynamic>> _items = [];
  List<Map<String, dynamic>> _campuses = [];
  final Set<String> _selectedIds = {};
  Map<String, dynamic>? _activeAsset;

  final _searchCtrl = TextEditingController();
  final _fileNameCtrl = TextEditingController();
  final _altCtrl = TextEditingController();
  final _captionCtrl = TextEditingController();
  final _tagsCtrl = TextEditingController();
  String? _editFolderId;
  bool _editConsent = true;

  @override
  void initState() {
    super.initState();
    _loadAll(isInitial: true);
  }

  @override
  void dispose() {
    _searchCtrl.dispose();
    _fileNameCtrl.dispose();
    _altCtrl.dispose();
    _captionCtrl.dispose();
    _tagsCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll({bool isInitial = false}) async {
    setState(() {
      if (isInitial) {
        _initialLoading = true;
      } else {
        _fetching = true;
      }
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.listMediaFolders(),
        repo.fetchCampuses(),
        repo.listMedia(
          mediaGroup: _mediaGroup,
          folderId: _selectedFolderId,
          campusId: _campusId,
          search: _search,
        ),
      ]);
      if (mounted) {
        final mediaMap = res[2] as Map<String, dynamic>;
        setState(() {
          _folders = res[0] as List<Map<String, dynamic>>;
          _campuses = res[1] as List<Map<String, dynamic>>;
          _summary = (mediaMap['summary'] as Map?)?.cast<String, dynamic>() ?? {};
          _items = (mediaMap['items'] as List? ?? []).cast<Map<String, dynamic>>();
          final itemIds = _items.map((e) => e['id']?.toString()).toSet();
          _selectedIds.removeWhere((id) => !itemIds.contains(id));
          if (_activeAsset == null && _items.isNotEmpty) {
            _selectAsset(_items.first);
          } else if (_activeAsset != null) {
            final hit = _items.where((e) => e['id'] == _activeAsset!['id']);
            if (hit.isNotEmpty) _selectAsset(hit.first);
          }
        });
      }
    } catch (e) {
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) {
        setState(() {
          _initialLoading = false;
          _fetching = false;
        });
      }
    }
  }

  void _selectAsset(Map<String, dynamic> asset) {
    _activeAsset = asset;
    _fileNameCtrl.text = (asset['file_name'] ?? '').toString();
    _altCtrl.text = (asset['alt_text'] ?? '').toString();
    _captionCtrl.text = (asset['caption'] ?? '').toString();
    final tags = (asset['tags'] as List? ?? const []).map((e) => e.toString()).join(', ');
    _tagsCtrl.text = tags;
    _editFolderId = asset['folder_id']?.toString();
    _editConsent = asset['consent_verified'] == true;
  }

  Future<void> _bulkUpload() async {
    final res = await FilePicker.platform.pickFiles(allowMultiple: true, withData: true);
    if (res == null || res.files.isEmpty) return;
    setState(() => _uploading = true);
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      int count = 0;
      for (final f in res.files) {
        if (f.bytes == null) continue;
        await repo.uploadMediaBytes(
          f.bytes!,
          f.name,
          folderId: _selectedFolderId == 'all' ? null : _selectedFolderId,
          campusId: _campusId == 'all' ? null : _campusId,
        );
        count++;
      }
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Uploaded $count file(s) cleanly.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Upload error: $e')));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _replaceActiveFile() async {
    if (_activeAsset == null) return;
    final res = await FilePicker.platform.pickFiles(allowMultiple: false, withData: true);
    if (res == null || res.files.isEmpty || res.files.first.bytes == null) return;
    setState(() => _uploading = true);
    try {
      await ref.read(websiteCmsRepositoryProvider).replaceMediaBytes(
            _activeAsset!['id'].toString(),
            res.files.first.bytes!,
            res.files.first.name,
          );
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Media file replaced cleanly.')));
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Replace failed: $e')));
    } finally {
      if (mounted) setState(() => _uploading = false);
    }
  }

  Future<void> _createFolder() async {
    final ctrl = TextEditingController();
    final ct = CmsTheme.of(context);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ct.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        title: Text('New Media Folder', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
        content: SizedBox(
          width: 360,
          child: CMSFormField(label: 'Folder Name', controller: ctrl, hint: 'e.g. Sports Day 2026', required: true),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (ctrl.text.trim().isEmpty) return;
              await ref.read(websiteCmsRepositoryProvider).upsertMediaFolder({'name': ctrl.text.trim()});
              if (ctx.mounted) Navigator.pop(ctx, true);
            },
            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
            child: const Text('Create Folder'),
          ),
        ],
      ),
    );
    if (ok == true) _loadAll();
  }

  Future<void> _saveActiveMetadata() async {
    if (_activeAsset == null) return;
    final tags = _tagsCtrl.text.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
    await ref.read(websiteCmsRepositoryProvider).updateMediaAsset(_activeAsset!['id'].toString(), {
      'file_name': _fileNameCtrl.text.trim(),
      'alt_text': _altCtrl.text.trim(),
      'caption': _captionCtrl.text.trim(),
      'folder_id': _editFolderId,
      'tags': tags,
      'consent_verified': _editConsent,
    });
    await _loadAll();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Media details saved.')));
  }

  Future<void> _deleteAsset(Map<String, dynamic> asset) async {
    final usage = (asset['usage_count'] as num?)?.toInt() ?? 0;
    final ok = await showCMSConfirmationDialog(
      context,
      title: 'Delete Media Asset?',
      message: usage > 0
          ? '"${asset['file_name']}" is referenced by $usage active page/content record(s). Backend usage check protects active references.'
          : 'Delete "${asset['file_name']}" from Media Library?',
      confirmLabel: 'Delete',
    );
    if (!ok) return;
    try {
      await ref.read(websiteCmsRepositoryProvider).deleteMediaAsset(asset['id'].toString());
      if (_activeAsset?['id'] == asset['id']) _activeAsset = null;
      await _loadAll();
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('$e')));
    }
  }

  Future<void> _bulkMoveSelected() async {
    if (_selectedIds.isEmpty || _folders.isEmpty) return;
    String targetFolder = _folders.first['id'].toString();
    final folderIds = _folders.map((f) => f['id'].toString()).toList();
    final folderNames = {for (final f in _folders) f['id'].toString(): (f['name'] ?? 'Folder').toString()};
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          title: Text('Move ${_selectedIds.length} File(s) to Folder'),
          content: SizedBox(
            width: 380,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AppSearchableDropdown<String>(
                  value: folderIds.contains(targetFolder) ? targetFolder : folderIds.first,
                  items: folderIds,
                  itemLabel: (id) => folderNames[id] ?? id,
                  label: 'Destination Folder',
                  width: 380,
                  dropdownWidth: 380,
                  onChanged: (v) {
                    if (v != null) setDlg(() => targetFolder = v);
                  },
                ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            ElevatedButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Move Files')),
          ],
        ),
      ),
    );
    if (ok != true) return;
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      final idsToMove = _selectedIds.toList();
      for (final id in idsToMove) {
        await repo.updateMediaAsset(id, {'folder_id': targetFolder});
      }
      if (!mounted) return;
      setState(() => _selectedIds.clear());
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Moved ${idsToMove.length} file(s) to "${folderNames[targetFolder] ?? 'Folder'}".')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Move failed: $e')));
      }
    }
  }

  Future<void> _bulkDeleteSelected() async {
    if (_selectedIds.isEmpty) return;
    final idsToDelete = _selectedIds.toList();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Selected Media'),
        content: Text(
          'Permanently remove ${idsToDelete.length} selected media file(s) from the library? This action cannot be undone.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: CmsColors.rose, foregroundColor: Colors.white),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete Files'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      for (final id in idsToDelete) {
        await repo.deleteMediaAsset(id);
      }
      if (!mounted) return;
      setState(() {
        _selectedIds.clear();
        if (_activeAsset != null && idsToDelete.contains(_activeAsset!['id']?.toString())) {
          _activeAsset = null;
        }
      });
      await _loadAll();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted ${idsToDelete.length} media file(s).')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Delete failed: $e')));
      }
    }
  }

  void _clearAllFilters() {
    _searchCtrl.clear();
    setState(() {
      _search = '';
      _mediaGroup = 'all';
      _selectedFolderId = 'all';
      _campusId = 'all';
    });
    _loadAll();
  }

  @override
  Widget build(BuildContext context) {
    if (_initialLoading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: () => _loadAll(isInitial: true));

    final ct = CmsTheme.of(context);
    final usedBytes = (_summary['total_bytes'] as num?)?.toDouble() ?? 0;
    final quotaBytes = (_summary['quota_bytes'] as num?)?.toDouble() ?? 53687091200;
    final usedMb = (usedBytes / (1024 * 1024)).toStringAsFixed(1);
    final pct = (usedBytes / quotaBytes).clamp(0.0, 1.0);

    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.photo_library_outlined,
            title: 'Website CMS – Media Library',
            subtitle: 'Upload, organize, tag & track usage of images, videos & PDF documents.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Media Library', null)],
            actions: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                decoration: BoxDecoration(color: ct.card, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Storage: $usedMb MB of 50 GB (${(pct * 100).toStringAsFixed(1)}%)', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: ct.heading)),
                    const SizedBox(height: 4),
                    SizedBox(width: 165, child: LinearProgressIndicator(value: pct < 0.01 && usedBytes > 0 ? 0.02 : pct, minHeight: 5, borderRadius: BorderRadius.circular(4), color: ct.primary)),
                  ],
                ),
              ),
              ElevatedButton.icon(
                onPressed: _uploading ? null : _bulkUpload,
                icon: const Icon(Icons.cloud_upload_outlined, size: 17),
                label: Text(_uploading ? 'Uploading...' : 'Upload Media'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),

          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _groupChip('all', 'All Media (${_summary['total_count'] ?? 0})', Icons.perm_media_outlined),
              _groupChip('image', 'Images (${_summary['images_count'] ?? 0})', Icons.image_outlined),
              _groupChip('video', 'Videos (${_summary['videos_count'] ?? 0})', Icons.videocam_outlined),
              _groupChip('document', 'Documents (${_summary['documents_count'] ?? 0})', Icons.picture_as_pdf_outlined),
              _groupChip('other', 'Others (${_summary['other_count'] ?? 0})', Icons.insert_drive_file_outlined),
            ],
          ),
          const SizedBox(height: 14),

          LayoutBuilder(
            builder: (_, c) {
              final wide = c.maxWidth >= 1080;
              final foldersCard = CMSSectionCard(
                title: 'Folders',
                icon: Icons.folder_outlined,
                trailing: IconButton(onPressed: _createFolder, icon: Icon(Icons.create_new_folder_outlined, size: 19, color: ct.primary), visualDensity: VisualDensity.compact),
                child: Column(
                  children: [
                    ListTile(
                      dense: true,
                      selected: _selectedFolderId == 'all',
                      selectedTileColor: ct.primary.withValues(alpha: 0.14),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                      leading: Icon(Icons.folder_copy_outlined, size: 17, color: _selectedFolderId == 'all' ? ct.primary : ct.textMuted),
                      title: Text('All Media', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: _selectedFolderId == 'all' ? ct.primary : ct.textDark)),
                      trailing: Text('${_summary['total_count'] ?? 0}', style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: ct.textMuted)),
                      onTap: () {
                        setState(() => _selectedFolderId = 'all');
                        _loadAll();
                      },
                    ),
                    for (final f in _folders)
                      ListTile(
                        dense: true,
                        selected: _selectedFolderId == f['id'].toString(),
                        selectedTileColor: ct.primary.withValues(alpha: 0.14),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        leading: Icon(Icons.folder_outlined, size: 17, color: _selectedFolderId == f['id'].toString() ? ct.primary : ct.textMuted),
                        title: Text((f['name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: _selectedFolderId == f['id'].toString() ? ct.primary : ct.textDark)),
                        trailing: Text('${f['asset_count'] ?? 0}', style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                        onTap: () {
                          setState(() => _selectedFolderId = f['id'].toString());
                          _loadAll();
                        },
                      ),
                  ],
                ),
              );

              final mainGrid = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  CMSSectionCard(
                    child: CMSFilterBar(
                      trailing: [
                        SegmentedButton<bool>(
                          segments: const [
                            ButtonSegment(value: true, icon: Icon(Icons.grid_view_rounded, size: 16)),
                            ButtonSegment(value: false, icon: Icon(Icons.view_list_rounded, size: 16)),
                          ],
                          selected: {_gridView},
                          onSelectionChanged: (s) => setState(() => _gridView = s.first),
                        ),
                      ],
                      children: [
                        CMSSearchField(
                          width: 240,
                          controller: _searchCtrl,
                          hint: 'Search file name, alt text, tags...',
                          onChanged: (q) {
                            _search = q;
                            _loadAll();
                          },
                        ),
                        CMSCampusDropdown(
                          campuses: _campuses,
                          value: _campusId,
                          width: 170,
                          onChanged: (v) {
                            _campusId = v ?? 'all';
                            _loadAll();
                          },
                        ),
                        if (_search.isNotEmpty || _mediaGroup != 'all' || _selectedFolderId != 'all' || _campusId != 'all')
                          TextButton.icon(
                            onPressed: _clearAllFilters,
                            icon: const Icon(Icons.filter_alt_off_outlined, size: 16),
                            label: const Text('Clear Filters'),
                          ),
                        if (_selectedIds.isNotEmpty) ...[
                          OutlinedButton.icon(
                            onPressed: _bulkMoveSelected,
                            icon: const Icon(Icons.drive_file_move_outlined, size: 16),
                            label: Text('Move (${_selectedIds.length})'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _bulkDeleteSelected,
                            style: OutlinedButton.styleFrom(
                              foregroundColor: CmsColors.rose,
                              side: const BorderSide(color: CmsColors.rose),
                            ),
                            icon: const Icon(Icons.delete_outline_rounded, size: 16),
                            label: Text('Delete (${_selectedIds.length})'),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (_fetching)
                    const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: LinearProgressIndicator(minHeight: 2),
                    ),
                  const SizedBox(height: 14),
                  if (_items.isEmpty)
                    CMSEmptyState(
                      icon: Icons.cloud_upload_outlined,
                      title: 'No media assets found',
                      message: 'Upload school photos, PDFs, or videos to manage and reuse them across all public pages.',
                      action: ElevatedButton.icon(onPressed: _bulkUpload, icon: const Icon(Icons.upload), label: const Text('Upload Files')),
                    )
                  else if (_gridView)
                    GridView.builder(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                        maxCrossAxisExtent: 205,
                        childAspectRatio: 0.88,
                        crossAxisSpacing: 12,
                        mainAxisSpacing: 12,
                      ),
                      itemCount: _items.length,
                      itemBuilder: (_, idx) {
                        final m = _items[idx];
                        final id = m['id'].toString();
                        final active = _activeAsset?['id'] == id;
                        final checked = _selectedIds.contains(id);
                        return InkWell(
                          onTap: () => setState(() => _selectAsset(m)),
                          borderRadius: BorderRadius.circular(12),
                          child: Container(
                            decoration: BoxDecoration(
                              color: ct.card,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: active ? ct.primary : ct.border, width: active ? 2 : 1),
                            ),
                            clipBehavior: Clip.antiAlias,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      WebsiteMediaImage(url: (m['public_url'] ?? '').toString(), fit: BoxFit.cover),
                                      Positioned(
                                        top: 6,
                                        left: 6,
                                        child: Checkbox(
                                          value: checked,
                                          onChanged: (v) => setState(() {
                                            if (v == true) {
                                              _selectedIds.add(id);
                                            } else {
                                              _selectedIds.remove(id);
                                            }
                                          }),
                                        ),
                                      ),
                                      Positioned(
                                        top: 6,
                                        right: 6,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                          decoration: BoxDecoration(color: Colors.black.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(5)),
                                          child: Text(
                                            (m['file_name'] ?? '').toString().contains('.') ? (m['file_name'] ?? '').toString().split('.').last.toUpperCase() : 'FILE',
                                            style: const TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Padding(
                                  padding: const EdgeInsets.all(8),
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text((m['file_name'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.heading)),
                                      Text('${(((m['file_size_bytes'] as num?)?.toDouble() ?? 0) / 1024).toStringAsFixed(0)} KB • ${m['folder_name'] ?? 'General'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 10.5, color: ct.textMuted)),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    )
                  else
                    CMSDataTable(
                      columns: const ['File', 'Folder', 'Type', 'Size', 'Usage', 'Action'],
                      totalCount: _items.length,
                      page: 1,
                      pageSize: _items.length.clamp(1, 50),
                      onPageChanged: (_) {},
                      rows: _items.map((m) => [
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                WebsiteMediaImage(url: (m['public_url'] ?? '').toString(), width: 38, height: 28, borderRadius: BorderRadius.circular(5)),
                                const SizedBox(width: 8),
                                Text((m['file_name'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                              ],
                            ),
                            Text((m['folder_name'] ?? 'General').toString(), style: TextStyle(fontSize: 12, color: ct.textDark)),
                            Text((m['mime_type'] ?? '').toString(), style: TextStyle(fontSize: 11.5, color: ct.textMuted)),
                            Text('${(((m['file_size_bytes'] as num?)?.toDouble() ?? 0) / 1024).toStringAsFixed(0)} KB', style: TextStyle(fontSize: 12, color: ct.textDark)),
                            Text('Used in ${m['usage_count'] ?? 0}', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.primary)),
                            IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => setState(() => _selectAsset(m))),
                          ]).toList(),
                    ),
                ],
              );

              final detailPanel = _activeAsset == null
                  ? const SizedBox.shrink()
                  : CMSRightDetailPanel(
                      title: 'Media Details',
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          WebsiteMediaImage(url: (_activeAsset!['public_url'] ?? '').toString(), height: 155, width: double.infinity, borderRadius: BorderRadius.circular(10)),
                          const SizedBox(height: 10),
                          Text('Usage: Used in ${_activeAsset!['usage_count'] ?? 0} reference(s)', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.primary)),
                          const SizedBox(height: 10),
                          CMSFormField(label: 'File Name', controller: _fileNameCtrl),
                          const SizedBox(height: 8),
                          CMSFormField(label: 'Alt Text', controller: _altCtrl, hint: 'Accessible image description'),
                          const SizedBox(height: 8),
                          CMSFormField(label: 'Caption', controller: _captionCtrl),
                          const SizedBox(height: 8),
                          AppSearchableDropdown<String>(
                            value: _editFolderId,
                            items: _folders.map((f) => f['id'].toString()).toList(),
                            itemLabel: (id) => _folders.where((f) => f['id'].toString() == id).map((f) => f['name'].toString()).firstOrNull ?? id,
                            label: 'Folder',
                            onChanged: (v) => setState(() => _editFolderId = v),
                          ),
                          const SizedBox(height: 8),
                          CMSFormField(label: 'Tags (comma-separated)', controller: _tagsCtrl),
                          SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            value: _editConsent,
                            title: Text('Student Photo Consent Verified', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark)),
                            onChanged: (v) => setState(() => _editConsent = v),
                          ),
                          const SizedBox(height: 6),
                          ElevatedButton.icon(
                            onPressed: _saveActiveMetadata,
                            icon: const Icon(Icons.save_outlined, size: 16),
                            label: const Text('Save Metadata'),
                            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    Clipboard.setData(ClipboardData(text: (_activeAsset!['public_url'] ?? '').toString()));
                                    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Asset URL copied!')));
                                  },
                                  icon: const Icon(Icons.copy_rounded, size: 15),
                                  label: const Text('Copy URL', style: TextStyle(fontSize: 12)),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: OutlinedButton.icon(
                                  onPressed: _uploading ? null : _replaceActiveFile,
                                  icon: const Icon(Icons.swap_horiz_rounded, size: 15),
                                  label: const Text('Replace', style: TextStyle(fontSize: 12)),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          OutlinedButton.icon(
                            onPressed: () => _deleteAsset(_activeAsset!),
                            icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                            label: const Text('Delete Asset', style: TextStyle(color: CmsColors.rose, fontSize: 12)),
                          ),
                        ],
                      ),
                    );

              if (wide) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    SizedBox(width: 225, child: foldersCard),
                    const SizedBox(width: 14),
                    Expanded(child: mainGrid),
                    if (_activeAsset != null) ...[
                      const SizedBox(width: 14),
                      SizedBox(width: 300, child: detailPanel),
                    ],
                  ],
                );
              }
              return Column(
                children: [
                  foldersCard,
                  const SizedBox(height: 14),
                  mainGrid,
                  if (_activeAsset != null) ...[const SizedBox(height: 14), detailPanel],
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _groupChip(String key, String label, IconData icon) {
    final ct = CmsTheme.of(context);
    final sel = _mediaGroup == key;
    return InkWell(
      onTap: () {
        setState(() => _mediaGroup = key);
        _loadAll();
      },
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: sel ? ct.primary : ct.card,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: sel ? ct.primary : ct.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: sel ? Colors.white : ct.primary),
            const SizedBox(width: 7),
            Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: sel ? Colors.white : ct.textDark)),
          ],
        ),
      ),
    );
  }
}
