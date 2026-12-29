import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:edu_shamiit_core/widgets/bulk_data_transfer_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../providers/permission_provider.dart';
import '../../../providers/role_provider.dart';
import '../../../utils/tab_url_sync.dart';
import '../providers/hostel_provider.dart';

class HostelHeaderBar extends ConsumerWidget {
  const HostelHeaderBar({super.key});

  static const List<Map<String, dynamic>> _tabs = [
    {'title': 'Overview', 'icon': Icons.grid_view_outlined, 'perm': 'hostel_mgmt.screen.main.tab.overview.view'},
    {'title': 'Rooms & Allocation', 'icon': Icons.meeting_room_outlined, 'perm': 'hostel_mgmt.screen.main.tab.rooms.view'},
    {'title': 'Hostel Students', 'icon': Icons.school_outlined, 'perm': 'hostel_mgmt.screen.main.tab.students.view'},
    {'title': 'Staff Management', 'icon': Icons.badge_outlined, 'perm': 'hostel_mgmt.screen.main.tab.staff.view'},
    {'title': 'Fees & Billing', 'icon': Icons.receipt_long_outlined, 'perm': 'hostel_mgmt.screen.main.tab.fees.view'},
    {'title': 'Leave & Outing', 'icon': Icons.exit_to_app_rounded, 'perm': 'hostel_mgmt.screen.main.tab.leave_outing.view'},
    {'title': 'Complaints', 'icon': Icons.report_problem_outlined, 'perm': 'hostel_mgmt.screen.main.tab.complaints.view'},
    {'title': 'Reports', 'icon': Icons.assessment_outlined, 'perm': 'hostel_mgmt.screen.main.tab.reports.view'},
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(hostelProvider);
    final notifier = ref.read(hostelProvider.notifier);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final rawYears = [
      state.selectedAcademicYear,
      ...state.availableAcademicYears,
    ];
    final availableYears = <String>[];
    for (final y in rawYears) {
      final trimmed = y.trim();
      if (trimmed.isNotEmpty && !availableYears.contains(trimmed)) {
        availableYears.add(trimmed);
      }
    }
    if (availableYears.isEmpty) {
      availableYears.add('2026-27');
    }
    final selectedYear = availableYears.contains(state.selectedAcademicYear.trim())
        ? state.selectedAcademicYear.trim()
        : availableYears.first;

    return LayoutBuilder(
      builder: (context, constraints) {
        final isMobile = constraints.maxWidth < 620;
        return Container(
          color: isDark ? const Color(0xFF1E293B) : Colors.white,
          padding: EdgeInsets.fromLTRB(isMobile ? 14 : 24, isMobile ? 12 : 20, isMobile ? 14 : 24, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Top Row: Title, Subtitle, Academic Year Dropdown
              if (isMobile) ...[
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Icon(
                        Icons.apartment_rounded,
                        color: Theme.of(context).colorScheme.primary,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hostel Management',
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Hostel facilities & daily operations',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Align(
                  alignment: Alignment.centerLeft,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: isDark ? const Color(0xFF0F172A) : Colors.white,
                      border: Border.all(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.calendar_today_outlined,
                          size: 14,
                          color: Color(0xFF64748B),
                        ),
                        const SizedBox(width: 6),
                        DropdownButtonHideUnderline(
                          child: AppSearchableDropdown<String>.fromMenuItems(
                            value: selectedYear,
                            isDense: true,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: isDark ? Colors.white : const Color(0xFF1E293B),
                            ),
                            items: availableYears
                                .map((y) => DropdownMenuItem(value: y, child: Text(y)))
                                .toList(),
                            onChanged: (val) {
                              if (val != null) notifier.selectAcademicYear(val);
                            },
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF334155) : const Color(0xFFEFF6FF),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        Icons.apartment_rounded,
                        color: Theme.of(context).colorScheme.primary,
                        size: 24,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Hostel Management',
                            style: TextStyle(
                              fontSize: 22,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                              letterSpacing: -0.5,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            'Manage hostel facilities, rooms, students, staff, and daily operations',
                            style: TextStyle(
                              fontSize: 13,
                              color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    if (ref.watch(isBulkAdminProvider)) ...[
                      OutlinedButton.icon(
                        onPressed: () {
                          showDialog(
                            context: context,
                            builder: (_) => BulkDataTransferDialog(
                              title: 'Hostel Management — Bulk Upload & Export',
                              subtitle: 'Download templates, import Hostel Buildings & Rooms, or export occupancy setup.',
                              icon: Icons.apartment_rounded,
                              accentColor: Theme.of(context).colorScheme.primary,
                              entities: const [
                                BulkTransferEntityConfig(
                                  key: 'buildings',
                                  label: 'Hostel Buildings',
                                  templateEndpoint: '/hostel/bulk/template',
                                  uploadEndpoint: '/hostel/bulk-import/upload',
                                  exportEndpoint: '/hostel/bulk/export',
                                  templateBaseFileName: 'hostel_buildings_template',
                                  exportBaseFileName: 'hostel_buildings_export',
                                  extraFormFields: {'entity': 'buildings'},
                                  extraExportQuery: {'entity': 'buildings'},
                                  sampleCsvText: 'Hostel Code,Hostel Name,Gender Policy,Building Type,Total Floors,Address,Description,Status\nHB1,Aryabhatta Boys Hostel,BOYS,Hostel,4,North Campus,Senior Boys Residence,OPERATIONAL',
                                ),
                                BulkTransferEntityConfig(
                                  key: 'rooms',
                                  label: 'Hostel Rooms',
                                  templateEndpoint: '/hostel/bulk/template',
                                  uploadEndpoint: '/hostel/bulk-import/upload',
                                  exportEndpoint: '/hostel/bulk/export',
                                  templateBaseFileName: 'hostel_rooms_template',
                                  exportBaseFileName: 'hostel_rooms_export',
                                  extraFormFields: {'entity': 'rooms'},
                                  extraExportQuery: {'entity': 'rooms'},
                                  sampleCsvText: 'Hostel Code,Floor Code,Floor Number,Room Number,Room Name,Room Type,Capacity,Monthly Fee,Gender Restriction,Status\nHB1,G,0,G-101,Room G-101,Double Sharing,2,6500,BOYS,AVAILABLE',
                                ),
                              ],
                              onImportSuccess: () => notifier.refreshAll(),
                            ),
                          );
                        },
                        icon: Icon(Icons.cloud_upload_outlined, size: 16, color: Theme.of(context).colorScheme.primary),
                        label: Text(
                          'Bulk Upload',
                          style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.primary),
                        ),
                        style: OutlinedButton.styleFrom(
                          side: BorderSide(color: Theme.of(context).colorScheme.primary),
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                      decoration: BoxDecoration(
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                        border: Border.all(
                          color: isDark ? const Color(0xFF334155) : const Color(0xFFCBD5E1),
                        ),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.calendar_today_outlined,
                            size: 16,
                            color: Color(0xFF64748B),
                          ),
                          const SizedBox(width: 8),
                          DropdownButtonHideUnderline(
                            child: AppSearchableDropdown<String>.fromMenuItems(
                              value: selectedYear,
                              isDense: true,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: isDark ? Colors.white : const Color(0xFF1E293B),
                              ),
                              items: availableYears
                                  .map((y) => DropdownMenuItem(value: y, child: Text(y)))
                                  .toList(),
                              onChanged: (val) {
                                if (val != null) notifier.selectAcademicYear(val);
                              },
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              const SizedBox(height: 16),

              // Primary Tabs Bar matching Route Management style
              Container(
                height: 48,
                decoration: BoxDecoration(
                  color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0),
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Builder(builder: (ctx) {
                      final perm = ref.watch(permissionProvider);
                      final visibleTabs = [
                        for (int i = 0; i < _tabs.length; i++)
                          if (!perm.isLoaded || perm.isSystemRoot || perm.canViewTab(_tabs[i]['perm'] as String))
                            MapEntry(i, _tabs[i]),
                      ];
                      if (visibleTabs.isNotEmpty && !visibleTabs.any((e) => e.key == state.activeTab)) {
                        final first = visibleTabs.first.key;
                        WidgetsBinding.instance.addPostFrameCallback((_) {
                          notifier.selectTab(first);
                          updateTabUrl('/admin/hostel', first);
                        });
                      }
                      return Row(
                        children: visibleTabs.map((entry) {
                          final index = entry.key;
                          final t = entry.value;
                          final isSelected = state.activeTab == index;
                          final title = t['title'] as String;
                          final icon = t['icon'] as IconData;

                        return InkWell(
                          onTap: () {
                            notifier.selectTab(index);
                            updateTabUrl('/admin/hostel', index);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 150),
                            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                            decoration: BoxDecoration(
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary.withValues(alpha: isDark ? 0.15 : 0.08)
                                  : Colors.transparent,
                              border: Border(
                                bottom: BorderSide(
                                  color: isSelected ? Theme.of(context).colorScheme.primary : Colors.transparent,
                                  width: 2.5,
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  icon,
                                  size: 16,
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  title,
                                  style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
                                    color: isSelected
                                        ? (isDark ? Colors.white : Theme.of(context).colorScheme.primary)
                                        : (isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B)),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                      );
                    }),
                  ),
                ),
              ),
              const SizedBox(height: 12),
        ],
      ),
    );
      },
    );
  }
}
