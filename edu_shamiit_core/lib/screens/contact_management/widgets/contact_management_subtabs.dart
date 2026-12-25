import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../../widgets/dropdowns/dropdowns.dart';
import '../../auth/contact_us_screen.dart';
import '../models/contact_models.dart';
import '../services/contact_api_service.dart';

import 'package:edu_shamiit_core/widgets/resizable_data_table.dart';
// Shared Card Container matching EduSHAMIIT Dark & Light Theme
Widget buildContactPanel(BuildContext context, {required Widget child, EdgeInsets padding = const EdgeInsets.all(16)}) {
  final isDark = Theme.of(context).brightness == Brightness.dark;
  return Container(
    decoration: BoxDecoration(
      color: isDark ? const Color(0xFF15192B) : Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: isDark ? Colors.white12 : const Color(0xFFE2E8F0)),
    ),
    child: Material(
      type: MaterialType.transparency,
      borderRadius: BorderRadius.circular(14),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: padding,
        child: child,
      ),
    ),
  );
}

// =========================================================================
// 1. DEPARTMENTS & SUBJECTS SUBTAB
// =========================================================================
class DepartmentsSubjectsSubtab extends StatefulWidget {
  final List<ContactLookupOption> categories;
  final List<ContactLookupOption> departments;
  final List<ContactLookupOption> priorities;
  final List<ContactLookupOption> assignModes;
  final List<ContactStaffOption> staff;
  final VoidCallback onRefresh;

  const DepartmentsSubjectsSubtab({
    super.key,
    required this.categories,
    required this.departments,
    required this.priorities,
    required this.assignModes,
    required this.staff,
    required this.onRefresh,
  });

  @override
  State<DepartmentsSubjectsSubtab> createState() => _DepartmentsSubjectsSubtabState();
}

class _DepartmentsSubjectsSubtabState extends State<DepartmentsSubjectsSubtab> {
  List<Map<String, dynamic>> _rows = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchDepartmentMappings();
      if (!mounted) return;
      setState(() {
        _rows = (res['data'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openEditDialog([Map<String, dynamic>? existing]) {
    String dept = existing?['department_code']?.toString() ?? (widget.departments.isNotEmpty ? widget.departments.first.code : 'GENERAL');
    String cat = existing?['category_code']?.toString() ?? (widget.categories.isNotEmpty ? widget.categories.first.code : 'GENERAL');
    String priority = existing?['default_priority']?.toString() ?? 'Medium';
    String mode = existing?['auto_assign_mode']?.toString() ?? 'DEPARTMENT_HEAD';
    String? headId = existing?['head_profile_id']?.toString();
    final subjCtrl = TextEditingController(text: existing?['subject_label']?.toString() ?? '');
    final teamCtrl = TextEditingController(text: existing?['team_name']?.toString() ?? '');
    final descCtrl = TextEditingController(text: existing?['description']?.toString() ?? '');

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(existing == null ? 'Add Category & Department Mapping' : 'Edit Mapping'),
          content: SizedBox(
            width: math.min(460.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppSearchableDropdown<String>.fromMenuItems(
                    value: cat,
                    label: 'Enquiry Category (DB Lookup)',
                    items: widget.categories.map((c) => DropdownMenuItem(value: c.code, child: Text(c.name))).toList(),
                    onChanged: (v) => setS(() => cat = v ?? cat),
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>.fromMenuItems(
                    value: dept,
                    label: 'Standard Department (DB Lookup)',
                    items: widget.departments.map((d) => DropdownMenuItem(value: d.code, child: Text(d.name))).toList(),
                    onChanged: (v) => setS(() => dept = v ?? dept),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: subjCtrl, decoration: const InputDecoration(labelText: 'Default Subject Label *', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(controller: teamCtrl, decoration: const InputDecoration(labelText: 'Handling Team Name', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: AppSearchableDropdown<String>.fromMenuItems(
                          value: priority,
                          label: 'Default Priority',
                          items: widget.priorities.map((p) => DropdownMenuItem(value: p.name, child: Text(p.name))).toList(),
                          onChanged: (v) => setS(() => priority = v ?? priority),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: AppSearchableDropdown<String>.fromMenuItems(
                          value: mode,
                          label: 'Auto-Assign Mode',
                          items: widget.assignModes.map((m) => DropdownMenuItem(value: m.code, child: Text(m.name))).toList(),
                          onChanged: (v) => setS(() => mode = v ?? mode),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>.fromMenuItems(
                    value: headId,
                    label: 'Department Head / Specific Assignee',
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Unassigned / Auto')),
                      ...widget.staff.map((s) => DropdownMenuItem(value: s.id, child: Text('${s.fullName} (${s.role})'))),
                    ],
                    onChanged: (v) => setS(() => headId = (v == null || v.isEmpty) ? null : v),
                  ),
                  const SizedBox(height: 10),
                  TextField(controller: descCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Description', border: OutlineInputBorder())),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (subjCtrl.text.trim().isEmpty) return;
                await ContactApiService.instance.saveDepartmentMapping({
                  'department_code': dept,
                  'category_code': cat,
                  'subject_label': subjCtrl.text.trim(),
                  'team_name': teamCtrl.text.trim(),
                  'default_priority': priority,
                  'auto_assign_mode': mode,
                  'head_profile_id': headId,
                  'description': descCtrl.text.trim(),
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                widget.onRefresh();
              },
              child: const Text('Save Mapping'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return buildContactPanel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Departments & Subject Routing', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text('Connect public enquiry categories to existing institution departments, default priorities, and auto-assignment rules.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              ElevatedButton.icon(
                onPressed: () => _openEditDialog(),
                icon: const Icon(Icons.add, size: 16),
                label: const Text('Add Mapping'),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ResizableDataTable(
                columns: const [
                  DataColumn(label: Text('Category')),
                  DataColumn(label: Text('Department')),
                  DataColumn(label: Text('Subject Label')),
                  DataColumn(label: Text('Team / Head')),
                  DataColumn(label: Text('Default Priority')),
                  DataColumn(label: Text('Auto-Assign Mode')),
                  DataColumn(label: Text('Actions')),
                ],
                rows: _rows.map((r) {
                  return DataRow(cells: [
                    DataCell(Chip(label: Text(r['category_code']?.toString() ?? '', style: const TextStyle(fontSize: 11)))),
                    DataCell(Text(r['department_code']?.toString() ?? '')),
                    DataCell(Text(r['subject_label']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w600))),
                    DataCell(Text('${r['team_name'] ?? '-'}${r['head_name'] != null ? ' • ${r['head_name']}' : ''}')),
                    DataCell(Text(r['default_priority']?.toString() ?? 'Medium')),
                    DataCell(Text(r['auto_assign_mode']?.toString() ?? 'MANUAL')),
                    DataCell(Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(icon: const Icon(Icons.edit_outlined, size: 17), onPressed: () => _openEditDialog(r)),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 17, color: Colors.redAccent),
                          onPressed: () async {
                            await ContactApiService.instance.deleteDepartmentMapping(r['id'].toString());
                            _load();
                          },
                        ),
                      ],
                    )),
                  ]);
                }).toList(),
              ),
            ),
        ],
      ),
    );
  }
}

// =========================================================================
// 2. CONTACT CHANNELS SUBTAB
// =========================================================================
class ContactChannelsSubtab extends StatefulWidget {
  const ContactChannelsSubtab({super.key});

  @override
  State<ContactChannelsSubtab> createState() => _ContactChannelsSubtabState();
}

class _ContactChannelsSubtabState extends State<ContactChannelsSubtab> {
  List<Map<String, dynamic>> _channels = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchChannels();
      if (!mounted) return;
      setState(() {
        _channels = (res['channels'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(30), child: CircularProgressIndicator()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildContactPanel(
          context,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Connected Contact Channels', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text('Live enquiry intake volume and Message Queue gateway health per communication channel.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              OutlinedButton.icon(onPressed: () => context.go('/admin/announcements?tab=8'), icon: const Icon(Icons.settings_ethernet, size: 16), label: const Text('Message Queue Channels')),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 14,
          runSpacing: 14,
          children: _channels.map((c) {
            final enabled = c['enabled'] != false;
            return SizedBox(
              width: 280,
              child: buildContactPanel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(c['name']?.toString() ?? '', style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold)),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: (enabled ? Colors.green : Colors.orange).withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(enabled ? 'Active' : 'Disabled', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: enabled ? Colors.green : Colors.orange)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text('${c['total_enquiries'] ?? 0} enquiries logged', style: GoogleFonts.outfit(fontSize: 20, fontWeight: FontWeight.bold, color: Theme.of(context).colorScheme.primary)),
                    const SizedBox(height: 6),
                    Text(
                      c['sender']?.toString() ?? c['address']?.toString() ?? c['number']?.toString() ?? c['info']?.toString() ?? c['url']?.toString() ?? 'Configured in Contact Settings',
                      style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey),
                    ),
                  ],
                ),
              ),
            );
          }).toList(),
        ),
      ],
    );
  }
}

// =========================================================================
// 3. OFFICE LOCATIONS SUBTAB (REUSES EXISTING CAMPUSES TABLE)
// =========================================================================
class OfficeLocationsSubtab extends StatefulWidget {
  final VoidCallback onRefresh;
  const OfficeLocationsSubtab({super.key, required this.onRefresh});

  @override
  State<OfficeLocationsSubtab> createState() => _OfficeLocationsSubtabState();
}

class _OfficeLocationsSubtabState extends State<OfficeLocationsSubtab> {
  List<ContactCampusOption> _offices = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchOffices();
      if (!mounted) return;
      setState(() {
        _offices = (res['data'] as List? ?? []).whereType<Map>().map((e) => ContactCampusOption.fromJson(Map<String, dynamic>.from(e))).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openOfficeDialog([ContactCampusOption? office]) {
    final nameCtrl = TextEditingController(text: office?.name ?? '');
    final codeCtrl = TextEditingController(text: office?.code ?? '');
    final addrCtrl = TextEditingController(text: office?.address ?? '');
    final cityCtrl = TextEditingController(text: office?.city ?? '');
    final stateCtrl = TextEditingController(text: office?.state ?? '');
    final hoursCtrl = TextEditingController(text: office?.metadata['support_hours']?.toString() ?? 'Mon - Sat: 9:00 AM - 6:00 PM');
    final phoneCtrl = TextEditingController(text: office?.metadata['phone']?.toString() ?? '');
    bool isPrimary = office?.metadata['is_primary'] == true;
    String status = office?.status ?? 'ACTIVE';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(office == null ? 'Add Office / Campus Location' : 'Edit ${office.name}'),
          content: SizedBox(
            width: math.min(440.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(children: [
                    Expanded(flex: 2, child: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Campus / Office Name *', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Code *', border: OutlineInputBorder()))),
                  ]),
                  const SizedBox(height: 10),
                  TextField(controller: addrCtrl, maxLines: 2, decoration: const InputDecoration(labelText: 'Street Address', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: TextField(controller: cityCtrl, decoration: const InputDecoration(labelText: 'City', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: stateCtrl, decoration: const InputDecoration(labelText: 'State', border: OutlineInputBorder()))),
                  ]),
                  const SizedBox(height: 10),
                  TextField(controller: phoneCtrl, decoration: const InputDecoration(labelText: 'Office Phone', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  TextField(controller: hoursCtrl, decoration: const InputDecoration(labelText: 'Visiting / Support Hours', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Primary Head Office'),
                    value: isPrimary,
                    onChanged: (v) => setS(() => isPrimary = v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Published on Public Contact Page'),
                    value: status == 'ACTIVE',
                    onChanged: (v) => setS(() => status = v ? 'ACTIVE' : 'INACTIVE'),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty || codeCtrl.text.trim().isEmpty) return;
                await ContactApiService.instance.saveOffice({
                  'name': nameCtrl.text.trim(),
                  'code': codeCtrl.text.trim(),
                  'address': addrCtrl.text.trim(),
                  'city': cityCtrl.text.trim(),
                  'state': stateCtrl.text.trim(),
                  'status': status,
                  'is_primary': isPrimary,
                  'phone': phoneCtrl.text.trim(),
                  'support_hours': hoursCtrl.text.trim(),
                }, id: office?.id);
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                widget.onRefresh();
              },
              child: const Text('Save Office'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return buildContactPanel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Office & Campus Locations', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text('Synchronized directly with institution campuses shown on the Public Contact Us page.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              ElevatedButton.icon(onPressed: () => _openOfficeDialog(), icon: const Icon(Icons.add_location_alt_outlined, size: 16), label: const Text('Add Location')),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else
            Wrap(
              spacing: 14,
              runSpacing: 14,
              children: _offices.map((o) {
                final isPrimary = o.metadata['is_primary'] == true;
                return SizedBox(
                  width: math.min(340.0, MediaQuery.sizeOf(context).width - 48),
                  child: buildContactPanel(
                    context,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Expanded(child: Text('${o.name} (${o.code})', style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold))),
                            if (isPrimary) const Chip(label: Text('Primary', style: TextStyle(fontSize: 10)), visualDensity: VisualDensity.compact),
                          ],
                        ),
                        const SizedBox(height: 6),
                        Text([o.address, o.city, o.state, o.country].where((s) => s != null && s.trim().isNotEmpty).join(', '), style: GoogleFonts.dmSans(fontSize: 12.5, color: Colors.grey)),
                        const SizedBox(height: 6),
                        Text('Hours: ${o.metadata['support_hours'] ?? 'Mon - Sat: 9:00 AM - 6:00 PM'}', style: GoogleFonts.dmSans(fontSize: 11.5, color: Theme.of(context).colorScheme.primary)),
                        const SizedBox(height: 10),
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(o.status, style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold, color: o.status == 'ACTIVE' ? Colors.green : Colors.orange)),
                            TextButton.icon(onPressed: () => _openOfficeDialog(o), icon: const Icon(Icons.edit, size: 15), label: const Text('Edit')),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              }).toList(),
            ),
        ],
      ),
    );
  }
}

// =========================================================================
// 4. AUTO REPLIES & EMAIL TEMPLATES SUBTAB
// =========================================================================
class AutoRepliesTemplatesSubtab extends StatefulWidget {
  final VoidCallback onTemplatesChanged;
  const AutoRepliesTemplatesSubtab({super.key, required this.onTemplatesChanged});

  @override
  State<AutoRepliesTemplatesSubtab> createState() => _AutoRepliesTemplatesSubtabState();
}

class _AutoRepliesTemplatesSubtabState extends State<AutoRepliesTemplatesSubtab> {
  List<Map<String, dynamic>> _templates = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchTemplates();
      if (!mounted) return;
      setState(() {
        _templates = (res['data'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openTemplateDialog([Map<String, dynamic>? tpl]) {
    final codeCtrl = TextEditingController(text: tpl?['template_code']?.toString() ?? '');
    final nameCtrl = TextEditingController(text: tpl?['template_name']?.toString() ?? '');
    final subjCtrl = TextEditingController(text: tpl?['subject']?.toString() ?? '');
    final bodyCtrl = TextEditingController(text: tpl?['body']?.toString() ?? '');
    String lang = tpl?['language']?.toString() ?? 'English';
    bool isActive = tpl?['is_active'] != false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(tpl == null ? 'Create Email Template' : 'Edit ${tpl['template_name']}'),
          content: SizedBox(
            width: math.min(520.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Expanded(child: TextField(controller: codeCtrl, decoration: const InputDecoration(labelText: 'Template Code *', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Template Name *', border: OutlineInputBorder()))),
                  ]),
                  const SizedBox(height: 10),
                  TextField(controller: subjCtrl, decoration: const InputDecoration(labelText: 'Email Subject *', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    children: const ['visitor_name', 'enquiry_reference', 'enquiry_subject', 'institution_name', 'campus_name', 'assigned_staff', 'support_email', 'support_phone']
                        .map((v) => ActionChip(
                              visualDensity: VisualDensity.compact,
                              label: Text('{{$v}}', style: const TextStyle(fontSize: 10.5)),
                              onPressed: () {
                                final token = '{{$v}}';
                                final text = bodyCtrl.text;
                                final sel = bodyCtrl.selection;
                                final nextText = sel.isValid && sel.start >= 0
                                    ? text.replaceRange(sel.start, sel.end, token)
                                    : (text.isEmpty ? token : '$text $token');
                                final cursor = (sel.isValid && sel.start >= 0 ? sel.start : text.length + (text.isEmpty ? 0 : 1)) + token.length;
                                bodyCtrl.value = TextEditingValue(
                                  text: nextText,
                                  selection: TextSelection.collapsed(offset: cursor.clamp(0, nextText.length)),
                                );
                              },
                            ))
                        .toList(),
                  ),
                  const SizedBox(height: 8),
                  TextField(controller: bodyCtrl, maxLines: 6, decoration: const InputDecoration(labelText: 'Body Content (supports {{placeholders}}) *', border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: DropdownButtonFormField<String>(
                          initialValue: lang,
                          items: const [
                            DropdownMenuItem(value: 'English', child: Text('English')),
                            DropdownMenuItem(value: 'Hindi', child: Text('Hindi')),
                            DropdownMenuItem(value: 'Spanish', child: Text('Spanish')),
                          ],
                          onChanged: (v) => setS(() => lang = v ?? 'English'),
                          decoration: const InputDecoration(labelText: 'Language', border: OutlineInputBorder()),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: SwitchListTile(title: const Text('Active'), value: isActive, onChanged: (v) => setS(() => isActive = v)),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (codeCtrl.text.trim().isEmpty || nameCtrl.text.trim().isEmpty || bodyCtrl.text.trim().isEmpty) return;
                await ContactApiService.instance.saveTemplate({
                  'template_code': codeCtrl.text.trim(),
                  'template_name': nameCtrl.text.trim(),
                  'subject': subjCtrl.text.trim(),
                  'body': bodyCtrl.text,
                  'html_body': '<p>${bodyCtrl.text.replaceAll('\n', '<br/>')}</p>',
                  'language': lang,
                  'is_active': isActive,
                }, id: tpl?['id']?.toString());
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
                widget.onTemplatesChanged();
              },
              child: const Text('Save Template'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return buildContactPanel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Auto Replies & Email Templates', style: GoogleFonts.outfit(fontSize: 18, fontWeight: FontWeight.bold)),
                  Text('Shared with communication_templates for auto-acknowledgements, OTP verification, and quick staff replies.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                ],
              ),
              ElevatedButton.icon(onPressed: () => _openTemplateDialog(), icon: const Icon(Icons.add, size: 16), label: const Text('New Template')),
            ],
          ),
          const SizedBox(height: 14),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else
            ..._templates.map((t) => Card(
                  margin: const EdgeInsets.only(bottom: 10),
                  child: ListTile(
                    title: Text('${t['template_name']} (${t['template_code']})', style: GoogleFonts.outfit(fontWeight: FontWeight.bold, fontSize: 14)),
                    subtitle: Text('${t['subject'] ?? ''}\n${t['body'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis, style: GoogleFonts.dmSans(fontSize: 12)),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Chip(label: Text(t['language']?.toString() ?? 'English', style: const TextStyle(fontSize: 11))),
                        IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openTemplateDialog(t)),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                          onPressed: () async {
                            await ContactApiService.instance.deleteTemplate(t['id'].toString());
                            _load();
                            widget.onTemplatesChanged();
                          },
                        ),
                      ],
                    ),
                  ),
                )),
        ],
      ),
    );
  }
}

// =========================================================================
// 5. PUBLIC CONTACT PAGE CONFIG & LIVE PREVIEW (DRAFT vs PUBLISH)
// =========================================================================
class PublicConfigPreviewSubtab extends StatefulWidget {
  final VoidCallback onPublished;
  const PublicConfigPreviewSubtab({super.key, required this.onPublished});

  @override
  State<PublicConfigPreviewSubtab> createState() => _PublicConfigPreviewSubtabState();
}

class _PublicConfigPreviewSubtabState extends State<PublicConfigPreviewSubtab> {
  Map<String, dynamic> _draft = {};
  bool _loading = true;
  bool _saving = false;
  bool _hasUnpublished = false;
  String _viewport = 'DESKTOP'; // DESKTOP, TABLET, MOBILE

  final _emailCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _hoursCtrl = TextEditingController();
  final _addrCtrl = TextEditingController();
  final _whatsappCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _phoneCtrl.dispose();
    _hoursCtrl.dispose();
    _addrCtrl.dispose();
    _whatsappCtrl.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchConfig();
      if (!mounted) return;
      final d = Map<String, dynamic>.from((res['draft_config'] as Map?) ?? {});
      setState(() {
        _draft = d;
        _hasUnpublished = res['has_unpublished_changes'] == true;
        _emailCtrl.text = d['contact_email']?.toString() ?? '';
        _phoneCtrl.text = d['contact_phone']?.toString() ?? '';
        _hoursCtrl.text = d['support_hours']?.toString() ?? '';
        _addrCtrl.text = d['contact_address']?.toString() ?? '';
        _whatsappCtrl.text = d['whatsapp_number']?.toString() ?? '';
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _syncCtrlsToDraft() {
    _draft['contact_email'] = _emailCtrl.text.trim();
    _draft['contact_phone'] = _phoneCtrl.text.trim();
    _draft['support_hours'] = _hoursCtrl.text.trim();
    _draft['contact_address'] = _addrCtrl.text.trim();
    _draft['whatsapp_number'] = _whatsappCtrl.text.trim();
  }

  Future<void> _saveDraft() async {
    _syncCtrlsToDraft();
    setState(() => _saving = true);
    try {
      final res = await ContactApiService.instance.saveDraftConfig(_draft);
      if (mounted) {
        setState(() {
          _hasUnpublished = res['has_unpublished_changes'] == true;
          _saving = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Draft configuration saved'), backgroundColor: Colors.indigo));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Save failed: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _publish() async {
    await _saveDraft();
    setState(() => _saving = true);
    try {
      await ContactApiService.instance.publishConfig();
      if (mounted) {
        setState(() {
          _hasUnpublished = false;
          _saving = false;
        });
        widget.onPublished();
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Published to Public Contact Us page & System Config!'), backgroundColor: Colors.green));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _saving = false);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Publish failed: $e'), backgroundColor: Colors.red));
      }
    }
  }

  Future<void> _revert() async {
    setState(() => _saving = true);
    await ContactApiService.instance.revertConfig();
    await _load();
    if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Reverted draft to last published state')));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(32), child: CircularProgressIndicator()));
    final fields = Map<String, dynamic>.from((_draft['fields'] as Map?) ?? {});
    final targetPreviewWidth = _viewport == 'MOBILE' ? 390.0 : (_viewport == 'TABLET' ? 760.0 : double.infinity);

    return LayoutBuilder(
      builder: (context, constraints) {
        final wide = constraints.maxWidth >= 860;
        final configPanel = buildContactPanel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(child: Text('Public Page Configuration', style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold))),
                  if (_hasUnpublished) const Chip(label: Text('Draft Pending', style: TextStyle(fontSize: 10)), backgroundColor: Colors.amber, visualDensity: VisualDensity.compact),
                ],
              ),
              const SizedBox(height: 12),
              TextField(controller: _emailCtrl, onChanged: (_) => setState(_syncCtrlsToDraft), decoration: const InputDecoration(labelText: 'Public Contact Email', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 10),
              TextField(controller: _phoneCtrl, onChanged: (_) => setState(_syncCtrlsToDraft), decoration: const InputDecoration(labelText: 'Public Phone Number', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 10),
              TextField(controller: _whatsappCtrl, onChanged: (_) => setState(_syncCtrlsToDraft), decoration: const InputDecoration(labelText: 'WhatsApp Desk Number', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 10),
              TextField(controller: _hoursCtrl, onChanged: (_) => setState(_syncCtrlsToDraft), decoration: const InputDecoration(labelText: 'Support Hours', border: OutlineInputBorder(), isDense: true)),
              const SizedBox(height: 10),
              TextField(controller: _addrCtrl, maxLines: 2, onChanged: (_) => setState(_syncCtrlsToDraft), decoration: const InputDecoration(labelText: 'Head Office Address', border: OutlineInputBorder(), isDense: true)),
              const Divider(height: 22),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-Acknowledgement Email', style: TextStyle(fontSize: 13)),
                value: _draft['auto_ack_enabled'] != false,
                onChanged: (v) => setState(() => _draft['auto_ack_enabled'] = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Enable Live Chat Link', style: TextStyle(fontSize: 13)),
                value: _draft['live_chat_enabled'] != false,
                onChanged: (v) => setState(() => _draft['live_chat_enabled'] = v),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Require OTP on Public Track', style: TextStyle(fontSize: 13)),
                value: _draft['tracking_otp_required'] != false,
                onChanged: (v) => setState(() => _draft['tracking_otp_required'] = v),
              ),
              const Divider(height: 18),
              Text('Form Fields Visibility & Mandatory Flags', style: GoogleFonts.outfit(fontSize: 13, fontWeight: FontWeight.bold)),
              const SizedBox(height: 6),
              ...['mobile_number', 'category', 'department', 'campus', 'attachments', 'consent'].map((k) {
                final f = Map<String, dynamic>.from((fields[k] as Map?) ?? {'visible': true, 'required': false, 'label': k});
                return Row(
                  children: [
                    Expanded(
                      child: Text(
                        f['label']?.toString() ?? k,
                        style: const TextStyle(fontSize: 12),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Checkbox(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      value: f['visible'] != false,
                      onChanged: (v) {
                        setState(() {
                          f['visible'] = v ?? true;
                          fields[k] = f;
                          _draft['fields'] = fields;
                        });
                      },
                    ),
                    const SizedBox(width: 2),
                    const Text('Vis', style: TextStyle(fontSize: 10.5)),
                    const SizedBox(width: 6),
                    Checkbox(
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      value: f['required'] == true,
                      onChanged: (v) {
                        setState(() {
                          f['required'] = v ?? false;
                          fields[k] = f;
                          _draft['fields'] = fields;
                        });
                      },
                    ),
                    const SizedBox(width: 2),
                    const Text('Req', style: TextStyle(fontSize: 10.5)),
                  ],
                );
              }),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(child: OutlinedButton(onPressed: _saving ? null : _revert, child: const Text('Revert'))),
                  const SizedBox(width: 8),
                  Expanded(child: OutlinedButton(onPressed: _saving ? null : _saveDraft, child: const Text('Save Draft'))),
                ],
              ),
              const SizedBox(height: 8),
              ElevatedButton.icon(
                onPressed: _saving ? null : _publish,
                icon: const Icon(Icons.publish, size: 16),
                label: Text(_saving ? 'Publishing...' : 'Publish Live Changes'),
                style: ElevatedButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
        );

        final previewPanel = buildContactPanel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 10,
                runSpacing: 8,
                children: [
                  Text('Live Public Contact Page Preview', style: GoogleFonts.outfit(fontSize: 16, fontWeight: FontWeight.bold)),
                  Wrap(
                    spacing: 10,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      SegmentedButton<String>(
                        segments: const [
                          ButtonSegment(value: 'DESKTOP', icon: Icon(Icons.desktop_windows_outlined, size: 15), label: Text('Desktop', style: TextStyle(fontSize: 11))),
                          ButtonSegment(value: 'TABLET', icon: Icon(Icons.tablet_mac_outlined, size: 15), label: Text('Tablet', style: TextStyle(fontSize: 11))),
                          ButtonSegment(value: 'MOBILE', icon: Icon(Icons.phone_iphone_outlined, size: 15), label: Text('Mobile', style: TextStyle(fontSize: 11))),
                        ],
                        selected: {_viewport},
                        onSelectionChanged: (s) => setState(() => _viewport = s.first),
                      ),
                      OutlinedButton.icon(
                        onPressed: () => context.push('/contact'),
                        icon: const Icon(Icons.open_in_new, size: 15),
                        label: const Text('Open /contact'),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              LayoutBuilder(
                builder: (context, previewConstraints) {
                  final maxPanelW = previewConstraints.maxWidth.isFinite ? previewConstraints.maxWidth : 900.0;
                  final effectiveWidth = _viewport == 'DESKTOP'
                      ? maxPanelW
                      : math.min(targetPreviewWidth, maxPanelW);
                  final simulateDesktopWidth = _viewport == 'DESKTOP' && maxPanelW < 1040.0;
                  final innerScreen = SharedContactUsScreen(
                    previewMode: true,
                    overrideConfig: Map<String, dynamic>.from(_draft),
                  );
                  return Center(
                    child: Container(
                      width: effectiveWidth,
                      height: 680,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(_viewport == 'MOBILE' ? 24 : 14),
                        border: Border.all(
                          color: Colors.indigo.withValues(alpha: _viewport == 'MOBILE' ? 0.45 : 0.3),
                          width: _viewport == 'MOBILE' ? 4 : 2,
                        ),
                      ),
                      child: SingleChildScrollView(
                        child: simulateDesktopWidth
                            ? FittedBox(
                                fit: BoxFit.scaleDown,
                                alignment: Alignment.topCenter,
                                child: SizedBox(width: 1040.0, child: innerScreen),
                              )
                            : innerScreen,
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        );

        if (!wide) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [configPanel, const SizedBox(height: 16), previewPanel],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(width: 400, child: configPanel),
            const SizedBox(width: 16),
            Expanded(child: previewPanel),
          ],
        );
      },
    );
  }
}

// =========================================================================
// 6. SETTINGS (SLA POLICIES + AUTOMATION RULES)
// =========================================================================
class ContactSettingsSubtab extends StatefulWidget {
  final List<ContactLookupOption> categories;
  final List<ContactLookupOption> priorities;
  final List<ContactStaffOption> staff;
  const ContactSettingsSubtab({
    super.key,
    required this.categories,
    required this.priorities,
    required this.staff,
  });

  @override
  State<ContactSettingsSubtab> createState() => _ContactSettingsSubtabState();
}

class _ContactSettingsSubtabState extends State<ContactSettingsSubtab> {
  List<Map<String, dynamic>> _slas = [];
  List<Map<String, dynamic>> _rules = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final resSla = await ContactApiService.instance.fetchSlaPolicies();
      final resRules = await ContactApiService.instance.fetchAutomationRules();
      if (!mounted) return;
      setState(() {
        _slas = (resSla['data'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _rules = (resRules['data'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openSlaDialog([Map<String, dynamic>? sla]) {
    final nameCtrl = TextEditingController(text: sla?['policy_name']?.toString() ?? '');
    final respCtrl = TextEditingController(text: (sla?['first_response_minutes'] ?? 1440).toString());
    final resCtrl = TextEditingController(text: (sla?['resolution_minutes'] ?? 2880).toString());
    String? cat = sla?['category_code']?.toString();
    String? prio = sla?['priority']?.toString();
    String? escId = sla?['escalation_target_profile_id']?.toString();
    bool whOnly = sla?['working_hours_only'] != false;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
          title: Text(sla == null ? 'Create SLA Policy' : 'Edit SLA Policy'),
          content: SizedBox(
            width: math.min(440.0, MediaQuery.sizeOf(ctx).width - 80),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(controller: nameCtrl, decoration: const InputDecoration(labelText: 'Policy Name *', border: OutlineInputBorder())),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: cat ?? '',
                        label: 'Category (optional)',
                        items: [
                          const DropdownMenuItem(value: '', child: Text('All Categories')),
                          ...widget.categories.map((c) => DropdownMenuItem(value: c.code, child: Text(c.name))),
                        ],
                        onChanged: (v) => setS(() => cat = (v == null || v.isEmpty) ? null : v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: prio ?? '',
                        label: 'Priority (optional)',
                        items: [
                          const DropdownMenuItem(value: '', child: Text('All Priorities')),
                          ...widget.priorities.map((p) => DropdownMenuItem(value: p.name, child: Text(p.name))),
                        ],
                        onChanged: (v) => setS(() => prio = (v == null || v.isEmpty) ? null : v),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: TextField(controller: respCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'First Response (mins)', border: OutlineInputBorder()))),
                    const SizedBox(width: 8),
                    Expanded(child: TextField(controller: resCtrl, keyboardType: TextInputType.number, decoration: const InputDecoration(labelText: 'Resolution (mins)', border: OutlineInputBorder()))),
                  ]),
                  const SizedBox(height: 10),
                  AppSearchableDropdown<String>.fromMenuItems(
                    value: escId ?? '',
                    label: 'Escalation Target Staff',
                    items: [
                      const DropdownMenuItem(value: '', child: Text('Default Admin')),
                      ...widget.staff.map((s) => DropdownMenuItem(value: s.id, child: Text(s.fullName))),
                    ],
                    onChanged: (v) => setS(() => escId = (v == null || v.isEmpty) ? null : v),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Calculate using Working Hours only'),
                    value: whOnly,
                    onChanged: (v) => setS(() => whOnly = v),
                  ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty) return;
                await ContactApiService.instance.saveSlaPolicy({
                  'policy_name': nameCtrl.text.trim(),
                  'category_code': cat,
                  'priority': prio,
                  'first_response_minutes': int.tryParse(respCtrl.text) ?? 1440,
                  'resolution_minutes': int.tryParse(resCtrl.text) ?? 2880,
                  'escalation_target_profile_id': escId,
                  'working_hours_only': whOnly,
                  'is_active': true,
                }, id: sla?['id']?.toString());
                if (ctx.mounted) Navigator.pop(ctx);
                _load();
              },
              child: const Text('Save SLA Policy'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        buildContactPanel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('SLA Policies & Escalation Rules', style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold)),
                      Text('Working-hours aware SLA calculation, due-soon reminders, and automatic breach escalations.', style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
                    ],
                  ),
                  Row(
                    children: [
                      OutlinedButton.icon(
                        onPressed: () async {
                          await ContactApiService.instance.evaluateSla();
                          if (context.mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('SLA statuses evaluated & notifications dispatched')));
                        },
                        icon: const Icon(Icons.bolt, size: 16),
                        label: const Text('Run SLA Check Now'),
                      ),
                      const SizedBox(width: 8),
                      ElevatedButton.icon(onPressed: () => _openSlaDialog(), icon: const Icon(Icons.add, size: 16), label: const Text('Add SLA Policy')),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._slas.map((s) => ListTile(
                    title: Text(s['policy_name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('Response: ${s['first_response_minutes']}m • Resolution: ${s['resolution_minutes']}m • Category: ${s['category_code'] ?? 'Any'} • Priority: ${s['priority'] ?? 'Any'}'),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (s['is_default'] == true) const Chip(label: Text('Default', style: TextStyle(fontSize: 10))),
                        IconButton(icon: const Icon(Icons.edit_outlined, size: 18), onPressed: () => _openSlaDialog(s)),
                        if (s['is_default'] != true)
                          IconButton(
                            icon: const Icon(Icons.delete_outline, size: 18, color: Colors.redAccent),
                            onPressed: () async {
                              await ContactApiService.instance.deleteSlaPolicy(s['id'].toString());
                              _load();
                            },
                          ),
                      ],
                    ),
                  )),
            ],
          ),
        ),
        const SizedBox(height: 16),
        buildContactPanel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Automation & Intake Routing Rules', style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold)),
              const SizedBox(height: 8),
              ..._rules.map((r) => SwitchListTile(
                    title: Text(r['rule_name']?.toString() ?? '', style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${r['description'] ?? ''}  (Condition: ${r['condition_json']} -> Action: ${r['action_json']})', style: const TextStyle(fontSize: 12)),
                    value: r['is_active'] != false,
                    onChanged: (v) async {
                      await ContactApiService.instance.saveAutomationRule({...r, 'is_active': v}, id: r['id'].toString());
                      _load();
                    },
                  )),
            ],
          ),
        ),
      ],
    );
  }
}

// =========================================================================
// 7. REPORTS & ANALYTICS SUBTAB
// =========================================================================
class ContactReportsSubtab extends StatefulWidget {
  const ContactReportsSubtab({super.key});

  @override
  State<ContactReportsSubtab> createState() => _ContactReportsSubtabState();
}

class _ContactReportsSubtabState extends State<ContactReportsSubtab> {
  Map<String, dynamic> _data = {};
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchReports();
      if (!mounted) return;
      setState(() {
        _data = res;
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()));
    final sum = Map<String, dynamic>.from((_data['summary'] as Map?) ?? {});
    final byCat = (_data['by_category'] as List? ?? []).whereType<Map>().toList();
    final byStaff = (_data['by_staff'] as List? ?? []).whereType<Map>().toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _statCard(context, 'Total Enquiries', '${sum['total_enquiries'] ?? 0}', Colors.indigo),
            _statCard(context, 'SLA Compliance', '${sum['sla_compliance_pct'] ?? 100}%', Colors.green),
            _statCard(context, 'Avg First Response', '${sum['avg_first_response_minutes'] ?? 0} mins', Colors.blue),
            _statCard(context, 'Avg Resolution', '${sum['avg_resolution_minutes'] ?? 0} mins', Colors.purple),
            _statCard(context, 'Overdue Open', '${sum['overdue_count'] ?? 0}', Colors.redAccent),
            _statCard(context, 'Reopened Count', '${sum['reopened_total'] ?? 0}', Colors.orange),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: buildContactPanel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Enquiries by Category', style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    ...byCat.map((c) => Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(c['category_code']?.toString() ?? ''),
                              Chip(label: Text('${c['count']}', style: const TextStyle(fontWeight: FontWeight.bold))),
                            ],
                          ),
                        )),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: buildContactPanel(
                context,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Staff Handling Performance', style: GoogleFonts.outfit(fontSize: 15, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 12),
                    ...byStaff.map((s) => ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          title: Text(s['staff_name']?.toString() ?? 'Unassigned', style: const TextStyle(fontWeight: FontWeight.w600)),
                          subtitle: Text('Resolved: ${s['resolved_count']} / ${s['assigned_count']} • Avg Resp: ${s['avg_response_minutes']} mins'),
                        )),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _statCard(BuildContext context, String label, String value, Color color) {
    return SizedBox(
      width: 210,
      child: buildContactPanel(
        context,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: GoogleFonts.dmSans(fontSize: 12, color: Colors.grey)),
            const SizedBox(height: 6),
            Text(value, style: GoogleFonts.outfit(fontSize: 22, fontWeight: FontWeight.bold, color: color)),
          ],
        ),
      ),
    );
  }
}

// =========================================================================
// 8. AUDIT LOG SUBTAB
// =========================================================================
class ContactAuditLogSubtab extends StatefulWidget {
  const ContactAuditLogSubtab({super.key});

  @override
  State<ContactAuditLogSubtab> createState() => _ContactAuditLogSubtabState();
}

class _ContactAuditLogSubtabState extends State<ContactAuditLogSubtab> {
  List<Map<String, dynamic>> _logs = [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => _loading = true);
    try {
      final res = await ContactApiService.instance.fetchAuditLogs();
      if (!mounted) return;
      setState(() {
        _logs = (res['data'] as List? ?? []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
        _loading = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return buildContactPanel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Contact Management Audit Trail', style: GoogleFonts.outfit(fontSize: 17, fontWeight: FontWeight.bold)),
              IconButton(onPressed: _load, icon: const Icon(Icons.refresh)),
            ],
          ),
          const SizedBox(height: 10),
          if (_loading)
            const Center(child: Padding(padding: EdgeInsets.all(24), child: CircularProgressIndicator()))
          else if (_logs.isEmpty)
            const Padding(padding: EdgeInsets.all(24), child: Center(child: Text('No contact audit events recorded yet.')))
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ResizableDataTable(
                columns: const [
                  DataColumn(label: Text('Timestamp')),
                  DataColumn(label: Text('Actor')),
                  DataColumn(label: Text('Event')),
                  DataColumn(label: Text('Method / Endpoint')),
                  DataColumn(label: Text('Status')),
                ],
                rows: _logs
                    .map((l) => DataRow(cells: [
                          DataCell(Text((l['created_at']?.toString() ?? '').split('.').first.replaceAll('T', ' '))),
                          DataCell(Text(l['actor_name']?.toString() ?? l['actor_email']?.toString() ?? 'System')),
                          DataCell(Text(l['event_type']?.toString() ?? '')),
                          DataCell(Text('${l['method'] ?? ''} ${l['endpoint'] ?? l['table_name'] ?? ''}')),
                          DataCell(Text(l['status']?.toString() ?? '')),
                        ]))
                    .toList(),
              ),
            ),
        ],
      ),
    );
  }
}
