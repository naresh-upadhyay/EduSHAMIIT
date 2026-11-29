import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../providers/hostel_provider.dart';
import 'hostel_complaints_kpi_cards.dart';
import 'hostel_complaints_filter_bar.dart';
import 'hostel_complaints_table.dart';
import 'hostel_complaint_detail_drawer.dart';

class HostelComplaintsTab extends ConsumerStatefulWidget {
  const HostelComplaintsTab({super.key});

  @override
  ConsumerState<HostelComplaintsTab> createState() => _HostelComplaintsTabState();
}

class _HostelComplaintsTabState extends ConsumerState<HostelComplaintsTab> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(hostelProvider.notifier).loadComplaintsData();
    });
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(hostelProvider);
    final notifier = ref.read(hostelProvider.notifier);

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final isDesktop = screenWidth >= 960;
        final isDrawerOpen = state.isComplaintDrawerOpen &&
            (state.selectedComplaintDetail != null ||
                state.isComplaintDetailLoading ||
                state.selectedComplaintId != null);
        final drawerWidth = (screenWidth * 0.35).clamp(360.0, 440.0);
        final drawerHeight = constraints.maxHeight.isFinite
            ? (constraints.maxHeight - 80).clamp(540.0, 760.0)
            : 720.0;

        return RefreshIndicator(
          onRefresh: () => notifier.refreshComplaints(),
          child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              screenWidth < 600 ? 12 : 20,
              16,
              screenWidth < 600 ? 12 : 20,
              24,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // 1. KPI Metric Summary Cards
                const HostelComplaintsKPICards(),
                const SizedBox(height: 16),

                // 2. Filter & Subtab Bar
                const HostelComplaintsFilterBar(),
                const SizedBox(height: 16),

                // 3. Data Grid + Docked Side-by-Side Detail Panel (Desktop) or Stacked (Tablet/Mobile)
                if (isDesktop)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Expanded(
                        child: HostelComplaintsTable(),
                      ),
                      if (isDrawerOpen) ...[
                        const SizedBox(width: 16),
                        SizedBox(
                          width: drawerWidth,
                          height: drawerHeight,
                          child: HostelComplaintDetailDrawer(
                            key: ValueKey(state.selectedComplaintId),
                          ),
                        ),
                      ],
                    ],
                  )
                else ...[
                  const HostelComplaintsTable(),
                  if (isDrawerOpen) ...[
                    const SizedBox(height: 16),
                    SizedBox(
                      height: 680,
                      child: HostelComplaintDetailDrawer(
                        key: ValueKey(state.selectedComplaintId),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}
