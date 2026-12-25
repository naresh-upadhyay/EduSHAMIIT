import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../services/supabase_service.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../providers/ra_provider.dart';
import '../../services/ra_api_service.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_models.dart';
import '../studio_provider.dart';
import '../widgets/studio_canvas_element.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class StudioBuilderTab extends ConsumerStatefulWidget {
  final bool inFullscreen;
  const StudioBuilderTab({super.key, this.inFullscreen = false});
  @override
  ConsumerState<StudioBuilderTab> createState() => _StudioBuilderTabState();
}

class _StudioBuilderTabState extends ConsumerState<StudioBuilderTab> {
  final _nameCtrl = TextEditingController();
  final _compSearchCtrl = TextEditingController();
  final _aiPromptCtrl = TextEditingController();
  final _inlineTextCtrl = TextEditingController();
  final _fallbackCtrl = TextEditingController();
  final _titleCtrl = TextEditingController();
  final _propPrimaryCtrl = TextEditingController();
  final _propSecondaryCtrl = TextEditingController();
  final _propThirdCtrl = TextEditingController();
  final _subCtrl = TextEditingController();
  final _wmCtrl = TextEditingController();
  final _pageNameCtrl = TextEditingController();
  final _xCtrl = TextEditingController();
  final _yCtrl = TextEditingController();
  final _wCtrl = TextEditingController();
  final _hCtrl = TextEditingController();
  final _geoXFocus = FocusNode();
  final _geoYFocus = FocusNode();
  final _geoWFocus = FocusNode();
  final _geoHFocus = FocusNode();
  final _canvasFocusNode = FocusNode();

  String? _loadedTemplateId;
  String? _loadedSelectedId;
  String? _loadedPageKey;
  int _leftInnerTab = 0; // 0: Components, 1: Layouts, 2: My Blocks
  int _rightInspectorTab =
      0; // 0: Properties, 1: Style, 2: Data Binding, 3: Conditions, 4: Advanced
  bool _showLeftPanel = true;
  bool _showRightPanel = true;
  bool _autoFitMode = true;
  final String _selectedCatalogCategory = 'ALL';
  String _bindingSearch = '';

  @override
  void dispose() {
    _nameCtrl.dispose();
    _compSearchCtrl.dispose();
    _aiPromptCtrl.dispose();
    _inlineTextCtrl.dispose();
    _fallbackCtrl.dispose();
    _titleCtrl.dispose();
    _propPrimaryCtrl.dispose();
    _propSecondaryCtrl.dispose();
    _propThirdCtrl.dispose();
    _subCtrl.dispose();
    _wmCtrl.dispose();
    _pageNameCtrl.dispose();
    _xCtrl.dispose();
    _yCtrl.dispose();
    _wCtrl.dispose();
    _hCtrl.dispose();
    _geoXFocus.dispose();
    _geoYFocus.dispose();
    _geoWFocus.dispose();
    _geoHFocus.dispose();
    _canvasFocusNode.dispose();
    super.dispose();
  }

  void _syncGeometryControllers(Map<String, dynamic>? cmp) {
    if (cmp == null) return;
    if (!_geoXFocus.hasFocus) {
      _xCtrl.text = '${((cmp['x'] as num?) ?? 0).round()}';
    }
    if (!_geoYFocus.hasFocus) {
      _yCtrl.text = '${((cmp['y'] as num?) ?? 0).round()}';
    }
    if (!_geoWFocus.hasFocus) {
      _wCtrl.text = '${((cmp['w'] as num?) ?? 100).round()}';
    }
    if (!_geoHFocus.hasFocus) {
      _hCtrl.text = '${((cmp['h'] as num?) ?? 40).round()}';
    }
  }

  Future<void> _confirmAndDeleteComponent(
      Map<String, dynamic> cmp, StudioNotifier notifier) async {
    final ctype = '${cmp['type'] ?? ''}';
    if (ctype == 'subject_table' ||
        ctype == 'institution_banner' ||
        cmp['group_id'] != null) {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Remove Component?'),
          content: Text(
              'Remove "${cmp['title'] ?? ctype}" from this page? You can restore it anytime with Undo (Ctrl+Z).'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx, false),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                  backgroundColor: RaPalette.rose,
                  foregroundColor: Colors.white),
              child: const Text('Remove'),
            ),
          ],
        ),
      );
      if (ok != true) return;
    }
    notifier.deleteComponentById('${cmp['id']}');
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
          content: Text(msg),
          backgroundColor: isError ? RaPalette.rose : RaPalette.emerald),
    );
  }

  Future<void> _previewPdf() async {
    final st = ref.read(studioProvider);
    if (st.activeTemplate == null || st.activeSchema == null) return;
    try {
      final payload = {
        ...st.activeTemplate!,
        'document_schema': st.activeSchema,
      };
      final bytes = await StudioApiService.instance.renderPreviewPdfBytes(
        payload,
        resultId: st.previewUseRealStudent ? st.previewResultId : null,
      );
      await raSaveAndOpenBytes(
          '${'${st.activeTemplate!['template_name']}'.replaceAll(' ', '_')}_preview.pdf',
          bytes);
      _toast('PDF preview rendered directly from your live canvas!');
    } catch (e) {
      _toast(e.toString(), isError: true);
    }
  }

  Future<void> _selectRealStudentDialog() async {
    final raState = ref.read(resultsAssessmentProvider);
    var results = raState.results;
    if (results.isEmpty) {
      final fetched = await RaApiService.instance
          .listResults(academicYear: raState.academicYear, pageSize: 20);
      if (!mounted) return;
      final list = (fetched['items'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
      if (list.isEmpty) {
        _toast(
            'No calculated student results found yet. Calculate results in Results & Reports first.',
            isError: true);
        return;
      }
      await showDialog(
        context: context,
        builder: (ctx) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: const Text('Select Real Student for Preview'),
          content: SizedBox(
            width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
            height: math.min(320, MediaQuery.sizeOf(ctx).height * 0.65),
            child: ListView.builder(
              itemCount: list.length,
              itemBuilder: (_, i) {
                final r = list[i];
                return ListTile(
                  title: Text(
                      '${r['student_name']} (${r['class_name']} - ${r['section_name']})'),
                  subtitle: Text(
                      '${r['percentage']}% • Grade ${r['grade']} • ${r['result_status']}'),
                  onTap: () {
                    Navigator.pop(ctx);
                    ref.read(studioProvider.notifier).refreshPreviewData(
                        resultId: '${r['id']}', useReal: true);
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'))
          ],
        ),
      );
      return;
    }

    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
        title: const Text('Select Real Student for Preview'),
        content: SizedBox(
          width: math.min(440, MediaQuery.sizeOf(ctx).width - 80),
          height: math.min(320, MediaQuery.sizeOf(ctx).height * 0.65),
          child: ListView.builder(
            itemCount: results.length,
            itemBuilder: (_, i) {
              final r = results[i];
              return ListTile(
                title: Text(
                    '${r.studentName} (${r.className} - ${r.sectionName})'),
                subtitle: Text(
                    '${r.percentage}% • Grade ${r.grade} • ${r.resultStatus}'),
                onTap: () {
                  Navigator.pop(ctx);
                  ref
                      .read(studioProvider.notifier)
                      .refreshPreviewData(resultId: r.id, useReal: true);
                },
              );
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel'))
        ],
      ),
    );
  }

  void _showShortcutsHelp() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Visual Builder Keyboard Shortcuts'),
        content: const Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('• Ctrl / Cmd + Z  — Undo last design change'),
            Text('• Ctrl / Cmd + Y  — Redo design change'),
            Text('• Ctrl / Cmd + C  — Copy selected element'),
            Text('• Ctrl / Cmd + V  — Paste copied element'),
            Text('• Arrow Keys      — Nudge element by 4px'),
            Text('• Double Click    — Inline edit text / headings directly'),
            Text('• Shift + Click   — Multi-select components for align/group'),
            Text('• Delete / Backspace — Remove selected unlocked element'),
          ],
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Got it'))
        ],
      ),
    );
  }

  Future<void> _saveSelectedAsReusableBlock() async {
    final st = ref.read(studioProvider);
    final selected = st.currentPageComponents
        .where((c) => st.selectedComponentIds.contains('${c['id']}'))
        .toList();
    if (selected.isEmpty) return;
    final ctrl =
        TextEditingController(text: '${selected.first['title']} Block');
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Save as Reusable Block (My Blocks)'),
        content: TextField(
            controller: ctrl,
            decoration: const InputDecoration(
                labelText: 'Block Name *', border: OutlineInputBorder())),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (ctrl.text.trim().isEmpty) return;
              Navigator.pop(ctx);
              await StudioApiService.instance.upsertBlock({
                'block_name': ctrl.text.trim(),
                'category':
                    '${selected.first['category'] ?? 'Custom Components'}',
                'description':
                    '${selected.length} component(s) saved from Studio',
                'block_schema': selected,
              });
              await ref.read(studioProvider.notifier).loadBlocks();
              _toast('Saved to My Blocks cleanly.');
            },
            style: ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
            child:
                const Text('Save Block', style: TextStyle(color: Colors.white)),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final t = RaThemeColors.of(context);
    final notifier = ref.read(studioProvider.notifier);
    final tpl = st.activeTemplate;
    final sch = st.activeSchema;

    if (tpl == null || sch == null) {
      return RaSectionCard(
        title: 'Template Builder',
        icon: Icons.design_services_rounded,
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Center(
            child: Column(
              children: [
                const Text(
                    'Select a template from Template Library or create a new draft to launch the Visual Builder.'),
                const SizedBox(height: 12),
                ElevatedButton(
                    onPressed: () => notifier.setTab(0),
                    child: const Text('Open Template Library')),
              ],
            ),
          ),
        ),
      );
    }

    if (_loadedTemplateId != '${tpl['id']}') {
      _loadedTemplateId = '${tpl['id']}';
      _nameCtrl.text = '${tpl['template_name'] ?? ''}';
    }

    final curPageKey =
        '${tpl['id']}_${st.activePageIndex}_${st.currentPage?['id'] ?? ''}';
    if (_loadedPageKey != curPageKey) {
      _loadedPageKey = curPageKey;
      _wmCtrl.text = '${st.currentPage?['watermark_text'] ?? ''}';
      _pageNameCtrl.text =
          '${st.currentPage?['name'] ?? 'Page ${st.activePageIndex + 1}'}';
    }

    final primarySel = st.primarySelectedComponent;
    if (_loadedSelectedId != '${primarySel?['id']}') {
      _loadedSelectedId = '${primarySel?['id']}';
      final bind = primarySel?['data_binding'] is Map
          ? Map<String, dynamic>.from(primarySel!['data_binding'] as Map)
          : const <String, dynamic>{};
      final pProps = primarySel?['props'] is Map
          ? Map<String, dynamic>.from(primarySel!['props'] as Map)
          : const <String, dynamic>{};
      _titleCtrl.text = '${primarySel?['title'] ?? ''}';
      _fallbackCtrl.text = '${bind['fallback'] ?? ''}';
      _subCtrl.text = '';
      final pType = '${primarySel?['type'] ?? ''}';
      if (pType == 'subject_table') {
        _propPrimaryCtrl.text = '${pProps['section_title'] ?? ''}';
      } else if (pType == 'institution_banner' ||
          pType == 'decorative_banner') {
        _propPrimaryCtrl.text = '${pProps['report_heading'] ?? 'REPORT CARD'}';
        _subCtrl.text = '${pProps['sub_heading'] ?? ''}';
      } else if (pType == 'signature_block') {
        _propPrimaryCtrl.text = '${pProps['left_label'] ?? 'Class Teacher'}';
        _propSecondaryCtrl.text = '${pProps['right_label'] ?? 'Principal'}';
        _propThirdCtrl.text =
            '${pProps['parent_label'] ?? 'Parent / Guardian'}';
      } else if (pType.startsWith('summary_')) {
        _propPrimaryCtrl.text =
            '${pProps['label'] ?? primarySel?['title'] ?? ''}';
        _subCtrl.text = '${pProps['unit'] ?? ''}';
      } else if (pType == 'chart_subject_bar') {
        _propPrimaryCtrl.text = '${pProps['chart_title'] ?? ''}';
      } else if (pType == 'student_photo' || pType == 'image') {
        _propPrimaryCtrl.text = '${pProps['image_url'] ?? ''}';
      } else if (pType == 'co_scholastic_table' ||
          pType == 'attendance_card' ||
          pType == 'grading_scale_table' ||
          pType == 'teacher_remarks' ||
          pType == 'principal_remarks' ||
          pType == 'remarks_box') {
        _propPrimaryCtrl.text = '${pProps['heading'] ?? ''}';
        _propSecondaryCtrl.text = '${bind['fallback'] ?? ''}';
      } else {
        _propPrimaryCtrl.text = '${pProps['text'] ?? ''}';
      }
      _syncGeometryControllers(primarySel);
    } else if (primarySel != null) {
      _syncGeometryControllers(primarySel);
    }

    String role = 'admin';
    try {
      role = (SupabaseService.currentUser?.userMetadata?['role'] ?? 'admin')
          .toString()
          .toLowerCase();
    } catch (_) {
      role = 'admin';
    }
    final canApprove = const {
      'super_admin',
      'superadmin',
      'director',
      'admin',
      'principal',
      'institute_admin',
      'academic_head',
      'hod'
    }.contains(role);
    final isWide = MediaQuery.of(context).size.width >= 1120;
    final isTablet = MediaQuery.of(context).size.width >= 760;

    // Keyboard shortcuts are strictly scoped around the Paper Canvas so TextFields in sidebars never lose focus/characters.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Optimistic Concurrency Conflict Banner
        if (st.autosaveStatus == StudioAutosaveStatus.conflict)
          Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
                color: RaPalette.amber.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: RaPalette.amber)),
            child: Row(
              children: [
                const Icon(Icons.warning_amber_rounded, color: RaPalette.amber),
                const SizedBox(width: 8),
                Expanded(
                    child: Text(
                        st.conflictMessage ??
                            'Another editor saved a newer version of this template.',
                        style: const TextStyle(fontSize: 12))),
                OutlinedButton(
                    onPressed: () =>
                        notifier.openTemplateInBuilder('${tpl['id']}'),
                    child: const Text('Reload Latest')),
                const SizedBox(width: 6),
                ElevatedButton(
                    onPressed: () => notifier.saveBuilderTemplate(
                        createVersion: true, forceOverwrite: true),
                    child: const Text('Force Keep Mine')),
              ],
            ),
          ),

        // Top Action Bar (matching Reference Design: Autosave status, Preview PDF, Save Draft, Save & Approve)
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.border)),
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.view_quilt_rounded,
                      color: RaPalette.purple, size: 18),
                  const SizedBox(width: 8),
                  Text('Template Builder',
                      style: RaFonts.poppins(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: t.textPrimary)),
                  const SizedBox(width: 8),
                  if (!isWide) ...[
                    IconButton(
                        tooltip: 'Toggle Component Library',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            setState(() => _showLeftPanel = !_showLeftPanel),
                        icon:
                            const Icon(Icons.view_sidebar_outlined, size: 18)),
                    IconButton(
                        tooltip: 'Toggle Properties Inspector',
                        visualDensity: VisualDensity.compact,
                        onPressed: () =>
                            setState(() => _showRightPanel = !_showRightPanel),
                        icon: const Icon(Icons.tune_rounded, size: 18)),
                  ],
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  _buildAutosaveBadge(st, notifier),
                  OutlinedButton.icon(
                    onPressed: _previewPdf,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.textPrimary,
                      backgroundColor: t.inputFill,
                      side: BorderSide(color: t.border),
                    ),
                    icon: const Icon(Icons.visibility_outlined, size: 15),
                    label: const Text('Preview (PDF)',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  OutlinedButton.icon(
                    onPressed: () async {
                      final ok = await notifier.saveBuilderTemplate(
                          createVersion: true,
                          changeSummary: 'Explicit Draft Save');
                      if (ok) {
                        _toast(
                            'Draft revision saved (${st.activeTemplate?['version_label'] ?? ''}).');
                      }
                    },
                    style: OutlinedButton.styleFrom(
                      foregroundColor: t.textPrimary,
                      backgroundColor: t.inputFill,
                      side: BorderSide(color: t.border),
                    ),
                    icon: const Icon(Icons.save_outlined, size: 15),
                    label: const Text('Save Draft',
                        style: TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w600)),
                  ),
                  ElevatedButton.icon(
                    onPressed: () async {
                      final ok = await notifier.saveBuilderTemplate(
                          createVersion: true,
                          changeSummary: 'Submitted for review');
                      if (ok) {
                        await StudioApiService.instance.approvalAction(
                            '${tpl['id']}', canApprove ? 'APPROVE' : 'SUBMIT',
                            comments: canApprove
                                ? 'Approved directly from Builder'
                                : 'Submitted from Builder');
                        await notifier.openTemplateInBuilder('${tpl['id']}');
                        _toast(canApprove
                            ? 'Template saved & approved!'
                            : 'Template saved & submitted for approval!');
                      }
                    },
                    icon: const Icon(Icons.check_rounded,
                        size: 15, color: Colors.white),
                    label: Text(canApprove ? 'Save & Approve' : 'Save & Submit',
                        style: const TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: RaPalette.purple),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // 3-Panel Visual Workspace
        if (isWide)
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(width: 256, child: _buildLeftPanel(st, t, notifier)),
              const SizedBox(width: 10),
              Expanded(
                  child: _buildMiddleCanvasArea(st, t, notifier, isTablet)),
              const SizedBox(width: 10),
              SizedBox(
                  width: 308,
                  child: _buildRightInspector(st, t, notifier, primarySel)),
            ],
          )
        else
          Column(
            children: [
              if (_showLeftPanel) ...[
                _buildLeftPanel(st, t, notifier),
                const SizedBox(height: 10)
              ],
              _buildMiddleCanvasArea(st, t, notifier, isTablet),
              if (_showRightPanel) ...[
                const SizedBox(height: 10),
                _buildRightInspector(st, t, notifier, primarySel)
              ],
            ],
          ),
      ],
    );
  }

  void _nudgeSelected(double dx, double dy) {
    final st = ref.read(studioProvider);
    if (st.editingTextComponentId != null || st.selectedComponentIds.isEmpty) {
      return;
    }
    final notifier = ref.read(studioProvider.notifier);
    for (final cid in st.selectedComponentIds) {
      notifier.updateComponent(cid, (c) {
        if (c['locked'] == true) return c;
        c['x'] = (((c['x'] as num?)?.toDouble() ?? 0) + dx).clamp(0.0, 2000.0);
        c['y'] = (((c['y'] as num?)?.toDouble() ?? 0) + dy).clamp(0.0, 2000.0);
        return c;
      });
    }
  }

  Widget _buildAutosaveBadge(StudioState st, StudioNotifier notifier) {
    String lbl = 'Ready';
    Color col = RaPalette.emerald;
    if (st.autosaveStatus == StudioAutosaveStatus.saving) {
      lbl = 'Saving...';
      col = RaPalette.primary;
    } else if (st.autosaveStatus == StudioAutosaveStatus.error) {
      lbl = 'Save failed';
      col = RaPalette.rose;
    } else if (st.hasUnsavedChanges) {
      lbl = 'Unsaved edits';
      col = RaPalette.amber;
    } else if (st.lastSavedAt != null) {
      final ts = st.lastSavedAt!;
      lbl =
          'Auto-saved (${ts.hour.toString().padLeft(2, '0')}:${ts.minute.toString().padLeft(2, '0')}:${ts.second.toString().padLeft(2, '0')})';
    }
    return InkWell(
      onTap: st.autosaveStatus == StudioAutosaveStatus.error
          ? () => notifier.saveBuilderTemplate(createVersion: false)
          : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
            color: col.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: col.withValues(alpha: 0.35))),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
                st.autosaveStatus == StudioAutosaveStatus.error
                    ? Icons.refresh_rounded
                    : Icons.cloud_done_outlined,
                size: 14,
                color: col),
            const SizedBox(width: 5),
            Text(lbl,
                style: TextStyle(
                    fontSize: 11.5, fontWeight: FontWeight.w600, color: col)),
          ],
        ),
      ),
    );
  }

  // ── LEFT PANEL: TEMPLATE INFO + COMPONENTS / LAYOUTS / MY BLOCKS + AI ─────
  Widget _buildLeftPanel(
      StudioState st, RaThemeColors t, StudioNotifier notifier) {
    final tpl = st.activeTemplate!;
    final sch = st.activeSchema!;
    final cats = (st.lookups['document_categories'] as List? ?? [])
        .whereType<Map>()
        .toList();
    final compQuery = _compSearchCtrl.text.trim().toLowerCase();
    final filteredCatalog = kStudioComponentCatalog.where((m) {
      if (_selectedCatalogCategory != 'ALL' &&
          m.category != _selectedCatalogCategory) {
        return false;
      }
      if (compQuery.isNotEmpty &&
          !m.title.toLowerCase().contains(compQuery) &&
          !m.category.toLowerCase().contains(compQuery)) {
        return false;
      }
      return true;
    }).toList();

    final grouped = <String, List<StudioComponentMeta>>{};
    for (final m in filteredCatalog) {
      grouped.putIfAbsent(m.category, () => []).add(m);
    }

    return Column(
      children: [
        // Template Info Card
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Template Info',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RaFonts.poppins(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: RaPalette.purple),
                    ),
                  ),
                  const SizedBox(width: 6),
                  RaStatusChip(
                      '${tpl['approval_status'] ?? tpl['status'] ?? 'DRAFT'}'),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: _nameCtrl,
                onChanged: (v) =>
                    notifier.updateTemplateMetadata(templateName: v),
                decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Template Name *',
                    border: OutlineInputBorder()),
              ),
              const SizedBox(height: 8),
              AppSearchableDropdown<String>(
                label: 'Report Type',
                value: '${tpl['document_category'] ?? 'ANNUAL_REPORT_CARD'}',
                items: cats.isNotEmpty
                    ? cats.map((c) => '${c['code']}').toList()
                    : const [
                        'ANNUAL_REPORT_CARD',
                        'SEMESTER_RESULT',
                        'MERIT_CERTIFICATE'
                      ],
                itemLabel: (c) =>
                    '${cats.where((e) => '${e['code']}' == c).firstOrNull?['label'] ?? c}',
                onChanged: (v) =>
                    notifier.updateTemplateMetadata(documentCategory: v),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Components / Layouts / My Blocks Card
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
              color: t.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: t.border)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  _innerTabBtn('Components', 0, t),
                  const SizedBox(width: 4),
                  _innerTabBtn('Layouts', 1, t),
                  const SizedBox(width: 4),
                  _innerTabBtn('My Blocks', 2, t),
                ],
              ),
              const SizedBox(height: 8),
              if (_leftInnerTab == 0) ...[
                TextField(
                  controller: _compSearchCtrl,
                  onChanged: (_) => setState(() {}),
                  decoration: const InputDecoration(
                      isDense: true,
                      prefixIcon: Icon(Icons.search, size: 16),
                      hintText: 'Search components...',
                      border: OutlineInputBorder()),
                ),
                const SizedBox(height: 8),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 370),
                  child: Material(
                    type: MaterialType.transparency,
                    child: ListView(
                      shrinkWrap: true,
                      children: grouped.entries.map((e) {
                        return ExpansionTile(
                          tilePadding:
                              const EdgeInsets.symmetric(horizontal: 4),
                          initiallyExpanded:
                              e.key == 'Institution & Branding' ||
                                  e.key == 'Student Information' ||
                                  e.key == 'Marks & Academic Results' ||
                                  compQuery.isNotEmpty,
                          title: Text(e.key,
                              style: RaFonts.inter(
                                  fontSize: 11.8,
                                  fontWeight: FontWeight.w700,
                                  color: RaPalette.purple)),
                          children: [
                            GridView.count(
                              crossAxisCount: 2,
                              shrinkWrap: true,
                              physics: const NeverScrollableScrollPhysics(),
                              childAspectRatio: 1.55,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                              padding: const EdgeInsets.only(bottom: 8),
                              children: e.value.map((m) {
                                final tile = InkWell(
                                  borderRadius: BorderRadius.circular(8),
                                  onTap: () => notifier.addComponentFromMeta(m),
                                  child: Container(
                                    padding: const EdgeInsets.all(6),
                                    decoration: BoxDecoration(
                                        color: t.inputFill,
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(color: t.border)),
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.center,
                                      children: [
                                        Icon(_iconForMeta(m.iconKey),
                                            size: 18, color: RaPalette.primary),
                                        const SizedBox(height: 3),
                                        Text(m.title,
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            textAlign: TextAlign.center,
                                            style: const TextStyle(
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600)),
                                      ],
                                    ),
                                  ),
                                );
                                return Draggable<StudioComponentMeta>(
                                  data: m,
                                  feedback: Material(
                                    elevation: 4,
                                    borderRadius: BorderRadius.circular(8),
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 6),
                                      decoration: BoxDecoration(
                                          color: RaPalette.primary,
                                          borderRadius:
                                              BorderRadius.circular(8)),
                                      child: Text('+ ${m.title}',
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700)),
                                    ),
                                  ),
                                  child: tile,
                                );
                              }).toList(),
                            ),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              ] else if (_leftInnerTab == 1) ...[
                AppSearchableDropdown<String>(
                  label: 'Paper Size',
                  value: '${sch['paper_size'] ?? 'A4'}',
                  items: SystemLookupService.instance.cachedCodes('PAPER_SIZE', platformMode: false, fallback: const ['A4', 'A3', 'LETTER', 'LEGAL']),
                  itemLabel: (v) => v,
                  onChanged: (v) =>
                      notifier.updateDocumentPageSettings(paperSize: v),
                ),
                const SizedBox(height: 8),
                AppSearchableDropdown<String>(
                  label: 'Orientation',
                  value: '${sch['orientation'] ?? 'Portrait'}',
                  items: SystemLookupService.instance.cachedLabels('PAGE_ORIENTATION', platformMode: false, fallback: const ['Portrait', 'Landscape']),
                  itemLabel: (v) => v,
                  onChanged: (v) =>
                      notifier.updateDocumentPageSettings(orientation: v),
                ),
                const SizedBox(height: 8),
                SwitchListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Show Page Numbers in Footer',
                      style: TextStyle(fontSize: 12)),
                  value: (sch['footer']?['show_page_numbers'] ?? true) == true,
                  onChanged: (v) => notifier.updateDocumentPageSettings(
                      footer: {
                        ...(sch['footer'] as Map? ?? {}),
                        'show_page_numbers': v
                      }),
                ),
              ] else ...[
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text('Saved Blocks (${st.reusableBlocks.length})',
                        style: const TextStyle(
                            fontSize: 12, fontWeight: FontWeight.w700)),
                    TextButton(
                      onPressed: st.selectedComponentIds.isEmpty
                          ? null
                          : _saveSelectedAsReusableBlock,
                      child: const Text('+ Save Selected',
                          style: TextStyle(fontSize: 11)),
                    ),
                  ],
                ),
                ...st.reusableBlocks.map((b) => ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text('${b['block_name']}',
                          style: const TextStyle(
                              fontSize: 12, fontWeight: FontWeight.w600)),
                      subtitle: Text('${b['component_count'] ?? 1} item(s)',
                          style: const TextStyle(fontSize: 10.5)),
                      trailing: IconButton(
                        tooltip: 'Insert Block into Canvas',
                        icon: const Icon(Icons.add_circle_outline,
                            size: 18, color: RaPalette.primary),
                        onPressed: () => notifier.insertReusableBlock(b),
                      ),
                    )),
              ],
            ],
          ),
        ),
        const SizedBox(height: 10),

        // AI Template Assistant Card
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: [
              RaPalette.purple.withValues(alpha: 0.10),
              RaPalette.primary.withValues(alpha: 0.06)
            ]),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: RaPalette.purple.withValues(alpha: 0.3)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(Icons.auto_awesome,
                      color: RaPalette.purple, size: 16),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'AI Template Assistant',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: RaFonts.poppins(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: RaPalette.purple),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                  'Describe the report card you want or click an optimization action:',
                  style: TextStyle(fontSize: 11, color: t.textSecondary)),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _aiPromptCtrl,
                      maxLines: 2,
                      style: const TextStyle(fontSize: 11.5),
                      decoration: const InputDecoration(
                          isDense: true,
                          hintText:
                              'e.g., CBSE blue header, photo left, marks table & remarks',
                          border: OutlineInputBorder()),
                    ),
                  ),
                  const SizedBox(width: 6),
                  IconButton.filled(
                    tooltip: 'Generate Layout',
                    style:
                        IconButton.styleFrom(backgroundColor: RaPalette.purple),
                    onPressed: () async {
                      final res = await notifier.runAiAssist(
                          _aiPromptCtrl.text.trim(), 'generate_from_prompt');
                      if (res != null) {
                        _toast(
                            '${res['summary'] ?? 'AI Layout generated cleanly!'}');
                      }
                    },
                    icon: const Icon(Icons.send_rounded,
                        size: 16, color: Colors.white),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 4,
                runSpacing: 4,
                children: [
                  _aiChip('Improve Design', 'improve_design'),
                  _aiChip('Print Optimize', 'optimize_print'),
                  _aiChip('Alt Palette', 'alternate_theme'),
                  _aiChip('+ Page 2', 'add_second_page'),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _aiChip(String label, String action) => ActionChip(
        label: Text(label, style: const TextStyle(fontSize: 10)),
        visualDensity: VisualDensity.compact,
        onPressed: () async {
          final res = await ref
              .read(studioProvider.notifier)
              .runAiAssist(_aiPromptCtrl.text.trim(), action);
          if (res != null) _toast('${res['summary'] ?? 'Updated design'}');
        },
      );

  Widget _innerTabBtn(String label, int idx, RaThemeColors t) {
    final sel = _leftInnerTab == idx;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _leftInnerTab = idx),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 7),
          decoration: BoxDecoration(
            color:
                sel ? RaPalette.primary.withValues(alpha: 0.12) : t.inputFill,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: sel ? RaPalette.primary : t.border),
          ),
          alignment: Alignment.center,
          child: Text(label,
              style: TextStyle(
                  fontSize: 11,
                  fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                  color: sel ? RaPalette.primary : t.textPrimary)),
        ),
      ),
    );
  }

  // ── MIDDLE PANEL: RULERS + CANVAS + DRAG/RESIZE + RICH TEXT TOOLBAR ────────
  Widget _buildMiddleCanvasArea(
      StudioState st, RaThemeColors t, StudioNotifier notifier, bool isTablet) {
    final sch = st.activeSchema!;
    final rawW = (sch['width_px'] as num?)?.toDouble() ?? 794.0;
    final rawH = (sch['height_px'] as num?)?.toDouble() ?? 1123.0;
    final deviceFactor = st.previewDevice == 'mobile'
        ? 0.56
        : (st.previewDevice == 'tablet' ? 0.80 : 1.0);
    final pages = st.activePages;
    final curPg = st.currentPage;
    final comps = st.currentPageComponents;
    final editingCmp = st.editingTextComponentId == null
        ? null
        : comps
            .where((c) => '${c['id']}' == st.editingTextComponentId)
            .firstOrNull;
    final selCmp = st.primarySelectedComponent;
    final showRichBar = editingCmp != null ||
        (selCmp != null &&
            const {'text', 'rich_text', 'heading'}
                .contains('${selCmp['type']}'));

    final hasRibbonTheme = comps.any((c) =>
        c['style'] is Map &&
        ((c['style'] as Map)['wave_style'] == 'modern_ribbon' ||
            (c['style'] as Map)['wave_banner'] == true));
    final bannerNode = comps
        .where((c) =>
            c['type'] == 'institution_banner' ||
            c['type'] == 'decorative_banner')
        .firstOrNull;
    final bannerStyle = bannerNode?['style'] is Map
        ? Map<String, dynamic>.from(bannerNode!['style'] as Map)
        : const <String, dynamic>{};
    Color hexCol(dynamic raw, Color fb) {
      final s = '${raw ?? ''}'.trim().replaceFirst('#', '');
      if (s.length == 6) {
        final v = int.tryParse('FF$s', radix: 16);
        if (v != null) return Color(v);
      }
      return fb;
    }

    final wavePrimary = hexCol(
        bannerStyle['background_color'] ?? bannerStyle['primary_color'],
        RaPalette.primary);
    final waveAccent = hexCol(bannerStyle['accent_color'], RaPalette.amber);

    final screenH = MediaQuery.of(context).size.height;
    final canvasMaxH =
        widget.inFullscreen ? (screenH - 235).clamp(560.0, 1200.0) : 780.0;
    final btnStyle = OutlinedButton.styleFrom(
      foregroundColor: t.textPrimary,
      backgroundColor: t.inputFill,
      side: BorderSide(color: t.border),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
    );

    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: t.surface,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: t.border)),
      child: LayoutBuilder(
        builder: (context, canvasBox) {
          final availW = (canvasBox.maxWidth - (st.showRuler ? 66 : 38))
              .clamp(240.0, 2200.0);
          final autoFitZoom = (availW / rawW).clamp(0.42, 1.15);
          final zoom = (_autoFitMode && st.previewDevice == 'desktop')
              ? autoFitZoom
              : (st.zoom * deviceFactor).clamp(0.35, 1.8);
          final scaledW = rawW * zoom;
          final scaledH = rawH * zoom;
          final displayPct = (zoom * 100).round();

          return Column(
            children: [
              // Top Canvas Toolbar
              Wrap(
                spacing: 6,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                          tooltip: 'Undo (Ctrl+Z)',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              st.undoStack.isEmpty ? null : notifier.undo,
                          icon: Icon(Icons.undo_rounded,
                              size: 18,
                              color: st.undoStack.isEmpty
                                  ? t.textMuted
                                  : t.textPrimary)),
                      IconButton(
                          tooltip: 'Redo (Ctrl+Y)',
                          visualDensity: VisualDensity.compact,
                          onPressed:
                              st.redoStack.isEmpty ? null : notifier.redo,
                          icon: Icon(Icons.redo_rounded,
                              size: 18,
                              color: st.redoStack.isEmpty
                                  ? t.textMuted
                                  : t.textPrimary)),
                      IconButton(
                        tooltip: 'Zoom Out',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          setState(() => _autoFitMode = false);
                          notifier.setCanvasControls(
                              zoom: (zoom - 0.1).clamp(0.4, 1.8));
                        },
                        icon: Icon(Icons.zoom_out_rounded,
                            size: 18, color: t.textPrimary),
                      ),
                      Text('$displayPct%',
                          style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: t.textPrimary)),
                      IconButton(
                        tooltip: 'Zoom In',
                        visualDensity: VisualDensity.compact,
                        onPressed: () {
                          setState(() => _autoFitMode = false);
                          notifier.setCanvasControls(
                              zoom: (zoom + 0.1).clamp(0.4, 1.8));
                        },
                        icon: Icon(Icons.zoom_in_rounded,
                            size: 18, color: t.textPrimary),
                      ),
                      OutlinedButton(
                        onPressed: () {
                          setState(() => _autoFitMode = true);
                          notifier.setCanvasControls(zoom: autoFitZoom);
                        },
                        style: btnStyle.copyWith(
                          backgroundColor: WidgetStatePropertyAll(_autoFitMode
                              ? RaPalette.primary.withValues(alpha: 0.16)
                              : t.inputFill),
                          foregroundColor: WidgetStatePropertyAll(
                              _autoFitMode ? RaPalette.primary : t.textPrimary),
                        ),
                        child: const Text('Fit',
                            style: TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      FilterChip(
                        label: Text('Grid',
                            style:
                                TextStyle(fontSize: 11, color: t.textPrimary)),
                        selected: st.showGrid,
                        selectedColor:
                            RaPalette.primary.withValues(alpha: 0.22),
                        onSelected: (v) => notifier.setCanvasControls(
                            showGrid: v, snapToGrid: v),
                      ),
                      FilterChip(
                        label: Text('Ruler',
                            style:
                                TextStyle(fontSize: 11, color: t.textPrimary)),
                        selected: st.showRuler,
                        selectedColor:
                            RaPalette.primary.withValues(alpha: 0.22),
                        onSelected: (v) =>
                            notifier.setCanvasControls(showRuler: v),
                      ),
                      FilterChip(
                        label: Text('Guides',
                            style:
                                TextStyle(fontSize: 11, color: t.textPrimary)),
                        selected: st.showGuides,
                        selectedColor:
                            RaPalette.primary.withValues(alpha: 0.22),
                        onSelected: (v) =>
                            notifier.setCanvasControls(showGuides: v),
                      ),
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(
                              value: 'desktop',
                              icon: Icon(Icons.desktop_windows_outlined,
                                  size: 14)),
                          ButtonSegment(
                              value: 'tablet',
                              icon: Icon(Icons.tablet_mac_outlined, size: 14)),
                          ButtonSegment(
                              value: 'mobile',
                              icon: Icon(Icons.smartphone_outlined, size: 14)),
                        ],
                        selected: {st.previewDevice},
                        onSelectionChanged: (s) {
                          if (s.first != 'desktop') {
                            setState(() => _autoFitMode = false);
                          }
                          notifier.setCanvasControls(previewDevice: s.first);
                        },
                      ),
                      ActionChip(
                        avatar: Icon(
                            st.previewUseRealStudent
                                ? Icons.verified_user
                                : Icons.science_outlined,
                            size: 14,
                            color: RaPalette.primary),
                        label: Text(
                            st.previewUseRealStudent
                                ? 'Real Student'
                                : 'Sample Data',
                            style:
                                TextStyle(fontSize: 11, color: t.textPrimary)),
                        onPressed: () {
                          if (st.previewUseRealStudent) {
                            notifier.refreshPreviewData(useReal: false);
                          } else {
                            _selectRealStudentDialog();
                          }
                        },
                      ),
                      IconButton(
                          tooltip: 'Keyboard Shortcuts',
                          visualDensity: VisualDensity.compact,
                          onPressed: _showShortcutsHelp,
                          icon: Icon(Icons.keyboard_outlined,
                              size: 18, color: t.textSecondary)),
                    ],
                  ),
                ],
              ),

              // Multi-Select Alignment & Clipboard Bar
              if (st.selectedComponentIds.isNotEmpty)
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(top: 6),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                      color: RaPalette.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(8)),
                  child: Wrap(
                    spacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('${st.selectedComponentIds.length} selected',
                          style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: t.textPrimary)),
                      if (st.selectedComponentIds.length >= 2) ...[
                        IconButton(
                            tooltip: 'Align Left',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => notifier.alignSelected('left'),
                            icon: const Icon(Icons.align_horizontal_left,
                                size: 16)),
                        IconButton(
                            tooltip: 'Align Center',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => notifier.alignSelected('center'),
                            icon: const Icon(Icons.align_horizontal_center,
                                size: 16)),
                        IconButton(
                            tooltip: 'Align Right',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => notifier.alignSelected('right'),
                            icon: const Icon(Icons.align_horizontal_right,
                                size: 16)),
                        IconButton(
                            tooltip: 'Align Top',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => notifier.alignSelected('top'),
                            icon:
                                const Icon(Icons.align_vertical_top, size: 16)),
                        IconButton(
                            tooltip: 'Distribute H',
                            visualDensity: VisualDensity.compact,
                            onPressed: () => notifier.alignSelected('dist_h'),
                            icon: const Icon(Icons.horizontal_distribute,
                                size: 16)),
                        IconButton(
                            tooltip: 'Group Elements',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                notifier.groupSelected(ungroup: false),
                            icon:
                                const Icon(Icons.workspaces_outline, size: 16)),
                        IconButton(
                            tooltip: 'Ungroup',
                            visualDensity: VisualDensity.compact,
                            onPressed: () =>
                                notifier.groupSelected(ungroup: true),
                            icon:
                                const Icon(Icons.workspaces_filled, size: 16)),
                      ],
                      IconButton(
                          tooltip: 'Copy',
                          visualDensity: VisualDensity.compact,
                          onPressed: notifier.copySelectedToClipboard,
                          icon: const Icon(Icons.copy_rounded, size: 16)),
                      if (st.clipboardComponents.isNotEmpty)
                        IconButton(
                            tooltip: 'Paste',
                            visualDensity: VisualDensity.compact,
                            onPressed: notifier.pasteClipboard,
                            icon: const Icon(Icons.paste_rounded, size: 16)),
                      IconButton(
                          tooltip: 'Duplicate',
                          visualDensity: VisualDensity.compact,
                          onPressed: notifier.duplicateSelectedComponents,
                          icon: const Icon(
                              Icons.control_point_duplicate_rounded,
                              size: 16)),
                      IconButton(
                          tooltip: 'Save as My Block',
                          visualDensity: VisualDensity.compact,
                          onPressed: _saveSelectedAsReusableBlock,
                          icon: const Icon(Icons.bookmark_add_outlined,
                              size: 16)),
                    ],
                  ),
                ),

              // Wordpad Rich Text Formatting Bar when editing or selecting text
              if (showRichBar && (editingCmp ?? selCmp) != null)
                _buildRichTextBar((editingCmp ?? selCmp)!, notifier),

              const SizedBox(height: 8),

              // Live Paper Canvas inside horizontal+vertical scroller with strictly canvas-isolated keyboard handling
              Focus(
                focusNode: _canvasFocusNode,
                autofocus: false,
                onKeyEvent: (node, event) {
                  if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                    return KeyEventResult.ignored;
                  }
                  final curSt = ref.read(studioProvider);
                  if (!node.hasPrimaryFocus ||
                      curSt.editingTextComponentId != null) {
                    return KeyEventResult.ignored;
                  }
                  final isCtrl = HardwareKeyboard.instance.isControlPressed ||
                      HardwareKeyboard.instance.isMetaPressed;
                  final key = event.logicalKey;
                  if (isCtrl && key == LogicalKeyboardKey.keyZ) {
                    notifier.undo();
                    return KeyEventResult.handled;
                  }
                  if (isCtrl && key == LogicalKeyboardKey.keyY) {
                    notifier.redo();
                    return KeyEventResult.handled;
                  }
                  if (isCtrl && key == LogicalKeyboardKey.keyC) {
                    notifier.copySelectedToClipboard();
                    return KeyEventResult.handled;
                  }
                  if (isCtrl && key == LogicalKeyboardKey.keyV) {
                    notifier.pasteClipboard();
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.delete ||
                      key == LogicalKeyboardKey.backspace) {
                    notifier.deleteSelectedComponents(forceUnlock: true);
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    _nudgeSelected(-4, 0);
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowRight) {
                    _nudgeSelected(4, 0);
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowUp) {
                    _nudgeSelected(0, -4);
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowDown) {
                    _nudgeSelected(0, 4);
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Listener(
                  behavior: HitTestBehavior.translucent,
                  onPointerDown: (_) {
                    if (!_canvasFocusNode.hasPrimaryFocus &&
                        ref.read(studioProvider).editingTextComponentId ==
                            null) {
                      _canvasFocusNode.requestFocus();
                    }
                  },
                  child: Container(
                    constraints:
                        BoxConstraints(minHeight: 540, maxHeight: canvasMaxH),
                    width: double.infinity,
                    decoration: BoxDecoration(
                      color: t.isDark
                          ? const Color(0xFF0A111F)
                          : const Color(0xFFE2E8F0),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                          color: _canvasFocusNode.hasFocus
                              ? RaPalette.primary.withValues(alpha: 0.45)
                              : t.border),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.vertical,
                      padding: const EdgeInsets.all(14),
                      child: SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (st.showRuler)
                              Padding(
                                padding:
                                    const EdgeInsets.only(left: 24, bottom: 3),
                                child: SizedBox(
                                  width: scaledW,
                                  height: 16,
                                  child: Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: List.generate(
                                        9,
                                        (i) => Text(
                                            '${((rawW / 8) * i).round()}',
                                            style: TextStyle(
                                                fontSize: 9,
                                                fontWeight: FontWeight.w600,
                                                color: t.textMuted))),
                                  ),
                                ),
                              ),
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (st.showRuler)
                                  SizedBox(
                                    width: 24,
                                    height: scaledH,
                                    child: Column(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: List.generate(
                                          9,
                                          (i) => Text(
                                              '${((rawH / 8) * i).round()}',
                                              style: TextStyle(
                                                  fontSize: 8.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: t.textMuted))),
                                    ),
                                  ),
                                DragTarget<StudioComponentMeta>(
                                  onAcceptWithDetails: (details) {
                                    _canvasFocusNode.requestFocus();
                                    notifier.addComponentFromMeta(details.data);
                                  },
                                  builder: (_, candidates, __) {
                                    return GestureDetector(
                                      onTap: () {
                                        _canvasFocusNode.requestFocus();
                                        notifier.selectComponent(null);
                                      },
                                      child: Container(
                                        width: scaledW,
                                        height: scaledH,
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          boxShadow: [
                                            BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.22),
                                                blurRadius: 20,
                                                offset: const Offset(0, 8))
                                          ],
                                          border: Border.all(
                                              color: candidates.isNotEmpty
                                                  ? RaPalette.purple
                                                  : Colors.black26,
                                              width: candidates.isNotEmpty
                                                  ? 2.5
                                                  : 1),
                                        ),
                                        child: ClipRect(
                                          child: OverflowBox(
                                            minWidth: rawW,
                                            maxWidth: rawW,
                                            minHeight: rawH,
                                            maxHeight: rawH,
                                            alignment: Alignment.topLeft,
                                            child: Transform.scale(
                                              scale: zoom,
                                              alignment: Alignment.topLeft,
                                              child: SizedBox(
                                                width: rawW,
                                                height: rawH,
                                                child: Stack(
                                                  children: [
                                                    if (st.showGrid)
                                                      CustomPaint(
                                                          size:
                                                              Size(rawW, rawH),
                                                          painter:
                                                              _GridDotPainter()),
                                                    if (st.showGuides)
                                                      Positioned(
                                                        left: 20,
                                                        top: 18,
                                                        right: 20,
                                                        bottom: 24,
                                                        child: IgnorePointer(
                                                          child: Container(
                                                            decoration: BoxDecoration(
                                                                border: Border.all(
                                                                    color: RaPalette
                                                                        .primary
                                                                        .withValues(
                                                                            alpha:
                                                                                0.16),
                                                                    width: 1)),
                                                          ),
                                                        ),
                                                      ),
                                                    if (hasRibbonTheme)
                                                      Positioned(
                                                        left: 0,
                                                        right: 0,
                                                        bottom: 0,
                                                        height: 36,
                                                        child: IgnorePointer(
                                                          child: CustomPaint(
                                                              painter: StudioWavePageFooterPainter(
                                                                  primaryColor:
                                                                      wavePrimary,
                                                                  accentColor:
                                                                      waveAccent)),
                                                        ),
                                                      ),
                                                    if ('${curPg?['watermark_text'] ?? ''}'
                                                        .isNotEmpty)
                                                      Center(
                                                        child: IgnorePointer(
                                                          child:
                                                              Transform.rotate(
                                                            angle: -0.45,
                                                            child: Text(
                                                              '${curPg!['watermark_text']}',
                                                              style: TextStyle(
                                                                  fontSize: 44,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .w800,
                                                                  color: Colors
                                                                      .black
                                                                      .withValues(
                                                                          alpha:
                                                                              0.06)),
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ...(comps
                                                            .where((c) =>
                                                                c['visible'] !=
                                                                false)
                                                            .toList()
                                                          ..sort((a, b) => (int
                                                                      .tryParse(
                                                                          '${a['z_index'] ?? 1}') ??
                                                                  1)
                                                              .compareTo(
                                                                  int.tryParse(
                                                                          '${b['z_index'] ?? 1}') ??
                                                                      1)))
                                                        .map((cmp) =>
                                                            _buildPositionedCanvasNode(
                                                                cmp,
                                                                st,
                                                                notifier,
                                                                rawW,
                                                                rawH)),
                                                    // Canvas-level interactive resize handle + floating CRUD toolbar (strictly inside Stack bounds so hit-testing always succeeds!)
                                                    if (selCmp != null &&
                                                        selCmp['visible'] !=
                                                            false) ...[
                                                      if (selCmp['locked'] !=
                                                          true)
                                                        Positioned(
                                                          left: (((selCmp['x']
                                                                              as num?)
                                                                          ?.toDouble() ??
                                                                      0) +
                                                                  ((selCmp['w']
                                                                              as num?)
                                                                          ?.toDouble() ??
                                                                      120) -
                                                                  8)
                                                              .clamp(0.0,
                                                                  rawW - 16),
                                                          top: (((selCmp['y'] as num?)
                                                                          ?.toDouble() ??
                                                                      0) +
                                                                  ((selCmp['h']
                                                                              as num?)
                                                                          ?.toDouble() ??
                                                                      40) -
                                                                  8)
                                                              .clamp(0.0,
                                                                  rawH - 16),
                                                          child:
                                                              GestureDetector(
                                                            onPanUpdate: (d) {
                                                              final cx = (selCmp[
                                                                              'x']
                                                                          as num?)
                                                                      ?.toDouble() ??
                                                                  0;
                                                              final cy = (selCmp[
                                                                              'y']
                                                                          as num?)
                                                                      ?.toDouble() ??
                                                                  0;
                                                              notifier.updateComponent(
                                                                  '${selCmp['id']}',
                                                                  (c) {
                                                                c['w'] = (((c['w'] as num?)?.toDouble() ??
                                                                            100) +
                                                                        d.delta
                                                                            .dx)
                                                                    .clamp(
                                                                        40.0,
                                                                        rawW -
                                                                            cx);
                                                                c['h'] = (((c['h'] as num?)?.toDouble() ??
                                                                            32) +
                                                                        d.delta
                                                                            .dy)
                                                                    .clamp(
                                                                        18.0,
                                                                        rawH -
                                                                            cy);
                                                                return c;
                                                              });
                                                            },
                                                            child: Container(
                                                              width: 16,
                                                              height: 16,
                                                              decoration:
                                                                  BoxDecoration(
                                                                color: RaPalette
                                                                    .primary,
                                                                shape: BoxShape
                                                                    .circle,
                                                                border: Border.all(
                                                                    color: Colors
                                                                        .white,
                                                                    width: 2),
                                                                boxShadow: const [
                                                                  BoxShadow(
                                                                      color: Colors
                                                                          .black26,
                                                                      blurRadius:
                                                                          4)
                                                                ],
                                                              ),
                                                            ),
                                                          ),
                                                        ),
                                                      Positioned(
                                                        left: (((selCmp['x']
                                                                            as num?)
                                                                        ?.toDouble() ??
                                                                    0) +
                                                                ((selCmp['w']
                                                                            as num?)
                                                                        ?.toDouble() ??
                                                                    120) -
                                                                180)
                                                            .clamp(
                                                                4.0,
                                                                (rawW - 184)
                                                                    .clamp(4.0,
                                                                        rawW)),
                                                        top: (((selCmp['y'] as num?)
                                                                        ?.toDouble() ??
                                                                    0) >=
                                                                34)
                                                            ? (((selCmp['y']
                                                                            as num?)
                                                                        ?.toDouble() ??
                                                                    0) -
                                                                32)
                                                            : (((selCmp['y'] as num?)
                                                                            ?.toDouble() ??
                                                                        0) +
                                                                    ((selCmp['h']
                                                                                as num?)
                                                                            ?.toDouble() ??
                                                                        40) +
                                                                    4)
                                                                .clamp(4.0,
                                                                    rawH - 30),
                                                        child: Material(
                                                          elevation: 6,
                                                          color:
                                                              RaPalette.purple,
                                                          borderRadius:
                                                              BorderRadius
                                                                  .circular(14),
                                                          child: Padding(
                                                            padding:
                                                                const EdgeInsets
                                                                    .symmetric(
                                                                    horizontal:
                                                                        6,
                                                                    vertical:
                                                                        3),
                                                            child: Row(
                                                              mainAxisSize:
                                                                  MainAxisSize
                                                                      .min,
                                                              children: [
                                                                _miniAction(
                                                                    Icons
                                                                        .edit_outlined,
                                                                    'Edit Text / Properties',
                                                                    () {
                                                                  final tType =
                                                                      '${selCmp['type'] ?? ''}';
                                                                  if (const {
                                                                        'heading',
                                                                        'text',
                                                                        'rich_text'
                                                                      }.contains(
                                                                          tType) &&
                                                                      selCmp['locked'] !=
                                                                          true) {
                                                                    final props = selCmp['props']
                                                                            is Map
                                                                        ? Map<
                                                                            String,
                                                                            dynamic>.from(selCmp[
                                                                                'props']
                                                                            as Map)
                                                                        : const <String,
                                                                            dynamic>{};
                                                                    _inlineTextCtrl
                                                                            .text =
                                                                        '${props['text'] ?? selCmp['title'] ?? ''}';
                                                                    notifier.startInlineTextEdit(
                                                                        '${selCmp['id']}');
                                                                  } else {
                                                                    setState(() =>
                                                                        _rightInspectorTab =
                                                                            0);
                                                                  }
                                                                }),
                                                                _miniAction(
                                                                    Icons
                                                                        .arrow_upward_rounded,
                                                                    'Bring Forward',
                                                                    () => notifier.reorderLayer(
                                                                        '${selCmp['id']}',
                                                                        'forward')),
                                                                _miniAction(
                                                                    Icons
                                                                        .arrow_downward_rounded,
                                                                    'Send Backward',
                                                                    () => notifier.reorderLayer(
                                                                        '${selCmp['id']}',
                                                                        'backward')),
                                                                _miniAction(
                                                                    selCmp['locked'] ==
                                                                            true
                                                                        ? Icons
                                                                            .lock_rounded
                                                                        : Icons
                                                                            .lock_open_rounded,
                                                                    selCmp['locked'] ==
                                                                            true
                                                                        ? 'Unlock'
                                                                        : 'Lock',
                                                                    () => notifier.updateComponent(
                                                                        '${selCmp['id']}',
                                                                        (c) => c
                                                                          ..['locked'] =
                                                                              !(selCmp['locked'] == true))),
                                                                _miniAction(
                                                                    Icons
                                                                        .control_point_duplicate_rounded,
                                                                    'Duplicate',
                                                                    notifier
                                                                        .duplicateSelectedComponents),
                                                                _miniAction(
                                                                    Icons
                                                                        .delete_outline,
                                                                    'Delete Component',
                                                                    () => _confirmAndDeleteComponent(
                                                                        selCmp,
                                                                        notifier)),
                                                              ],
                                                            ),
                                                          ),
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 8),

              // Bottom Multi-Page & Fit Strip (matching reference screenshot)
              Wrap(
                spacing: 8,
                runSpacing: 6,
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: st.activePageIndex > 0
                            ? () => notifier.selectPage(st.activePageIndex - 1)
                            : null,
                        icon: const Icon(Icons.chevron_left_rounded),
                      ),
                      Text('Page ${st.activePageIndex + 1} of ${pages.length}',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: t.textPrimary)),
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        onPressed: st.activePageIndex < pages.length - 1
                            ? () => notifier.selectPage(st.activePageIndex + 1)
                            : null,
                        icon: const Icon(Icons.chevron_right_rounded),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      OutlinedButton.icon(
                        style: btnStyle,
                        onPressed: () {
                          setState(() => _autoFitMode = true);
                          notifier.setCanvasControls(zoom: autoFitZoom);
                        },
                        icon: const Icon(Icons.fit_screen_outlined, size: 15),
                        label: const Text('Fit to Width',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                      OutlinedButton.icon(
                        style: btnStyle,
                        onPressed: () {
                          final fitPage =
                              ((canvasMaxH - 42) / rawH).clamp(0.38, 1.0);
                          setState(() => _autoFitMode = false);
                          notifier.setCanvasControls(zoom: fitPage);
                        },
                        icon: const Icon(Icons.crop_free_rounded, size: 15),
                        label: const Text('Fit to Page',
                            style: TextStyle(fontSize: 11.5)),
                      ),
                      OutlinedButton.icon(
                          style: btnStyle,
                          onPressed: () =>
                              notifier.addPage(duplicateCurrent: false),
                          icon: const Icon(Icons.note_add_outlined, size: 15),
                          label: const Text('+ Add Page',
                              style: TextStyle(fontSize: 11.5))),
                      OutlinedButton.icon(
                          style: btnStyle,
                          onPressed: () =>
                              notifier.addPage(duplicateCurrent: true),
                          icon:
                              const Icon(Icons.content_copy_rounded, size: 15),
                          label: const Text('Duplicate',
                              style: TextStyle(fontSize: 11.5))),
                      if (pages.length > 1)
                        OutlinedButton.icon(
                          style: btnStyle.copyWith(
                              side: WidgetStatePropertyAll(BorderSide(
                                  color:
                                      RaPalette.rose.withValues(alpha: 0.45)))),
                          onPressed: notifier.deleteCurrentPage,
                          icon: const Icon(Icons.delete_outline,
                              size: 15, color: RaPalette.rose),
                          label: const Text('Delete Page',
                              style: TextStyle(
                                  fontSize: 11.5, color: RaPalette.rose)),
                        ),
                    ],
                  ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildRichTextBar(Map<String, dynamic> cmp, StudioNotifier notifier) {
    final style = cmp['style'] is Map
        ? Map<String, dynamic>.from(cmp['style'] as Map)
        : <String, dynamic>{};
    final cid = '${cmp['id']}';
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
          color: RaPalette.purple.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(8)),
      child: Wrap(
        spacing: 4,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          const Text('Text Format:',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
          IconButton(
            tooltip: 'Bold',
            visualDensity: VisualDensity.compact,
            onPressed: () => notifier.updateComponent(cid, (c) {
              (c['style'] as Map)['font_weight'] =
                  style['font_weight'] == 'bold' ? 'normal' : 'bold';
              return c;
            }),
            icon: Icon(Icons.format_bold,
                size: 17,
                color:
                    style['font_weight'] == 'bold' ? RaPalette.primary : null),
          ),
          IconButton(
            tooltip: 'Italic',
            visualDensity: VisualDensity.compact,
            onPressed: () => notifier.updateComponent(cid, (c) {
              (c['style'] as Map)['italic'] = !(style['italic'] == true);
              return c;
            }),
            icon: Icon(Icons.format_italic,
                size: 17,
                color: style['italic'] == true ? RaPalette.primary : null),
          ),
          IconButton(
            tooltip: 'Underline',
            visualDensity: VisualDensity.compact,
            onPressed: () => notifier.updateComponent(cid, (c) {
              (c['style'] as Map)['underline'] = !(style['underline'] == true);
              return c;
            }),
            icon: Icon(Icons.format_underline,
                size: 17,
                color: style['underline'] == true ? RaPalette.primary : null),
          ),
          IconButton(
              tooltip: 'Align Left',
              visualDensity: VisualDensity.compact,
              onPressed: () => notifier.updateComponent(
                  cid, (c) => c..['style']['align'] = 'left'),
              icon: const Icon(Icons.format_align_left, size: 17)),
          IconButton(
              tooltip: 'Align Center',
              visualDensity: VisualDensity.compact,
              onPressed: () => notifier.updateComponent(
                  cid, (c) => c..['style']['align'] = 'center'),
              icon: const Icon(Icons.format_align_center, size: 17)),
          IconButton(
              tooltip: 'Align Right',
              visualDensity: VisualDensity.compact,
              onPressed: () => notifier.updateComponent(
                  cid, (c) => c..['style']['align'] = 'right'),
              icon: const Icon(Icons.format_align_right, size: 17)),
          IconButton(
              tooltip: 'Insert Bullet Item',
              visualDensity: VisualDensity.compact,
              onPressed: () => notifier.updateComponent(cid, (c) {
                    final props =
                        Map<String, dynamic>.from(c['props'] as Map? ?? {});
                    props['text'] = '${props['text'] ?? ''}\n• Bullet item';
                    c['props'] = props;
                    return c;
                  }),
              icon: const Icon(Icons.format_list_bulleted, size: 17)),
        ],
      ),
    );
  }

  Widget _buildPositionedCanvasNode(Map<String, dynamic> cmp, StudioState st,
      StudioNotifier notifier, double rawW, double rawH) {
    final id = '${cmp['id']}';
    final isSel = st.selectedComponentIds.contains(id);
    final isLocked = cmp['locked'] == true;
    final x = (cmp['x'] as num?)?.toDouble() ?? 0.0;
    final y = (cmp['y'] as num?)?.toDouble() ?? 0.0;
    final w = ((cmp['w'] as num?)?.toDouble() ?? 120.0).clamp(32.0, rawW);
    final h = ((cmp['h'] as num?)?.toDouble() ?? 40.0).clamp(16.0, rawH);
    final isEditing = st.editingTextComponentId == id;

    return Positioned(
      left: x,
      top: y,
      width: w,
      height: h,
      child: GestureDetector(
        onTap: () {
          _canvasFocusNode.requestFocus();
          final isShift = HardwareKeyboard.instance.isShiftPressed;
          notifier.selectComponent(id, additive: isShift);
        },
        onDoubleTap: () {
          if (isLocked) return;
          final tType = '${cmp['type'] ?? ''}';
          if (const {'heading', 'text', 'rich_text'}.contains(tType)) {
            final props = cmp['props'] is Map
                ? Map<String, dynamic>.from(cmp['props'] as Map)
                : const <String, dynamic>{};
            _inlineTextCtrl.text = '${props['text'] ?? cmp['title'] ?? ''}';
            notifier.startInlineTextEdit(id);
          } else {
            setState(() => _rightInspectorTab = 0);
          }
        },
        onPanUpdate: isLocked || isEditing
            ? null
            : (d) {
                notifier.updateComponent(id, (c) {
                  c['x'] = (((c['x'] as num?)?.toDouble() ?? 0) + d.delta.dx)
                      .clamp(0.0, rawW - w);
                  c['y'] = (((c['y'] as num?)?.toDouble() ?? 0) + d.delta.dy)
                      .clamp(0.0, rawH - h);
                  return c;
                });
              },
        onPanEnd: isLocked || isEditing
            ? null
            : (_) {
                if (st.snapToGrid) {
                  notifier.updateComponent(id, (c) => c, snap: true);
                }
              },
        onTapDown: (_) => _canvasFocusNode.requestFocus(),
        child: Container(
          decoration: isSel
              ? BoxDecoration(
                  border: Border.all(
                      color: isLocked ? RaPalette.amber : RaPalette.primary,
                      width: 1.8),
                )
              : null,
          child: StudioCanvasElementWidget(
            component: cmp,
            detail: st.previewSampleDetail,
            resolvedFields: st.previewResolvedFields,
            isEditingInline: isEditing,
            inlineController: isEditing ? _inlineTextCtrl : null,
            onInlineSubmit: () {
              notifier.updateComponent(id, (c) {
                final props =
                    Map<String, dynamic>.from(c['props'] as Map? ?? {});
                props['text'] = _inlineTextCtrl.text;
                c['props'] = props;
                return c;
              });
              _propPrimaryCtrl.text = _inlineTextCtrl.text;
              notifier.stopInlineTextEdit();
            },
          ),
        ),
      ),
    );
  }

  Widget _miniAction(IconData ic, String tip, VoidCallback onTap) => InkWell(
        onTap: onTap,
        child: Tooltip(
          message: tip,
          child: Padding(
              padding: const EdgeInsets.all(3),
              child: Icon(ic, size: 13.5, color: Colors.white)),
        ),
      );

  // ── RIGHT PANEL: CONTEXTUAL PROPERTIES INSPECTOR ──────────────────────────
  Widget _buildRightInspector(StudioState st, RaThemeColors t,
      StudioNotifier notifier, Map<String, dynamic>? cmp) {
    final sch = st.activeSchema!;
    return Material(
      color: t.surface,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: t.border)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // All 5 Inspector Tabs clearly visible together
            Wrap(
              spacing: 5,
              runSpacing: 5,
              children: [
                'Properties',
                'Style',
                'Data Binding',
                'Conditions',
                'Advanced'
              ].asMap().entries.map((e) {
                final sel = _rightInspectorTab == e.key;
                return InkWell(
                  onTap: () => setState(() => _rightInspectorTab = e.key),
                  borderRadius: BorderRadius.circular(14),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: sel ? RaPalette.purple : t.inputFill,
                      borderRadius: BorderRadius.circular(14),
                      border:
                          Border.all(color: sel ? RaPalette.purple : t.border),
                    ),
                    child: Text(
                      e.value,
                      style: TextStyle(
                          fontSize: 10.8,
                          fontWeight: sel ? FontWeight.w700 : FontWeight.w500,
                          color: sel ? Colors.white : t.textPrimary),
                    ),
                  ),
                );
              }).toList(),
            ),
            const Divider(height: 14),
            Row(
              children: [
                const Icon(Icons.layers_outlined,
                    size: 16, color: RaPalette.primary),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    cmp != null
                        ? 'Element: ${cmp['title']} (${cmp['type']})'
                        : 'Page Settings: ${st.currentPage?['name'] ?? 'Page'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: RaFonts.poppins(
                        fontSize: 12.2,
                        fontWeight: FontWeight.w700,
                        color: t.textPrimary),
                  ),
                ),
              ],
            ),
            if (cmp != null) ...[
              const SizedBox(height: 8),
              // Full Component CRUD Toolbar (always accessible & responsive regardless of lock/bounds!)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                decoration: BoxDecoration(
                  color: t.inputFill,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: t.border),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: _inspectorCrudBtn(
                            Icons.arrow_upward_rounded,
                            'Up',
                            t.textPrimary,
                            () => notifier.reorderLayer(
                                '${cmp['id']}', 'forward'))),
                    Expanded(
                        child: _inspectorCrudBtn(
                            Icons.arrow_downward_rounded,
                            'Down',
                            t.textPrimary,
                            () => notifier.reorderLayer(
                                '${cmp['id']}', 'backward'))),
                    Expanded(
                      child: _inspectorCrudBtn(
                        cmp['locked'] == true
                            ? Icons.lock_rounded
                            : Icons.lock_open_rounded,
                        cmp['locked'] == true ? 'Unlock' : 'Lock',
                        cmp['locked'] == true ? RaPalette.amber : t.textPrimary,
                        () => notifier.updateComponent('${cmp['id']}',
                            (c) => c..['locked'] = !(cmp['locked'] == true)),
                      ),
                    ),
                    Expanded(
                        child: _inspectorCrudBtn(
                            Icons.control_point_duplicate_rounded,
                            'Dup',
                            RaPalette.primary,
                            notifier.duplicateSelectedComponents)),
                    Expanded(
                        child: _inspectorCrudBtn(
                            Icons.delete_outline,
                            'Delete',
                            RaPalette.rose,
                            () => _confirmAndDeleteComponent(cmp, notifier))),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 10),

            if (cmp == null)
              _buildPagePropertiesPanel(st, sch, notifier)
            else if (_rightInspectorTab == 0)
              _buildElementPropertiesTab(cmp, st, t, notifier)
            else if (_rightInspectorTab == 1)
              _buildElementStyleTab(cmp, notifier)
            else if (_rightInspectorTab == 2)
              _buildElementBindingTab(cmp, st, notifier)
            else if (_rightInspectorTab == 3)
              _buildElementConditionsTab(cmp, st, notifier)
            else
              _buildElementAdvancedTab(cmp, notifier),
          ],
        ),
      ),
    );
  }

  Widget _buildPagePropertiesPanel(
      StudioState st, Map<String, dynamic> sch, StudioNotifier notifier) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
            'Click any component on the canvas to configure its properties, style, data binding or visibility conditions.',
            style: TextStyle(fontSize: 11.5)),
        const SizedBox(height: 10),
        TextField(
          controller: _pageNameCtrl,
          onChanged: (v) => notifier.updateDocumentPageSettings(pageName: v),
          decoration: const InputDecoration(
              isDense: true,
              labelText: 'Active Page Name',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _wmCtrl,
          onChanged: (v) =>
              notifier.updateDocumentPageSettings(watermarkText: v),
          decoration: const InputDecoration(
              isDense: true,
              labelText: 'Page Watermark Text',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 12),
        _buildQuickThemeSwatches(st, notifier),
      ],
    );
  }

  Widget _inspectorCrudBtn(
          IconData ic, String tip, Color col, VoidCallback onTap) =>
      Tooltip(
        message: tip,
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(6),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(ic, size: 14.5, color: col),
                const SizedBox(height: 1),
                Text(tip,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 8.8,
                        fontWeight: FontWeight.w600,
                        color: col)),
              ],
            ),
          ),
        ),
      );

  Widget _buildElementPropertiesTab(Map<String, dynamic> cmp, StudioState st,
      RaThemeColors t, StudioNotifier notifier) {
    final cid = '${cmp['id']}';
    final ctype = '${cmp['type'] ?? 'text'}';
    final props = cmp['props'] is Map
        ? Map<String, dynamic>.from(cmp['props'] as Map)
        : <String, dynamic>{};
    final style = cmp['style'] is Map
        ? Map<String, dynamic>.from(cmp['style'] as Map)
        : <String, dynamic>{};

    void setProp(String key, dynamic val) {
      notifier.updateComponent(cid, (c) {
        final p = Map<String, dynamic>.from(c['props'] as Map? ?? {});
        p[key] = val;
        c['props'] = p;
        return c;
      });
    }

    void setStyle(String key, dynamic val) {
      notifier.updateComponent(cid, (c) {
        final s = Map<String, dynamic>.from(c['style'] as Map? ?? {});
        s[key] = val;
        c['style'] = s;
        return c;
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _titleCtrl,
          onChanged: (v) =>
              notifier.updateComponent(cid, (c) => c..['title'] = v),
          decoration: const InputDecoration(
              isDense: true,
              labelText: 'Element Title / Label',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 10),
        // ── DYNAMIC TYPE-SPECIFIC PROPERTIES INSPECTOR ──────────────────────
        if (ctype == 'heading' || ctype == 'text' || ctype == 'rich_text') ...[
          const Text('Text & Heading Content',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            maxLines: ctype == 'rich_text' ? 4 : 2,
            onChanged: (v) => setProp('text', v),
            decoration: InputDecoration(
              isDense: true,
              labelText: ctype == 'heading' ? 'Heading Text' : 'Text Content',
              border: const OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            children: [
              ActionChip(
                label: const Text('Bold', style: TextStyle(fontSize: 10.5)),
                backgroundColor: style['font_weight'] == 'bold'
                    ? RaPalette.primary.withValues(alpha: 0.16)
                    : null,
                onPressed: () => setStyle('font_weight',
                    style['font_weight'] == 'bold' ? 'normal' : 'bold'),
              ),
              ActionChip(
                label: const Text('Center', style: TextStyle(fontSize: 10.5)),
                backgroundColor: style['align'] == 'center'
                    ? RaPalette.primary.withValues(alpha: 0.16)
                    : null,
                onPressed: () => setStyle('align', 'center'),
              ),
              ActionChip(
                label: const Text('Left', style: TextStyle(fontSize: 10.5)),
                backgroundColor: (style['align'] ?? 'left') == 'left'
                    ? RaPalette.primary.withValues(alpha: 0.16)
                    : null,
                onPressed: () => setStyle('align', 'left'),
              ),
            ],
          ),
        ] else if (ctype == 'institution_banner' ||
            ctype == 'decorative_banner') ...[
          const Text('Institutional Banner Settings',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            onChanged: (v) => setProp('report_heading', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Banner Pill Title (e.g. REPORT CARD)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          TextField(
            controller: _subCtrl,
            onChanged: (v) => setProp('sub_heading', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Banner Sub-Heading / Motto (Optional)',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          AppSearchableDropdown<String>(
            label: 'Banner Ribbon Style',
            value: '${style['wave_style'] ?? 'modern_ribbon'}',
            items: const ['modern_ribbon', 'classic_solid'],
            itemLabel: (v) => v == 'modern_ribbon'
                ? 'Ocean Wave Ribbon (White Header)'
                : 'Classic Solid Gradient',
            onChanged: (v) => setStyle('wave_style', v ?? 'modern_ribbon'),
          ),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Affiliation & Address',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_affiliation'] != false,
              onChanged: (v) => setProp('show_affiliation', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Institution Emblem / Logo',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_logo'] != false,
              onChanged: (v) => setProp('show_logo', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show QR Verification Badge',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_qr'] != false,
              onChanged: (v) => setProp('show_qr', v)),
        ] else if (ctype == 'student_photo' || ctype == 'image') ...[
          const Text('Image / Photo Config',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            onChanged: (v) => setProp('image_url', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Custom Image / Emblem URL',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          AppSearchableDropdown<String>(
            label: 'Frame Shape',
            value: '${props['shape'] ?? 'rounded'}',
            items: const ['rounded', 'circle'],
            itemLabel: (v) =>
                v == 'circle' ? 'Circular Avatar / Seal' : 'Rounded Frame',
            onChanged: (v) => setProp('shape', v ?? 'rounded'),
          ),
        ] else if (ctype == 'student_info') ...[
          const Text('Student Profile Fields',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Date of Birth & Gender',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_dob'] != false,
              onChanged: (v) => setProp('show_dob', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Parent / Guardian Name',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_parent'] != false,
              onChanged: (v) => setProp('show_parent', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Attendance Summary',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_attendance'] != false,
              onChanged: (v) => setProp('show_attendance', v)),
        ] else if (ctype == 'subject_table') ...[
          const Text('Dynamic Marks Matrix Config',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            onChanged: (v) => setProp('section_title', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Table Heading',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          AppSearchableDropdown<String>(
            label: 'Table Grid Style',
            value: '${props['table_style'] ?? 'Modern (Striped)'}',
            items: const [
              'Modern (Striped)',
              'Classic Academic Grid',
              'Minimal Clean'
            ],
            itemLabel: (v) => v,
            onChanged: (v) => setProp('table_style', v ?? 'Modern (Striped)'),
          ),
          SwitchListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            title: const Text('Include Dynamic Assessments (from Calculate)',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            value: props['show_assessment_columns'] != false,
            onChanged: (v) => setProp('show_assessment_columns', v),
          ),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Total Max & Obtained Columns',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_max_obtained'] != false,
              onChanged: (v) => setProp('show_max_obtained', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Aggregate Total Row',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_total_row'] != false,
              onChanged: (v) => setProp('show_total_row', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Percentage (%) Column',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_percentage'] == true,
              onChanged: (v) => setProp('show_percentage', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Grade Column',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_grade'] != false,
              onChanged: (v) => setProp('show_grade', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Grade Point (GP)',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_grade_point'] != false,
              onChanged: (v) => setProp('show_grade_point', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Conditional Cumulative Grace',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_grace_if_given'] != false,
              onChanged: (v) => setProp('show_grace_if_given', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Credits (Higher-Ed / Univ)',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_credits'] == true,
              onChanged: (v) => setProp('show_credits', v)),
        ] else if (ctype == 'co_scholastic_table') ...[
          const Text('Co-Scholastic Traits Matrix',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            onChanged: (v) => setProp('heading', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Section Title',
                border: OutlineInputBorder()),
          ),
          const SizedBox(height: 8),
          ...((props['traits'] as List? ?? [])
              .whereType<Map>()
              .toList()
              .asMap()
              .entries
              .map((entry) {
            final idx = entry.key;
            final tr = entry.value;
            return Padding(
              padding: const EdgeInsets.only(bottom: 6),
              child: Row(
                children: [
                  Expanded(
                    child: TextFormField(
                      key: ValueKey('${cid}_trait_$idx'),
                      initialValue: '${tr['name'] ?? ''}',
                      style: const TextStyle(fontSize: 11),
                      decoration: const InputDecoration(
                        isDense: true,
                        contentPadding:
                            EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        border: OutlineInputBorder(),
                      ),
                      onChanged: (nv) {
                        final list = (props['traits'] as List? ?? [])
                            .map((e) => Map<String, dynamic>.from(e as Map))
                            .toList();
                        if (idx < list.length) {
                          list[idx]['name'] = nv;
                          setProp('traits', list);
                        }
                      },
                    ),
                  ),
                  const SizedBox(width: 6),
                  DropdownButton<String>(
                    value: ['A', 'B', 'C'].contains('${tr['grade']}')
                        ? '${tr['grade']}'
                        : 'A',
                    isDense: true,
                    items: const [
                      DropdownMenuItem(
                          value: 'A',
                          child: Text('A', style: TextStyle(fontSize: 11))),
                      DropdownMenuItem(
                          value: 'B',
                          child: Text('B', style: TextStyle(fontSize: 11))),
                      DropdownMenuItem(
                          value: 'C',
                          child: Text('C', style: TextStyle(fontSize: 11))),
                    ],
                    onChanged: (g) {
                      final list = (props['traits'] as List? ?? [])
                          .map((e) => Map<String, dynamic>.from(e as Map))
                          .toList();
                      list[idx]['grade'] = g ?? 'A';
                      setProp('traits', list);
                    },
                  ),
                  IconButton(
                    icon: const Icon(Icons.close,
                        size: 14, color: RaPalette.rose),
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      final list = (props['traits'] as List? ?? [])
                          .map((e) => Map<String, dynamic>.from(e as Map))
                          .toList();
                      list.removeAt(idx);
                      setProp('traits', list);
                    },
                  ),
                ],
              ),
            );
          })),
          OutlinedButton.icon(
            onPressed: () {
              final list = (props['traits'] as List? ?? [])
                  .map((e) => Map<String, dynamic>.from(e as Map))
                  .toList();
              list.add({
                'name': 'Co-Curricular Trait ${list.length + 1}',
                'grade': 'A'
              });
              setProp('traits', list);
            },
            icon: const Icon(Icons.add, size: 14),
            label: const Text('Add Trait', style: TextStyle(fontSize: 11)),
          ),
        ] else if (ctype == 'grading_scale_table') ...[
          const Text('Grading Key Reference',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('heading', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Legend Title',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          AppSearchableDropdown<String>(
            label: 'Grading Scale Preset',
            value: '${props['preset'] ?? 'CBSE_8'}',
            items: SystemLookupService.instance.cachedCodes('GRADING_SCALE_PRESET', platformMode: false, fallback: const ['CBSE_8', 'CBCS_10']),
            itemLabel: (v) => v == 'CBCS_10'
                ? 'University 10-Point (O, A+, A...)'
                : 'CBSE 8-Point (A1 - E)',
            onChanged: (v) => setProp('preset', v ?? 'CBSE_8'),
          ),
        ] else if (ctype == 'attendance_card') ...[
          const Text('Attendance Register Widget',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('heading', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Card Heading',
                  border: OutlineInputBorder())),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Working Days',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_working'] != false,
              onChanged: (v) => setProp('show_working', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Present Days',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_present'] != false,
              onChanged: (v) => setProp('show_present', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Absent Days',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_absent'] != false,
              onChanged: (v) => setProp('show_absent', v)),
        ] else if (ctype.startsWith('summary_')) ...[
          const Text('KPI Summary Metric Card',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('label', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Metric Display Label',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(
              controller: _subCtrl,
              onChanged: (v) => setProp('unit', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Unit / Suffix (e.g. % or pts)',
                  border: OutlineInputBorder())),
        ] else if (ctype == 'teacher_remarks' ||
            ctype == 'principal_remarks' ||
            ctype == 'remarks_box') ...[
          const Text('Remarks & Feedback Box',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('heading', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Box Title',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(
            controller: _propSecondaryCtrl,
            maxLines: 3,
            onChanged: (v) => notifier.updateComponent(cid, (c) {
              final db =
                  Map<String, dynamic>.from(c['data_binding'] as Map? ?? {});
              db['fallback'] = v;
              c['data_binding'] = db;
              return c;
            }),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Default Remark Text',
                border: OutlineInputBorder()),
          ),
        ] else if (ctype == 'chart_subject_bar') ...[
          const Text('Analytics Bar Chart',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('chart_title', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Chart Title',
                  border: OutlineInputBorder())),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Class Highest Series',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_highest'] != false,
              onChanged: (v) => setProp('show_highest', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Class Average Series',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_average'] != false,
              onChanged: (v) => setProp('show_average', v)),
        ] else if (ctype == 'signature_block') ...[
          const Text('Authorized Signatures & Seal',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
              controller: _propPrimaryCtrl,
              onChanged: (v) => setProp('left_label', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Left Signatory Label',
                  border: OutlineInputBorder())),
          const SizedBox(height: 8),
          TextField(
              controller: _propSecondaryCtrl,
              onChanged: (v) => setProp('right_label', v),
              decoration: const InputDecoration(
                  isDense: true,
                  labelText: 'Right Signatory Label',
                  border: OutlineInputBorder())),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Institutional Seal',
                  style: TextStyle(fontSize: 11.5)),
              value: props['center_seal'] != false,
              onChanged: (v) => setProp('center_seal', v)),
          SwitchListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: const Text('Show Parent Signature Slot',
                  style: TextStyle(fontSize: 11.5)),
              value: props['show_parent_signature'] == true,
              onChanged: (v) => setProp('show_parent_signature', v)),
          if (props['show_parent_signature'] == true) ...[
            const SizedBox(height: 4),
            TextField(
                controller: _propThirdCtrl,
                onChanged: (v) => setProp('parent_label', v),
                decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Parent Signatory Label',
                    border: OutlineInputBorder())),
          ],
        ] else if (ctype == 'verification_qr' || ctype == 'barcode') ...[
          Text(
              ctype == 'verification_qr'
                  ? 'Verification QR Code'
                  : 'Verification Barcode',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          TextField(
            controller: _propPrimaryCtrl,
            onChanged: (v) => setProp('text', v),
            decoration: const InputDecoration(
                isDense: true,
                labelText: 'Custom Verification Text / URL Override',
                border: OutlineInputBorder()),
          ),
        ] else if (ctype == 'divider') ...[
          const Text('Horizontal Divider Line',
              style: TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 6),
          Row(
            children: [
              const Text('Line Thickness', style: TextStyle(fontSize: 11.5)),
              Expanded(
                child: Slider(
                  value: ((style['border_width'] as num?)?.toDouble() ?? 1.5)
                      .clamp(1.0, 6.0),
                  min: 1.0,
                  max: 6.0,
                  divisions: 10,
                  label:
                      '${((style['border_width'] as num?)?.toDouble() ?? 1.5).toStringAsFixed(1)}px',
                  onChanged: (v) => setStyle('border_width', v),
                ),
              ),
            ],
          ),
        ] else ...[
          Text('Element: ${cmp['title'] ?? ctype}',
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: RaPalette.primary)),
          const SizedBox(height: 4),
          Text(
              'Configure geometry, visibility, colors or live ERP data bindings across tabs above.',
              style: TextStyle(fontSize: 11, color: t.textSecondary)),
        ],

        const Divider(height: 16),
        const Text('Geometry & Visibility',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700)),
        const SizedBox(height: 6),
        Row(
          children: [
            Expanded(
                child: _numBox(
                    'X',
                    _xCtrl,
                    _geoXFocus,
                    (v) => notifier.updateComponent(
                        cid, (c) => c..['x'] = v.clamp(0.0, 2000.0)))),
            const SizedBox(width: 6),
            Expanded(
                child: _numBox(
                    'Y',
                    _yCtrl,
                    _geoYFocus,
                    (v) => notifier.updateComponent(
                        cid, (c) => c..['y'] = v.clamp(0.0, 2000.0)))),
            const SizedBox(width: 6),
            Expanded(
                child: _numBox(
                    'W',
                    _wCtrl,
                    _geoWFocus,
                    (v) => notifier.updateComponent(
                        cid, (c) => c..['w'] = v.clamp(24.0, 2000.0)))),
            const SizedBox(width: 6),
            Expanded(
                child: _numBox(
                    'H',
                    _hCtrl,
                    _geoHFocus,
                    (v) => notifier.updateComponent(
                        cid, (c) => c..['h'] = v.clamp(12.0, 2000.0)))),
          ],
        ),
        const SizedBox(height: 6),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Element Visible', style: TextStyle(fontSize: 12)),
          value: cmp['visible'] != false,
          onChanged: (v) =>
              notifier.updateComponent(cid, (c) => c..['visible'] = v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Lock Position', style: TextStyle(fontSize: 12)),
          value: cmp['locked'] == true,
          onChanged: (v) =>
              notifier.updateComponent(cid, (c) => c..['locked'] = v),
        ),
        const Divider(height: 14),
        _buildQuickThemeSwatches(st, notifier),
      ],
    );
  }

  Widget _numBox(String lbl, TextEditingController ctrl, FocusNode focusNode,
          ValueChanged<double> onSet) =>
      TextField(
        controller: ctrl,
        focusNode: focusNode,
        keyboardType: TextInputType.number,
        onChanged: (s) {
          final v = double.tryParse(s);
          if (v != null && v >= 0) onSet(v);
        },
        onSubmitted: (s) {
          final v = double.tryParse(s);
          if (v != null && v >= 0) onSet(v);
        },
        style: const TextStyle(fontSize: 11.5),
        decoration: InputDecoration(
            isDense: true, labelText: lbl, border: const OutlineInputBorder()),
      );

  Widget _buildQuickThemeSwatches(StudioState st, StudioNotifier notifier) {
    final t = RaThemeColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Expanded(
              child: Text(
                'Theme & Branding',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: RaPalette.primary),
              ),
            ),
            TextButton(
              onPressed: () => notifier.setTab(2),
              style: TextButton.styleFrom(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  minimumSize: Size.zero,
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap),
              child:
                  const Text('Manage Themes', style: TextStyle(fontSize: 11)),
            ),
          ],
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            ...st.themes.take(5).map((th) {
              final cfg = th['theme_config'] is Map
                  ? Map<String, dynamic>.from(th['theme_config'] as Map)
                  : const <String, dynamic>{};
              final clean =
                  '${cfg['primary_color'] ?? '#1D4ED8'}'.replaceFirst('#', '');
              final col =
                  Color(int.tryParse('FF$clean', radix: 16) ?? 0xFF1D4ED8);
              final isAct =
                  '${st.activeTemplate?['theme_id']}' == '${th['id']}';
              return InkWell(
                onTap: () => notifier.applyThemeColorsQuick(th),
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  width: 86,
                  padding: const EdgeInsets.all(5),
                  decoration: BoxDecoration(
                    color: isAct ? col.withValues(alpha: 0.14) : t.inputFill,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                        color: isAct ? col : t.border, width: isAct ? 1.8 : 1),
                  ),
                  child: Column(
                    children: [
                      // Miniature Paper Card Preview
                      Container(
                        height: 36,
                        decoration: BoxDecoration(
                          color: Colors.white,
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(color: Colors.black12),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Column(
                          children: [
                            Container(
                              height: 14,
                              width: double.infinity,
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                    colors: [col, col.withValues(alpha: 0.78)]),
                              ),
                              alignment: Alignment.centerRight,
                              padding: const EdgeInsets.only(right: 4),
                              child: isAct
                                  ? const Icon(Icons.check_circle,
                                      size: 10, color: Colors.white)
                                  : null,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 5, vertical: 4),
                              child: Column(
                                children: [
                                  Container(
                                      height: 3,
                                      decoration: BoxDecoration(
                                          color: Colors.black12,
                                          borderRadius:
                                              BorderRadius.circular(2))),
                                  const SizedBox(height: 3),
                                  Container(
                                      height: 3,
                                      width: 42,
                                      decoration: BoxDecoration(
                                          color: Colors.black12,
                                          borderRadius:
                                              BorderRadius.circular(2))),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text('${th['theme_name']}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w600,
                              color: t.textPrimary)),
                    ],
                  ),
                ),
              );
            }),
            InkWell(
              onTap: () => notifier.setTab(2),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                width: 86,
                height: 62,
                decoration: BoxDecoration(
                  color: t.inputFill,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: t.border),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add_rounded,
                        size: 18, color: RaPalette.purple),
                    const SizedBox(height: 2),
                    Text('Create Theme',
                        style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w600,
                            color: t.textSecondary)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildElementStyleTab(
      Map<String, dynamic> cmp, StudioNotifier notifier) {
    final cid = '${cmp['id']}';
    final style = cmp['style'] is Map
        ? Map<String, dynamic>.from(cmp['style'] as Map)
        : <String, dynamic>{};
    final fs = (style['font_size'] as num?)?.toDouble() ?? 11.0;
    final op = (style['opacity'] as num?)?.toDouble() ?? 1.0;
    final bw = (style['border_width'] as num?)?.toDouble() ?? 1.0;
    final br = (style['border_radius'] as num?)?.toDouble() ?? 6.0;
    final swatches = [
      '#1D4ED8',
      '#0D47A1',
      '#065F46',
      '#7C3AED',
      '#991B1B',
      '#0F172A',
      '#FFFFFF',
      '#F8FAFC',
      '#FEF3C7',
      '#EFF6FF'
    ];

    void setSt(String k, dynamic v) => notifier.updateComponent(cid, (c) {
          final stMap = Map<String, dynamic>.from(c['style'] as Map? ?? {});
          stMap[k] = v;
          c['style'] = stMap;
          return c;
        });

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Font Size: ${fs.round()}px',
            style:
                const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
        Slider(
            value: fs.clamp(8.0, 28.0),
            min: 8,
            max: 28,
            divisions: 20,
            onChanged: (v) => setSt('font_size', v)),
        Text(
            'Border Width: ${bw.toStringAsFixed(1)}px  •  Radius: ${br.round()}px',
            style:
                const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
        Row(
          children: [
            Expanded(
                child: Slider(
                    value: bw.clamp(0.0, 4.0),
                    min: 0,
                    max: 4,
                    divisions: 8,
                    onChanged: (v) => setSt('border_width', v))),
            Expanded(
                child: Slider(
                    value: br.clamp(0.0, 24.0),
                    min: 0,
                    max: 24,
                    divisions: 12,
                    onChanged: (v) => setSt('border_radius', v))),
          ],
        ),
        Text('Opacity: ${(op * 100).round()}%',
            style:
                const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
        Slider(
            value: op.clamp(0.2, 1.0),
            min: 0.2,
            max: 1.0,
            onChanged: (v) => setSt('opacity', v)),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Background / Header:',
                style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
            ActionChip(
              label: const Text('Transparent', style: TextStyle(fontSize: 10)),
              visualDensity: VisualDensity.compact,
              onPressed: () => setSt('background_color', 'transparent'),
            ),
          ],
        ),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: swatches.map((hx) {
            final col =
                Color(int.parse('FF${hx.replaceFirst('#', '')}', radix: 16));
            return InkWell(
              onTap: () => notifier.updateComponent(cid, (c) {
                final stMap =
                    Map<String, dynamic>.from(c['style'] as Map? ?? {});
                stMap['background_color'] = hx;
                if (c['type'] == 'subject_table' ||
                    c['type'] == 'co_scholastic_table' ||
                    c['type'] == 'attendance_card' ||
                    c['type'] == 'grading_scale_table') {
                  stMap['header_color'] = hx;
                }
                c['style'] = stMap;
                return c;
              }),
              child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                      color: col,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black26))),
            );
          }).toList(),
        ),
        const SizedBox(height: 10),
        const Text('Text Color:',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: swatches.map((hx) {
            final col =
                Color(int.parse('FF${hx.replaceFirst('#', '')}', radix: 16));
            return InkWell(
              onTap: () => setSt('text_color', hx),
              child: Container(
                  width: 22,
                  height: 22,
                  decoration: BoxDecoration(
                      color: col,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.black26))),
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildElementBindingTab(
      Map<String, dynamic> cmp, StudioState st, StudioNotifier notifier) {
    final cid = '${cmp['id']}';
    final bind = cmp['data_binding'] is Map
        ? Map<String, dynamic>.from(cmp['data_binding'] as Map)
        : <String, dynamic>{};
    final catalog = (st.lookups['data_binding_catalog'] as List? ?? [])
        .whereType<Map>()
        .toList();
    final field = '${bind['field'] ?? ''}';
    final filtered = catalog
        .where((f) =>
            _bindingSearch.isEmpty ||
            '${f['label']}'.toLowerCase().contains(_bindingSearch) ||
            '${f['field']}'.toLowerCase().contains(_bindingSearch))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Bound Field: ${field.isEmpty ? 'None' : field}',
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: RaPalette.primary)),
        if (field.isNotEmpty)
          Text('Sample Value: ${st.previewResolvedFields[field] ?? '-'}',
              style: const TextStyle(
                  fontSize: 11.5,
                  color: RaPalette.emerald,
                  fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        TextField(
          onChanged: (v) =>
              setState(() => _bindingSearch = v.trim().toLowerCase()),
          decoration: const InputDecoration(
              isDense: true,
              prefixIcon: Icon(Icons.search, size: 15),
              hintText: 'Search ERP data field...',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 6),
        SizedBox(
          height: 170,
          child: ListView.builder(
            itemCount: filtered.length,
            itemBuilder: (_, i) {
              final f = filtered[i];
              final sel = '${f['field']}' == field;
              return ListTile(
                dense: true,
                selected: sel,
                title: Text('${f['label']}',
                    style: const TextStyle(
                        fontSize: 11.5, fontWeight: FontWeight.w600)),
                subtitle: Text('${f['group']} • ${f['field']}',
                    style: const TextStyle(fontSize: 10)),
                onTap: () => notifier.updateComponent(
                    cid, (c) => c..['data_binding']['field'] = '${f['field']}'),
              );
            },
          ),
        ),
        const SizedBox(height: 8),
        AppSearchableDropdown<String>(
          label: 'Formatter',
          value: '${bind['formatter'] ?? 'none'}',
          items: SystemLookupService.instance.cachedCodes('TEXT_TRANSFORM_OPTION', platformMode: false, fallback: const ['none', 'uppercase', 'lowercase', 'titlecase', 'date_short', 'date_long']),
          itemLabel: (v) => v,
          onChanged: (v) => notifier.updateComponent(
              cid, (c) => c..['data_binding']['formatter'] = v ?? 'none'),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _fallbackCtrl,
          onSubmitted: (v) => notifier.updateComponent(
              cid, (c) => c..['data_binding']['fallback'] = v),
          decoration: const InputDecoration(
              isDense: true,
              labelText: 'Fallback Text when Empty',
              border: OutlineInputBorder()),
        ),
        const SizedBox(height: 6),
        TextButton.icon(
          onPressed: () => notifier.updateComponent(
              cid, (c) => c..['data_binding'] = <String, dynamic>{}),
          icon: const Icon(Icons.link_off, size: 15, color: RaPalette.rose),
          label: const Text('Clear Binding',
              style: TextStyle(fontSize: 11.5, color: RaPalette.rose)),
        ),
      ],
    );
  }

  Widget _buildElementConditionsTab(
      Map<String, dynamic> cmp, StudioState st, StudioNotifier notifier) {
    final cid = '${cmp['id']}';
    final cond = cmp['conditions'] is Map
        ? Map<String, dynamic>.from(cmp['conditions'] as Map)
        : {'logic': 'AND', 'rules': <Map<String, dynamic>>[]};
    final logic = '${cond['logic'] ?? 'AND'}';
    final rules = (cond['rules'] as List? ?? [])
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Visibility Logic:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            SegmentedButton<String>(
              segments: const [
                ButtonSegment(value: 'AND', label: Text('AND')),
                ButtonSegment(value: 'OR', label: Text('OR'))
              ],
              selected: {logic},
              onSelectionChanged: (s) => notifier.updateComponent(
                  cid, (c) => c..['conditions']['logic'] = s.first),
            ),
          ],
        ),
        const SizedBox(height: 8),
        ...rules.asMap().entries.map((e) {
          final rIdx = e.key;
          final r = e.value;
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.black12)),
            child: Column(
              children: [
                AppSearchableDropdown<String>(
                  label: 'Field',
                  value: '${r['field'] ?? 'results.percentage'}',
                  items: const [
                    'results.percentage',
                    'results.status',
                    'results.rank',
                    'results.total_grace_marks',
                    'attendance.percentage'
                  ],
                  itemLabel: (v) => v,
                  onChanged: (v) {
                    if (v != null) {
                      notifier.updateComponent(cid, (c) {
                        final list = (c['conditions']['rules'] as List)
                            .cast<Map<String, dynamic>>();
                        list[rIdx]['field'] = v;
                        return c;
                      });
                    }
                  },
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: AppSearchableDropdown<String>(
                        label: 'Op',
                        value: '${r['operator'] ?? 'gte'}',
                        items: const [
                          'gt',
                          'gte',
                          'lt',
                          'lte',
                          'eq',
                          'neq',
                          'contains',
                          'is_empty',
                          'is_not_empty'
                        ],
                        itemLabel: (v) => v,
                        onChanged: (v) {
                          if (v != null) {
                            notifier.updateComponent(cid, (c) {
                              final list = (c['conditions']['rules'] as List)
                                  .cast<Map<String, dynamic>>();
                              list[rIdx]['operator'] = v;
                              return c;
                            });
                          }
                        },
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: TextFormField(
                        initialValue: '${r['value'] ?? ''}',
                        onFieldSubmitted: (v) =>
                            notifier.updateComponent(cid, (c) {
                          final list = (c['conditions']['rules'] as List)
                              .cast<Map<String, dynamic>>();
                          list[rIdx]['value'] = v;
                          return c;
                        }),
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Value',
                            border: OutlineInputBorder()),
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close,
                          size: 16, color: RaPalette.rose),
                      onPressed: () => notifier.updateComponent(cid, (c) {
                        (c['conditions']['rules'] as List).removeAt(rIdx);
                        return c;
                      }),
                    ),
                  ],
                ),
              ],
            ),
          );
        }),
        OutlinedButton.icon(
          onPressed: () => notifier.updateComponent(cid, (c) {
            final condMap = Map<String, dynamic>.from(
                c['conditions'] as Map? ?? {'logic': 'AND', 'rules': []});
            final list = List<Map<String, dynamic>>.from(
                condMap['rules'] as List? ?? []);
            list.add({
              'field': 'results.percentage',
              'operator': 'gte',
              'value': '75'
            });
            condMap['rules'] = list;
            c['conditions'] = condMap;
            return c;
          }),
          icon: const Icon(Icons.add_rounded, size: 15),
          label: const Text('Add Condition Rule',
              style: TextStyle(fontSize: 11.5)),
        ),
      ],
    );
  }

  Widget _buildElementAdvancedTab(
      Map<String, dynamic> cmp, StudioNotifier notifier) {
    final cid = '${cmp['id']}';
    final adv = cmp['advanced'] is Map
        ? Map<String, dynamic>.from(cmp['advanced'] as Map)
        : <String, dynamic>{};
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Component ID: $cid',
            style: const TextStyle(fontSize: 11, fontFamily: 'monospace')),
        const SizedBox(height: 8),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Print Visibility (PDF)',
              style: TextStyle(fontSize: 12)),
          value: adv['print_visible'] != false,
          onChanged: (v) => notifier.updateComponent(
              cid, (c) => c..['advanced']['print_visible'] = v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Screen Preview Visibility',
              style: TextStyle(fontSize: 12)),
          value: adv['screen_visible'] != false,
          onChanged: (v) => notifier.updateComponent(
              cid, (c) => c..['advanced']['screen_visible'] = v),
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Keep Section Together (Prevent Split)',
              style: TextStyle(fontSize: 12)),
          value: adv['keep_together'] != false,
          onChanged: (v) => notifier.updateComponent(
              cid, (c) => c..['advanced']['keep_together'] = v),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: () => notifier.updateComponent(
              cid,
              (c) => c
                ..['x'] = 24.0
                ..['y'] = 24.0),
          icon: const Icon(Icons.restart_alt_rounded, size: 15),
          label: const Text('Reset Position to Margin',
              style: TextStyle(fontSize: 11.5)),
        ),
      ],
    );
  }

  IconData _iconForMeta(String k) {
    switch (k) {
      case 'account_balance':
        return Icons.account_balance_outlined;
      case 'institute':
        return Icons.school_outlined;
      case 'location_on':
        return Icons.location_on_outlined;
      case 'badge':
        return Icons.badge_outlined;
      case 'image':
        return Icons.image_outlined;
      case 'person':
        return Icons.person_outline;
      case 'portrait':
        return Icons.portrait_outlined;
      case 'qr_code':
        return Icons.qr_code_2_rounded;
      case 'qr_code_scanner':
        return Icons.qr_code_scanner_rounded;
      case 'table_chart':
        return Icons.table_chart_outlined;
      case 'fact_check':
        return Icons.fact_check_outlined;
      case 'percent':
        return Icons.percent_rounded;
      case 'military_tech':
        return Icons.military_tech_outlined;
      case 'verified':
        return Icons.verified_outlined;
      case 'emoji_events':
        return Icons.emoji_events_outlined;
      case 'bar_chart':
        return Icons.bar_chart_rounded;
      case 'chat_bubble':
        return Icons.chat_bubble_outline;
      case 'record_voice_over':
        return Icons.record_voice_over_outlined;
      case 'draw':
        return Icons.draw_outlined;
      case 'title':
        return Icons.title_rounded;
      case 'notes':
        return Icons.notes_rounded;
      case 'horizontal_rule':
        return Icons.horizontal_rule_rounded;
      default:
        return Icons.widgets_outlined;
    }
  }
}

class _GridDotPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = const Color(0xFFCBD5E1).withValues(alpha: 0.45);
    for (double y = 16; y < size.height; y += 16) {
      for (double x = 16; x < size.width; x += 16) {
        canvas.drawCircle(Offset(x, y), 0.9, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
