import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../../config/app_config.dart';
import '../../constants/app_fonts.dart';
import '../../models/document_model.dart';
import '../../providers/documents_provider.dart';
import '../../utils/download_helper.dart';
import '../../utils/nav_helper.dart';
import 'widgets/document_kpi_cards.dart';
import 'widgets/folder_tree_panel.dart';
import 'widgets/document_grid_card.dart';
import 'widgets/document_preview_panel.dart';
import 'widgets/document_dialogs.dart';
import '../../widgets/storage_servers_dialog.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
class DocumentsScreen extends ConsumerStatefulWidget {
  final String? initialDocId;
  const DocumentsScreen({super.key, this.initialDocId});

  @override
  ConsumerState<DocumentsScreen> createState() => _DocumentsScreenState();
}

class _DocumentsScreenState extends ConsumerState<DocumentsScreen> {
  final _searchController = TextEditingController();
  Timer? _searchDebounceTimer;
  String? _cachedAuthToken;

  static const _tabs = [
    {'id': 'all', 'label': 'All Documents', 'icon': Icons.folder_copy_outlined},
    {
      'id': 'my_documents',
      'label': 'My Documents',
      'icon': Icons.person_outline_rounded
    },
    {
      'id': 'shared_with_me',
      'label': 'Shared with Me',
      'icon': Icons.people_alt_outlined
    },
    {'id': 'recent', 'label': 'Recent', 'icon': Icons.history_rounded},
    {'id': 'starred', 'label': 'Starred', 'icon': Icons.star_outline_rounded},
    {'id': 'trash', 'label': 'Trash', 'icon': Icons.delete_outline_rounded},
  ];

  @override
  void initState() {
    super.initState();
    _searchController.addListener(() {
      _searchDebounceTimer?.cancel();
      _searchDebounceTimer = Timer(const Duration(milliseconds: 300), () {
        if (mounted) {
          ref
              .read(documentsProvider.notifier)
              .setSearchQuery(_searchController.text.trim());
        }
      });
    });
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final tok = await _getAuthToken();
      if (mounted && tok != null && tok.isNotEmpty) {
        setState(() => _cachedAuthToken = tok);
      }
      await ref.read(documentsProvider.notifier).init();
      final docId = widget.initialDocId?.trim() ?? '';
      if (mounted && docId.isNotEmpty) {
        final docs = ref.read(documentsProvider).documents;
        final match = docs.where((d) => d.id == docId).firstOrNull;
        if (match != null) {
          ref.read(documentsProvider.notifier).selectDocument(match);
        } else {
          await ref.read(documentsProvider.notifier).loadDocumentDetails(docId);
        }
      }
    });
  }

  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchController.dispose();
    super.dispose();
  }

  void _showUploadDialog(BuildContext context, DocumentsState state) {
    showDialog(
      context: context,
      builder: (ctx) => DocumentUploadDialog(
        folders: state.allFoldersFlat,
        initialFolderId: state.activeFolderId,
        onUpload: ref.read(documentsProvider.notifier).uploadDocument,
      ),
    );
  }

  void _showNewFolderDialog(BuildContext context, DocumentsState state) {
    showDialog(
      context: context,
      builder: (ctx) => CreateFolderDialog(
        folders: state.allFoldersFlat,
        initialParentId: state.activeFolderId,
        onCreate: ref.read(documentsProvider.notifier).createFolder,
      ),
    );
  }

  void _showShareDialog(
      BuildContext context, DocumentModel doc, DocumentsState state) {
    if (doc.isDeleted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Cannot share a document in Trash. Restore the document first.'),
        ),
      );
      return;
    }
    ref.read(documentsProvider.notifier).ensureUsersLoaded();
    ref.read(documentsProvider.notifier).loadDocumentDetails(doc.id);
    showDialog(
      context: context,
      builder: (ctx) => ShareDocumentDialog(
        document: doc,
        currentShares: state.shares,
        availableRoles: state.availableRoles,
        availableDepartments: state.availableDepartments,
        allowClassShare: state.allowClassShare,
        isCorporate: state.isCorporate,
        onGetLastError: () =>
            ref.read(documentsProvider.notifier).lastActionError ??
            ref.read(documentsProvider).error,
        onLoadShares: () async {
          await ref
              .read(documentsProvider.notifier)
              .loadDocumentDetails(doc.id);
          return ref.read(documentsProvider).shares;
        },
        onSearchUsers: ref.read(documentsProvider.notifier).searchUsers,
        onShare: ref.read(documentsProvider.notifier).shareDocument,
        onRevoke: ref.read(documentsProvider.notifier).revokeShare,
      ),
    );
  }

  void _showBulkShareDialog(BuildContext context, DocumentsState state) {
    final activeIds = state.selectedDocumentIds.where((id) {
      final doc = state.documents.where((d) => d.id == id).firstOrNull;
      return doc == null || !doc.isDeleted;
    }).toList();
    if (activeIds.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Select at least one active (non-trashed) document to share.'),
        ),
      );
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => ShareDocumentDialog(
        bulkDocumentIds: activeIds,
        bulkTitle: '${activeIds.length} Selected Documents',
        currentShares: const [],
        availableRoles: state.availableRoles,
        availableDepartments: state.availableDepartments,
        allowClassShare: state.allowClassShare,
        isCorporate: state.isCorporate,
        onGetLastError: () =>
            ref.read(documentsProvider.notifier).lastActionError ??
            ref.read(documentsProvider).error,
        onSearchUsers: ref.read(documentsProvider.notifier).searchUsers,
        onShare: ({
          required String docId,
          required String shareType,
          String? targetId,
          String? targetName,
          String permissionLevel = 'Viewer',
          bool allowDownload = true,
          bool allowPrint = true,
          String? expiryDate,
          String? message,
        }) =>
            ref.read(documentsProvider.notifier).bulkShare(
                  documentIds: activeIds,
                  shareType: shareType,
                  targetId: targetId,
                  targetName: targetName,
                  permissionLevel: permissionLevel,
                  allowDownload: allowDownload,
                  allowPrint: allowPrint,
                  expiryDate: expiryDate,
                  message: message,
                ),
        onRevoke: (_, __) async => false,
      ),
    );
  }

  void _confirmBulkDelete(BuildContext context, DocumentsState state) {
    final count = state.selectedDocumentIds.length;
    if (count == 0) return;
    final permanent = state.activeTab == 'trash';
    if (!permanent) {
      ref.read(documentsProvider.notifier).bulkDelete(permanent: false);
      return;
    }
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Permanently Delete Selected Documents?'),
        content: Text(
          'Are you sure you want to permanently delete $count selected item${count == 1 ? '' : 's'}? This action cannot be undone.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFDC2626),
                foregroundColor: Colors.white),
            onPressed: () {
              Navigator.of(ctx).pop();
              ref.read(documentsProvider.notifier).bulkDelete(permanent: true);
            },
            child: const Text('Delete Permanently'),
          ),
        ],
      ),
    );
  }

  Future<void> _previewFulfilledDocument(
      BuildContext context, String documentId) async {
    final docs = ref.read(documentsProvider).documents;
    var match = docs.where((d) => d.id == documentId).firstOrNull;
    if (match == null) {
      await ref.read(documentsProvider.notifier).loadDocumentDetails(documentId);
      match = ref.read(documentsProvider).selectedDocument;
    } else {
      ref.read(documentsProvider.notifier).selectDocument(match);
    }
    if (!context.mounted) return;
    if (match != null) {
      _openFullscreenPreview(context, match);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Document loaded or unavailable for preview.')),
      );
    }
  }

  Future<void> _downloadFulfilledDocument(String documentId) async {
    final docs = ref.read(documentsProvider).documents;
    var match = docs.where((d) => d.id == documentId).firstOrNull;
    if (match == null) {
      await ref.read(documentsProvider.notifier).loadDocumentDetails(documentId);
      match = ref.read(documentsProvider).selectedDocument;
    }
    if (match != null) {
      await _downloadDocument(match);
    }
  }

  void _showShareFolderDialog(BuildContext context, FolderModel folder) {
    final docState = ref.read(documentsProvider);
    showDialog(
      context: context,
      builder: (ctx) => ShareDocumentDialog(
        folder: folder,
        currentShares: const [],
        availableRoles: docState.availableRoles,
        availableDepartments: docState.availableDepartments,
        allowClassShare: docState.allowClassShare,
        isCorporate: docState.isCorporate,
        onGetLastError: () =>
            ref.read(documentsProvider.notifier).lastActionError ??
            ref.read(documentsProvider).error,
        onLoadShares: () =>
            ref.read(documentsProvider.notifier).listFolderShares(folder.id),
        onSearchUsers: ref.read(documentsProvider.notifier).searchUsers,
        onShare: ({
          required String docId,
          required String shareType,
          String? targetId,
          String? targetName,
          String permissionLevel = 'Editor',
          bool allowDownload = true,
          bool allowPrint = true,
          String? expiryDate,
          String? message,
        }) =>
            ref.read(documentsProvider.notifier).shareFolder(
                  folderId: docId,
                  shareType: shareType,
                  targetId: targetId,
                  targetName: targetName,
                  permissionLevel: permissionLevel,
                  allowDownload: allowDownload,
                  allowPrint: allowPrint,
                  expiryDate: expiryDate,
                  message: message,
                ),
        onRevoke: (shareId, folderId) => ref
            .read(documentsProvider.notifier)
            .revokeFolderShare(shareId, folderId),
      ),
    );
  }

  void _showVersionHistoryDialog(
      BuildContext context, DocumentModel doc, DocumentsState state) {
    showDialog(
      context: context,
      builder: (ctx) => VersionHistoryDialog(
        document: doc,
        versions: state.versions,
        onUploadVersion: ref.read(documentsProvider.notifier).uploadNewVersion,
        onRestoreVersion: ref.read(documentsProvider.notifier).restoreVersion,
      ),
    );
  }

  void _showRequestDialog(BuildContext context) {
    final docState = ref.read(documentsProvider);
    showDialog(
      context: context,
      builder: (ctx) => DocumentRequestDialog(
        availableCategories: docState.availableCategories,
        availableRoles: docState.availableRoles,
        availableDepartments: docState.availableDepartments,
        isCorporate: docState.isCorporate,
        onSearchUsers: ref.read(documentsProvider.notifier).searchUsers,
        onSubmit: ref.read(documentsProvider.notifier).createDocumentRequest,
      ),
    );
  }

  void _showRequestsManagerDialog(BuildContext context, DocumentsState state) {
    showDialog(
      context: context,
      builder: (ctx) => DocumentRequestsManagerDialog(
        requests: state.requests,
        availableDocuments: state.documents,
        onGetLatestRequests: () => ref.read(documentsProvider).requests,
        onGetLatestDocuments: () => ref.read(documentsProvider).documents,
        onRefresh: ({status}) =>
            ref.read(documentsProvider.notifier).loadRequests(status: status),
        onUpdateStatus: (reqId, {required status, responseNotes}) => ref
            .read(documentsProvider.notifier)
            .updateRequestStatus(reqId,
                status: status, responseNotes: responseNotes),
        onFulfill: (reqId, {required documentId, responseNotes}) => ref
            .read(documentsProvider.notifier)
            .fulfillRequest(reqId,
                documentId: documentId, responseNotes: responseNotes),
        onPreviewDocument: (docId) => _previewFulfilledDocument(context, docId),
        onDownloadDocument: _downloadFulfilledDocument,
        isDark: Theme.of(context).brightness == Brightness.dark,
      ),
    );
  }

  void _confirmEmptyTrash(BuildContext context) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Empty Trash Completely?'),
        content: const Text(
          'Are you sure you want to permanently delete all items in the Trash? This action cannot be undone.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.of(ctx).pop();
              ref.read(documentsProvider.notifier).emptyTrash();
            },
            child: const Text('Empty Trash Now'),
          ),
        ],
      ),
    );
  }

  Future<String?> _getAuthToken() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final tok = prefs.getString('platform_auth_token') ?? prefs.getString('auth_token');
      if (tok != null && tok.isNotEmpty) {
        _cachedAuthToken = tok;
      }
      return tok ?? _cachedAuthToken;
    } catch (_) {
      return _cachedAuthToken;
    }
  }

  String _appendTokenQuery(String rawUrl, String? token) {
    if (token == null || token.isEmpty || rawUrl.contains('token=')) {
      return rawUrl;
    }
    final sep = rawUrl.contains('?') ? '&' : '?';
    return '$rawUrl${sep}token=${Uri.encodeQueryComponent(token)}';
  }

  String _buildImagePreviewUrl(DocumentModel doc) {
    final resolved = AppConfig.resolveUrl(doc.fileUrl);
    if (resolved.isNotEmpty &&
        !resolved.contains('/api/documents/') &&
        !resolved.endsWith('/download')) {
      return resolved;
    }
    return _appendTokenQuery(
      '${AppConfig.baseUrl}/api/documents/${doc.id}/preview',
      _cachedAuthToken,
    );
  }

  Future<void> _downloadDocument(DocumentModel doc) async {
    final token = await _getAuthToken();
    final resolved = AppConfig.resolveUrl(doc.fileUrl);
    var downloadUrl = resolved.isNotEmpty
        ? resolved
        : '${AppConfig.baseUrl}/api/documents/${doc.id}/download';
    if (downloadUrl.contains('/api/documents/')) {
      downloadUrl = _appendTokenQuery(downloadUrl, token);
    }
    getDownloadHelper()
        .downloadFile(downloadUrl, doc.fileName ?? '${doc.title}.pdf');
  }

  bool _isCollaborativeDoc(DocumentModel doc) {
    final type = doc.fileType.toUpperCase();
    return type == 'XLSX' ||
        type == 'XLS' ||
        type == 'CSV' ||
        type == 'SHEET' ||
        type == 'DOCX' ||
        type == 'DOC' ||
        type == 'PPTX' ||
        type == 'PPT' ||
        type == 'TXT' ||
        type == 'MD' ||
        type == 'RTF';
  }

  Future<void> _openCollaborativeEditor(DocumentModel doc) async {
    final token = await _getAuthToken();

    try {
      final data =
          await ref.read(documentsProvider.notifier).getLiveEditorUrl(doc.id);
      String? editorPath =
          data?['live_url'] as String? ?? data?['editor_url'] as String?;
      if (editorPath == null || editorPath.isEmpty) {
        editorPath = '/api/documents/${doc.id}/editor';
      }
      String fullUrl = editorPath.startsWith('http')
          ? editorPath
          : '${AppConfig.baseUrl}$editorPath';
      fullUrl = _appendTokenQuery(fullUrl, token);
      final uri = Uri.parse(fullUrl);
      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        return;
      }
    } catch (_) {}

    // Fallback directly to AppConfig.baseUrl/api/documents/{id}/editor
    try {
      final directUrl = _appendTokenQuery(
        '${AppConfig.baseUrl}/api/documents/${doc.id}/editor',
        token,
      );
      final uri = Uri.parse(directUrl);
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      await _downloadDocument(doc);
    }
  }

  Future<void> _openInTab(DocumentModel doc) async {
    await _openCollaborativeEditor(doc);
  }

  Future<void> _openLiveEditor(DocumentModel doc,
      [String service = 'collaborative']) async {
    await _openCollaborativeEditor(doc);
  }

  void _openFullscreenPreview(BuildContext context, DocumentModel doc) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final cardBg = isDark ? const Color(0xFF0F172A) : Colors.white;
    final borderCol =
        isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final isImage = doc.fileType == 'JPG' ||
        doc.fileType == 'PNG' ||
        doc.fileType == 'JPEG';
    final isOffice = _isCollaborativeDoc(doc);

    showDialog(
      context: context,
      useSafeArea: false,
      builder: (ctx) => Dialog.fullscreen(
        child: Scaffold(
          backgroundColor: cardBg,
          appBar: AppBar(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            foregroundColor: textPrimary,
            elevation: 1,
            title: Row(
              children: [
                Icon(doc.fileTypeIcon, color: doc.fileTypeBadgeColor, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        doc.title,
                        style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            color: textPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      Text(
                        '${doc.fileType} • ${doc.fileSizeLabel} • Uploaded by ${doc.ownerName}',
                        style: TextStyle(fontSize: 11, color: textMuted),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            actions: [
              if (isOffice) ...[
                TextButton.icon(
                  icon: Icon(Icons.edit_note_rounded,
                      size: 16, color: Theme.of(context).colorScheme.primary),
                  label: Text('Open Collaborative Editor',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.w700)),
                  onPressed: () => _openCollaborativeEditor(doc),
                ),
                const SizedBox(width: 4),
              ],
              IconButton(
                icon: const Icon(Icons.open_in_new_rounded),
                tooltip: 'Open in New Tab',
                onPressed: () => _openInTab(doc),
              ),
              if (doc.allowDownload)
                IconButton(
                  icon: const Icon(Icons.download_rounded),
                  tooltip: 'Download',
                  onPressed: () => _downloadDocument(doc),
                ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: 'Close',
                onPressed: () => Navigator.of(ctx).pop(),
              ),
              const SizedBox(width: 8),
            ],
          ),
          body: Center(
            child: isImage
                ? InteractiveViewer(
                    minScale: 0.5,
                    maxScale: 5.0,
                    child: Image.network(
                      _buildImagePreviewUrl(doc),
                      fit: BoxFit.contain,
                      errorBuilder: (_, __, ___) => _buildFullscreenDocFallback(
                          doc, textPrimary, textMuted, isDark, borderCol),
                    ),
                  )
                : _buildFullscreenDocFallback(
                    doc, textPrimary, textMuted, isDark, borderCol),
          ),
        ),
      ),
    );
  }

  Widget _buildFullscreenDocFallback(DocumentModel doc, Color textPrimary,
      Color textMuted, bool isDark, Color borderCol) {
    return Container(
      constraints: const BoxConstraints(maxWidth: 650),
      margin: const EdgeInsets.all(24),
      padding: const EdgeInsets.all(28),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderCol),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.1),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: doc.fileTypeBadgeColor.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child:
                Icon(doc.fileTypeIcon, size: 54, color: doc.fileTypeBadgeColor),
          ),
          const SizedBox(height: 16),
          Text(
            doc.title,
            style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 18,
                fontWeight: FontWeight.w800,
                color: textPrimary),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 6),
          Text(
            '${doc.fileType} Document • ${doc.fileSizeLabel} • Category: ${doc.category.shortLabel}',
            style: TextStyle(fontSize: 12, color: textMuted),
          ),
          if (doc.description != null && doc.description!.isNotEmpty) ...[
            const SizedBox(height: 12),
            Text(
              doc.description!,
              style: TextStyle(fontSize: 13, color: textPrimary),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 20),
          Divider(color: borderCol),
          const SizedBox(height: 14),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 12,
            runSpacing: 10,
            children: [
              if (_isCollaborativeDoc(doc))
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white),
                  onPressed: () => _openCollaborativeEditor(doc),
                  icon: Icon(
                    (doc.fileType == 'PPTX' || doc.fileType == 'PPT')
                        ? Icons.slideshow_rounded
                        : (doc.fileType == 'XLSX' ||
                                doc.fileType == 'XLS' ||
                                doc.fileType == 'CSV')
                            ? Icons.table_chart_rounded
                            : Icons.edit_note_rounded,
                    size: 16,
                  ),
                  label: Text(
                    (doc.fileType == 'PPTX' || doc.fileType == 'PPT')
                        ? 'Open Collaborative Slides'
                        : (doc.fileType == 'XLSX' ||
                                doc.fileType == 'XLS' ||
                                doc.fileType == 'CSV')
                            ? 'Open Collaborative Sheet'
                            : 'Open Collaborative Document',
                  ),
                ),
              ElevatedButton.icon(
                style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white),
                onPressed: () => _openInTab(doc),
                icon: const Icon(Icons.open_in_new_rounded, size: 16),
                label: const Text('Open in New Browser Tab'),
              ),
              if (doc.allowDownload)
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                      side: BorderSide(
                          color: Theme.of(context).colorScheme.primary)),
                  onPressed: () => _downloadDocument(doc),
                  icon: Icon(Icons.download_rounded,
                      size: 16, color: Theme.of(context).colorScheme.primary),
                  label: Text('Download File',
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.primary)),
                ),
            ],
          ),
        ],
      ),
    );
  }

  void _confirmDelete(BuildContext context, DocumentModel doc) {
    final isPermanent = doc.isDeleted;
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(isPermanent
            ? 'Permanently Delete Document?'
            : 'Move Document to Trash?'),
        content: Text(
          isPermanent
              ? 'Are you sure you want to permanently delete "${doc.title}"? This action cannot be undone.'
              : 'Move "${doc.title}" to Trash? You can restore it later if needed.',
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.of(ctx).pop();
              ref
                  .read(documentsProvider.notifier)
                  .deleteDocument(doc.id, permanent: isPermanent);
            },
            child: Text(isPermanent ? 'Delete Forever' : 'Move to Trash'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(documentsProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;

    final bg = isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderCol =
        isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textMuted =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    // Listen for snackbar notifications
    ref.listen<DocumentsState>(documentsProvider, (prev, next) {
      if (next.successMessage != null &&
          next.successMessage != prev?.successMessage) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(next.successMessage!),
          backgroundColor: const Color(0xFF16A34A),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ));
        ref.read(documentsProvider.notifier).clearMessages();
      }
      if (next.error != null && next.error != prev?.error) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(next.error!),
          backgroundColor: const Color(0xFFDC2626),
          behavior: SnackBarBehavior.floating,
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ));
        ref.read(documentsProvider.notifier).clearMessages();
      }
    });

    final isMobileLayout = MediaQuery.sizeOf(context).width < 750;

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: Builder(
          builder: (context) {
            final headerWidget = Container(
              padding: EdgeInsets.symmetric(
                horizontal: MediaQuery.sizeOf(context).width < 700 ? 14 : 20,
                vertical: hasShellTopBar(context) ? 10 : 14,
              ),
              decoration: BoxDecoration(
                color: cardBg,
                border: Border(bottom: BorderSide(color: borderCol, width: 1)),
              ),
              child: LayoutBuilder(
                builder: (context, headerBox) {
                  final stackHeader = headerBox.maxWidth < 680;
                  final titleRow = Row(
                    children: [
                      if (shouldShowScreenBackButton(context)) ...[
                        IconButton(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                          icon: Icon(Icons.arrow_back_rounded,
                              color: textPrimary, size: 22),
                          onPressed: () =>
                              safeGoBack(context, dashboardFallback(context)),
                          tooltip: 'Go Back',
                        ),
                        const SizedBox(width: 12),
                      ],
                      if (!hasShellTopBar(context)) ...[
                        Container(
                          width: stackHeader ? 38 : 44,
                          height: stackHeader ? 38 : 44,
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              colors: [
                                Theme.of(context).colorScheme.primary,
                                const Color(0xFF3B82F6)
                              ],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: [
                              BoxShadow(
                                color: Theme.of(context)
                                    .colorScheme
                                    .primary
                                    .withValues(alpha: 0.25),
                                blurRadius: 8,
                                offset: const Offset(0, 3),
                              ),
                            ],
                          ),
                          child: Icon(Icons.cloud_upload_outlined,
                              color: Colors.white,
                              size: stackHeader ? 20 : 24),
                        ),
                        const SizedBox(width: 12),
                      ],
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (!hasShellTopBar(context)) ...[
                              Text(
                                'Documents',
                                style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontSize: stackHeader ? 19 : 22,
                                  fontWeight: FontWeight.w800,
                                  color: textPrimary,
                                  letterSpacing: -0.4,
                                ),
                              ),
                              const SizedBox(height: 2),
                            ],
                            Text(
                              'Store, manage and share important documents securely',
                              style: TextStyle(
                                fontFamily: AppFonts.body,
                                fontSize: 12,
                                color: textMuted,
                              ),
                              maxLines: stackHeader ? 2 : 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  );

                  final actionButtons = Wrap(
                    spacing: 4,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      ActionChip(
                        avatar: Icon(
                          state.activeStorageDriver == 'sftp' || state.activeStorageDriver == 'ftp'
                              ? Icons.settings_ethernet_rounded
                              : (state.activeStorageDriver == 's3_minio'
                                  ? Icons.cloud_queue_rounded
                                  : Icons.storage_rounded),
                          size: 15,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        label: Text(
                          'Storage: ${state.activeStorageDriver.toUpperCase()}',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700),
                        ),
                        tooltip: 'Active Server: ${state.activeStorageProfileName} — Click to switch or configure Vault FTP/SFTP/S3',
                        onPressed: () => showDialog(
                          context: context,
                          builder: (_) => StorageServersDialog(
                            onChanged: () => ref.read(documentsProvider.notifier).init(),
                          ),
                        ),
                      ),
                      const SizedBox(width: 4),
                      IconButton(
                        icon: Icon(Icons.sync_rounded,
                            color: textMuted, size: 20),
                        tooltip: 'Sync All Cross-Module Documents',
                        onPressed: () => ref
                            .read(documentsProvider.notifier)
                            .syncCrossModule(),
                      ),
                      IconButton(
                        icon: Icon(Icons.assignment_outlined,
                            color: textMuted, size: 20),
                        tooltip: 'Request Document',
                        onPressed: () => _showRequestDialog(context),
                      ),
                      IconButton(
                        icon: Badge.count(
                          count: state.requests
                              .where((r) => const {
                                    'new',
                                    'pending',
                                    'in progress'
                                  }.contains(r.status.trim().toLowerCase()))
                              .length,
                          isLabelVisible: state.requests.any((r) => const {
                                'new',
                                'pending',
                                'in progress'
                              }.contains(r.status.trim().toLowerCase())),
                          child: Icon(Icons.inventory_2_outlined,
                              color: textMuted, size: 20),
                        ),
                        tooltip: 'Review Document Requests',
                        onPressed: () =>
                            _showRequestsManagerDialog(context, state),
                      ),
                      IconButton(
                        icon: Icon(Icons.refresh_rounded,
                            color: textMuted, size: 20),
                        tooltip: 'Refresh Repository',
                        onPressed: () =>
                            ref.read(documentsProvider.notifier).init(),
                      ),
                      if (state.activeTab == 'trash') ...[
                        const SizedBox(width: 4),
                        OutlinedButton.icon(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: const Color(0xFFDC2626),
                            side: const BorderSide(
                                color: Color(0xFFDC2626), width: 1.2),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                          ),
                          onPressed: () => _confirmEmptyTrash(context),
                          icon: const Icon(Icons.delete_sweep_rounded,
                              size: 17),
                          label: const Text('Empty Trash',
                              style: TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 12)),
                        ),
                      ],
                      const SizedBox(width: 4),
                      ElevatedButton.icon(
                        style: ElevatedButton.styleFrom(
                          backgroundColor:
                              Theme.of(context).colorScheme.primary,
                          foregroundColor: Colors.white,
                          elevation: 1,
                          padding: EdgeInsets.symmetric(
                            horizontal: stackHeader ? 12 : 16,
                            vertical: stackHeader ? 10 : 12,
                          ),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10)),
                        ),
                        onPressed: () => _showUploadDialog(context, state),
                        icon: const Icon(Icons.cloud_upload_rounded, size: 18),
                        label: const Text(
                          'Upload Document',
                          style: TextStyle(
                            fontFamily: AppFonts.heading,
                            fontWeight: FontWeight.w700,
                            fontSize: 12.5,
                          ),
                        ),
                      ),
                    ],
                  );

                  if (stackHeader) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        titleRow,
                        const SizedBox(height: 8),
                        actionButtons,
                      ],
                    );
                  }

                  return Row(
                    children: [
                      Expanded(child: titleRow),
                      const SizedBox(width: 12),
                      actionButtons,
                    ],
                  );
                },
              ),
            );

            // ─── 2. KPI METRICS CARDS ROW ───
            final kpiWidget = Container(
              padding: EdgeInsets.fromLTRB(
                MediaQuery.sizeOf(context).width < 700 ? 14 : 20,
                10,
                MediaQuery.sizeOf(context).width < 700 ? 14 : 20,
                10,
              ),
              child: DocumentKpiCards(stats: state.stats, isDark: isDark),
            );

            // ─── 3. HORIZONTAL TABS SWITCHER (6 TABS) ───
            final tabsWidget = Container(
              padding: const EdgeInsets.symmetric(horizontal: 20),
              decoration: BoxDecoration(
                color: cardBg,
                border: Border(bottom: BorderSide(color: borderCol, width: 1)),
              ),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                child: Row(
                  children: _tabs.map((tab) {
                    final tabId = tab['id'] as String;
                    final isTabActive = state.activeTab == tabId;
                    return InkWell(
                      onTap: () =>
                          ref.read(documentsProvider.notifier).selectTab(tabId),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 12),
                        decoration: BoxDecoration(
                          border: Border(
                            bottom: BorderSide(
                              color: isTabActive
                                  ? Theme.of(context).colorScheme.primary
                                  : Colors.transparent,
                              width: 2.5,
                            ),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              tab['icon'] as IconData,
                              size: 16,
                              color: isTabActive
                                  ? Theme.of(context).colorScheme.primary
                                  : textMuted,
                            ),
                            const SizedBox(width: 8),
                            Text(
                              tab['label'] as String,
                              style: TextStyle(
                                fontFamily: AppFonts.heading,
                                fontSize: 13,
                                fontWeight: isTabActive
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isTabActive
                                    ? Theme.of(context).colorScheme.primary
                                    : textMuted,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }).toList(),
                ),
              ),
            );

            // ─── 4. MAIN 3-COLUMN WORKSPACE ───
            Widget buildDocumentArea(bool isWide, {required bool shrinkWrap}) {
              if (state.isLoading && state.documents.isEmpty) {
                return _buildLoadingSkeleton(context, isDark, isWide, shrinkWrap: shrinkWrap);
              }
              if (state.documents.isEmpty) {
                return Padding(
                  padding: shrinkWrap
                      ? const EdgeInsets.symmetric(vertical: 36)
                      : EdgeInsets.zero,
                  child: _buildEmptyState(context, state, textPrimary, textMuted),
                );
              }
              final content = state.isGridView
                  ? _buildGridView(context, state, isDark, isWide,
                      shrinkWrap: shrinkWrap)
                  : _buildTableView(context, state, cardBg, borderCol,
                      textPrimary, textMuted, isWide);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: shrinkWrap ? MainAxisSize.min : MainAxisSize.max,
                children: [
                  if (state.isLoading)
                    const LinearProgressIndicator(
                      minHeight: 2.5,
                      backgroundColor: Colors.transparent,
                    ),
                  if (shrinkWrap) content else Expanded(child: content),
                ],
              );
            }

            if (isMobileLayout) {
              return SingleChildScrollView(
                physics: const BouncingScrollPhysics(),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    headerWidget,
                    kpiWidget,
                    tabsWidget,
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Container(
                            margin: const EdgeInsets.only(bottom: 10),
                            child: Row(
                              children: [
                                OutlinedButton.icon(
                                  style: OutlinedButton.styleFrom(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    side: BorderSide(color: borderCol),
                                    backgroundColor: cardBg,
                                  ),
                                  icon: Icon(Icons.folder_open_rounded,
                                      size: 16,
                                      color: Theme.of(context)
                                          .colorScheme
                                          .primary),
                                  label: Text(
                                    state.activeFolderId != null
                                        ? '📁 ${state.allFoldersFlat.where((f) => f.id == state.activeFolderId).map((f) => f.name).firstOrNull ?? "Selected Folder"}'
                                        : '📁 All Folders',
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary),
                                  ),
                                  onPressed: () {
                                    showModalBottomSheet(
                                      context: context,
                                      isScrollControlled: true,
                                      backgroundColor: Colors.transparent,
                                      builder: (ctx) => Container(
                                        height:
                                            MediaQuery.of(context).size.height *
                                                0.75,
                                        decoration: BoxDecoration(
                                          color: cardBg,
                                          borderRadius:
                                              const BorderRadius.vertical(
                                                  top: Radius.circular(20)),
                                        ),
                                        child: FolderTreePanel(
                                          folders: state.folders,
                                          activeFolderId: state.activeFolderId,
                                          totalDocuments:
                                              state.stats.totalDocuments > 0
                                                  ? state.stats.totalDocuments
                                                  : state.totalRecords,
                                          stats: state.stats,
                                          onFolderSelected: (fId) {
                                            Navigator.of(ctx).pop();
                                            ref
                                                .read(
                                                    documentsProvider.notifier)
                                                .selectFolder(fId);
                                          },
                                          onNewFolder: () {
                                            Navigator.of(ctx).pop();
                                            _showNewFolderDialog(
                                                context, state);
                                          },
                                          onDeleteFolder: (f) {
                                            Navigator.of(ctx).pop();
                                            ref
                                                .read(
                                                    documentsProvider.notifier)
                                                .deleteFolder(f.id);
                                          },
                                          onShareFolder: (f) {
                                            Navigator.of(ctx).pop();
                                            _showShareFolderDialog(context, f);
                                          },
                                          isDark: isDark,
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                          BulkActionBar(
                            selectedCount: state.selectedDocumentIds.length,
                            isTrashTab: state.activeTab == 'trash',
                            onBulkMove: () {
                              String? targetFolderId;
                              showDialog(
                                context: context,
                                builder: (ctx) => StatefulBuilder(
                                  builder: (ctx, setDialogState) => AlertDialog(
                                    title:
                                        const Text('Move Selected Documents'),
                                    content: AppSearchableDropdownFormField<
                                        String?>.fromMenuItems(
                                      decoration: const InputDecoration(
                                          labelText: 'Target Folder',
                                          border: OutlineInputBorder()),
                                      items: [
                                        const DropdownMenuItem(
                                            value: null,
                                            child: Text('📁 My Drive (Root)')),
                                        ...state.allFoldersFlat
                                            .where((f) => f.canUpload)
                                            .map((f) => DropdownMenuItem(
                                                  value: f.id,
                                                  child: Text(
                                                      '📁 ${f.name}${f.isSharedWithMe ? " (Shared)" : ""}'),
                                                )),
                                      ],
                                      onChanged: (dest) {
                                        setDialogState(
                                            () => targetFolderId = dest);
                                      },
                                    ),
                                    actions: [
                                      TextButton(
                                          onPressed: () =>
                                              Navigator.of(ctx).pop(),
                                          child: const Text('Cancel')),
                                      ElevatedButton(
                                        style: ElevatedButton.styleFrom(
                                            backgroundColor: Theme.of(context)
                                                .colorScheme
                                                .primary,
                                            foregroundColor: Colors.white),
                                        onPressed: () {
                                          Navigator.of(ctx).pop();
                                          ref
                                              .read(documentsProvider.notifier)
                                              .bulkMove(targetFolderId);
                                        },
                                        child: const Text('Confirm Move'),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            },
                            onBulkShare: () =>
                                _showBulkShareDialog(context, state),
                            onBulkStar: () => ref
                                .read(documentsProvider.notifier)
                                .bulkStar(star: true),
                            onBulkDownload: () => ref
                                .read(documentsProvider.notifier)
                                .downloadBulkZip(),
                            onBulkTrash: () =>
                                _confirmBulkDelete(context, state),
                            onBulkRestore: () => ref
                                .read(documentsProvider.notifier)
                                .bulkRestore(),
                            onClear: () => ref
                                .read(documentsProvider.notifier)
                                .clearSelection(),
                          ),
                          _buildCenterToolbar(context, state, cardBg, borderCol,
                              textPrimary, textMuted),
                          const SizedBox(height: 12),
                          buildDocumentArea(false, shrinkWrap: true),
                          const SizedBox(height: 12),
                          _buildPaginationBar(context, state, cardBg, borderCol,
                              textPrimary, textMuted),
                        ],
                      ),
                    ),
                  ],
                ),
              );
            }

            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                headerWidget,
                kpiWidget,
                tabsWidget,
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final isWide = constraints.maxWidth >= 1150;

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            // ── LEFT PANEL: Folder Tree ──
                            if (!constraints.maxWidth.isNegative &&
                                constraints.maxWidth >= 700) ...[
                              FolderTreePanel(
                                folders: state.folders,
                                activeFolderId: state.activeFolderId,
                                totalDocuments: state.stats.totalDocuments > 0
                                    ? state.stats.totalDocuments
                                    : state.totalRecords,
                                stats: state.stats,
                                onFolderSelected: (fId) => ref
                                    .read(documentsProvider.notifier)
                                    .selectFolder(fId),
                                onNewFolder: () =>
                                    _showNewFolderDialog(context, state),
                                onDeleteFolder: (folder) => ref
                                    .read(documentsProvider.notifier)
                                    .deleteFolder(folder.id),
                                onShareFolder: (folder) =>
                                    _showShareFolderDialog(context, folder),
                                isDark: isDark,
                              ),
                              const SizedBox(width: 14),
                            ],

                            // ── CENTER PANEL: Documents Ledger / Grid / Table ──
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  // Bulk Action Toolbar (if selected)
                                  BulkActionBar(
                                    selectedCount:
                                        state.selectedDocumentIds.length,
                                    isTrashTab: state.activeTab == 'trash',
                                    onBulkMove: () {
                                      String? targetFolderId;
                                      showDialog(
                                        context: context,
                                        builder: (ctx) => StatefulBuilder(
                                          builder: (ctx, setDialogState) =>
                                              AlertDialog(
                                            title: const Text(
                                                'Move Selected Documents'),
                                            content:
                                                AppSearchableDropdownFormField<
                                                    String?>.fromMenuItems(
                                              decoration: const InputDecoration(
                                                  labelText: 'Target Folder',
                                                  border: OutlineInputBorder()),
                                              items: [
                                                const DropdownMenuItem(
                                                    value: null,
                                                    child: Text(
                                                        '📁 My Drive (Root)')),
                                                ...state.allFoldersFlat
                                                    .where((f) => f.canUpload)
                                                    .map((f) =>
                                                        DropdownMenuItem(
                                                          value: f.id,
                                                          child: Text(
                                                              '📁 ${f.name}${f.isSharedWithMe ? " (Shared)" : ""}'),
                                                        )),
                                              ],
                                              onChanged: (dest) {
                                                setDialogState(() =>
                                                    targetFolderId = dest);
                                              },
                                            ),
                                            actions: [
                                              TextButton(
                                                  onPressed: () =>
                                                      Navigator.of(ctx).pop(),
                                                  child: const Text('Cancel')),
                                              ElevatedButton(
                                                style: ElevatedButton.styleFrom(
                                                    backgroundColor:
                                                        Theme.of(context)
                                                            .colorScheme
                                                            .primary,
                                                    foregroundColor:
                                                        Colors.white),
                                                onPressed: () {
                                                  Navigator.of(ctx).pop();
                                                  ref
                                                      .read(documentsProvider
                                                          .notifier)
                                                      .bulkMove(targetFolderId);
                                                },
                                                child:
                                                    const Text('Confirm Move'),
                                              ),
                                            ],
                                          ),
                                        ),
                                      );
                                    },
                                    onBulkShare: () =>
                                        _showBulkShareDialog(context, state),
                                    onBulkStar: () => ref
                                        .read(documentsProvider.notifier)
                                        .bulkStar(star: true),
                                    onBulkDownload: () => ref
                                        .read(documentsProvider.notifier)
                                        .downloadBulkZip(),
                                    onBulkTrash: () =>
                                        _confirmBulkDelete(context, state),
                                    onBulkRestore: () => ref
                                        .read(documentsProvider.notifier)
                                        .bulkRestore(),
                                    onClear: () => ref
                                        .read(documentsProvider.notifier)
                                        .clearSelection(),
                                  ),

                                  // Center Toolbar (Search, Type Filter, Dept Filter, View Mode)
                                  _buildCenterToolbar(context, state, cardBg,
                                      borderCol, textPrimary, textMuted),

                                  const SizedBox(height: 12),

                                  // Document Content (Grid or Table)
                                  Expanded(
                                    child: buildDocumentArea(isWide,
                                        shrinkWrap: false),
                                  ),

                                  const SizedBox(height: 10),

                                  // Bottom Pagination Controls
                                  _buildPaginationBar(context, state, cardBg,
                                      borderCol, textPrimary, textMuted),
                                ],
                              ),
                            ),

                            // ── RIGHT PANEL: Document Preview & Details (on Wide Screens) ──
                            if (isWide) ...[
                              const SizedBox(width: 14),
                              DocumentPreviewPanel(
                                document: state.selectedDocument,
                                authToken: _cachedAuthToken,
                                onDownload: () => state.selectedDocument != null
                                    ? _downloadDocument(state.selectedDocument!)
                                    : null,
                                onShare: () => state.selectedDocument != null
                                    ? _showShareDialog(
                                        context, state.selectedDocument!, state)
                                    : null,
                                onFullscreen: () =>
                                    state.selectedDocument != null
                                        ? _openFullscreenPreview(
                                            context, state.selectedDocument!)
                                        : null,
                                onExternalOpen: () =>
                                    state.selectedDocument != null
                                        ? _openInTab(state.selectedDocument!)
                                        : null,
                                onOpenGoogleDocs: () =>
                                    state.selectedDocument != null
                                        ? _openLiveEditor(
                                            state.selectedDocument!, 'google')
                                        : null,
                                onOpenOfficeOnline: () =>
                                    state.selectedDocument != null
                                        ? _openLiveEditor(
                                            state.selectedDocument!, 'office')
                                        : null,
                                onRestore: () => state.selectedDocument != null
                                    ? ref
                                        .read(documentsProvider.notifier)
                                        .restoreDocument(
                                            state.selectedDocument!.id)
                                    : null,
                                onPermanentDelete: () =>
                                    state.selectedDocument != null
                                        ? _confirmDelete(
                                            context, state.selectedDocument!)
                                        : null,
                                onApprovalAction: (status, comments) =>
                                    state.selectedDocument != null
                                        ? (status == 'Pending'
                                            ? ref.read(documentsProvider.notifier).submitApproval(
                                                state.selectedDocument!.id,
                                                comments ?? 'Submitted for review')
                                            : ref.read(documentsProvider.notifier).reviewApproval(
                                                state.selectedDocument!.id,
                                                status: status,
                                                comments: comments))
                                        : null,
                                isDark: isDark,
                              ),
                            ],
                          ],
                        );
                      },
                    ),
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  // ─── Center Toolbar Widget (Responsive with zero overflow) ───
  Widget _buildCenterToolbar(
    BuildContext context,
    DocumentsState state,
    Color cardBg,
    Color borderCol,
    Color textPrimary,
    Color textMuted,
  ) {
    return LayoutBuilder(
      builder: (context, box) {
        final isTight = box.maxWidth < 650;

        final searchField = SizedBox(
          height: 38,
          child: TextField(
            controller: _searchController,
            decoration: InputDecoration(
              hintText: 'Search in Documents...',
              hintStyle: TextStyle(
                  fontFamily: AppFonts.body, fontSize: 12.5, color: textMuted),
              prefixIcon:
                  Icon(Icons.search_rounded, size: 18, color: textMuted),
              suffixIcon: _searchController.text.isNotEmpty
                  ? IconButton(
                      icon: const Icon(Icons.clear_rounded, size: 16),
                      padding: EdgeInsets.zero,
                      onPressed: () {
                        _searchController.clear();
                        ref.read(documentsProvider.notifier).setSearchQuery('');
                        setState(() {});
                      },
                    )
                  : null,
              contentPadding: EdgeInsets.zero,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
            ),
            style: TextStyle(
                fontFamily: AppFonts.body, fontSize: 12.5, color: textPrimary),
            onSubmitted: (q) =>
                ref.read(documentsProvider.notifier).setSearchQuery(q),
          ),
        );

        final isDark = Theme.of(context).brightness == Brightness.dark;

        final viewModeSwitcher = Container(
          height: 36,
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              IconButton(
                icon: Icon(Icons.grid_view_rounded,
                    size: 18,
                    color: state.isGridView
                        ? Theme.of(context).colorScheme.primary
                        : textMuted),
                tooltip: 'Grid View',
                padding: const EdgeInsets.symmetric(horizontal: 8),
                constraints: const BoxConstraints(),
                onPressed: () {
                  if (!state.isGridView)
                    ref.read(documentsProvider.notifier).toggleViewMode();
                },
              ),
              IconButton(
                icon: Icon(Icons.view_list_rounded,
                    size: 20,
                    color: !state.isGridView
                        ? Theme.of(context).colorScheme.primary
                        : textMuted),
                tooltip: 'Table View',
                padding: const EdgeInsets.symmetric(horizontal: 8),
                constraints: const BoxConstraints(),
                onPressed: () {
                  if (state.isGridView)
                    ref.read(documentsProvider.notifier).toggleViewMode();
                },
              ),
            ],
          ),
        );

        final typesDropdown = SizedBox(
          height: 38,
          width: 110,
          child: AppSearchableDropdownFormField<String>.fromMenuItems(
            key: ValueKey('docs_type_${state.selectedFileType}'),
            isExpanded: true,
            initialValue: state.selectedFileType,
            isDense: true,
            dropdownColor: cardBg,
            decoration: InputDecoration(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
            ),
            style: TextStyle(
                fontFamily: AppFonts.body, fontSize: 12, color: textPrimary),
            items: const [
              DropdownMenuItem(
                  value: 'All',
                  child: Text('All Types', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'PDF',
                  child: Text('PDF', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'DOCX',
                  child: Text('DOCX', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'XLSX',
                  child: Text('XLSX', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'JPG',
                  child: Text('JPG / PNG', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'PPTX',
                  child: Text('PPTX', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'TXT',
                  child: Text('TXT', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (val) => ref
                .read(documentsProvider.notifier)
                .setFileTypeFilter(val ?? 'All'),
          ),
        );

        final deptDropdown = SizedBox(
          height: 38,
          width: 135,
          child: AppSearchableDropdownFormField<String>.fromMenuItems(
            key: ValueKey('docs_dept_${state.selectedDepartment}'),
            isExpanded: true,
            initialValue: state.selectedDepartment,
            isDense: true,
            dropdownColor: cardBg,
            decoration: InputDecoration(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
            ),
            style: TextStyle(
                fontFamily: AppFonts.body, fontSize: 12, color: textPrimary),
            items: const [
              DropdownMenuItem(
                  value: 'All',
                  child:
                      Text('All Departments', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Academics',
                  child: Text('Academics', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Administration',
                  child:
                      Text('Administration', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Finance',
                  child: Text('Finance', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Examination',
                  child: Text('Examination', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'HR Management',
                  child:
                      Text('HR Management', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Hostel',
                  child: Text('Hostel', overflow: TextOverflow.ellipsis)),
              DropdownMenuItem(
                  value: 'Transport',
                  child: Text('Transport', overflow: TextOverflow.ellipsis)),
            ],
            onChanged: (val) => ref
                .read(documentsProvider.notifier)
                .setDepartmentFilter(val ?? 'All'),
          ),
        );

        final usersDropdown = SizedBox(
          height: 38,
          width: 135,
          child: AppSearchableDropdownFormField<String?>.fromMenuItems(
            key: ValueKey('docs_owner_${state.selectedOwnerId}'),
            isExpanded: true,
            initialValue: (state.selectedOwnerId == 'All' ||
                    state.selectedOwnerId.isEmpty)
                ? null
                : state.selectedOwnerId,
            isDense: true,
            dropdownColor: cardBg,
            decoration: InputDecoration(
              contentPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: borderCol)),
            ),
            style: TextStyle(
                fontFamily: AppFonts.body, fontSize: 12, color: textPrimary),
            items: [
              const DropdownMenuItem(
                  value: null,
                  child: Text('All Authors', overflow: TextOverflow.ellipsis)),
              ...state.instituteUsers.map((u) => DropdownMenuItem<String?>(
                    value: u['id']?.toString(),
                    child: Text(
                        u['full_name']?.toString() ??
                            u['name']?.toString() ??
                            'User',
                        overflow: TextOverflow.ellipsis),
                  )),
            ],
            onChanged: (val) =>
                ref.read(documentsProvider.notifier).setOwnerFilter(val),
          ),
        );

        final hasActiveFilter = state.selectedFileType != 'All' ||
            state.selectedDepartment != 'All' ||
            (state.selectedOwnerId != 'All' &&
                state.selectedOwnerId.isNotEmpty) ||
            state.searchQuery.isNotEmpty;

        final clearFiltersBtn = hasActiveFilter
            ? SizedBox(
                height: 36,
                child: OutlinedButton.icon(
                  onPressed: () {
                    _searchController.clear();
                    ref.read(documentsProvider.notifier).clearAllFilters();
                    setState(() {});
                  },
                  icon: const Icon(Icons.filter_alt_off_rounded, size: 15),
                  label: const Text('Clear Filters',
                      style:
                          TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    side: BorderSide(color: borderCol),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              )
            : null;

        if (isTight) {
          return Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: borderCol, width: 1),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(child: searchField),
                    const SizedBox(width: 8),
                    viewModeSwitcher,
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: typesDropdown),
                    const SizedBox(width: 8),
                    Expanded(child: deptDropdown),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(child: usersDropdown),
                    if (clearFiltersBtn != null) ...[
                      const SizedBox(width: 8),
                      clearFiltersBtn,
                    ],
                  ],
                ),
              ],
            ),
          );
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          decoration: BoxDecoration(
            color: cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: borderCol, width: 1),
          ),
          child: Row(
            children: [
              Expanded(child: searchField),
              const SizedBox(width: 8),
              typesDropdown,
              const SizedBox(width: 8),
              deptDropdown,
              const SizedBox(width: 8),
              usersDropdown,
              if (clearFiltersBtn != null) ...[
                const SizedBox(width: 8),
                clearFiltersBtn,
              ],
              const SizedBox(width: 8),
              viewModeSwitcher,
            ],
          ),
        );
      },
    );
  }

  void _openPreviewSheet(
      BuildContext context, DocumentModel doc, DocumentsState state) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        height: MediaQuery.of(context).size.height * 0.85,
        decoration: BoxDecoration(
          color: Theme.of(context).brightness == Brightness.dark
              ? const Color(0xFF1E293B)
              : Colors.white,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        ),
        padding: const EdgeInsets.all(16),
        child: DocumentPreviewPanel(
          document: doc,
          authToken: _cachedAuthToken,
          onDownload: () => _downloadDocument(doc),
          onShare: () {
            Navigator.of(ctx).pop();
            _showShareDialog(context, doc, state);
          },
          onFullscreen: () {
            Navigator.of(ctx).pop();
            _openFullscreenPreview(context, doc);
          },
          onExternalOpen: () => _openInTab(doc),
          onOpenGoogleDocs: () => _openLiveEditor(doc, 'google'),
          onOpenOfficeOnline: () => _openLiveEditor(doc, 'office'),
          onRestore: () {
            Navigator.of(ctx).pop();
            ref.read(documentsProvider.notifier).restoreDocument(doc.id);
          },
          onPermanentDelete: () {
            Navigator.of(ctx).pop();
            _confirmDelete(context, doc);
          },
          onApprovalAction: (status, comments) {
            Navigator.of(ctx).pop();
            if (status == 'Pending') {
              ref.read(documentsProvider.notifier).submitApproval(
                  doc.id, comments ?? 'Submitted for review');
            } else {
              ref
                  .read(documentsProvider.notifier)
                  .reviewApproval(doc.id, status: status, comments: comments);
            }
          },
          isDark: Theme.of(context).brightness == Brightness.dark,
        ),
      ),
    );
  }

  // ─── Grid View Builder ───
  Widget _buildGridView(
      BuildContext context, DocumentsState state, bool isDark, bool isWide,
      {bool shrinkWrap = false}) {
    return LayoutBuilder(
      builder: (context, constraints) {
        int crossAxisCount = 4;
        double aspect = 1.25;
        if (constraints.maxWidth < 600) {
          crossAxisCount = 1;
          aspect = 2.0;
        } else if (constraints.maxWidth < 800) {
          crossAxisCount = 2;
          aspect = 1.25;
        } else if (constraints.maxWidth < 1100) {
          crossAxisCount = 3;
          aspect = 1.25;
        }

        return GridView.builder(
          shrinkWrap: shrinkWrap,
          physics: shrinkWrap
              ? const NeverScrollableScrollPhysics()
              : const BouncingScrollPhysics(),
          gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: crossAxisCount,
            crossAxisSpacing: 12,
            mainAxisSpacing: 12,
            childAspectRatio: aspect,
          ),
          itemCount: state.documents.length,
          itemBuilder: (ctx, idx) {
            final doc = state.documents[idx];
            final isSelected = state.selectedDocument?.id == doc.id;
            final isBulkSelected = state.selectedDocumentIds.contains(doc.id);

            return DocumentGridCard(
              document: doc,
              isSelected: isSelected,
              isBulkSelected: isBulkSelected,
              onTap: () {
                ref.read(documentsProvider.notifier).selectDocument(doc);
                if (!isWide) _openPreviewSheet(context, doc, state);
              },
              onPreview: () {
                ref.read(documentsProvider.notifier).selectDocument(doc);
                if (!isWide) _openPreviewSheet(context, doc, state);
              },
              onOpenInTab: () => _openInTab(doc),
              onDownload: () => _downloadDocument(doc),
              onShare: () => _showShareDialog(context, doc, state),
              onToggleStar: () =>
                  ref.read(documentsProvider.notifier).toggleFavorite(doc.id),
              onVersions: () => _showVersionHistoryDialog(context, doc, state),
              onRestore: () =>
                  ref.read(documentsProvider.notifier).restoreDocument(doc.id),
              onDelete: () => _confirmDelete(context, doc),
              onSelectCheckbox: (_) => ref
                  .read(documentsProvider.notifier)
                  .toggleDocumentSelection(doc.id),
              isDark: isDark,
            );
          },
        );
      },
    );
  }

  // ─── Table View Builder ───
  Widget _buildTableView(
    BuildContext context,
    DocumentsState state,
    Color cardBg,
    Color borderCol,
    Color textPrimary,
    Color textMuted,
    bool isWide,
  ) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Container(
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderCol, width: 1),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SingleChildScrollView(
            child: ResizableDataTable(
              showCheckboxColumn: false,
              headingRowColor: WidgetStateProperty.all(
                  isDark ? const Color(0xFF1E293B) : const Color(0xFFF1F5F9)),
              headingTextStyle: TextStyle(
                fontFamily: AppFonts.heading,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                color: textPrimary,
              ),
              dataTextStyle: TextStyle(
                fontFamily: AppFonts.body,
                fontSize: 12,
                color: textPrimary,
              ),
              sortColumnIndex: switch (state.sortBy) {
                'name' => 1,
                'file_type' => 2,
                'category' => 3,
                'owner' => 4,
                'file_size' || 'size' => 5,
                'status' => 6,
                _ => null,
              },
              sortAscending: state.sortOrder == 'asc',
              dataRowColor: WidgetStateProperty.resolveWith<Color?>((states) {
                if (states.contains(WidgetState.selected)) {
                  return isDark
                      ? const Color(0xFF1E3A8A).withValues(alpha: 0.35)
                      : const Color(0xFFEFF6FF);
                }
                return isDark ? const Color(0xFF0F172A) : Colors.white;
              }),
              border: TableBorder(
                  horizontalInside: BorderSide(color: borderCol, width: 0.5)),
              columns: [
                DataColumn(
                  label: SizedBox(
                    width: 20,
                    height: 20,
                    child: Checkbox(
                      tristate: true,
                      value: state.documents.isNotEmpty &&
                              state.documents.every((d) =>
                                  state.selectedDocumentIds.contains(d.id))
                          ? true
                          : (state.documents.any((d) =>
                                  state.selectedDocumentIds.contains(d.id))
                              ? null
                              : false),
                      onChanged: (_) => ref
                          .read(documentsProvider.notifier)
                          .toggleSelectAll(),
                      activeColor: Theme.of(context).colorScheme.primary,
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(4)),
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    ),
                  ),
                ),
                DataColumn(
                  label: Text('Document Name',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('name', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                  label: Text('File Type',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('file_type', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                  label: Text('Category',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('category', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                  label: Text('Owner',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('owner', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                  label: Text('File Size',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('file_size', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                  label: Text('Status',
                      style: TextStyle(
                          fontWeight: FontWeight.w700, color: textPrimary)),
                  onSort: (_, asc) => ref
                      .read(documentsProvider.notifier)
                      .setSort('status', order: asc ? 'asc' : 'desc'),
                ),
                DataColumn(
                    label: Text('Actions',
                        style: TextStyle(
                            fontWeight: FontWeight.w700, color: textPrimary))),
              ],
              rows: state.documents.map((doc) {
                final isSelected = state.selectedDocument?.id == doc.id;
                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (_) {
                    ref.read(documentsProvider.notifier).selectDocument(doc);
                    if (!isWide) _openPreviewSheet(context, doc, state);
                  },
                  cells: [
                    DataCell(
                      SizedBox(
                        width: 20,
                        height: 20,
                        child: Checkbox(
                          value: state.selectedDocumentIds.contains(doc.id),
                          onChanged: (_) => ref
                              .read(documentsProvider.notifier)
                              .toggleDocumentSelection(doc.id),
                          activeColor: Theme.of(context).colorScheme.primary,
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(4)),
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                      ),
                    ),
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(doc.fileTypeIcon,
                              color: doc.fileTypeBadgeColor, size: 18),
                          const SizedBox(width: 8),
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 220),
                            child: Text(
                              doc.title,
                              style: TextStyle(
                                  fontFamily: AppFonts.heading,
                                  fontWeight: FontWeight.w700,
                                  color: textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (doc.isStarred) ...[
                            const SizedBox(width: 4),
                            const Icon(Icons.star_rounded,
                                size: 15, color: Color(0xFFF59E0B)),
                          ],
                        ],
                      ),
                    ),
                    DataCell(Text(doc.fileType,
                        style: TextStyle(color: textPrimary, fontSize: 12))),
                    DataCell(Text(doc.category.shortLabel,
                        style: TextStyle(color: textPrimary, fontSize: 12))),
                    DataCell(Text(doc.ownerName,
                        style: TextStyle(color: textPrimary, fontSize: 12))),
                    DataCell(Text(doc.fileSizeLabel,
                        style: TextStyle(color: textPrimary, fontSize: 12))),
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: isDark
                              ? const Color(0xFF064E3B)
                              : const Color(0xFFDCFCE7),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          doc.approvalStatus,
                          style: TextStyle(
                            color: isDark
                                ? const Color(0xFF34D399)
                                : const Color(0xFF16A34A),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (doc.allowDownload)
                            IconButton(
                              icon:
                                  const Icon(Icons.download_rounded, size: 16),
                              tooltip: 'Download',
                              onPressed: () => _downloadDocument(doc),
                            ),
                          IconButton(
                            icon: Icon(
                              _isCollaborativeDoc(doc)
                                  ? ((doc.fileType == 'PPTX' ||
                                          doc.fileType == 'PPT')
                                      ? Icons.slideshow_rounded
                                      : (doc.fileType == 'XLSX' ||
                                              doc.fileType == 'XLS' ||
                                              doc.fileType == 'CSV')
                                          ? Icons.table_chart_rounded
                                          : Icons.edit_note_rounded)
                                  : Icons.open_in_new_rounded,
                              size: 16,
                              color: _isCollaborativeDoc(doc)
                                  ? ((doc.fileType == 'PPTX' ||
                                          doc.fileType == 'PPT')
                                      ? const Color(0xFFF59E0B)
                                      : Theme.of(context).colorScheme.primary)
                                  : textMuted,
                            ),
                            tooltip: _isCollaborativeDoc(doc)
                                ? ((doc.fileType == 'PPTX' ||
                                        doc.fileType == 'PPT')
                                    ? 'Open Collaborative Slides in Tab'
                                    : (doc.fileType == 'XLSX' ||
                                            doc.fileType == 'XLS' ||
                                            doc.fileType == 'CSV')
                                        ? 'Open Collaborative Sheet in Tab'
                                        : 'Open Collaborative Document in Tab')
                                : 'Open in Tab',
                            onPressed: () => _openInTab(doc),
                          ),
                          PopupMenuButton<String>(
                            icon: Icon(Icons.more_vert_rounded,
                                size: 18, color: textMuted),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                  style: IconButton.styleFrom(minimumSize: const Size(28, 28), fixedSize: const Size(28, 28), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                            tooltip: 'All Actions',
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(10)),
                            onSelected: (val) {
                              switch (val) {
                                case 'preview':
                                  ref
                                      .read(documentsProvider.notifier)
                                      .selectDocument(doc);
                                  if (!isWide)
                                    _openPreviewSheet(context, doc, state);
                                  break;
                                case 'open_tab':
                                  _openInTab(doc);
                                  break;
                                case 'collab_editor':
                                  _openCollaborativeEditor(doc);
                                  break;
                                case 'copy_link':
                                  final liveUrl =
                                      '${AppConfig.baseUrl}/api/documents/${doc.id}/editor';
                                  Clipboard.setData(
                                      ClipboardData(text: liveUrl));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text(
                                          'Live Collaborative Editor link copied to clipboard!'),
                                      duration: Duration(seconds: 2),
                                      backgroundColor: Color(0xFF1E293B),
                                    ),
                                  );
                                  break;
                                case 'download':
                                  _downloadDocument(doc);
                                  break;
                                case 'share':
                                  _showShareDialog(context, doc, state);
                                  break;
                                case 'star':
                                  ref
                                      .read(documentsProvider.notifier)
                                      .toggleFavorite(doc.id);
                                  break;
                                case 'versions':
                                  _showVersionHistoryDialog(
                                      context, doc, state);
                                  break;
                                case 'restore':
                                  ref
                                      .read(documentsProvider.notifier)
                                      .restoreDocument(doc.id);
                                  break;
                                case 'delete':
                                  _confirmDelete(context, doc);
                                  break;
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(
                                value: 'preview',
                                child: Row(children: [
                                  Icon(Icons.visibility_outlined, size: 16),
                                  SizedBox(width: 8),
                                  Text('Preview')
                                ]),
                              ),
                              PopupMenuItem(
                                value: 'open_tab',
                                child: Row(children: [
                                  Icon(
                                    _isCollaborativeDoc(doc)
                                        ? ((doc.fileType == 'PPTX' ||
                                                doc.fileType == 'PPT')
                                            ? Icons.slideshow_rounded
                                            : (doc.fileType == 'XLSX' ||
                                                    doc.fileType == 'XLS' ||
                                                    doc.fileType == 'CSV')
                                                ? Icons.table_chart_rounded
                                                : Icons.edit_note_rounded)
                                        : Icons.open_in_new_rounded,
                                    size: 16,
                                    color: _isCollaborativeDoc(doc)
                                        ? ((doc.fileType == 'PPTX' ||
                                                doc.fileType == 'PPT')
                                            ? const Color(0xFFF59E0B)
                                            : Theme.of(context)
                                                .colorScheme
                                                .primary)
                                        : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(
                                    _isCollaborativeDoc(doc)
                                        ? ((doc.fileType == 'PPTX' ||
                                                doc.fileType == 'PPT')
                                            ? 'Open Collaborative Slides'
                                            : (doc.fileType == 'XLSX' ||
                                                    doc.fileType == 'XLS' ||
                                                    doc.fileType == 'CSV')
                                                ? 'Open Collaborative Sheet'
                                                : 'Open Collaborative Doc')
                                        : 'Open in New Tab',
                                    style: _isCollaborativeDoc(doc)
                                        ? TextStyle(
                                            color: (doc.fileType == 'PPTX' ||
                                                    doc.fileType == 'PPT')
                                                ? const Color(0xFFF59E0B)
                                                : Theme.of(context)
                                                    .colorScheme
                                                    .primary,
                                            fontWeight: FontWeight.w600,
                                          )
                                        : null,
                                  ),
                                ]),
                              ),
                              if (_isCollaborativeDoc(doc))
                                const PopupMenuItem(
                                  value: 'copy_link',
                                  child: Row(children: [
                                    Icon(Icons.link_rounded, size: 16),
                                    SizedBox(width: 8),
                                    Text('Copy Live Editor Link'),
                                  ]),
                                ),
                              if (doc.allowDownload)
                                const PopupMenuItem(
                                  value: 'download',
                                  child: Row(children: [
                                    Icon(Icons.download_rounded, size: 16),
                                    SizedBox(width: 8),
                                    Text('Download')
                                  ]),
                                ),
                              if (doc.canShare && !doc.isDeleted)
                                const PopupMenuItem(
                                  value: 'share',
                                  child: Row(children: [
                                    Icon(Icons.share_outlined, size: 16),
                                    SizedBox(width: 8),
                                    Text('Share')
                                  ]),
                                ),
                              PopupMenuItem(
                                value: 'star',
                                child: Row(children: [
                                  Icon(
                                      doc.isStarred
                                          ? Icons.star_border_rounded
                                          : Icons.star_rounded,
                                      size: 16),
                                  const SizedBox(width: 8),
                                  Text(doc.isStarred ? 'Unstar' : 'Star'),
                                ]),
                              ),
                              const PopupMenuItem(
                                value: 'versions',
                                child: Row(children: [
                                  Icon(Icons.history_rounded, size: 16),
                                  SizedBox(width: 8),
                                  Text('Version History')
                                ]),
                              ),
                              if (doc.isDeleted) ...[
                                const PopupMenuDivider(),
                                const PopupMenuItem(
                                  value: 'restore',
                                  child: Row(children: [
                                    Icon(Icons.restore_from_trash_rounded,
                                        size: 16, color: Color(0xFF16A34A)),
                                    SizedBox(width: 8),
                                    Text('Restore Document',
                                        style: TextStyle(
                                            color: Color(0xFF16A34A),
                                            fontWeight: FontWeight.w600)),
                                  ]),
                                ),
                              ],
                              if (doc.canDelete) ...[
                                const PopupMenuDivider(),
                                PopupMenuItem(
                                  value: 'delete',
                                  child: Row(children: [
                                    Icon(
                                        doc.isDeleted
                                            ? Icons.delete_forever_rounded
                                            : Icons.delete_outline_rounded,
                                        size: 16,
                                        color: Colors.red),
                                    const SizedBox(width: 8),
                                    Text(
                                        doc.isDeleted
                                            ? 'Delete Permanently'
                                            : 'Move to Trash',
                                        style:
                                            const TextStyle(color: Colors.red)),
                                  ]),
                                ),
                              ],
                            ],
                          ),
                        ],
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),
      ),
    );
  }

  // ─── Empty State Widget ───
  Widget _buildEmptyState(
    BuildContext context,
    DocumentsState state,
    Color textPrimary,
    Color textMuted,
  ) {
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            padding: const EdgeInsets.all(20),
            decoration: const BoxDecoration(
                color: Color(0xFFEFF6FF), shape: BoxShape.circle),
            child: Icon(Icons.folder_open_rounded,
                size: 48, color: Theme.of(context).colorScheme.primary),
          ),
          const SizedBox(height: 16),
          Text(
            state.activeTab == 'trash'
                ? 'Trash is Empty'
                : 'No Documents Found',
            style: TextStyle(
                fontFamily: AppFonts.heading,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                color: textPrimary),
          ),
          const SizedBox(height: 6),
          Text(
            state.activeTab == 'trash'
                ? 'Deleted documents will appear here before permanent cleanup.'
                : 'Upload or generate documents to start managing institutional files.',
            style: TextStyle(
                fontFamily: AppFonts.body, fontSize: 12, color: textMuted),
          ),
          const SizedBox(height: 16),
          if (state.activeTab != 'trash')
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  foregroundColor: Colors.white),
              onPressed: () => _showUploadDialog(context, state),
              icon: const Icon(Icons.cloud_upload_rounded, size: 16),
              label: const Text('Upload Document'),
            ),
        ],
      ),
    );
  }

  Widget _buildLoadingSkeleton(
    BuildContext context,
    bool isDark,
    bool isWide, {
    required bool shrinkWrap,
  }) {
    final skelBg = isDark ? Colors.white.withValues(alpha: 0.06) : const Color(0xFFE2E8F0);
    final cardBg = isDark ? const Color(0xFF1E293B) : Colors.white;
    final cols = isWide ? 3 : 2;
    return GridView.builder(
      shrinkWrap: shrinkWrap,
      physics: shrinkWrap ? const NeverScrollableScrollPhysics() : null,
      gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: cols,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
        childAspectRatio: 1.45,
      ),
      itemCount: 6,
      itemBuilder: (_, __) => Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: cardBg,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: skelBg),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(width: 40, height: 14, decoration: BoxDecoration(color: skelBg, borderRadius: BorderRadius.circular(4))),
            const SizedBox(height: 12),
            Container(width: double.infinity, height: 14, decoration: BoxDecoration(color: skelBg, borderRadius: BorderRadius.circular(4))),
            const SizedBox(height: 8),
            Container(width: 110, height: 11, decoration: BoxDecoration(color: skelBg, borderRadius: BorderRadius.circular(4))),
          ],
        ),
      ),
    );
  }

  // ─── Bottom Pagination Bar (Centralized Premium AppPaginationBar) ───
  Widget _buildPaginationBar(
    BuildContext context,
    DocumentsState state,
    Color cardBg,
    Color borderCol,
    Color textPrimary,
    Color textMuted,
  ) {
    if (state.isLoading && state.documents.isEmpty) {
      return const SizedBox.shrink();
    }
    return AppPaginationBar(
      currentPage: state.currentPage,
      totalItems: state.totalRecords,
      pageSize: state.pageSize,
      itemLabel: 'documents',
      pageSizes: const [8, 12, 24, 48, 96],
      onPageChanged: (page) =>
          ref.read(documentsProvider.notifier).loadDocuments(page: page),
      onPageSizeChanged: (val) =>
          ref.read(documentsProvider.notifier).setPageSize(val),
    );
  }
}
