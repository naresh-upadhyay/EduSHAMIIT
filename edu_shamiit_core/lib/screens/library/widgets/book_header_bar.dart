import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/utils/download_helper.dart';
import 'package:edu_shamiit_core/widgets/bulk_data_transfer_dialog.dart';
import '../../../../providers/role_provider.dart';
import '../providers/book_provider.dart';
import 'dialogs/add_edit_book_dialog.dart';
import 'dialogs/scan_book_dialog.dart';
import 'dialogs/bulk_operations_dialog.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';

class BookHeaderBar extends ConsumerWidget {
  const BookHeaderBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(bookProvider);
    final notifier = ref.read(bookProvider.notifier);
    final isLibraryAdmin = ref.watch(isLibraryAdminProvider);
    final isBulkAdmin = ref.watch(isBulkAdminProvider);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isDesktop = Responsive.isDesktop(context);

    return Container(
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 28 : 16,
        vertical: 16,
      ),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131B2E) : Colors.white,
        border: Border(
          bottom: BorderSide(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0),
          ),
        ),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final stackHeader = constraints.maxWidth < 700;
          final titleBlock = Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Flexible(
                    child: Text(
                      'Books',
                      style: TextStyle(
                        fontSize: isDesktop ? 24 : 20,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.5,
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                      ),
                    ),
                  ),
                  if (state.selectedStatus == 'ARCHIVED') ...[
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 3),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(
                            color: const Color(0xFFEF4444)
                                .withValues(alpha: 0.3)),
                      ),
                      child: const Text(
                        'ARCHIVED VIEW',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: Color(0xFFEF4444),
                          letterSpacing: 0.5,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Manage all library books, copies, availability and details.',
                style: TextStyle(
                  fontSize: isDesktop ? 13 : 12,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
                maxLines: stackHeader ? 2 : 1,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          );

          final actionsWrap = Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (isLibraryAdmin) ...[
                // Primary Add Book Button
                ElevatedButton.icon(
                  icon: const Icon(Icons.add_rounded, size: 18),
                  label: const Text(
                    'Add Book',
                    style:
                        TextStyle(fontWeight: FontWeight.w600, fontSize: 13.5),
                  ),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context)
                        .colorScheme
                        .primary, // Royal Purple / Indigo
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: EdgeInsets.symmetric(
                      horizontal: isDesktop ? 16 : 12,
                      vertical: isDesktop ? 12 : 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (_) => const AddEditBookDialog(),
                    );
                  },
                ),

                if (isDesktop && isBulkAdmin)
                  OutlinedButton.icon(
                    icon: const Icon(Icons.file_upload_outlined, size: 17),
                    label: const Text(
                      'Import / Templates',
                      style:
                          TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                    ),
                    style: OutlinedButton.styleFrom(
                      foregroundColor:
                          isDark ? Colors.white : const Color(0xFF334155),
                      backgroundColor:
                          isDark ? const Color(0xFF1E293B) : Colors.white,
                      side: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0),
                      ),
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                    onPressed: () {
                      showDialog(
                        context: context,
                        builder: (_) => BulkDataTransferDialog(
                          title: 'Library — Bulk Upload & Export',
                          subtitle:
                              'Download templates, bulk import Books or Library Members, and export your catalogue.',
                          icon: Icons.menu_book_rounded,
                          accentColor: Theme.of(context).colorScheme.primary,
                          entities: [
                            BulkTransferEntityConfig(
                              key: 'books',
                              label: 'Library Books',
                              templateEndpoint: '/library/books/template',
                              uploadEndpoint: '/library/books/import/upload',
                              exportEndpoint: '/library/books/export',
                              templateBaseFileName: 'library_books_template',
                              exportBaseFileName: 'library_books_export',
                              extraFormFields: const {'entity': 'books'},
                              extraExportQuery: {
                                if (state.searchQuery.isNotEmpty)
                                  'search': state.searchQuery,
                                if (state.selectedCategory != 'All Categories')
                                  'category': state.selectedCategory,
                                'status': state.selectedStatus,
                              },
                              sampleCsvText:
                                  'Title,Subtitle,Author,Publisher,Category,ISBN13,ISBN10,Year,Pages,Copies,Rack,Shelf,Price,Supplier\nConcepts of Physics Vol 1,,H.C. Verma,Bharati Bhawan,Science,978-8177091878,,2021,462,4,Rack A,Shelf 1,480.00,Academic Distributors',
                            ),
                            const BulkTransferEntityConfig(
                              key: 'members',
                              label: 'Library Members',
                              templateEndpoint: '/library/books/template',
                              uploadEndpoint: '/library/books/import/upload',
                              exportEndpoint: '/library/members/export/full',
                              templateBaseFileName: 'library_members_template',
                              exportBaseFileName: 'library_members_export',
                              extraFormFields: {'entity': 'members'},
                              extraExportQuery: {'entity': 'members'},
                              sampleCsvText:
                                  'Email,Phone,Admission Number,Membership Type,Borrowing Limit\naarav@shamiit.com,,,Student,3',
                            ),
                          ],
                          onImportSuccess: () {
                            notifier.loadStats();
                            notifier.loadFilterOptions();
                            notifier.loadBooks();
                          },
                        ),
                      );
                    },
                  ),
              ],

              // Export Button
              OutlinedButton.icon(
                icon: const Icon(Icons.file_download_outlined, size: 17),
                label: const Text(
                  'Export',
                  style: TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                ),
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      isDark ? Colors.white : const Color(0xFF334155),
                  backgroundColor:
                      isDark ? const Color(0xFF1E293B) : Colors.white,
                  side: BorderSide(
                    color: isDark
                        ? const Color(0xFF334155)
                        : const Color(0xFFE2E8F0),
                  ),
                  padding: EdgeInsets.symmetric(
                    horizontal: isDesktop ? 14 : 12,
                    vertical: isDesktop ? 12 : 10,
                  ),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                onPressed: () async {
                  try {
                    final api = ref.read(libraryApiServiceProvider);
                    final csv = await api.exportBooksCsv(
                      search: state.searchQuery,
                      category: state.selectedCategory,
                      status: state.selectedStatus,
                    );
                    await getDownloadHelper().downloadBytes(
                      utf8.encode(csv),
                      'library_books_export.csv',
                    );
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                          content: Text('Library catalogue CSV downloaded.'),
                          backgroundColor: Color(0xFF10B981),
                        ),
                      );
                    }
                  } catch (e) {
                    if (context.mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            content: Text('Export failed: $e'),
                            backgroundColor: Colors.red),
                      );
                    }
                  }
                },
              ),

              // More Options Menu (3 Dots)
              PopupMenuButton<String>(
                icon: Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                    color: isDark ? const Color(0xFF1E293B) : Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFE2E8F0),
                    ),
                  ),
                  child: Icon(
                    Icons.more_vert_rounded,
                    size: 18,
                    color: isDark ? Colors.white : const Color(0xFF334155),
                  ),
                ),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10)),
                color: isDark ? const Color(0xFF1E293B) : Colors.white,
                itemBuilder: (context) => [
                  PopupMenuItem(
                    value: 'scan',
                    child: Row(
                      children: [
                        Icon(Icons.qr_code_scanner_rounded,
                            size: 18,
                            color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 10),
                        const Text('Scan Barcode / QR',
                            style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                  if (!isDesktop) ...[
                    if (isBulkAdmin)
                      const PopupMenuItem(
                        value: 'import',
                        child: Row(
                          children: [
                            Icon(Icons.file_upload_outlined, size: 18),
                            SizedBox(width: 10),
                            Text('Import Books',
                                style: TextStyle(fontSize: 13)),
                          ],
                        ),
                      ),
                    const PopupMenuItem(
                      value: 'export',
                      child: Row(
                        children: [
                          Icon(Icons.file_download_outlined, size: 18),
                          SizedBox(width: 10),
                          Text('Export Books', style: TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                  if (state.selectedBookIds.isNotEmpty)
                    PopupMenuItem(
                      value: 'bulk',
                      child: Row(
                        children: [
                          const Icon(Icons.checklist_rounded,
                              size: 18, color: Color(0xFF3B82F6)),
                          const SizedBox(width: 10),
                          Text(
                              'Bulk Operations (${state.selectedBookIds.length})',
                              style: const TextStyle(fontSize: 13)),
                        ],
                      ),
                    ),
                  const PopupMenuItem(
                    value: 'refresh',
                    child: Row(
                      children: [
                        Icon(Icons.refresh_rounded, size: 18),
                        SizedBox(width: 10),
                        Text('Refresh Data', style: TextStyle(fontSize: 13)),
                      ],
                    ),
                  ),
                ],
                onSelected: (val) {
                  switch (val) {
                    case 'scan':
                      showDialog(
                          context: context,
                          builder: (_) => const ScanBookDialog());
                      break;
                    case 'import':
                      showDialog(
                        context: context,
                        builder: (_) => BulkDataTransferDialog(
                          title: 'Library Books — Bulk Upload & Export',
                          subtitle:
                              'Download templates, bulk import books/copies, or export your library catalogue.',
                          icon: Icons.menu_book_rounded,
                          accentColor: Theme.of(context).colorScheme.primary,
                          entities: [
                            BulkTransferEntityConfig(
                              key: 'books',
                              label: 'Library Books',
                              templateEndpoint: '/library/books/template',
                              uploadEndpoint: '/library/books/import/upload',
                              exportEndpoint: '/library/books/export',
                              templateBaseFileName: 'library_books_template',
                              exportBaseFileName: 'library_books_export',
                              extraExportQuery: {
                                if (state.searchQuery.isNotEmpty)
                                  'search': state.searchQuery,
                                if (state.selectedCategory != 'All Categories')
                                  'category': state.selectedCategory,
                                'status': state.selectedStatus,
                              },
                              sampleCsvText:
                                  'Title,Subtitle,Author,Publisher,Category,ISBN13,ISBN10,Year,Pages,Copies,Rack,Shelf,Price,Supplier\nConcepts of Physics Vol 1,,H.C. Verma,Bharati Bhawan,Science,978-8177091878,,2021,462,4,Rack A,Shelf 1,480.00,Academic Distributors',
                            ),
                          ],
                          onImportSuccess: () {
                            notifier.loadStats();
                            notifier.loadFilterOptions();
                            notifier.loadBooks();
                          },
                        ),
                      );
                      break;
                    case 'bulk':
                      showDialog(
                          context: context,
                          builder: (_) => const BulkOperationsDialog());
                      break;
                    case 'refresh':
                      notifier.loadStats();
                      notifier.loadFilterOptions();
                      notifier.loadBooks();
                      break;
                  }
                },
              ),
            ],
          );

          if (stackHeader) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                titleBlock,
                const SizedBox(height: 12),
                actionsWrap,
              ],
            );
          }

          return Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(child: titleBlock),
              const SizedBox(width: 12),
              actionsWrap,
            ],
          );
        },
      ),
    );
  }
}
