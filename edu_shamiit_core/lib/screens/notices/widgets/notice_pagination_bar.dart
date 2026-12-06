import 'package:edu_shamiit_core/widgets/pagination/app_pagination_bar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/notice_provider.dart';

class NoticePaginationBar extends ConsumerWidget {
  const NoticePaginationBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(noticeProvider);
    final notifier = ref.read(noticeProvider.notifier);

    if (state.totalRecords == 0) return const SizedBox.shrink();

    return AppPaginationBar(
      currentPage: state.currentPage,
      totalItems: state.totalRecords,
      pageSize: state.pageSize,
      currentItemCount: state.notices.length,
      itemLabel: 'notices',
      accentColor: const Color(0xFF4F46E5),
      onPageChanged: notifier.setPage,
      onPageSizeChanged: notifier.setPageSize,
    );
  }
}
