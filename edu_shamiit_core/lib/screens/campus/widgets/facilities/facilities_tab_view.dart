import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'dart:math' as math;
import '../../providers/facilities_provider.dart';
import '../common/campus_pagination_bar.dart';
import 'dialogs/add_edit_facility_dialog.dart';
import '../space_booking/dialogs/create_edit_booking_dialog.dart';
import '../maintenance/dialogs/create_edit_maintenance_dialog.dart';

class FacilitiesTabView extends ConsumerStatefulWidget {
  const FacilitiesTabView({super.key});

  @override
  ConsumerState<FacilitiesTabView> createState() => _FacilitiesTabViewState();
}

class _FacilitiesTabViewState extends ConsumerState<FacilitiesTabView> {
  late TextEditingController _searchController;

  @override
  void initState() {
    super.initState();
    final facState = ref.read(facilitiesProvider);
    _searchController = TextEditingController(text: facState.searchQuery);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  void _openAddFacilityModal([Map<String, dynamic>? facility]) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => AddEditFacilityDialog(
        facility: facility,
        onSaved: () {
          ref.read(facilitiesProvider.notifier).loadData();
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(facility == null ? 'Facility registered successfully!' : 'Facility updated successfully!'),
              backgroundColor: const Color(0xFF059669),
            ),
          );
        },
      ),
    );
  }

  Future<void> _deleteFacility(Map<String, dynamic> f) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete Facility'),
        content: Text('Are you sure you want to delete "${f['name']}"? This action cannot be undone.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444)),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      final success = await ref.read(facilitiesProvider.notifier).deleteFacility(f['id'].toString());
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(success ? 'Facility deleted successfully!' : 'Failed to delete facility'),
            backgroundColor: success ? const Color(0xFF059669) : const Color(0xFFEF4444),
          ),
        );
      }
    }
  }

  void _reportFacilityIssue(Map<String, dynamic> f) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateEditMaintenanceDialog(
        initialFacilityId: f['id']?.toString(),
        initialFacilityName: f['name']?.toString(),
        initialLocation: f['name']?.toString(),
        initialBuildingId: f['building_id']?.toString(),
        initialFloorId: f['floor_id']?.toString(),
        initialTitle: 'Maintenance: ${f['name'] ?? 'Campus Facility'}',
        onSaved: () {
          ref.read(facilitiesProvider.notifier).loadData();
        },
      ),
    );
  }

  void _bookFacility(Map<String, dynamic> f) {
    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (_) => CreateEditBookingDialog(
        initialFacilityId: f['id']?.toString(),
        initialFacilityName: f['name']?.toString(),
        initialFacilityCategory: f['category']?.toString(),
        initialFacilityCapacity: int.tryParse(f['capacity']?.toString() ?? ''),
        initialBuildingId: f['building_id']?.toString(),
        initialFloorId: f['floor_id']?.toString(),
        initialPurpose: _suggestPurposeForFacility(f['category']?.toString()),
        onSaved: () {
          ref.read(facilitiesProvider.notifier).loadData();
        },
      ),
    );
  }

  String _suggestPurposeForFacility(String? category) {
    final cat = (category ?? '').toLowerCase();
    if (cat.contains('sport') || cat.contains('ground') || cat.contains('gym') || cat.contains('pool')) {
      return 'Sports Event';
    } else if (cat.contains('auditorium') || cat.contains('theatre') || cat.contains('amphitheater')) {
      return 'Cultural Event';
    } else if (cat.contains('lab')) {
      return 'Workshop';
    } else if (cat.contains('health') || cat.contains('clinic') || cat.contains('dispensary')) {
      return 'Other Special Event';
    }
    return 'Other Special Event';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final primaryColor = theme.colorScheme.primary;

    final bgCard = isDark ? const Color(0xFF1E293B) : Colors.white;
    final borderColor = isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0);
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary = isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);

    final facState = ref.watch(facilitiesProvider);
    final facNotifier = ref.read(facilitiesProvider.notifier);

    final facilities = facState.facilities;
    final selectedCategory = facState.selectedCategory;
    final selectedStatus = facState.selectedStatus;
    final searchQuery = facState.searchQuery;
    final sortColIndex = facState.sortColIndex;
    final sortAsc = facState.sortAsc;
    final viewMode = facState.viewMode;
    final page = facState.currentPage;
    final pageSize = facState.pageSize;
    final isLoading = facState.isLoading;

    final filtered = facilities.where((f) {
      if (selectedCategory != 'All Categories' && f['category'] != selectedCategory) return false;
      if (selectedStatus != 'All Statuses' && f['status'] != selectedStatus) return false;
      if (searchQuery.trim().isNotEmpty) {
        final q = searchQuery.toLowerCase();
        final name = (f['name'] ?? '').toString().toLowerCase();
        final code = (f['code'] ?? '').toString().toLowerCase();
        final cat = (f['category'] ?? '').toString().toLowerCase();
        final bld = (f['building_name'] ?? '').toString().toLowerCase();
        return name.contains(q) || code.contains(q) || cat.contains(q) || bld.contains(q);
      }
      return true;
    }).toList();

    // Sorting
    filtered.sort((a, b) {
      int cmp = 0;
      switch (sortColIndex) {
        case 0:
          cmp = (a['name'] ?? '').toString().compareTo((b['name'] ?? '').toString());
          break;
        case 1:
          cmp = (a['category'] ?? '').toString().compareTo((b['category'] ?? '').toString());
          break;
        case 2:
          cmp = (a['building_name'] ?? '').toString().compareTo((b['building_name'] ?? '').toString());
          break;
        case 3:
          cmp = ((a['capacity'] as num?) ?? 0).compareTo((b['capacity'] as num?) ?? 0);
          break;
        case 4:
          cmp = (a['manager_name'] ?? '').toString().compareTo((b['manager_name'] ?? '').toString());
          break;
        case 5:
          cmp = (a['status'] ?? '').toString().compareTo((b['status'] ?? '').toString());
          break;
        default:
          cmp = 0;
      }
      return sortAsc ? cmp : -cmp;
    });

    final totalFiltered = filtered.length;
    final totalPages = math.max(1, (totalFiltered / pageSize).ceil());
    final effectivePage = page > totalPages ? totalPages : page;

    final startIndex = (totalFiltered == 0) ? 0 : (effectivePage - 1) * pageSize;
    final endIndex = math.min(startIndex + pageSize, totalFiltered);
    final pagedItems = (startIndex < totalFiltered) ? filtered.sublist(startIndex, endIndex) : <Map<String, dynamic>>[];

    final totalCount = facilities.length;
    final operationalCount = facilities.where((f) => f['status'] == 'Operational').length;
    final bookedCount = facilities.where((f) => f['status'] == 'Reserved / In-Use').length;
    final maintenanceCount = facilities.where((f) => f['status'] == 'Under Maintenance').length;

    return RefreshIndicator(
      onRefresh: () => facNotifier.loadData(),
      child: SingleChildScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 1. Top Facilities KPI Cards
            LayoutBuilder(
              builder: (context, constraints) {
                final isCompact = constraints.maxWidth < 700;
                if (isCompact) {
                  return Column(
                    children: [
                      Row(
                        children: [
                          Expanded(child: _buildKpiCard('Total Facilities', '$totalCount', Icons.domain_rounded, primaryColor, isDark)),
                          const SizedBox(width: 10),
                          Expanded(child: _buildKpiCard('Operational', '$operationalCount', Icons.check_circle_rounded, const Color(0xFF10B981), isDark)),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(child: _buildKpiCard('Reserved / In-Use', '$bookedCount', Icons.event_available_rounded, const Color(0xFF3B82F6), isDark)),
                          const SizedBox(width: 10),
                          Expanded(child: _buildKpiCard('Maintenance', '$maintenanceCount', Icons.build_circle_rounded, const Color(0xFFF59E0B), isDark)),
                        ],
                      ),
                    ],
                  );
                }

                return Row(
                  children: [
                    Expanded(child: _buildKpiCard('Total Facilities', '$totalCount', Icons.domain_rounded, primaryColor, isDark)),
                    const SizedBox(width: 12),
                    Expanded(child: _buildKpiCard('Operational', '$operationalCount', Icons.check_circle_rounded, const Color(0xFF10B981), isDark)),
                    const SizedBox(width: 12),
                    Expanded(child: _buildKpiCard('Reserved / In-Use', '$bookedCount', Icons.event_available_rounded, const Color(0xFF3B82F6), isDark)),
                    const SizedBox(width: 12),
                    Expanded(child: _buildKpiCard('Maintenance', '$maintenanceCount', Icons.build_circle_rounded, const Color(0xFFF59E0B), isDark)),
                  ],
                );
              },
            ),
            const SizedBox(height: 16),

            // 2. Search, Filter and Actions Bar
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: bgCard,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: borderColor),
              ),
              child: LayoutBuilder(
                builder: (context, fltConstraints) {
                  final maxW = fltConstraints.maxWidth;
                  final isMobile = maxW < 600;
                  final dropMaxW = isMobile ? ((maxW - 10) / 2).clamp(120.0, 240.0) : 200.0;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // Search Input
                      SizedBox(
                        width: isMobile ? maxW : 240,
                        height: 36,
                        child: TextField(
                          controller: _searchController,
                          onChanged: (v) => facNotifier.setSearchQuery(v),
                          decoration: InputDecoration(
                            hintText: 'Search facilities...',
                            hintStyle: TextStyle(fontSize: 12, color: textSecondary),
                            prefixIcon: const Icon(Icons.search, size: 16, color: Color(0xFF94A3B8)),
                            filled: true,
                            fillColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(vertical: 8),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: borderColor)),
                            enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(6), borderSide: BorderSide(color: borderColor)),
                          ),
                          style: TextStyle(fontSize: 12.5, color: textPrimary),
                        ),
                      ),

                      // Category Filter Dropdown
                      Container(
                        height: 36,
                        constraints: BoxConstraints(maxWidth: dropMaxW),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: borderColor),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: AppSearchableDropdown<String>.fromMenuItems(
                            value: facState.categories.contains(selectedCategory) ? selectedCategory : (facState.categories.isNotEmpty ? facState.categories.first : 'All Categories'),
                            isExpanded: false,
                            isDense: true,
                            dropdownColor: bgCard,
                            items: facState.categories.map((c) => DropdownMenuItem(value: c, child: Text(c, style: TextStyle(fontSize: 12, color: textPrimary)))).toList(),
                            onChanged: (val) => facNotifier.setCategory(val ?? 'All Categories'),
                          ),
                        ),
                      ),

                      // Status Filter Dropdown
                      Container(
                        height: 36,
                        constraints: BoxConstraints(maxWidth: dropMaxW),
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: borderColor),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: AppSearchableDropdown<String>.fromMenuItems(
                            value: facState.statuses.contains(selectedStatus) ? selectedStatus : (facState.statuses.isNotEmpty ? facState.statuses.first : 'All Statuses'),
                            isExpanded: false,
                            isDense: true,
                            dropdownColor: bgCard,
                            items: facState.statuses.map((s) => DropdownMenuItem(value: s, child: Text(s, style: TextStyle(fontSize: 12, color: textPrimary)))).toList(),
                            onChanged: (val) => facNotifier.setStatus(val ?? 'All Statuses'),
                          ),
                        ),
                      ),

                      // View Switcher & Add Button
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.grid_view_rounded, size: 18, color: viewMode == 0 ? primaryColor : textSecondary),
                            tooltip: 'Card Grid View',
                            onPressed: () => facNotifier.setViewMode(0),
                          ),
                          IconButton(
                            icon: Icon(Icons.table_rows_rounded, size: 18, color: viewMode == 1 ? primaryColor : textSecondary),
                            tooltip: 'Table View',
                            onPressed: () => facNotifier.setViewMode(1),
                          ),
                          const SizedBox(width: 6),
                          SizedBox(
                            height: 36,
                            child: ElevatedButton.icon(
                              onPressed: () => _openAddFacilityModal(),
                              icon: const Icon(Icons.add, size: 16, color: Colors.white),
                              label: const Text('Add Facility', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white)),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: primaryColor,
                                padding: const EdgeInsets.symmetric(horizontal: 14),
                                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(7)),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  );
                },
              ),
            ),
            const SizedBox(height: 16),

            // 3. Main Facilities Grid / Table
            if (isLoading)
              const SizedBox(
                height: 250,
                child: Center(child: CircularProgressIndicator()),
              )
            else if (filtered.isEmpty)
              Container(
                padding: const EdgeInsets.all(40),
                decoration: BoxDecoration(
                  color: bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor),
                ),
                child: Column(
                  children: [
                    const Icon(Icons.domain_disabled_rounded, size: 48, color: Color(0xFF94A3B8)),
                    const SizedBox(height: 12),
                    Text('No campus facilities match the selected filters.', style: TextStyle(fontSize: 14, color: textSecondary)),
                    const SizedBox(height: 14),
                    OutlinedButton(
                      onPressed: () {
                        _searchController.clear();
                        facNotifier.setSearchQuery('');
                        facNotifier.setCategory('All Categories');
                        facNotifier.setStatus('All Statuses');
                      },
                      child: const Text('Reset Filters'),
                    ),
                  ],
                ),
              )
            else if (viewMode == 0)
              LayoutBuilder(
                builder: (context, constraints) {
                  int crossAxisCount = 3;
                  if (constraints.maxWidth < 750) {
                    crossAxisCount = 1;
                  } else if (constraints.maxWidth < 1150) {
                    crossAxisCount = 2;
                  }

                  return GridView.builder(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    itemCount: pagedItems.length,
                    gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: crossAxisCount,
                      crossAxisSpacing: 14,
                      mainAxisSpacing: 14,
                      mainAxisExtent: 260,
                    ),
                    itemBuilder: (context, idx) {
                      final item = pagedItems[idx];
                      return _buildFacilityCard(item, primaryColor, bgCard, borderColor, textPrimary, textSecondary, isDark);
                    },
                  );
                },
              )
            else
              // Table View
              Container(
                decoration: BoxDecoration(
                  color: bgCard,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: borderColor),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minWidth: 800),
                    child: DataTable(
                      headingRowHeight: 34,
                      dataRowMinHeight: 32,
                      dataRowMaxHeight: 35,
                      horizontalMargin: 12,
                      columnSpacing: 16,
                      sortColumnIndex: sortColIndex,
                      sortAscending: sortAsc,
                      columns: [
                        DataColumn(
                          label: const Text('Code / Name', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        DataColumn(
                          label: const Text('Category', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        DataColumn(
                          label: const Text('Location', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        DataColumn(
                          label: const Text('Capacity', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          numeric: true,
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        DataColumn(
                          label: const Text('Supervisor', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        DataColumn(
                          label: const Text('Status', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12)),
                          onSort: (col, asc) => facNotifier.setSorting(col, asc),
                        ),
                        const DataColumn(label: Text('Actions', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12))),
                      ],
                      rows: pagedItems.map((f) {
                        final isOp = f['status'] == 'Operational';
                        return DataRow(
                          cells: [
                            DataCell(Text(
                              '${f['code']} - ${f['name']}',
                              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12),
                            )),
                            DataCell(Text(f['category'] ?? '', style: const TextStyle(fontSize: 12))),
                            DataCell(Text('${f['building_name']} - ${f['floor_name']}', style: const TextStyle(fontSize: 11.5))),
                            DataCell(Text('${f['capacity'] ?? 0} seats', style: const TextStyle(fontSize: 12))),
                            DataCell(Text(f['manager_name'] ?? '-', style: const TextStyle(fontSize: 12))),
                            DataCell(Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                              decoration: BoxDecoration(
                                color: (isOp ? const Color(0xFF10B981) : const Color(0xFFF59E0B)).withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                f['status'] ?? 'Operational',
                                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: isOp ? const Color(0xFF10B981) : const Color(0xFFF59E0B)),
                              ),
                            )),
                            DataCell(Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  icon: const Icon(Icons.edit_outlined, size: 15),
                                  tooltip: 'Edit Facility',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                  onPressed: () => _openAddFacilityModal(f),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 15, color: Color(0xFFEF4444)),
                                  tooltip: 'Delete Facility',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                  onPressed: () => _deleteFacility(f),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.build_rounded, size: 15, color: Color(0xFFF59E0B)),
                                  tooltip: 'Report Maintenance Issue',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                  onPressed: () => _reportFacilityIssue(f),
                                ),
                                IconButton(
                                  icon: Icon(Icons.event_seat_rounded, size: 15, color: primaryColor),
                                  tooltip: 'Book in Space Booking',
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                                  onPressed: () => _bookFacility(f),
                                ),
                              ],
                            )),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ),

            // 4. Pagination Bar
            if (filtered.isNotEmpty) ...[
              const SizedBox(height: 8),
              CampusPaginationBar(
                currentPage: effectivePage,
                pageSize: pageSize,
                totalItems: totalFiltered,
                onPageChanged: (newPage) => facNotifier.setPage(newPage),
                onPageSizeChanged: (newSize) => facNotifier.setPageSize(newSize),
                itemLabel: 'facilities',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildKpiCard(String title, String value, IconData icon, Color color, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: isDark ? const Color(0xFF334155) : const Color(0xFFE2E8F0)),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(9),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: color, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 11,
                    color: isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B),
                    fontWeight: FontWeight.w500,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
                Text(
                  value,
                  style: TextStyle(
                    fontSize: 17,
                    fontWeight: FontWeight.w700,
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFacilityCard(
    Map<String, dynamic> f,
    Color primaryColor,
    Color bgCard,
    Color borderColor,
    Color textPrimary,
    Color textSecondary,
    bool isDark,
  ) {
    final isOp = f['status'] == 'Operational';
    final statusColor = isOp ? const Color(0xFF10B981) : const Color(0xFFF59E0B);

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: bgCard,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.2 : 0.03),
            blurRadius: 6,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Category badge & Status pill
          Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                decoration: BoxDecoration(
                  color: primaryColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  f['category'] ?? 'Facility',
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: primaryColor),
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 5, height: 5, decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle)),
                    const SizedBox(width: 4),
                    Text(
                      f['status'] ?? 'Operational',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w600, color: statusColor),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),

          // Title & Code
          Text(
            f['name'] ?? '',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: textPrimary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 2),
          Text(
            'Code: ${f['code']} • ${f['building_name']} (${f['floor_name']})',
            style: TextStyle(fontSize: 11, color: textSecondary),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 10),

          // Metrics row: Capacity & Area & Equipment
          Row(
            children: [
              _buildMetricChip(Icons.people_alt_outlined, '${f['capacity']} Seats', textSecondary, isDark),
              const SizedBox(width: 8),
              _buildMetricChip(Icons.square_foot_rounded, '${f['area']} sq ft', textSecondary, isDark),
              const SizedBox(width: 8),
              _buildMetricChip(Icons.precision_manufacturing_outlined, '${f['equipment_count']} Items', textSecondary, isDark),
            ],
          ),
          const SizedBox(height: 8),

          // Supervisor
          Row(
            children: [
              const Icon(Icons.person_outline, size: 14, color: Color(0xFF94A3B8)),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  '${f['manager_name']} (${f['manager_phone']})',
                  style: TextStyle(fontSize: 11, color: textSecondary),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const Spacer(),
          const Divider(height: 12),

          // Quick Action Buttons
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextButton.icon(
                    onPressed: () => _openAddFacilityModal(f),
                    icon: const Icon(Icons.edit, size: 13),
                    label: const Text('Edit', style: TextStyle(fontSize: 11.5)),
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  IconButton(
                    onPressed: () => _deleteFacility(f),
                    icon: const Icon(Icons.delete_outline, size: 15, color: Color(0xFFEF4444)),
                    tooltip: 'Delete Facility',
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                  ),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => _reportFacilityIssue(f),
                    icon: const Icon(Icons.build_rounded, size: 12),
                    label: const Text('Report Issue', style: TextStyle(fontSize: 11)),
                    style: OutlinedButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                  const SizedBox(width: 6),
                  ElevatedButton.icon(
                    onPressed: () => _bookFacility(f),
                    icon: const Icon(Icons.calendar_month, size: 12, color: Colors.white),
                    label: const Text('Book Space', style: TextStyle(fontSize: 11, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: primaryColor,
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                      visualDensity: VisualDensity.compact,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMetricChip(IconData icon, String label, Color textSecondary, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2.5),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: textSecondary),
          const SizedBox(width: 3),
          Text(label, style: TextStyle(fontSize: 10.5, color: textSecondary, fontWeight: FontWeight.w500)),
        ],
      ),
    );
  }
}
