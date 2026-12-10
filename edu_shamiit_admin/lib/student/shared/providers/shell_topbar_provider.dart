import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:edu_shamiit_core/models/student_models.dart';

/// Optional contextual controls pushed by active top-level screens into the
/// single dynamic shell top bar (`_TopCornerNavBar`) on Mobile and Tablet so
/// screens never stack a duplicate second header bar below the shell bar.
class ShellTopBarContext {
  final String routePrefix;
  final String? subtitle;
  final List<WardSummary> wards;
  final String? selectedWardId;
  final String? requesterRole;
  final ValueChanged<String>? onSelectWard;
  final bool isRefreshing;
  final VoidCallback? onRefresh;
  final int unreadAlertsCount;
  final VoidCallback? onBellTap;

  const ShellTopBarContext({
    required this.routePrefix,
    this.subtitle,
    this.wards = const [],
    this.selectedWardId,
    this.requesterRole,
    this.onSelectWard,
    this.isRefreshing = false,
    this.onRefresh,
    this.unreadAlertsCount = 0,
    this.onBellTap,
  });
}

final shellTopBarContextProvider =
    StateProvider<ShellTopBarContext?>((ref) => null);
