import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/ra_provider.dart';
import '../widgets/ra_shared_components.dart';
import 'studio_provider.dart';
import 'tabs/studio_builder_tab.dart';
import 'tabs/studio_data_and_assignment_tabs.dart';
import 'tabs/studio_library_tab.dart';
import 'tabs/studio_pdf_analytics_settings_tabs.dart';
import 'tabs/studio_theme_and_blocks_tabs.dart';
import 'tabs/studio_workflow_tabs.dart';

/// Main Reports & Templates Studio Shell hosted directly as a full-width top-level tab
/// in Results & Assessment -> Reports & Templates (right side of Settings).
class ReportsTemplatesStudioShell extends ConsumerStatefulWidget {
  final bool inFullscreenDialog;
  const ReportsTemplatesStudioShell({super.key, this.inFullscreenDialog = false});

  @override
  ConsumerState<ReportsTemplatesStudioShell> createState() => _ReportsTemplatesStudioShellState();
}

class _ReportsTemplatesStudioShellState extends ConsumerState<ReportsTemplatesStudioShell> {
  @override
  void initState() {
    super.initState();
    if (!widget.inFullscreenDialog) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final raState = ref.read(resultsAssessmentProvider);
        ref.read(studioProvider.notifier).initialize(institutionId: raState.institutionId);
      });
    }
  }

  Future<bool> _guardUnsavedBeforeNav(VoidCallback onProceed) async {
    final st = ref.read(studioProvider);
    if (!st.hasUnsavedChanges) {
      onProceed();
      return true;
    }
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Unsaved Template Changes'),
        content: const Text('You have unsaved visual design changes in Template Builder. Save before switching?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, 'discard'), child: const Text('Discard')),
          TextButton(onPressed: () => Navigator.pop(ctx, 'cancel'), child: const Text('Stay')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, 'save'),
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.primary),
            child: const Text('Save & Continue', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
    if (choice == 'save') {
      await ref.read(studioProvider.notifier).saveBuilderTemplate(createVersion: true, changeSummary: 'Saved before switching tab');
      onProceed();
      return true;
    } else if (choice == 'discard') {
      onProceed();
      return true;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final t = RaThemeColors.of(context);
    final activeIdx = st.activeStudioTab.clamp(0, kStudioTabs.length - 1);
    final activeMeta = kStudioTabs[activeIdx];
    final isWide = MediaQuery.of(context).size.width >= 900;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Studio Header matching Reference Design
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: t.surface,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: t.border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        gradient: RaPalette.purpleCtaGrad,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.auto_fix_high_rounded, color: Colors.white, size: 19),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text(
                                'Reports & Templates',
                                style: RaFonts.poppins(fontSize: 16.5, fontWeight: FontWeight.w700, color: RaPalette.purple),
                              ),
                              Text(
                                '›  ${activeMeta.label}',
                                style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
                              ),
                            ],
                          ),
                          Text(
                            'Design, customize, preview, manage and publish professional academic documents for your institution.',
                            style: RaFonts.inter(fontSize: 11.8, color: t.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (activeIdx != 0)
                          OutlinedButton.icon(
                            onPressed: () => _guardUnsavedBeforeNav(() => ref.read(studioProvider.notifier).setTab(0)),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: t.textPrimary,
                              backgroundColor: t.inputFill,
                              side: BorderSide(color: t.border),
                            ),
                            icon: const Icon(Icons.arrow_back_rounded, size: 15),
                            label: const Text('Back to Templates'),
                          ),
                        if (widget.inFullscreenDialog)
                          ElevatedButton.icon(
                            onPressed: () {
                              ref.read(studioProvider.notifier).toggleFullScreen(false);
                              Navigator.of(context).pop();
                            },
                            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple, foregroundColor: Colors.white),
                            icon: const Icon(Icons.fullscreen_exit_rounded, size: 16),
                            label: const Text('Exit Fullscreen'),
                          )
                        else
                          ElevatedButton.icon(
                            onPressed: () {
                              ref.read(studioProvider.notifier).toggleFullScreen(true);
                              showDialog(
                                context: context,
                                useSafeArea: false,
                                builder: (ctx) => Dialog.fullscreen(
                                  backgroundColor: RaThemeColors.of(ctx).bg,
                                  child: const Scaffold(
                                    body: SafeArea(
                                      child: SingleChildScrollView(
                                        padding: EdgeInsets.all(14),
                                        child: ReportsTemplatesStudioShell(inFullscreenDialog: true),
                                      ),
                                    ),
                                  ),
                                ),
                              ).then((_) {
                                if (mounted) ref.read(studioProvider.notifier).toggleFullScreen(false);
                              });
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: t.isDark ? const Color(0xFF1E293B) : const Color(0xFFEEF2FF),
                              foregroundColor: t.isDark ? Colors.white : RaPalette.primary,
                              side: BorderSide(color: t.isDark ? const Color(0xFF475569) : RaPalette.primary.withValues(alpha: 0.3)),
                              elevation: 0,
                            ),
                            icon: const Icon(Icons.fullscreen_rounded, size: 16),
                            label: const Text('Full Screen Studio'),
                          ),
                      ],
                    ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(gradient: RaPalette.purpleCtaGrad, borderRadius: BorderRadius.circular(10)),
                          child: const Icon(Icons.auto_fix_high_rounded, color: Colors.white, size: 19),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Reports & Templates › ${activeMeta.label}',
                            style: RaFonts.poppins(fontSize: 15, fontWeight: FontWeight.w700, color: t.textPrimary),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children: [
                        if (activeIdx != 0)
                          OutlinedButton.icon(
                            onPressed: () => _guardUnsavedBeforeNav(() => ref.read(studioProvider.notifier).setTab(0)),
                            icon: const Icon(Icons.arrow_back_rounded, size: 15),
                            label: const Text('Back to Templates'),
                          ),
                        if (widget.inFullscreenDialog)
                          ElevatedButton.icon(
                            onPressed: () {
                              ref.read(studioProvider.notifier).toggleFullScreen(false);
                              Navigator.of(context).pop();
                            },
                            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple, foregroundColor: Colors.white),
                            icon: const Icon(Icons.fullscreen_exit_rounded, size: 16),
                            label: const Text('Exit Fullscreen'),
                          )
                        else
                          ElevatedButton.icon(
                            onPressed: () {
                              ref.read(studioProvider.notifier).toggleFullScreen(true);
                              showDialog(
                                context: context,
                                useSafeArea: false,
                                builder: (ctx) => Dialog.fullscreen(
                                  backgroundColor: RaThemeColors.of(ctx).bg,
                                  child: const Scaffold(
                                    body: SafeArea(
                                      child: SingleChildScrollView(
                                        padding: EdgeInsets.all(14),
                                        child: ReportsTemplatesStudioShell(inFullscreenDialog: true),
                                      ),
                                    ),
                                  ),
                                ),
                              ).then((_) {
                                if (mounted) ref.read(studioProvider.notifier).toggleFullScreen(false);
                              });
                            },
                            icon: const Icon(Icons.fullscreen_rounded, size: 16),
                            label: const Text('Fullscreen'),
                          ),
                      ],
                    ),
                  ],
                ),
              const SizedBox(height: 12),

              // 11 Internal Studio Navigation Tabs
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: List.generate(kStudioTabs.length, (i) {
                    final tab = kStudioTabs[i];
                    final sel = i == activeIdx;
                    return Padding(
                      padding: const EdgeInsets.only(right: 6),
                      child: Material(
                        color: Colors.transparent,
                        child: InkWell(
                          borderRadius: BorderRadius.circular(18),
                          onTap: () => _guardUnsavedBeforeNav(() => ref.read(studioProvider.notifier).setTab(i)),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 140),
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                            decoration: BoxDecoration(
                              gradient: sel ? RaPalette.activeTabGrad : null,
                              color: sel ? null : t.inputFill,
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: sel ? Colors.transparent : t.border),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(_tabIcon(i), size: 14.5, color: sel ? Colors.white : RaPalette.purple),
                                const SizedBox(width: 6),
                                Text(
                                  tab.label,
                                  style: RaFonts.inter(
                                    fontSize: 12,
                                    fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                                    color: sel ? Colors.white : t.textPrimary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),

        if (st.isLoading || st.isBusy)
          const Padding(
            padding: EdgeInsets.only(bottom: 10),
            child: LinearProgressIndicator(minHeight: 3),
          ),

        if (st.error != null)
          Container(
            width: double.infinity,
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: RaPalette.rose.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: RaPalette.rose.withValues(alpha: 0.35)),
            ),
            child: Row(
              children: [
                const Icon(Icons.error_outline, color: RaPalette.rose, size: 18),
                const SizedBox(width: 8),
                Expanded(child: Text(st.error!, style: const TextStyle(color: RaPalette.rose, fontSize: 12))),
                TextButton(onPressed: () => ref.read(studioProvider.notifier).loadCurrentTab(), child: const Text('Retry')),
              ],
            ),
          ),

        _buildStudioTabBody(activeIdx),
      ],
    );
  }

  IconData _tabIcon(int i) {
    switch (i) {
      case 0: return Icons.collections_bookmark_outlined;
      case 1: return Icons.design_services_outlined;
      case 2: return Icons.palette_outlined;
      case 3: return Icons.widgets_outlined;
      case 4: return Icons.dataset_linked_outlined;
      case 5: return Icons.assignment_turned_in_outlined;
      case 6: return Icons.history_rounded;
      case 7: return Icons.verified_outlined;
      case 8: return Icons.print_outlined;
      case 9: return Icons.analytics_outlined;
      case 10:
      default: return Icons.tune_outlined;
    }
  }

  Widget _buildStudioTabBody(int idx) {
    switch (idx) {
      case 0: return const StudioLibraryTab();
      case 1: return StudioBuilderTab(inFullscreen: widget.inFullscreenDialog);
      case 2: return const StudioThemeTab();
      case 3: return const StudioLayoutComponentsTab();
      case 4: return const StudioDataBindingTab();
      case 5: return const StudioAssignmentTab();
      case 6: return const StudioVersionHistoryTab();
      case 7: return const StudioApprovalPublishingTab();
      case 8: return const StudioPrintPdfTab();
      case 9: return const StudioAnalyticsTab();
      case 10:
      default: return const StudioSettingsTab();
    }
  }
}
