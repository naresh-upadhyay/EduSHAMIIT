import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'package:edu_shamiit_core/widgets/resizable_table.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/providers/role_provider.dart';
import '../models/book_models.dart';
import '../providers/book_provider.dart';
import 'dialogs/add_edit_book_dialog.dart';
import 'dialogs/add_copy_dialog.dart';
import 'dialogs/barcode_qr_dialog.dart';
import 'dialogs/ebook_reader_dialog.dart';
import 'dialogs/audiobook_player_dialog.dart';
import 'dialogs/videobook_player_dialog.dart';
import 'dialogs/request_digital_access_dialog.dart';
import 'dialogs/raise_book_issue_request_dialog.dart';
import 'dialogs/bulk_operations_dialog.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import 'package:edu_shamiit_core/config/app_config.dart';
import 'package:edu_shamiit_core/theme/app_scroll_behavior.dart';

class BookTable extends ConsumerStatefulWidget {
  const BookTable({super.key});

  @override
  ConsumerState<BookTable> createState() => _BookTableState();
}

class _BookTableState extends ConsumerState<BookTable> {
  final ScrollController _horizontalScrollCtrl = ScrollController();

  @override
  void dispose() {
    _horizontalScrollCtrl.dispose();
    super.dispose();
  }

  void _openDigitalViewer(BuildContext context, BookModel book) async {
    final notifier = ref.read(bookProvider.notifier);

    // If book requires permission and user does not have active approved access
    if (book.requiresPermission && book.userPermissionStatus != 'APPROVED') {
      final requested = await RequestDigitalAccessDialog.show(context, book);
      if (requested == true) {
        notifier.loadBooks();
      }
      return;
    }

    // Fetch expiring stream token
    try {
      final tokenRes = await notifier.fetchDigitalStreamToken(book.id);
      if (!mounted) return;
      final data = tokenRes['data'] as Map<String, dynamic>? ?? {};
      final token = data['token']?.toString() ?? '';
      final watermark =
          data['watermark_text']?.toString() ?? 'EduSHAMIIT Digital Library';

      if (book.isAudiobook) {
        AudiobookPlayerDialog.show(context,
            book: book, streamToken: token, watermarkText: watermark);
      } else if (book.isVideoBook) {
        VideobookPlayerDialog.show(context,
            book: book, streamToken: token, watermarkText: watermark);
      } else {
        EbookReaderDialog.show(context,
            book: book, streamToken: token, watermarkText: watermark);
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Access restricted: $e'),
            backgroundColor: Colors.red),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(bookProvider);
    final notifier = ref.read(bookProvider.notifier);
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final isDesktop = Responsive.isDesktop(context);

    // Top Layout Toolbar: Format Pills + Table/Cards View Toggle (Always Visible)
    return Column(
      children: [
        // Sub-filter & View Mode Bar
        Container(
          margin: EdgeInsets.symmetric(
              horizontal: isDesktop ? 28 : 16, vertical: 6),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: isDark ? const Color(0xFF131B2E) : Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
                color:
                    isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
          ),
          child: Row(
            children: [
              // Format Filter Pills
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      _formatFilterPill('ALL', 'All Formats', Icons.apps, state,
                          notifier, isDark),
                      const SizedBox(width: 8),
                      _formatFilterPill('PHYSICAL', 'Physical Books',
                          Icons.menu_book, state, notifier, isDark),
                      const SizedBox(width: 8),
                      _formatFilterPill('EBOOK', 'eBooks (PDF/ePub)',
                          Icons.picture_as_pdf, state, notifier, isDark),
                      const SizedBox(width: 8),
                      _formatFilterPill('AUDIOBOOK', 'Audiobooks',
                          Icons.headphones, state, notifier, isDark),
                      const SizedBox(width: 8),
                      _formatFilterPill('VIDEOBOOK', 'Video Books',
                          Icons.play_circle_fill, state, notifier, isDark),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // View Mode Toggle (Table vs Cards)
              Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                  color: isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF1F5F9),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Row(
                  children: [
                    _viewModeButton('TABLE', Icons.table_rows,
                        state.viewMode == 'TABLE', notifier, isDark),
                    _viewModeButton('CARDS', Icons.grid_view_rounded,
                        state.viewMode == 'CARDS', notifier, isDark),
                  ],
                ),
              ),
            ],
          ),
        ),

        // Main Content Area: Loading / Empty / Content
        if (state.isLoading && state.books.isNotEmpty)
          Padding(
            padding: EdgeInsets.symmetric(horizontal: isDesktop ? 28 : 16),
            child: const LinearProgressIndicator(minHeight: 2.5),
          ),
        if (state.isLoading && state.books.isEmpty)
          Container(
            margin: EdgeInsets.symmetric(
                horizontal: isDesktop ? 28 : 16, vertical: 10),
            padding: const EdgeInsets.all(48),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF131B2E) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0)),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(
                      color: Theme.of(context).colorScheme.primary,
                      strokeWidth: 3),
                  const SizedBox(height: 16),
                  const Text('Loading library books catalogue...',
                      style: TextStyle(fontSize: 13, color: Color(0xFF94A3B8))),
                ],
              ),
            ),
          )
        else if (state.books.isEmpty)
          Container(
            margin: EdgeInsets.symmetric(
                horizontal: isDesktop ? 28 : 16, vertical: 10),
            padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 48),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF131B2E) : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0)),
            ),
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.search_off_rounded,
                      size: 48,
                      color: isDark
                          ? const Color(0xFF475569)
                          : const Color(0xFFCBD5E1)),
                  const SizedBox(height: 12),
                  Text(
                    state.searchQuery.isNotEmpty
                        ? 'No books matching "${state.searchQuery}"'
                        : 'No books found in this catalogue view',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF1E293B),
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Try adjusting your search terms, categories, or filter options.',
                    style: TextStyle(
                        fontSize: 13,
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B)),
                  ),
                  const SizedBox(height: 16),
                  OutlinedButton.icon(
                    icon: const Icon(Icons.clear_all_rounded, size: 16),
                    label: const Text('Clear All Filters'),
                    onPressed: () => notifier.clearFilters(),
                  ),
                ],
              ),
            ),
          )
        else
          state.viewMode == 'CARDS'
              ? _buildSmartCardsGrid(state, notifier, isDark, isDesktop)
              : _buildEnterpriseTable(state, notifier, isDark, isDesktop),
      ],
    );
  }

  Widget _viewModeButton(String mode, IconData icon, bool isSelected,
      BookNotifier notifier, bool isDark) {
    return GestureDetector(
      onTap: () => notifier.setViewMode(mode),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primary
              : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
        ),
        child: Icon(
          icon,
          size: 16,
          color: isSelected
              ? Colors.white
              : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
        ),
      ),
    );
  }

  Widget _formatFilterPill(String filterKey, String label, IconData icon,
      BookState state, BookNotifier notifier, bool isDark) {
    final isSelected = state.selectedFormatFilter == filterKey;
    return InkWell(
      onTap: () => notifier.setFormatFilter(filterKey),
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected
              ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.15)
              : (isDark ? const Color(0xFF1E293B) : const Color(0xFFF8FAFC)),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: isSelected
                ? Theme.of(context).colorScheme.primary
                : (isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
            width: isSelected ? 1.5 : 1,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 14,
              color: isSelected
                  ? Theme.of(context).colorScheme.primary
                  : (isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected
                    ? Theme.of(context).colorScheme.primary
                    : (isDark
                        ? const Color(0xFFCBD5E1)
                        : const Color(0xFF334155)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 1. Smart Cards Layout Grid
  Widget _buildSmartCardsGrid(
      BookState state, BookNotifier notifier, bool isDark, bool isDesktop) {
    return Container(
      margin:
          EdgeInsets.symmetric(horizontal: isDesktop ? 28 : 16, vertical: 6),
      child: Column(
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final w = constraints.maxWidth;
              final crossAxisCount =
                  w >= 1100 ? 4 : (w >= 760 ? 3 : (w >= 480 ? 2 : 1));
              final aspectRatio = w < 480 ? 1.15 : 0.72;
              return GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: state.books.length,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: crossAxisCount,
                  crossAxisSpacing: 16,
                  mainAxisSpacing: 16,
                  childAspectRatio: aspectRatio,
                ),
                itemBuilder: (context, idx) {
                  final book = state.books[idx];
                  return _buildBookCard(book, notifier, isDark);
                },
              );
            },
          ),
          const SizedBox(height: 16),
          _buildPaginationFooter(state, notifier, isDark, isDesktop),
        ],
      ),
    );
  }

  Widget _buildBookCard(BookModel book, BookNotifier notifier, bool isDark) {
    Color formatColor = const Color(0xFF6366F1);
    IconData formatIcon = Icons.menu_book;
    String formatLabel = book.bookTypeName;

    if (book.isAudiobook) {
      formatColor = Colors.purple;
      formatIcon = Icons.headphones;
    } else if (book.isVideoBook) {
      formatColor = Colors.red;
      formatIcon = Icons.play_circle_filled;
    } else if (book.isEBook) {
      formatColor = const Color(0xFF10B981);
      formatIcon = Icons.picture_as_pdf;
    }

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131B2E) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
              color: Colors.black.withValues(alpha: isDark ? 0.25 : 0.04),
              blurRadius: 12,
              offset: const Offset(0, 4)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Top Cover Area
          Expanded(
            flex: 5,
            child: Stack(
              children: [
                Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: formatColor.withValues(alpha: 0.08),
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(16)),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: book.coverUrl != null && book.coverUrl!.isNotEmpty
                      ? Image.network(
                          AppConfig.resolveUrl(book.coverUrl!),
                          fit: BoxFit.cover,
                          width: double.infinity,
                          errorBuilder: (ctx, err, stack) => Center(
                            child: Icon(formatIcon,
                                size: 48,
                                color: formatColor.withValues(alpha: 0.5)),
                          ),
                        )
                      : Center(
                          child: Icon(formatIcon,
                              size: 48,
                              color: formatColor.withValues(alpha: 0.5)),
                        ),
                ),

                // Format Badge
                Positioned(
                  top: 10,
                  left: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                    decoration: BoxDecoration(
                      color: formatColor,
                      borderRadius: BorderRadius.circular(6),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withValues(alpha: 0.2),
                            blurRadius: 4)
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(formatIcon, size: 12, color: Colors.white),
                        const SizedBox(width: 4),
                        Text(
                          formatLabel,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 10,
                              fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ),

                // Visibility Badge
                Positioned(
                  top: 10,
                  right: 10,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                    decoration: BoxDecoration(
                      color: book.requiresPermission
                          ? Colors.amber[700]
                          : const Color(0xFF10B981),
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: Text(
                      book.requiresPermission ? 'RESTRICTED' : 'OPEN ACCESS',
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: 9,
                          fontWeight: FontWeight.w800),
                    ),
                  ),
                ),
              ],
            ),
          ),

          // Bottom Meta & Action
          Expanded(
            flex: 4,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        book.title,
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                          fontSize: 14,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 2),
                      Text(
                        book.author,
                        style: TextStyle(
                            fontSize: 12,
                            color: isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      const SizedBox(height: 4),
                      Row(
                        children: [
                          const Icon(Icons.star_rounded,
                              size: 14, color: Colors.amber),
                          const SizedBox(width: 3),
                          Text(
                            book.formattedRating,
                            style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isDark
                                    ? Colors.white
                                    : const Color(0xFF1E293B)),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            '• ${book.readCount + book.listenCount + book.watchCount} views',
                            style: TextStyle(
                                fontSize: 11,
                                color: isDark
                                    ? const Color(0xFF64748B)
                                    : const Color(0xFF94A3B8)),
                          ),
                        ],
                      ),
                    ],
                  ),

                  // Smart Action Button
                  SizedBox(
                    width: double.infinity,
                    height: 32,
                    child: (book.hasBothEditions && book.isUnrestrictedDigital)
                        ? Row(
                            children: [
                              Expanded(
                                child: ElevatedButton.icon(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: formatColor,
                                    foregroundColor: Colors.white,
                                    elevation: 0,
                                    padding: EdgeInsets.zero,
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () =>
                                      _openDigitalViewer(context, book),
                                  icon: Icon(
                                    book.isAudiobook
                                        ? Icons.headphones
                                        : (book.isVideoBook
                                            ? Icons.play_arrow
                                            : Icons.auto_stories),
                                    size: 13,
                                  ),
                                  label: Text(
                                    book.isAudiobook
                                        ? 'Listen'
                                        : (book.isVideoBook ? 'Watch' : 'Read'),
                                    style: const TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: OutlinedButton(
                                  style: OutlinedButton.styleFrom(
                                    padding: EdgeInsets.zero,
                                    side: BorderSide(
                                        color: isDark
                                            ? const Color(0xFF334155)
                                            : const Color(0xFFCBD5E1)),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                  ),
                                  onPressed: () =>
                                      notifier.selectBookForDrawer(book.id),
                                  child: Text(
                                    '${book.availableCopies} Copies',
                                    style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w600,
                                        color: isDark
                                            ? Colors.white
                                            : const Color(0xFF334155)),
                                  ),
                                ),
                              ),
                            ],
                          )
                        : (book.hasDigitalEdition && book.isUnrestrictedDigital)
                            ? ElevatedButton.icon(
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: formatColor,
                                  foregroundColor: Colors.white,
                                  elevation: 0,
                                  padding: EdgeInsets.zero,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: () =>
                                    _openDigitalViewer(context, book),
                                icon: Icon(
                                  book.isAudiobook
                                      ? Icons.headphones
                                      : (book.isVideoBook
                                          ? Icons.play_arrow
                                          : Icons.auto_stories),
                                  size: 14,
                                ),
                                label: Text(
                                  book.isAudiobook
                                      ? 'Listen Now'
                                      : (book.isVideoBook
                                          ? 'Watch Lecture'
                                          : 'Read Now'),
                                  style: const TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700),
                                ),
                              )
                            : OutlinedButton(
                                style: OutlinedButton.styleFrom(
                                  padding: EdgeInsets.zero,
                                  side: BorderSide(
                                      color: isDark
                                          ? const Color(0xFF334155)
                                          : const Color(0xFFCBD5E1)),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                ),
                                onPressed: () =>
                                    notifier.selectBookForDrawer(book.id),
                                child: Text(
                                  book.hasPhysicalEdition
                                      ? '${book.availableCopies} Available'
                                      : (book.hasDigitalEdition
                                          ? 'Restricted Access'
                                          : 'View Details'),
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF334155)),
                                ),
                              ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 2. Enterprise Table View
  Widget _buildEnterpriseTable(
      BookState state, BookNotifier notifier, bool isDark, bool isDesktop) {
    final isLibraryAdmin = ref.watch(isLibraryAdminProvider);
    return Container(
      margin:
          EdgeInsets.symmetric(horizontal: isDesktop ? 28 : 16, vertical: 6),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131B2E) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? const Color(0xFF1E293B) : const Color(0xFFE2E8F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.02),
            blurRadius: 10,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (isLibraryAdmin && state.selectedBookIds.isNotEmpty)
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  decoration: BoxDecoration(
                    color: isDark
                        ? const Color(0xFF1E1B4B)
                        : const Color(0xFFEEF2FF),
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(12)),
                    border: Border(
                      bottom: BorderSide(
                        color: isDark
                            ? const Color(0xFF312E81)
                            : const Color(0xFFC7D2FE),
                      ),
                    ),
                  ),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 12,
                    runSpacing: 8,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.checklist_rounded,
                              size: 18,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 8),
                          Text(
                            '${state.selectedBookIds.length} book(s) selected',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF312E81),
                            ),
                          ),
                        ],
                      ),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ElevatedButton.icon(
                            onPressed: () {
                              showDialog(
                                context: context,
                                builder: (_) => const BulkOperationsDialog(),
                              );
                            },
                            icon: const Icon(Icons.tune_rounded, size: 16),
                            label: const Text('Bulk Operations',
                                style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w600)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              foregroundColor: Colors.white,
                              elevation: 0,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                            ),
                          ),
                          const SizedBox(width: 8),
                          TextButton(
                            onPressed: notifier.clearSelection,
                            child: const Text('Clear Selection'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ResizableFlexTable(
                storageKey: 'library_books_table',
                headerHeight: 46,
                leadingWidth: isLibraryAdmin ? 44 : 0,
                headerColor: isDark
                    ? const Color(0xFF0F172A).withValues(alpha: 0.6)
                    : const Color(0xFFF8FAFC),
                divider: Divider(
                    height: 1,
                    thickness: 1,
                    color: isDark
                        ? const Color(0xFF1E293B)
                        : const Color(0xFFE2E8F0)),
                leadingHeader: isLibraryAdmin
                    ? Center(
                        child: Checkbox(
                          value: state.books.isNotEmpty &&
                              state.books.every(
                                  (b) => state.selectedBookIds.contains(b.id)),
                          onChanged: (_) => notifier.selectAllCurrentPage(),
                        ),
                      )
                    : null,
                leadingCellBuilder: isLibraryAdmin
                    ? (context, idx) {
                        final book = state.books[idx];
                        final isSelected =
                            state.selectedBookIds.contains(book.id);
                        return Center(
                          child: Checkbox(
                            value: isSelected,
                            onChanged: (_) =>
                                notifier.toggleBookSelection(book.id),
                          ),
                        );
                      }
                    : null,
                columns: const [
                  ResizableFlexColumn(key: 'title', flex: 32, initialWidth: 260, minWidth: 150),
                  ResizableFlexColumn(key: 'author', flex: 16, initialWidth: 140, minWidth: 90),
                  ResizableFlexColumn(key: 'category', flex: 14, initialWidth: 130, minWidth: 88),
                  ResizableFlexColumn(key: 'access', flex: 16, initialWidth: 135, minWidth: 96),
                  ResizableFlexColumn(key: 'copies', flex: 8, initialWidth: 74, minWidth: 56),
                  ResizableFlexColumn(key: 'available', flex: 8, initialWidth: 80, minWidth: 60),
                  ResizableFlexColumn(key: 'status', flex: 10, initialWidth: 96, minWidth: 72),
                  ResizableFlexColumn(key: 'actions', flex: 16, initialWidth: 195, minWidth: 140, resizable: false),
                ],
                headerCellsBuilder: (context, widths) => [
                  _buildSortableHeaderCell(
                      'Book Title & Format', 'title', state, notifier, isDark),
                  _buildSortableHeaderCell(
                      'Author', 'author', state, notifier, isDark),
                  _buildSortableHeaderCell(
                      'Category / Subject', 'category', state, notifier, isDark),
                  _buildHeaderCell('Access / DRM', isDark),
                  _buildSortableHeaderCell(
                      'Copies', 'total_copies', state, notifier, isDark),
                  _buildSortableHeaderCell(
                      'Available', 'available_copies', state, notifier, isDark),
                  _buildHeaderCell('Status', isDark),
                  _buildHeaderCell('Actions', isDark,
                      alignment: Alignment.centerRight),
                ],
                rowCount: state.books.length,
                rowWrapper: (context, idx, rowWidget) {
                  final book = state.books[idx];
                  final isDrawerActive =
                      state.selectedBook?.id == book.id && state.isDrawerOpen;
                  final isSelected = state.selectedBookIds.contains(book.id);
                  return Container(
                    decoration: BoxDecoration(
                      color: isSelected
                          ? Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: isDark ? 0.14 : 0.05)
                          : (isDrawerActive
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: isDark ? 0.16 : 0.06)
                              : Colors.transparent),
                      border: Border(
                          bottom: BorderSide(
                              color: isDark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFF1F5F9))),
                    ),
                    child: Material(
                      color: Colors.transparent,
                      child: InkWell(
                        hoverColor: Theme.of(context)
                            .colorScheme
                            .primary
                            .withValues(alpha: isDark ? 0.08 : 0.03),
                        onTap: () => notifier.selectBookForDrawer(book.id),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: rowWidget,
                        ),
                      ),
                    ),
                  );
                },
                rowCellsBuilder: (context, idx, widths) => _buildTableRowCells(
                    state.books[idx], state, notifier, isDark, isLibraryAdmin),
              ),
              Divider(
                  height: 1,
                  thickness: 1,
                  color: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFE2E8F0)),
              _buildPaginationFooter(state, notifier, isDark, isDesktop),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTableHeader(BookState state, BookNotifier notifier, bool isDark,
      bool isLibraryAdmin) {
    final allSelected = state.books.isNotEmpty &&
        state.books.every((b) => state.selectedBookIds.contains(b.id));
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: isDark
            ? const Color(0xFF0F172A).withValues(alpha: 0.6)
            : const Color(0xFFF8FAFC),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(12)),
      ),
      child: Row(
        children: [
          if (isLibraryAdmin) ...[
            SizedBox(
              width: 28,
              child: Checkbox(
                value: allSelected,
                onChanged: (_) => notifier.selectAllCurrentPage(),
              ),
            ),
            const SizedBox(width: 8),
          ],
          Expanded(
              flex: 32,
              child: _buildSortableHeaderCell(
                  'Book Title & Format', 'title', state, notifier, isDark)),
          const SizedBox(width: 12),
          Expanded(
              flex: 16,
              child: _buildSortableHeaderCell(
                  'Author', 'author', state, notifier, isDark)),
          const SizedBox(width: 12),
          Expanded(
              flex: 14,
              child: _buildSortableHeaderCell(
                  'Category / Subject', 'category', state, notifier, isDark)),
          const SizedBox(width: 12),
          Expanded(flex: 16, child: _buildHeaderCell('Access / DRM', isDark)),
          const SizedBox(width: 12),
          Expanded(
              flex: 8,
              child: _buildSortableHeaderCell(
                  'Copies', 'total_copies', state, notifier, isDark)),
          const SizedBox(width: 12),
          Expanded(
              flex: 8,
              child: _buildSortableHeaderCell(
                  'Available', 'available_copies', state, notifier, isDark)),
          const SizedBox(width: 12),
          Expanded(flex: 10, child: _buildHeaderCell('Status', isDark)),
          const SizedBox(width: 12),
          SizedBox(
              width: 195,
              child: _buildHeaderCell('Actions', isDark,
                  alignment: Alignment.centerRight)),
        ],
      ),
    );
  }

  Widget _buildSortableHeaderCell(
    String label,
    String sortKey,
    BookState state,
    BookNotifier notifier,
    bool isDark,
  ) {
    final isCurrent = state.sortBy == sortKey;
    final isAsc = state.sortOrder.toUpperCase() == 'ASC';
    return InkWell(
      onTap: () {
        final nextOrder = isCurrent && isAsc ? 'DESC' : 'ASC';
        notifier.setSorting(sortKey, nextOrder);
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: isCurrent
                    ? Theme.of(context).colorScheme.primary
                    : (isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B)),
                letterSpacing: 0.2,
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 3),
          Icon(
            isCurrent
                ? (isAsc
                    ? Icons.arrow_upward_rounded
                    : Icons.arrow_downward_rounded)
                : Icons.unfold_more_rounded,
            size: 13,
            color: isCurrent
                ? Theme.of(context).colorScheme.primary
                : const Color(0xFF94A3B8),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderCell(String label, bool isDark,
      {Alignment alignment = Alignment.centerLeft}) {
    return Align(
      alignment: alignment,
      child: Text(
        label,
        style: TextStyle(
          fontSize: 12,
          fontWeight: FontWeight.w600,
          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
          letterSpacing: 0.2,
        ),
      ),
    );
  }

  List<Widget> _buildTableRowCells(BookModel book, BookState state,
      BookNotifier notifier, bool isDark, bool isLibraryAdmin) {
    final isDrawerActive =
        state.selectedBook?.id == book.id && state.isDrawerOpen;
    Color formatColor = const Color(0xFF6366F1);
    if (book.isAudiobook) {
      formatColor = const Color(0xFF9333EA);
    } else if (book.isVideoBook) {
      formatColor = const Color(0xFFEF4444);
    } else if (book.isEBook) {
      formatColor = const Color(0xFF10B981);
    }

    return [
      Row(
        children: [
          _buildCoverThumbnail(book, isDark),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  book.title,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: formatColor.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(4),
                      ),
                      child: Text(
                        book.bookTypeName,
                        style: TextStyle(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: formatColor),
                      ),
                    ),
                    if (book.rating > 0) ...[
                      const SizedBox(width: 6),
                      const Icon(Icons.star, size: 12, color: Colors.amber),
                      const SizedBox(width: 2),
                      Text(book.rating.toStringAsFixed(1),
                          style: const TextStyle(
                              fontSize: 11, fontWeight: FontWeight.w700)),
                    ],
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
      Text(
        book.author,
        style: TextStyle(
          fontSize: 13,
          color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      Text(
        book.categoryName,
        style: TextStyle(
          fontSize: 12.5,
          color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
        ),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        decoration: BoxDecoration(
          color: book.requiresPermission
              ? Colors.amber.withValues(alpha: 0.15)
              : const Color(0xFF10B981).withValues(alpha: 0.15),
          borderRadius: BorderRadius.circular(4),
        ),
        child: Text(
          book.requiresPermission ? '🔒 Permission Req.' : '🌐 Open Access',
          style: TextStyle(
            fontSize: 10.5,
            fontWeight: FontWeight.w700,
            color: book.requiresPermission
                ? Colors.amber[800]
                : const Color(0xFF10B981),
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
      Text(
        '${book.totalCopies}',
        style: TextStyle(
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
          color: isDark ? Colors.white : const Color(0xFF0F172A),
        ),
      ),
      Row(
        children: [
          Container(
            width: 7,
            height: 7,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: book.availableCopies > 0
                  ? const Color(0xFF10B981)
                  : const Color(0xFFEF4444),
            ),
          ),
          const SizedBox(width: 5),
          Text(
            '${book.availableCopies}',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w700,
              color: book.availableCopies > 0
                  ? const Color(0xFF10B981)
                  : const Color(0xFFEF4444),
            ),
          ),
        ],
      ),
      _buildStatusPill(book, isDark),
      Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          IconButton(
            icon: const Icon(Icons.visibility_outlined, size: 18),
            tooltip: 'View Details',
            color: isDrawerActive
                ? Theme.of(context).colorScheme.primary
                : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
            onPressed: () => notifier.selectBookForDrawer(book.id),
            splashRadius: 18,
            constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
            padding: EdgeInsets.zero,
          ),
          if (book.hasDigitalEdition &&
              (book.isUnrestrictedDigital || isLibraryAdmin))
            IconButton(
              icon: Icon(
                book.isAudiobook
                    ? Icons.headphones
                    : (book.isVideoBook
                        ? Icons.play_circle_fill
                        : Icons.menu_book),
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
              tooltip: book.isAudiobook
                  ? 'Direct Access: Listen In-App'
                  : (book.isVideoBook
                      ? 'Direct Access: Watch In-App'
                      : 'Direct Access: Read eBook In-App'),
              onPressed: () => _openDigitalViewer(context, book),
              splashRadius: 18,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
          if (isLibraryAdmin) ...[
            IconButton(
              icon: const Icon(Icons.admin_panel_settings_outlined, size: 18),
              tooltip: 'Manage Digital Permissions',
              color:
                  isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              onPressed: () => notifier.openAccessDrawer(book),
              splashRadius: 18,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
            IconButton(
              icon: const Icon(Icons.edit_outlined, size: 18),
              tooltip: 'Edit Publication',
              color:
                  isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (_) => AddEditBookDialog(book: book),
                );
              },
              splashRadius: 18,
              constraints: const BoxConstraints(minWidth: 30, minHeight: 30),
              padding: EdgeInsets.zero,
            ),
            PopupMenuButton<String>(
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
              style: IconButton.styleFrom(
                  minimumSize: const Size(30, 30),
                  fixedSize: const Size(30, 30),
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              icon: Icon(Icons.more_vert_rounded,
                  size: 18,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B)),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              color: isDark ? const Color(0xFF1E293B) : Colors.white,
              onSelected: (val) {
                if (val == 'copies') {
                  showDialog(
                      context: context,
                      builder: (_) => AddCopyDialog(book: book));
                } else if (val == 'barcode') {
                  showDialog(
                    context: context,
                    builder: (_) => BarcodeQrDialog(
                      title: book.title,
                      isbn: book.displayIsbn,
                      barcode: book.primaryBarcode ??
                          (book.primaryAccessionNumber ?? 'BC000001'),
                      accessionNumber: book.primaryAccessionNumber ??
                          (book.primaryBarcode ?? 'ACC-0001'),
                    ),
                  );
                } else if (val == 'archive') {
                  notifier.archiveBook(book.id);
                }
              },
              itemBuilder: (context) => [
                const PopupMenuItem(
                    value: 'copies', child: Text('Manage Physical Copies')),
                const PopupMenuItem(
                    value: 'barcode', child: Text('Print Barcodes / Labels')),
                const PopupMenuItem(
                    value: 'archive',
                    child: Text('Archive Title',
                        style: TextStyle(color: Colors.red))),
              ],
            ),
          ] else ...[
            if (book.hasPhysicalEdition)
              Flexible(
                child: ElevatedButton.icon(
                  icon: const Icon(Icons.bookmark_add_rounded, size: 14),
                  label: const Text('Request Hardcopy',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (_) => RaiseBookIssueRequestDialog(book: book),
                    );
                  },
                ),
              )
            else if (book.hasDigitalEdition && !book.isUnrestrictedDigital)
              Flexible(
                child: OutlinedButton.icon(
                  icon: const Icon(Icons.lock_open_rounded, size: 14),
                  label: const Text('Request Access',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                    minimumSize: const Size(0, 30),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6)),
                  ),
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (_) => RaiseBookIssueRequestDialog(book: book),
                    );
                  },
                ),
              ),
          ],
        ],
      ),
    ];
  }

  Widget _buildTableRow(
      BookModel book, BookState state, BookNotifier notifier, bool isDark) {
    final isDrawerActive =
        state.selectedBook?.id == book.id && state.isDrawerOpen;
    final isSelected = state.selectedBookIds.contains(book.id);
    final isLibraryAdmin = ref.watch(isLibraryAdminProvider);

    Color formatColor = const Color(0xFF6366F1);
    if (book.isAudiobook) {
      formatColor = const Color(0xFF9333EA);
    } else if (book.isVideoBook) {
      formatColor = const Color(0xFFEF4444);
    } else if (book.isEBook) {
      formatColor = const Color(0xFF10B981);
    }

    return Container(
      decoration: BoxDecoration(
        color: isSelected
            ? Theme.of(context)
                .colorScheme
                .primary
                .withValues(alpha: isDark ? 0.14 : 0.05)
            : (isDrawerActive
                ? Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: isDark ? 0.16 : 0.06)
                : Colors.transparent),
        border: Border(
            bottom: BorderSide(
                color: isDark
                    ? const Color(0xFF1E293B)
                    : const Color(0xFFF1F5F9))),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          hoverColor: Theme.of(context)
              .colorScheme
              .primary
              .withValues(alpha: isDark ? 0.08 : 0.03),
          onTap: () => notifier.selectBookForDrawer(book.id),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
            child: Row(
              children: [
                if (isLibraryAdmin) ...[
                  SizedBox(
                    width: 28,
                    child: Checkbox(
                      value: isSelected,
                      onChanged: (_) => notifier.toggleBookSelection(book.id),
                    ),
                  ),
                  const SizedBox(width: 8),
                ],
                // Title + Cover + Format Icon
                Expanded(
                  flex: 32,
                  child: Row(
                    children: [
                      _buildCoverThumbnail(book, isDark),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    book.title,
                                    style: TextStyle(
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Row(
                              children: [
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: formatColor.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                  child: Text(
                                    book.bookTypeName,
                                    style: TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.w700,
                                        color: formatColor),
                                  ),
                                ),
                                if (book.rating > 0) ...[
                                  const SizedBox(width: 6),
                                  const Icon(Icons.star,
                                      size: 12, color: Colors.amber),
                                  const SizedBox(width: 2),
                                  Text(book.rating.toStringAsFixed(1),
                                      style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700)),
                                ],
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),

                // Author
                Expanded(
                  flex: 16,
                  child: Text(
                    book.author,
                    style: TextStyle(
                      fontSize: 13,
                      color: isDark
                          ? const Color(0xFFCBD5E1)
                          : const Color(0xFF334155),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),

                // Category & Subject
                Expanded(
                  flex: 14,
                  child: Text(
                    book.categoryName,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: isDark
                          ? const Color(0xFF94A3B8)
                          : const Color(0xFF64748B),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 12),

                // Access / DRM
                Expanded(
                  flex: 16,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: book.requiresPermission
                          ? Colors.amber.withValues(alpha: 0.15)
                          : const Color(0xFF10B981).withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      book.requiresPermission
                          ? '🔒 Permission Req.'
                          : '🌐 Open Access',
                      style: TextStyle(
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                        color: book.requiresPermission
                            ? Colors.amber[800]
                            : const Color(0xFF10B981),
                      ),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // Copies
                Expanded(
                  flex: 8,
                  child: Text(
                    '${book.totalCopies}',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                    ),
                  ),
                ),
                const SizedBox(width: 12),

                // Available
                Expanded(
                  flex: 8,
                  child: Row(
                    children: [
                      Container(
                        width: 7,
                        height: 7,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: book.availableCopies > 0
                              ? const Color(0xFF10B981)
                              : const Color(0xFFEF4444),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(
                        '${book.availableCopies}',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: book.availableCopies > 0
                              ? const Color(0xFF10B981)
                              : const Color(0xFFEF4444),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),

                // Status
                Expanded(
                  flex: 10,
                  child: _buildStatusPill(book, isDark),
                ),
                const SizedBox(width: 12),

                // Actions
                SizedBox(
                  width: 195,
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      // View Book Details (Opens right-side drawer)
                      IconButton(
                        icon: const Icon(Icons.visibility_outlined, size: 18),
                        tooltip: 'View Details',
                        color: isDrawerActive
                            ? Theme.of(context).colorScheme.primary
                            : (isDark
                                ? const Color(0xFF94A3B8)
                                : const Color(0xFF64748B)),
                        onPressed: () => notifier.selectBookForDrawer(book.id),
                        splashRadius: 18,
                        constraints:
                            const BoxConstraints(minWidth: 30, minHeight: 30),
                        padding: EdgeInsets.zero,
                      ),

                      // Quick Stream Action Button if Digital (Direct access if unrestricted, or for librarians)
                      if (book.hasDigitalEdition &&
                          (book.isUnrestrictedDigital || isLibraryAdmin))
                        IconButton(
                          icon: Icon(
                            book.isAudiobook
                                ? Icons.headphones
                                : (book.isVideoBook
                                    ? Icons.play_circle_fill
                                    : Icons.menu_book),
                            size: 18,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          tooltip: book.isAudiobook
                              ? 'Direct Access: Listen In-App'
                              : (book.isVideoBook
                                  ? 'Direct Access: Watch In-App'
                                  : 'Direct Access: Read eBook In-App'),
                          onPressed: () => _openDigitalViewer(context, book),
                          splashRadius: 18,
                          constraints:
                              const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                        ),

                      if (isLibraryAdmin) ...[
                        // Manage Digital Access Button
                        IconButton(
                          icon: const Icon(Icons.admin_panel_settings_outlined,
                              size: 18),
                          tooltip: 'Manage Digital Permissions',
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          onPressed: () => notifier.openAccessDrawer(book),
                          splashRadius: 18,
                          constraints:
                              const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                        ),

                        // Edit Button
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 18),
                          tooltip: 'Edit Publication',
                          color: isDark
                              ? const Color(0xFF94A3B8)
                              : const Color(0xFF64748B),
                          onPressed: () {
                            showDialog(
                              context: context,
                              builder: (_) => AddEditBookDialog(book: book),
                            );
                          },
                          splashRadius: 18,
                          constraints:
                              const BoxConstraints(minWidth: 30, minHeight: 30),
                          padding: EdgeInsets.zero,
                        ),

                        // More Actions
                        PopupMenuButton<String>(
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(minWidth: 168, maxWidth: 280),
                  style: IconButton.styleFrom(minimumSize: const Size(30, 30), fixedSize: const Size(30, 30), tapTargetSize: MaterialTapTargetSize.shrinkWrap),
                          icon: Icon(Icons.more_vert_rounded,
                              size: 18,
                              color: isDark
                                  ? const Color(0xFF94A3B8)
                                  : const Color(0xFF64748B)),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                          color:
                              isDark ? const Color(0xFF1E293B) : Colors.white,
                          onSelected: (val) {
                            if (val == 'copies') {
                              showDialog(
                                  context: context,
                                  builder: (_) => AddCopyDialog(book: book));
                            } else if (val == 'barcode') {
                              showDialog(
                                context: context,
                                builder: (_) => BarcodeQrDialog(
                                  title: book.title,
                                  isbn: book.displayIsbn,
                                  barcode: book.primaryBarcode ??
                                      (book.primaryAccessionNumber ??
                                          'BC000001'),
                                  accessionNumber:
                                      book.primaryAccessionNumber ??
                                          (book.primaryBarcode ?? 'ACC-0001'),
                                ),
                              );
                            } else if (val == 'archive') {
                              notifier.archiveBook(book.id);
                            }
                          },
                          itemBuilder: (context) => [
                            const PopupMenuItem(
                                value: 'copies',
                                child: Text('Manage Physical Copies')),
                            const PopupMenuItem(
                                value: 'barcode',
                                child: Text('Print Barcodes / Labels')),
                            const PopupMenuItem(
                                value: 'archive',
                                child: Text('Archive Title',
                                    style: TextStyle(color: Colors.red))),
                          ],
                        ),
                      ] else ...[
                        // Non-admin roles: Request button for physical hardcopy or restricted digital
                        if (book.hasPhysicalEdition)
                          ElevatedButton.icon(
                            icon: const Icon(Icons.bookmark_add_rounded,
                                size: 14),
                            label: const Text('Request Hardcopy',
                                style: TextStyle(fontSize: 11)),
                            style: ElevatedButton.styleFrom(
                              backgroundColor:
                                  Theme.of(context).colorScheme.primary,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              minimumSize: const Size(0, 30),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6)),
                            ),
                            onPressed: () {
                              showDialog(
                                context: context,
                                builder: (_) =>
                                    RaiseBookIssueRequestDialog(book: book),
                              );
                            },
                          )
                        else if (book.hasDigitalEdition &&
                            !book.isUnrestrictedDigital)
                          OutlinedButton.icon(
                            icon: const Icon(Icons.lock_open_rounded, size: 14),
                            label: const Text('Request Access',
                                style: TextStyle(fontSize: 11)),
                            style: OutlinedButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 6),
                              minimumSize: const Size(0, 30),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(6)),
                            ),
                            onPressed: () {
                              showDialog(
                                context: context,
                                builder: (_) =>
                                    RaiseBookIssueRequestDialog(book: book),
                              );
                            },
                          ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildCoverThumbnail(BookModel book, bool isDark) {
    final rawUrl = book.coverUrl?.trim() ?? '';
    final resolvedUrl = rawUrl.isNotEmpty ? AppConfig.resolveUrl(rawUrl) : '';

    return Container(
      width: 36,
      height: 48,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
            color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      clipBehavior: Clip.antiAlias,
      child: resolvedUrl.isNotEmpty
          ? Image.network(
              resolvedUrl,
              fit: BoxFit.cover,
              width: 36,
              height: 48,
              errorBuilder: (ctx, err, stack) => Center(
                child: Icon(
                  book.isAudiobook
                      ? Icons.headphones
                      : (book.isVideoBook ? Icons.videocam : Icons.book),
                  size: 18,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ),
            )
          : Center(
              child: Icon(
                book.isAudiobook
                    ? Icons.headphones
                    : (book.isVideoBook ? Icons.videocam : Icons.book),
                size: 18,
                color: Theme.of(context).colorScheme.primary,
              ),
            ),
    );
  }

  Widget _buildStatusPill(BookModel book, bool isDark) {
    final status = book.status.toUpperCase();
    Color bg = Colors.grey.withValues(alpha: 0.12);
    Color text = Colors.grey;

    if (status == 'ACTIVE') {
      bg = const Color(0xFF10B981).withValues(alpha: 0.12);
      text = const Color(0xFF10B981);
    } else if (status == 'ARCHIVED') {
      bg = Colors.red.withValues(alpha: 0.12);
      text = Colors.red;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration:
          BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
      child: Text(
        status,
        style:
            TextStyle(color: text, fontSize: 11, fontWeight: FontWeight.w700),
      ),
    );
  }

  Widget _buildPaginationFooter(
      BookState state, BookNotifier notifier, bool isDark, bool isDesktop) {
    return AppPaginationBar(
      currentPage: state.currentPage,
      totalItems: state.totalRecords,
      pageSize: state.pageSize,
      currentItemCount: state.books.length,
      itemLabel: 'books',
      showContainer: false,
      padding: EdgeInsets.symmetric(
        horizontal: isDesktop ? 20 : 12,
        vertical: 12,
      ),
      onPageChanged: notifier.setPage,
      onPageSizeChanged: notifier.setPageSize,
    );
  }
}
