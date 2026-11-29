import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../widgets/ra_shared_components.dart';
import 'settings_system_panels.dart';
import 'settings_tab_panels.dart';
import 'settings_workflow_panels.dart';

class _SettingsNavMeta {
  final String label;
  final IconData icon;
  const _SettingsNavMeta(this.label, this.icon);
}

const _kSettingsMenu = [
  _SettingsNavMeta('General Settings', Icons.settings_outlined),
  _SettingsNavMeta('Assessment Types', Icons.category_outlined),
  _SettingsNavMeta('Marking & Weightage', Icons.balance_outlined),
  _SettingsNavMeta('Grading & Grade Rules', Icons.grading_outlined),
  _SettingsNavMeta('Result & Publication', Icons.menu_book_outlined),
  _SettingsNavMeta('Moderation & Approval', Icons.verified_user_outlined),
  _SettingsNavMeta('Revaluation & Appeal', Icons.sync_problem_outlined),
  _SettingsNavMeta('Remedial & Improvement', Icons.trending_up_outlined),
  _SettingsNavMeta('Notifications', Icons.notifications_none_outlined),
  _SettingsNavMeta('Access & Permissions', Icons.security_outlined),
  _SettingsNavMeta('Audit & Logs', Icons.history_outlined),
];

class RaSettingsTab extends ConsumerWidget {
  const RaSettingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final st = ref.watch(resultsAssessmentProvider);
    final t = RaThemeColors.of(context);
    final isWide = MediaQuery.of(context).size.width >= 960;
    final activeSub = st.activeSettingsSubTab.clamp(0, _kSettingsMenu.length - 1);

    final navList = Container(
      width: isWide ? 235 : double.infinity,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: t.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: t.border),
      ),
      child: isWide
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                  child: Row(
                    children: [
                      const Icon(Icons.tune_rounded, size: 17, color: RaPalette.primary),
                      const SizedBox(width: 8),
                      Text('Settings', style: RaFonts.poppins(fontSize: 14, fontWeight: FontWeight.w700, color: t.textPrimary)),
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                ...List.generate(_kSettingsMenu.length, (i) {
                  final item = _kSettingsMenu[i];
                  final sel = i == activeSub;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: InkWell(
                      borderRadius: BorderRadius.circular(10),
                      onTap: () => ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(i),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                        decoration: BoxDecoration(
                          gradient: sel ? RaPalette.activeTabGrad : null,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            Icon(item.icon, size: 17, color: sel ? Colors.white : RaPalette.purple),
                            const SizedBox(width: 9),
                            Expanded(
                              child: Text(
                                item.label,
                                overflow: TextOverflow.ellipsis,
                                style: RaFonts.inter(
                                  fontSize: 12.5,
                                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                  color: sel ? Colors.white : t.textPrimary,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  );
                }),
              ],
            )
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(_kSettingsMenu.length, (i) {
                  final item = _kSettingsMenu[i];
                  final sel = i == activeSub;
                  return Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(item.label, style: const TextStyle(fontSize: 12)),
                      selected: sel,
                      onSelected: (_) => ref.read(resultsAssessmentProvider.notifier).setSettingsSubTab(i),
                    ),
                  );
                }),
              ),
            ),
    );

    final body = _buildSubTabBody(activeSub);

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          navList,
          const SizedBox(width: 14),
          Expanded(child: body),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        navList,
        const SizedBox(height: 12),
        body,
      ],
    );
  }

  Widget _buildSubTabBody(int idx) {
    switch (idx) {
      case 0:
        return const RaGeneralSettingsPanel();
      case 1:
        return const RaAssessmentTypesPanel();
      case 2:
        return const RaWeightagePanel();
      case 3:
        return const RaGradingSchemesPanel();
      case 4:
        return const RaResultPublicationSettingsPanel();
      case 5:
        return const RaModerationSettingsPanel();
      case 6:
        return const RaRevaluationSettingsPanel();
      case 7:
        return const RaRemedialSettingsPanel();
      case 8:
        return const RaNotificationsPanel();
      case 9:
        return const RaAccessPermissionsPanel();
      case 10:
      default:
        return const RaAuditLogsPanel();
    }
  }
}
