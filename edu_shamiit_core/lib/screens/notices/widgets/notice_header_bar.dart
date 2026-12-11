import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/providers/permission_provider.dart';
import '../providers/notice_provider.dart';
import 'dialogs/bulk_upload_notice_dialog.dart';
import 'dialogs/create_edit_notice_dialog.dart';
import 'dialogs/notice_categories_dialog.dart';

class NoticeHeaderBar extends ConsumerWidget {
  final String userRole;
  final VoidCallback? onRefresh;

  const NoticeHeaderBar({
    super.key,
    required this.userRole,
    this.onRefresh,
  });

  bool get canCreateNotice {
    final r = userRole.toLowerCase();
    return r == 'super_admin' ||
        r == 'admin' ||
        r == 'principal' ||
        r == 'vice_principal' ||
        r == 'director' ||
        r == 'teacher' ||
        r == 'transport_manager' ||
        r == 'hr' ||
        r == 'accountant' ||
        r == 'librarian';
  }

  bool get canManageCategories {
    final r = userRole.toLowerCase();
    return r == 'super_admin' ||
        r == 'admin' ||
        r == 'principal' ||
        r == 'director';
  }

  void _downloadSampleTemplate() {
    const csvContent =
        "title,content,category,priority,status,target_scope,target_roles,target_classes,requires_acknowledgement,is_urgent\n"
        "Annual Sports Day Announcement,All students and staff are invited to participate in the Annual Sports Meet.,Event,high,published,entire_institute,,,true,false\n"
        "Parent Teacher Meeting Notice,Term-1 Parent Teacher Meeting will be conducted this Saturday.,Meeting,normal,published,roles,\"parent,teacher\",,false,false\n"
        "Class 10 Revision Schedule,Extra revision classes schedule for Class 10 Board Examinations.,Academic,high,published,classes,,\"10A, 10B\",true,false\n";

    final uri = Uri.dataFromString(
      csvContent,
      mimeType: 'text/csv',
      encoding: utf8,
    );
    launchUrl(uri);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final perm = ref.watch(permissionProvider);
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final isMobile = MediaQuery.of(context).size.width < 768;
    final dynamicCanCreate = perm.isLoaded
        ? (perm.isSystemRoot ||
            perm.hasAnyPermission(const [
              'notices.screen.main.create',
              'notices.feature.publish_approve',
            ]))
        : canCreateNotice;
    final dynamicCanManageCategories = perm.isLoaded
        ? (perm.isSystemRoot ||
            perm.hasPermission('notices.feature.manage_categories'))
        : canManageCategories;
    final dynamicCanBulkUpload = perm.isLoaded
        ? (perm.isSystemRoot ||
            perm.hasAnyPermission(const [
              'notices.feature.bulk_upload',
              'users.feature.bulk_import',
            ]))
        : canCreateNotice;

    return Padding(
      padding: const EdgeInsets.only(bottom: 16.0),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        spacing: 12,
        runSpacing: 12,
        children: [
          // Title & Subtitle
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Announcements',
                style: TextStyle(
                  fontSize: isMobile ? 20 : 24,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.5,
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                dynamicCanCreate
                    ? 'Create, manage and publish notices, circulars and outbound communications to the right audience.'
                    : 'Stay updated with important announcements, circulars and institute communications.',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: isDark
                      ? const Color(0xFF94A3B8)
                      : const Color(0xFF64748B),
                ),
              ),
            ],
          ),

          // Actions
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Refresh Button
              IconButton(
                onPressed: onRefresh ??
                    () => ref.read(noticeProvider.notifier).refreshAll(),
                icon: const Icon(Icons.refresh_rounded, size: 20),
                tooltip: 'Refresh Notices',
                style: IconButton.styleFrom(
                  backgroundColor: isDark
                      ? const Color(0xFF1E293B)
                      : const Color(0xFFF1F5F9),
                  foregroundColor:
                      isDark ? Colors.white : const Color(0xFF334155),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.all(10),
                ),
              ),
              const SizedBox(width: 8),

              // Manage Categories Button (Admin/Principal)
              if (dynamicCanManageCategories) ...[
                OutlinedButton.icon(
                  onPressed: () {
                    showDialog(
                      context: context,
                      builder: (ctx) => const NoticeCategoriesDialog(),
                    );
                  },
                  icon: const Icon(Icons.category_outlined, size: 16),
                  label: const Text('Categories'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor:
                        isDark ? Colors.white : const Color(0xFF334155),
                    side: BorderSide(
                        color: isDark
                            ? const Color(0xFF334155)
                            : const Color(0xFFE2E8F0)),
                    padding: const EdgeInsets.symmetric(
                        horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
                const SizedBox(width: 8),
              ],

              // + Create Notice Primary Dropdown Button
              if (dynamicCanCreate)
                PopupMenuButton<String>(
                  offset: const Offset(0, 44),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10)),
                  color: isDark ? const Color(0xFF1E293B) : Colors.white,
                  onSelected: (value) {
                    if (value == 'create' || value == 'notice') {
                      showDialog(
                        context: context,
                        builder: (ctx) => const CreateEditNoticeDialog(),
                      );
                    } else if (value == 'bulk') {
                      showDialog(
                        context: context,
                        builder: (ctx) => const BulkUploadNoticeDialog(),
                      );
                    } else if (value == 'export_template') {
                      _downloadSampleTemplate();
                    }
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      value: 'create',
                      child: Row(
                        children: [
                          Icon(Icons.edit_note_rounded,
                              size: 18,
                              color: Theme.of(context).colorScheme.primary),
                          const SizedBox(width: 10),
                          const Text('Create Notice / Circular',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13)),
                        ],
                      ),
                    ),
                    if (dynamicCanBulkUpload) ...[
                      const PopupMenuDivider(),
                      const PopupMenuItem(
                        value: 'bulk',
                        child: Row(
                          children: [
                            Icon(Icons.upload_file_rounded,
                                size: 18, color: Color(0xFF10B981)),
                            SizedBox(width: 10),
                            Text('Upload Notice (Bulk)',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                          ],
                        ),
                      ),
                    ],
                    const PopupMenuItem(
                      value: 'export_template',
                      child: Row(
                        children: [
                          Icon(Icons.file_download_outlined,
                              size: 18, color: Color(0xFFF59E0B)),
                          SizedBox(width: 10),
                          Text('Export Sample Template (.csv)',
                              style: TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 13)),
                        ],
                      ),
                    ),
                  ],
                  child: ElevatedButton.icon(
                    onPressed: null, // Handled by PopupMenuButton child tap
                    icon: const Icon(Icons.add_rounded,
                        size: 18, color: Colors.white),
                    label: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'Create Notice',
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: Colors.white),
                        ),
                        SizedBox(width: 4),
                        Icon(Icons.arrow_drop_down,
                            size: 18, color: Colors.white70),
                      ],
                    ),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      disabledBackgroundColor:
                          Theme.of(context).colorScheme.primary,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 16, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                      elevation: 1,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}
