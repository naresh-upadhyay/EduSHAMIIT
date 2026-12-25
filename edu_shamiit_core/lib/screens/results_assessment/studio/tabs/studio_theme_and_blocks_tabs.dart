import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../../../widgets/dropdowns/dropdowns.dart';
import '../../widgets/ra_shared_components.dart';
import '../studio_api_service.dart';
import '../studio_provider.dart';

import 'package:edu_shamiit_core/services/system_lookup_service.dart';
class StudioThemeTab extends ConsumerStatefulWidget {
  const StudioThemeTab({super.key});
  @override
  ConsumerState<StudioThemeTab> createState() => _StudioThemeTabState();
}

class _StudioThemeTabState extends ConsumerState<StudioThemeTab> {
  String? _selectedThemeId;
  final _nameCtrl = TextEditingController();
  final _descCtrl = TextEditingController();
  final _primaryCtrl = TextEditingController(text: '#1D4ED8');
  final _secondaryCtrl = TextEditingController(text: '#0EA5E9');
  final _accentCtrl = TextEditingController(text: '#7C3AED');
  final _tableHdrCtrl = TextEditingController(text: '#0D47A1');
  final _borderCtrl = TextEditingController(text: '#BFDBFE');
  String _headingFont = 'Poppins';
  String _bodyFont = 'Inter';
  String _headerDesign = 'Wave Curve';
  String _borderPattern = 'wave_banner';
  bool _watermark = false;
  bool _isDefault = false;
  final Set<String> _applyTargetTemplateIds = {};

  @override
  void dispose() {
    _nameCtrl.dispose();
    _descCtrl.dispose();
    _primaryCtrl.dispose();
    _secondaryCtrl.dispose();
    _accentCtrl.dispose();
    _tableHdrCtrl.dispose();
    _borderCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg, {bool isError = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: isError ? RaPalette.rose : RaPalette.emerald));
  }

  Color _hex(String raw, Color fallback) {
    final s = raw.trim().replaceFirst('#', '');
    if (s.length == 6) {
      final v = int.tryParse('FF$s', radix: 16);
      if (v != null) return Color(v);
    }
    return fallback;
  }

  void _loadIntoEditor(Map<String, dynamic>? th, {bool asCopy = false}) {
    final cfg = th?['theme_config'] is Map
        ? Map<String, dynamic>.from(th!['theme_config'] as Map)
        : const <String, dynamic>{};
    setState(() {
      _selectedThemeId = asCopy ? null : th?['id']?.toString();
      _nameCtrl.text = asCopy
          ? '${th?['theme_name'] ?? 'Theme'} (Copy)'
          : '${th?['theme_name'] ?? ''}';
      _descCtrl.text = '${th?['description'] ?? ''}';
      _primaryCtrl.text = '${cfg['primary_color'] ?? '#1D4ED8'}';
      _secondaryCtrl.text = '${cfg['secondary_color'] ?? '#0EA5E9'}';
      _accentCtrl.text = '${cfg['accent_color'] ?? '#7C3AED'}';
      _tableHdrCtrl.text = '${cfg['table_header_color'] ?? '#0D47A1'}';
      _borderCtrl.text = '${cfg['border_color'] ?? '#BFDBFE'}';
      _headingFont = '${cfg['heading_font'] ?? 'Poppins'}';
      _bodyFont = '${cfg['body_font'] ?? 'Inter'}';
      _headerDesign = '${cfg['header_design'] ?? 'Wave Curve'}';
      _borderPattern = '${cfg['border_pattern'] ?? 'wave_banner'}';
      _watermark = cfg['watermark_enabled'] == true;
      _isDefault = asCopy ? false : (th?['is_default'] == true);
    });
  }

  Future<void> _saveTheme() async {
    if (_nameCtrl.text.trim().isEmpty) return;
    await StudioApiService.instance.upsertTheme({
      if (_selectedThemeId != null) 'id': _selectedThemeId,
      'theme_name': _nameCtrl.text.trim(),
      'description': _descCtrl.text.trim(),
      'is_default': _isDefault,
      'theme_config': {
        'primary_color': _primaryCtrl.text.trim(),
        'secondary_color': _secondaryCtrl.text.trim(),
        'accent_color': _accentCtrl.text.trim(),
        'table_header_color': _tableHdrCtrl.text.trim(),
        'border_color': _borderCtrl.text.trim(),
        'heading_font': _headingFont,
        'body_font': _bodyFont,
        'header_design': _headerDesign,
        'border_pattern': _borderPattern,
        'watermark_enabled': _watermark,
      },
    });
    await ref.read(studioProvider.notifier).loadThemes();
    _toast('Theme saved & versioned.');
  }

  Future<void> _applyToSelectedTemplates() async {
    final st = ref.read(studioProvider);
    final tid = _selectedThemeId;
    if (tid == null) return;
    final targets = _applyTargetTemplateIds.isNotEmpty
        ? _applyTargetTemplateIds.toList()
        : (st.activeTemplate != null
            ? ['${st.activeTemplate!['id']}']
            : <String>[]);
    if (targets.isEmpty) {
      _toast('Select at least one template to apply theme.', isError: true);
      return;
    }
    final res = await StudioApiService.instance.applyTheme(tid, targets);
    await ref.read(studioProvider.notifier).loadTemplates();
    if (st.activeTemplate != null &&
        targets.contains('${st.activeTemplate!['id']}')) {
      await ref.read(studioProvider.notifier).openTemplateInBuilder(
          '${st.activeTemplate!['id']}',
          switchToBuilderTab: false);
    }
    _toast(
        'Applied theme cleanly to ${res['applied_count'] ?? targets.length} template(s).');
  }

  Future<void> _importThemeJson() async {
    final ctrl = TextEditingController();
    await showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Import Theme JSON'),
        content: TextField(
            controller: ctrl,
            maxLines: 6,
            decoration: const InputDecoration(
                border: OutlineInputBorder(),
                hintText: '{"theme_name":"...","theme_config":{...}}')),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              try {
                final m = jsonDecode(ctrl.text) as Map<String, dynamic>;
                m.remove('id');
                await StudioApiService.instance.upsertTheme(m);
                if (ctx.mounted) Navigator.pop(ctx);
                await ref.read(studioProvider.notifier).loadThemes();
                _toast('Theme imported cleanly.');
              } catch (e) {
                _toast('Invalid JSON: $e', isError: true);
              }
            },
            child: const Text('Import'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final themes = st.themes;
    if (_selectedThemeId == null &&
        _nameCtrl.text.isEmpty &&
        themes.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _selectedThemeId == null && themes.isNotEmpty) {
          _loadIntoEditor(themes.first);
        }
      });
    }
    final isWide = MediaQuery.of(context).size.width >= 1020;
    final pCol = _hex(_primaryCtrl.text, RaPalette.primary);
    final aCol = _hex(_accentCtrl.text, RaPalette.purple);
    final hCol = _hex(_tableHdrCtrl.text, RaPalette.primaryDark);

    return RaResponsiveSplit(
      isWide: isWide,
      leftFlex: 5,
      rightFlex: 7,
      left: RaSectionCard(
        title: 'Institutional Themes (${themes.length})',
        icon: Icons.palette_rounded,
        trailing: Wrap(
          spacing: 6,
          children: [
            OutlinedButton.icon(
                onPressed: _importThemeJson,
                icon: const Icon(Icons.upload_file, size: 15),
                label: const Text('Import')),
            ElevatedButton.icon(
              onPressed: () => _loadIntoEditor(null),
              icon: const Icon(Icons.add, size: 15, color: Colors.white),
              label: const Text('New Theme',
                  style: TextStyle(color: Colors.white)),
              style:
                  ElevatedButton.styleFrom(backgroundColor: RaPalette.purple),
            ),
          ],
        ),
        child: Column(
          children: themes.map((th) {
            final cfg = th['theme_config'] is Map
                ? Map<String, dynamic>.from(th['theme_config'] as Map)
                : const <String, dynamic>{};
            final col =
                _hex('${cfg['primary_color'] ?? '#1D4ED8'}', RaPalette.primary);
            final isSel = '${th['id']}' == _selectedThemeId;
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: isSel ? col.withValues(alpha: 0.08) : null,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: isSel ? col : RaThemeColors.of(context).border,
                    width: isSel ? 1.6 : 1),
              ),
              child: Row(
                children: [
                  Container(
                      width: 28,
                      height: 28,
                      decoration: BoxDecoration(
                          color: col, borderRadius: BorderRadius.circular(6))),
                  const SizedBox(width: 10),
                  Expanded(
                    child: InkWell(
                      onTap: () => _loadIntoEditor(th),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            children: [
                              Text('${th['theme_name']}',
                                  style: const TextStyle(
                                      fontWeight: FontWeight.w700,
                                      fontSize: 13)),
                              if (th['is_default'] == true)
                                const RaStatusChip('DEFAULT'),
                              if (th['is_system'] == true)
                                const RaStatusChip('SYSTEM'),
                            ],
                          ),
                          Text(
                              'Used by ${th['usage_count'] ?? 0} templates • v${th['version_no'] ?? 1}',
                              style: const TextStyle(fontSize: 11)),
                        ],
                      ),
                    ),
                  ),
                  IconButton(
                      tooltip: 'Duplicate',
                      onPressed: () => _loadIntoEditor(th, asCopy: true),
                      icon: const Icon(Icons.copy_rounded, size: 17)),
                  IconButton(
                    tooltip: 'Export JSON',
                    onPressed: () async {
                      final raw =
                          const JsonEncoder.withIndent('  ').convert(th);
                      await raSaveAndOpenBytes(
                          '${'${th['theme_name']}'.replaceAll(' ', '_')}_theme.json',
                          utf8.encode(raw));
                      _toast('Theme JSON exported.');
                    },
                    icon: const Icon(Icons.download_outlined, size: 17),
                  ),
                  if (th['is_system'] != true)
                    IconButton(
                      tooltip: 'Delete Custom Theme',
                      onPressed: () async {
                        try {
                          await StudioApiService.instance
                              .deleteTheme('${th['id']}');
                          await ref.read(studioProvider.notifier).loadThemes();
                          _toast('Theme deleted.');
                        } catch (e) {
                          _toast(e.toString(), isError: true);
                        }
                      },
                      icon: const Icon(Icons.delete_outline,
                          color: RaPalette.rose, size: 17),
                    ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
      right: RaSectionCard(
        title: _selectedThemeId == null
            ? 'Create Theme'
            : 'Theme Customizer & Live Preview',
        icon: Icons.brush_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Live Theme Preview Strip
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: pCol, width: 1.6)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                        gradient: LinearGradient(colors: [pCol, aCol]),
                        borderRadius: BorderRadius.circular(6)),
                    child: Text(
                        '${_nameCtrl.text.isEmpty ? 'Theme Preview' : _nameCtrl.text} — Academic Progress Report',
                        style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w800,
                            fontSize: 12.5)),
                  ),
                  const SizedBox(height: 8),
                  Container(
                    color: hCol,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Subject',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700)),
                          Text('Max / Obtained / Grade',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700)),
                        ]),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                    child: const Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Text('Mathematics',
                              style: TextStyle(
                                  color: Colors.black87, fontSize: 11)),
                          Text('100 / 94 / A1',
                              style: TextStyle(
                                  color: Colors.black87,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600)),
                        ]),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),

            Row(
              children: [
                Expanded(
                    child: TextField(
                        controller: _nameCtrl,
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Theme Name *',
                            border: OutlineInputBorder()))),
                const SizedBox(width: 8),
                Expanded(
                    child: TextField(
                        controller: _descCtrl,
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Description',
                            border: OutlineInputBorder()))),
              ],
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                SizedBox(
                    width: 130,
                    child: TextField(
                        controller: _primaryCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Primary Hex',
                            border: OutlineInputBorder()))),
                SizedBox(
                    width: 130,
                    child: TextField(
                        controller: _secondaryCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Secondary Hex',
                            border: OutlineInputBorder()))),
                SizedBox(
                    width: 130,
                    child: TextField(
                        controller: _accentCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Accent Hex',
                            border: OutlineInputBorder()))),
                SizedBox(
                    width: 130,
                    child: TextField(
                        controller: _tableHdrCtrl,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                            isDense: true,
                            labelText: 'Table Header',
                            border: OutlineInputBorder()))),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Heading Font',
                    value: _headingFont,
                    items: SystemLookupService.instance.cachedLabels('REPORT_FONT_FAMILY', platformMode: false, fallback: const ['Poppins', 'Inter', 'Roboto', 'Times']),
                    itemLabel: (v) => v,
                    onChanged: (v) =>
                        setState(() => _headingFont = v ?? 'Poppins'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: AppSearchableDropdown<String>(
                    label: 'Border Pattern',
                    value: _borderPattern,
                    items: const [
                      'wave_banner',
                      'classic_grid',
                      'double_frame',
                      'solid_accent',
                      'transcript_ledger'
                    ],
                    itemLabel: (v) => v.replaceAll('_', ' '),
                    onChanged: (v) =>
                        setState(() => _borderPattern = v ?? 'wave_banner'),
                  ),
                ),
              ],
            ),
            SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Default Institutional Theme'),
                value: _isDefault,
                onChanged: (v) => setState(() => _isDefault = v)),
            SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title: const Text('Enable Watermark Layer'),
                value: _watermark,
                onChanged: (v) => setState(() => _watermark = v)),
            const Divider(height: 12),

            const Text('Apply Theme to Multiple Templates:',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            Wrap(
              spacing: 6,
              runSpacing: 4,
              children: st.templates.take(8).map((tpl) {
                final tid = '${tpl['id']}';
                return FilterChip(
                  label: Text('${tpl['template_name']}',
                      style: const TextStyle(fontSize: 11)),
                  selected: _applyTargetTemplateIds.contains(tid),
                  onSelected: (v) => setState(() {
                    if (v) {
                      _applyTargetTemplateIds.add(tid);
                    } else {
                      _applyTargetTemplateIds.remove(tid);
                    }
                  }),
                );
              }).toList(),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                ElevatedButton.icon(
                  onPressed: _saveTheme,
                  icon: const Icon(Icons.save_rounded,
                      size: 15, color: Colors.white),
                  label: const Text('Save Theme',
                      style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: RaPalette.primary),
                ),
                OutlinedButton.icon(
                  onPressed: _selectedThemeId == null
                      ? null
                      : _applyToSelectedTemplates,
                  icon: const Icon(Icons.auto_fix_high_rounded, size: 15),
                  label: Text(_applyTargetTemplateIds.isEmpty
                      ? 'Apply to Active Template'
                      : 'Apply to ${_applyTargetTemplateIds.length} Selected'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class StudioLayoutComponentsTab extends ConsumerStatefulWidget {
  const StudioLayoutComponentsTab({super.key});
  @override
  ConsumerState<StudioLayoutComponentsTab> createState() =>
      _StudioLayoutComponentsTabState();
}

class _StudioLayoutComponentsTabState
    extends ConsumerState<StudioLayoutComponentsTab> {
  final _headerTextCtrl = TextEditingController();
  final _footerTextCtrl = TextEditingController();

  @override
  void dispose() {
    _headerTextCtrl.dispose();
    _footerTextCtrl.dispose();
    super.dispose();
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(msg), backgroundColor: RaPalette.emerald));
  }

  @override
  Widget build(BuildContext context) {
    final st = ref.watch(studioProvider);
    final notifier = ref.read(studioProvider.notifier);
    final sch = st.activeSchema ?? const <String, dynamic>{};
    final margins = sch['margins'] is Map
        ? Map<String, dynamic>.from(sch['margins'] as Map)
        : {'top': 24, 'right': 24, 'bottom': 24, 'left': 24};
    final footer = sch['footer'] is Map
        ? Map<String, dynamic>.from(sch['footer'] as Map)
        : {
            'enabled': true,
            'text': 'Verified Academic Document',
            'show_page_numbers': true
          };
    if (_footerTextCtrl.text.isEmpty && footer['text'] != null) {
      _footerTextCtrl.text = '${footer['text']}';
    }

    final isWide = MediaQuery.of(context).size.width >= 1000;
    return RaResponsiveSplit(
      isWide: isWide,
      leftFlex: 5,
      rightFlex: 7,
      left: RaSectionCard(
        title: 'Document Page Geometry & Header / Footer',
        icon: Icons.aspect_ratio_rounded,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (st.activeTemplate == null)
              const Text(
                  'Open a template in Builder first to configure its page layout.')
            else ...[
              Text('Active Template: ${st.activeTemplate!['template_name']}',
                  style: const TextStyle(fontWeight: FontWeight.w700)),
              const SizedBox(height: 10),
              AppSearchableDropdown<String>(
                label: 'Paper Size',
                value: '${sch['paper_size'] ?? 'A4'}',
                items: SystemLookupService.instance.cachedCodes('PAPER_SIZE', platformMode: false, fallback: const ['A4', 'A3', 'LETTER', 'LEGAL']),
                itemLabel: (v) => v,
                onChanged: (v) {
                  notifier.updateDocumentPageSettings(paperSize: v);
                  _toast('Updated paper size to $v.');
                },
              ),
              const SizedBox(height: 10),
              AppSearchableDropdown<String>(
                label: 'Orientation',
                value: '${sch['orientation'] ?? 'Portrait'}',
                items: SystemLookupService.instance.cachedLabels('PAGE_ORIENTATION', platformMode: false, fallback: const ['Portrait', 'Landscape']),
                itemLabel: (v) => v,
                onChanged: (v) {
                  notifier.updateDocumentPageSettings(orientation: v);
                  _toast('Updated orientation to $v.');
                },
              ),
              const SizedBox(height: 10),
              Text(
                  'Margins (Top/Right/Bottom/Left): ${margins['top']}/${margins['right']}/${margins['bottom']}/${margins['left']} px',
                  style: const TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w600)),
              Slider(
                value: ((margins['left'] as num?)?.toDouble() ?? 24.0)
                    .clamp(10, 60),
                min: 10,
                max: 60,
                divisions: 10,
                onChanged: (v) => notifier.updateDocumentPageSettings(margins: {
                  'top': v.round(),
                  'right': v.round(),
                  'bottom': v.round(),
                  'left': v.round()
                }),
              ),
              TextField(
                controller: _footerTextCtrl,
                onSubmitted: (v) => notifier
                    .updateDocumentPageSettings(footer: {...footer, 'text': v}),
                decoration: const InputDecoration(
                    isDense: true,
                    labelText: 'Default Footer Note (Press Enter)',
                    border: OutlineInputBorder()),
              ),
              SwitchListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                title:
                    const Text('Show Page Numbers Across Multi-Page Reports'),
                value: footer['show_page_numbers'] != false,
                onChanged: (v) => notifier.updateDocumentPageSettings(
                    footer: {...footer, 'show_page_numbers': v}),
              ),
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: () {
                  notifier.saveBuilderTemplate(
                      createVersion: true,
                      changeSummary: 'Updated Page Geometry');
                  _toast('Page geometry saved cleanly.');
                },
                icon: const Icon(Icons.save_outlined,
                    size: 15, color: Colors.white),
                label: const Text('Save Layout Rules',
                    style: TextStyle(color: Colors.white)),
                style: ElevatedButton.styleFrom(
                    backgroundColor: RaPalette.primary),
              ),
            ],
          ],
        ),
      ),
      right: RaSectionCard(
        title:
            'Reusable Component Blocks Library (${st.reusableBlocks.length})',
        icon: Icons.widgets_rounded,
        child: Column(
          children: st.reusableBlocks.map((b) {
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: RaThemeColors.of(context).border)),
              child: Row(
                children: [
                  const Icon(Icons.view_module_rounded,
                      color: RaPalette.purple),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Wrap(spacing: 6, children: [
                          Text('${b['block_name']}',
                              style: const TextStyle(
                                  fontWeight: FontWeight.w700, fontSize: 13)),
                          if (b['is_system'] == true)
                            const RaStatusChip('SYSTEM'),
                          RaStatusChip('${b['component_count'] ?? 1} item(s)'),
                        ]),
                        Text('${b['category']} • ${b['description'] ?? ''}',
                            style: const TextStyle(fontSize: 11)),
                      ],
                    ),
                  ),
                  ElevatedButton.icon(
                    onPressed: st.activeTemplate == null
                        ? null
                        : () {
                            notifier.insertReusableBlock(b);
                            notifier.setTab(1);
                            _toast(
                                'Inserted "${b['block_name']}" into active template!');
                          },
                    icon: const Icon(Icons.add_rounded,
                        size: 14, color: Colors.white),
                    label: const Text('Insert',
                        style: TextStyle(fontSize: 11.5, color: Colors.white)),
                    style: ElevatedButton.styleFrom(
                        backgroundColor: RaPalette.primary),
                  ),
                  if (b['is_system'] != true)
                    IconButton(
                      tooltip: 'Delete Block',
                      onPressed: () async {
                        await StudioApiService.instance
                            .deleteBlock('${b['id']}');
                        await notifier.loadBlocks();
                        _toast('Reusable block deleted.');
                      },
                      icon: const Icon(Icons.delete_outline,
                          color: RaPalette.rose, size: 18),
                    ),
                ],
              ),
            );
          }).toList(),
        ),
      ),
    );
  }
}
