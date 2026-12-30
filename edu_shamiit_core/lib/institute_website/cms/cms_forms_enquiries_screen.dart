import 'dart:convert';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../institute_website_models.dart';
import '../institute_website_provider.dart';
import '../institute_website_shell.dart';
import 'cms_repository.dart';
import 'cms_shared_widgets.dart';

/// CMS Screens 9 & 10 — Forms & Enquiries Management + 3-Panel Visual Form Builder
/// (`/admin/website/forms`, `/admin/website/forms/:id/builder`).
class WebsiteCmsFormsScreen extends ConsumerStatefulWidget {
  final String? initialFormId;
  final String? initialEnquiryId;

  const WebsiteCmsFormsScreen({super.key, this.initialFormId, this.initialEnquiryId});

  @override
  ConsumerState<WebsiteCmsFormsScreen> createState() => _WebsiteCmsFormsScreenState();
}

class _WebsiteCmsFormsScreenState extends ConsumerState<WebsiteCmsFormsScreen> {
  int _activeTab = 0;
  int _inspectorSubTab = 0;
  bool _loading = true;
  String? _error;

  List<Map<String, dynamic>> _forms = [];
  List<Map<String, dynamic>> _enquiries = [];
  Map<String, dynamic> _enqStats = {};
  List<Map<String, dynamic>> _campuses = [];

  final String _formTypeFilter = 'all';
  String _enqStatusFilter = 'all';
  String _enqCampusFilter = 'all';
  String _enqSearch = '';
  int _enqPage = 1;
  final int _enqPageSize = 10;

  // Visual Form Builder state
  String? _builderFormId;
  List<Map<String, dynamic>> _builderFields = [];
  int _selectedFieldIdx = 0;
  String _builderPreviewMode = 'desktop';
  bool _savingForm = false;
  String _fieldSearch = '';

  final _formTitleCtrl = TextEditingController();
  final _formSlugCtrl = TextEditingController();
  final _formDescCtrl = TextEditingController();
  final _formSubmitLabelCtrl = TextEditingController(text: 'Submit Enquiry');
  final _formSuccessMsgCtrl = TextEditingController(text: 'Thank you! Your submission has been received.');
  final _formRedirectCtrl = TextEditingController();
  final _formEmailCtrl = TextEditingController();
  String _builderFormType = 'general';
  bool _builderMultiStep = false;
  bool _builderCaptcha = false;
  bool _builderConsent = true;

  // Active Field inspector controllers
  final _fldLabelCtrl = TextEditingController();
  final _fldKeyCtrl = TextEditingController();
  final _fldPlaceholderCtrl = TextEditingController();
  final _fldHelpCtrl = TextEditingController();
  final _fldDefaultCtrl = TextEditingController();
  final _fldOptionsCtrl = TextEditingController();
  final _fldErrMsgCtrl = TextEditingController();
  final _fldCondRuleCtrl = TextEditingController();

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialFormId != null ? 2 : 0;
    _loadAll();
  }

  @override
  void dispose() {
    _formTitleCtrl.dispose();
    _formSlugCtrl.dispose();
    _formDescCtrl.dispose();
    _formSubmitLabelCtrl.dispose();
    _formSuccessMsgCtrl.dispose();
    _formRedirectCtrl.dispose();
    _formEmailCtrl.dispose();
    _fldLabelCtrl.dispose();
    _fldKeyCtrl.dispose();
    _fldPlaceholderCtrl.dispose();
    _fldHelpCtrl.dispose();
    _fldDefaultCtrl.dispose();
    _fldOptionsCtrl.dispose();
    _fldErrMsgCtrl.dispose();
    _fldCondRuleCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final repo = ref.read(websiteCmsRepositoryProvider);
      await repo.ensureLookupsLoaded();
      final res = await Future.wait([
        repo.listForms(formType: _formTypeFilter),
        repo.listEnquiries(status: _enqStatusFilter, campusId: _enqCampusFilter, search: _enqSearch),
        repo.fetchCampuses(),
      ]);
      _forms = res[0] as List<Map<String, dynamic>>;
      final enqMap = res[1] as Map<String, dynamic>;
      _enqStats = (enqMap['stats'] as Map?)?.cast<String, dynamic>() ?? {};
      _enquiries = (enqMap['items'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
      _campuses = res[2] as List<Map<String, dynamic>>;

      final targetFormId = widget.initialFormId ?? (_forms.isNotEmpty ? _forms.first['id'].toString() : null);
      if (targetFormId != null) {
        await _loadFormBuilder(targetFormId);
      } else {
        _initBlankForm();
      }
    } catch (e) {
      if (mounted) _error = e.toString();
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _initBlankForm() {
    _builderFormId = null;
    _formTitleCtrl.text = 'General Enquiry Form';
    _formSlugCtrl.text = 'general-enquiry';
    _formDescCtrl.text = 'Submit your enquiry and our team will reach out promptly.';
    _formSubmitLabelCtrl.text = 'Submit Enquiry';
    _formSuccessMsgCtrl.text = 'Thank you! We have received your enquiry.';
    _builderFormType = 'general';
    _builderFields = [
      {'field_key': 'full_name', 'label': 'Full Name', 'field_type': 'text', 'placeholder': 'Enter your full name', 'is_required': true, 'width_cols': 6, 'step_number': 1},
      {'field_key': 'email', 'label': 'Email Address', 'field_type': 'email', 'placeholder': 'name@example.com', 'is_required': true, 'width_cols': 6, 'step_number': 1},
      {'field_key': 'phone', 'label': 'Mobile Number', 'field_type': 'phone', 'placeholder': 'Enter 10-digit mobile number', 'is_required': true, 'width_cols': 6, 'step_number': 1},
      {'field_key': 'message', 'label': 'Message', 'field_type': 'textarea', 'placeholder': 'How can we help you?', 'is_required': false, 'width_cols': 12, 'step_number': 1},
    ];
    _selectedFieldIdx = 0;
    _syncFieldControllers();
  }

  Future<void> _loadFormBuilder(String formId) async {
    final detail = await ref.read(websiteCmsRepositoryProvider).getFormDetail(formId);
    final f = (detail['form'] as Map?)?.cast<String, dynamic>() ?? {};
    final flds = (detail['fields'] as List? ?? const []).whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList();
    if (!mounted) return;
    setState(() {
      _builderFormId = formId;
      _builderFields = flds;
      _formTitleCtrl.text = (f['title'] ?? '').toString();
      _formSlugCtrl.text = (f['slug'] ?? '').toString();
      _formDescCtrl.text = (f['description'] ?? '').toString();
      _formSubmitLabelCtrl.text = (f['submit_label'] ?? 'Submit').toString();
      _formSuccessMsgCtrl.text = (f['success_message'] ?? '').toString();
      _formRedirectCtrl.text = (f['redirect_url'] ?? '').toString();
      _formEmailCtrl.text = (f['notification_email'] ?? '').toString();
      _builderFormType = (f['form_type'] ?? 'general').toString();
      _builderMultiStep = f['is_multi_step'] == true;
      _builderCaptcha = f['captcha_enabled'] == true;
      _builderConsent = f['consent_required'] != false;
      _selectedFieldIdx = 0;
    });
    _syncFieldControllers();
  }

  void _syncFieldControllers() {
    if (_builderFields.isEmpty || _selectedFieldIdx >= _builderFields.length) return;
    final cur = _builderFields[_selectedFieldIdx];
    _fldLabelCtrl.text = (cur['label'] ?? '').toString();
    _fldKeyCtrl.text = (cur['field_key'] ?? '').toString();
    _fldPlaceholderCtrl.text = (cur['placeholder'] ?? '').toString();
    _fldHelpCtrl.text = (cur['help_text'] ?? '').toString();
    _fldDefaultCtrl.text = (cur['default_value'] ?? '').toString();
    _fldErrMsgCtrl.text = (cur['error_message'] ?? '').toString();
    final opts = (cur['options'] as List? ?? const []).map((e) => e.toString()).join(', ');
    _fldOptionsCtrl.text = opts;
    final cond = (cur['conditional_logic'] as Map?)?.cast<String, dynamic>() ?? {};
    _fldCondRuleCtrl.text = (cond['rule'] ?? '').toString();
  }

  void _mutateField(String key, dynamic val) {
    if (_builderFields.isEmpty || _selectedFieldIdx >= _builderFields.length) return;
    setState(() => _builderFields[_selectedFieldIdx][key] = val);
  }

  void _addField(String fieldType, String defaultLabel) {
    setState(() {
      _builderFields.add({
        'field_key': '${fieldType}_${_builderFields.length + 1}',
        'label': defaultLabel,
        'field_type': fieldType,
        'placeholder': 'Enter $defaultLabel',
        'options': (fieldType == 'select' || fieldType == 'radio' || fieldType == 'checkbox') ? ['Option 1', 'Option 2'] : [],
        'is_required': false,
        'width_cols': fieldType == 'textarea' ? 12 : 6,
        'step_number': 1,
        'conditional_logic': {},
      });
      _selectedFieldIdx = _builderFields.length - 1;
    });
    _syncFieldControllers();
  }

  Future<void> _saveForm({bool publish = true}) async {
    if (_formTitleCtrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Form Title is required.')));
      return;
    }
    setState(() => _savingForm = true);
    try {
      final res = await ref.read(websiteCmsRepositoryProvider).upsertForm({
        if (_builderFormId != null) 'id': _builderFormId,
        'title': _formTitleCtrl.text.trim(),
        'slug': _formSlugCtrl.text.trim(),
        'description': _formDescCtrl.text.trim(),
        'form_type': _builderFormType,
        'submit_label': _formSubmitLabelCtrl.text.trim(),
        'success_message': _formSuccessMsgCtrl.text.trim(),
        'redirect_url': _formRedirectCtrl.text.trim(),
        'notification_email': _formEmailCtrl.text.trim(),
        'is_active': publish,
        'workflow_status': publish ? 'published' : 'draft',
        'is_multi_step': _builderMultiStep,
        'captcha_enabled': _builderCaptcha,
        'consent_required': _builderConsent,
        'fields': _builderFields,
      });
      final savedId = res['form']?['id']?.toString();
      await _loadAll();
      if (savedId != null) await _loadFormBuilder(savedId);
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Form saved & published cleanly.')));
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('Error saving form: $e')));
    } finally {
      if (mounted) setState(() => _savingForm = false);
    }
  }

  Future<void> _openEnquiryDetail(Map<String, dynamic> enq) async {
    final ct = CmsTheme.of(context);
    final repo = ref.read(websiteCmsRepositoryProvider);
    final id = enq['id'].toString();
    Map<String, dynamic> detail = {};
    try {
      detail = await repo.getEnquiryDetail(id);
    } catch (_) {}
    if (!mounted) return;

    final replyCtrl = TextEditingController();
    String nextStatus = (enq['status'] ?? 'open').toString();
    String nextDept = (enq['assigned_team'] ?? 'Admission Team').toString();

    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlg) => AlertDialog(
          backgroundColor: ct.card,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          title: Text('Enquiry ${enq['reference_number']}', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
          content: SizedBox(
            width: 540,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('${enq['full_name']} • ${enq['email']} • ${enq['phone'] ?? ''}', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: ct.heading)),
                  if ((enq['created_at'] ?? '').toString().trim().isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(
                      'Received: ${DateFormatter.formatDateTime(enq['created_at'])} (${DateFormatter.utcOffsetLabel})',
                      style: TextStyle(fontSize: 11.5, color: ct.textMuted),
                    ),
                  ],
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(color: ct.surfaceAlt, borderRadius: BorderRadius.circular(10), border: Border.all(color: ct.border)),
                    child: Text((enq['message'] ?? enq['subject'] ?? '').toString(), style: TextStyle(fontSize: 13, height: 1.45, color: ct.textDark)),
                  ),
                  if (detail['messages'] is List && (detail['messages'] as List).isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Text('Communication History', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
                    for (final m in (detail['messages'] as List).whereType<Map>())
                      ListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: Text((m['body'] ?? m['message'] ?? '').toString(), style: TextStyle(fontSize: 12.5, color: ct.textDark)),
                        subtitle: Text('${m['sender_name'] ?? 'Staff'} • ${m['created_at'] ?? ''}', style: TextStyle(fontSize: 11, color: ct.textMuted)),
                      ),
                  ],
                  Divider(height: 20, color: ct.border),
                  Row(
                    children: [
                      Expanded(
                        child: CMSLookupDropdown(
                          lookupKey: 'CMS_ENQUIRY_STATUS',
                          value: nextStatus,
                          label: 'Status',
                          onChanged: (v) => setDlg(() => nextStatus = v ?? nextStatus),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: CMSLookupDropdown(
                          lookupKey: 'CMS_ENQUIRY_DEPARTMENT',
                          value: nextDept,
                          label: 'Assign Department',
                          onChanged: (v) => setDlg(() => nextDept = v ?? nextDept),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  CMSFormField(label: 'Reply / Internal Note', controller: replyCtrl, maxLines: 3, hint: 'Type response to parent or visitor...'),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
            OutlinedButton(
              onPressed: () async {
                await repo.updateEnquiryStatusOrAssign(id, {'status': nextStatus, 'assigned_team': nextDept});
                if (ctx.mounted) Navigator.pop(ctx);
                _loadAll();
              },
              child: const Text('Save Assignment'),
            ),
            ElevatedButton(
              onPressed: () async {
                if (replyCtrl.text.trim().isNotEmpty) {
                  await repo.replyOrNoteEnquiry(id, {'message': replyCtrl.text.trim(), 'status': nextStatus, 'is_internal': false});
                } else {
                  await repo.updateEnquiryStatusOrAssign(id, {'status': nextStatus, 'assigned_team': nextDept});
                }
                if (ctx.mounted) Navigator.pop(ctx);
                _loadAll();
              },
              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              child: const Text('Send Reply'),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const CMSLoadingState();
    if (_error != null) return CMSErrorState(message: _error!, onRetry: _loadAll);

    final ct = CmsTheme.of(context);
    return Container(
      color: ct.bg,
      child: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          CMSPageHeader(
            icon: Icons.dynamic_form_outlined,
            title: 'Website CMS – Forms & Enquiries',
            subtitle: 'Build custom public forms with conditional logic and respond to campus enquiries.',
            breadcrumbs: const [('Website CMS', '/admin/website'), ('Forms & Enquiries', null)],
            actions: [
              OutlinedButton.icon(onPressed: () => context.go('/contact'), icon: const Icon(Icons.visibility_outlined, size: 16), label: const Text('Preview Public Contact')),
              ElevatedButton.icon(
                onPressed: () {
                  _initBlankForm();
                  setState(() => _activeTab = 2);
                },
                icon: const Icon(Icons.add_rounded, size: 17),
                label: const Text('Create Form'),
                style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
              ),
            ],
          ),
          const SizedBox(height: 14),
          CMSPillTabBar(
            selectedIndex: _activeTab,
            onSelected: (i) => setState(() => _activeTab = i),
            tabs: [
              ('Form Management', Icons.assignment_outlined, '${_forms.length}'),
              ('Enquiries & Submissions', Icons.inbox_outlined, '${_enquiries.length}'),
              ('Form Builder', Icons.edit_note_rounded, null),
              ('Form Settings', Icons.tune_rounded, null),
            ],
          ),
          const SizedBox(height: 14),

          if (_activeTab == 0)
            _buildFormsManagementTab(ct)
          else if (_activeTab == 1)
            _buildEnquiriesTab(ct)
          else if (_activeTab == 2)
            _build3PanelFormBuilder(ct)
          else
            _buildFormSettingsTab(ct),
        ],
      ),
    );
  }

  Widget _buildFormsManagementTab(CmsTheme ct) {
    final maxSubs = _forms.fold<int>(1, (mx, f) => ((f['submissions_count'] as num?)?.toInt() ?? 0) > mx ? ((f['submissions_count'] as num?)?.toInt() ?? 0) : mx);

    return LayoutBuilder(
      builder: (_, c) {
        final wide = c.maxWidth >= 1040;
        final leftMain = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CMSDataTable(
              columns: const ['Form Name', 'Type', 'Fields', 'Submissions', 'Status', 'Actions'],
              totalCount: _forms.length,
              page: 1,
              pageSize: _forms.length.clamp(1, 50),
              onPageChanged: (_) {},
              rows: _forms.map((f) => [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text((f['title'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13, color: ct.heading)),
                        Text('/forms/${f['slug']}', style: TextStyle(fontSize: 11, color: ct.textMuted)),
                      ],
                    ),
                    CMSStatusBadge(status: (f['form_type'] ?? 'general').toString()),
                    Text('${f['field_count'] ?? 0}', style: TextStyle(color: ct.textDark)),
                    Text('${f['submissions_count'] ?? 0}', style: TextStyle(fontWeight: FontWeight.w800, color: ct.heading)),
                    CMSStatusBadge(status: (f['workflow_status'] ?? 'published').toString()),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        IconButton(
                          icon: Icon(Icons.edit_note_rounded, size: 20, color: ct.primary),
                          tooltip: 'Open Form Builder',
                          onPressed: () {
                            _loadFormBuilder(f['id'].toString());
                            setState(() => _activeTab = 2);
                          },
                        ),
                        IconButton(
                          icon: const Icon(Icons.delete_outline, size: 18, color: CmsColors.rose),
                          onPressed: () async {
                            final ok = await showCMSConfirmationDialog(context, title: 'Delete Form?', message: 'Delete "${f['title']}"?');
                            if (!ok) return;
                            await ref.read(websiteCmsRepositoryProvider).deleteForm(f['id'].toString());
                            _loadAll();
                          },
                        ),
                      ],
                    ),
                  ]).toList(),
            ),
            const SizedBox(height: 16),
            CMSSectionCard(
              title: 'Recent Enquiries & Submissions',
              icon: Icons.support_agent_rounded,
              trailing: TextButton(onPressed: () => setState(() => _activeTab = 1), child: const Text('View All →')),
              child: _enquiries.isEmpty
                  ? const CMSEmptyState(icon: Icons.inbox_outlined, title: 'No enquiries submitted yet', message: 'Submissions from Contact & Admission enquiry forms will appear here automatically.')
                  : Column(
                      children: _enquiries.take(5).map((e) => ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            leading: CircleAvatar(
                              radius: 16,
                              backgroundColor: ct.primary.withValues(alpha: 0.16),
                              child: Text((e['full_name'] ?? 'E').toString().substring(0, 1).toUpperCase(), style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.primary)),
                            ),
                            title: Text('${e['full_name']} • ${e['subject'] ?? 'Enquiry'}', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading)),
                            subtitle: Text(
                              '${e['reference_number']} • ${e['email'] ?? ''}${(e['created_at'] ?? '').toString().trim().isNotEmpty ? ' • ${DateFormatter.formatDateTime(e['created_at'])}' : ''}',
                              style: TextStyle(fontSize: 11, color: ct.textMuted),
                            ),
                            trailing: CMSStatusBadge(status: (e['status'] ?? 'new').toString()),
                            onTap: () => _openEnquiryDetail(e),
                          )).toList(),
                    ),
            ),
          ],
        );

        final rightAnalytics = Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            CMSSectionCard(
              title: 'Form Analytics',
              icon: Icons.analytics_outlined,
              child: GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 10,
                crossAxisSpacing: 10,
                childAspectRatio: 1.55,
                children: [
                  CMSStatCard(label: 'Total Forms', value: '${_forms.length}', icon: Icons.dynamic_form_outlined, accent: ct.primary),
                  CMSStatCard(label: 'Submissions', value: '${_enqStats['total_submissions'] ?? 0}', icon: Icons.inbox_rounded, accent: CmsColors.emerald, tint: const Color(0xFFECFDF5)),
                  CMSStatCard(label: 'New Enquiries', value: '${_enqStats['new_count'] ?? 0}', icon: Icons.fiber_new_rounded, accent: CmsColors.amber, tint: const Color(0xFFFFFBEB)),
                  CMSStatCard(label: 'Resolved', value: '${_enqStats['resolved_count'] ?? 0}', icon: Icons.check_circle_outline, accent: CmsColors.purple, tint: const Color(0xFFF5F3FF)),
                ],
              ),
            ),
            const SizedBox(height: 14),
            CMSSectionCard(
              title: 'Quick Actions',
              icon: Icons.bolt_rounded,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ElevatedButton.icon(
                    onPressed: () {
                      _initBlankForm();
                      setState(() => _activeTab = 2);
                    },
                    icon: const Icon(Icons.add_rounded, size: 16),
                    label: const Text('Create New Form'),
                    style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _activeTab = 2),
                    icon: const Icon(Icons.edit_note_rounded, size: 16),
                    label: const Text('Open Form Builder'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _activeTab = 1),
                    icon: const Icon(Icons.inbox_outlined, size: 16),
                    label: const Text('Manage Enquiries'),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            CMSSectionCard(
              title: 'Popular Forms',
              icon: Icons.emoji_events_outlined,
              child: _forms.isEmpty
                  ? Text('No forms yet.', style: TextStyle(color: ct.textMuted))
                  : Column(
                      children: _forms.take(5).map((f) {
                        final subs = (f['submissions_count'] as num?)?.toInt() ?? 0;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 10),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Expanded(child: Text((f['title'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: ct.textDark))),
                                  Text('$subs', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: ct.primary)),
                                ],
                              ),
                              const SizedBox(height: 4),
                              LinearProgressIndicator(value: (subs / maxSubs).clamp(0.05, 1.0), minHeight: 6, borderRadius: BorderRadius.circular(4), color: ct.primary, backgroundColor: ct.surfaceAlt),
                            ],
                          ),
                        );
                      }).toList(),
                    ),
            ),
          ],
        );

        if (wide) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 7, child: leftMain),
              const SizedBox(width: 16),
              SizedBox(width: 340, child: rightAnalytics),
            ],
          );
        }
        return Column(children: [leftMain, const SizedBox(height: 16), rightAnalytics]);
      },
    );
  }

  Widget _buildEnquiriesTab(CmsTheme ct) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        CMSSectionCard(
          child: CMSFilterBar(
            children: [
              CMSSearchField(
                width: 240,
                hint: 'Search reference, name, email...',
                onChanged: (q) {
                  _enqSearch = q;
                  _loadAll();
                },
              ),
              CMSLookupDropdown(
                lookupKey: 'CMS_ENQUIRY_STATUS',
                value: _enqStatusFilter,
                includeAllOption: true,
                allLabel: 'All Status',
                width: 165,
                onChanged: (v) {
                  _enqStatusFilter = v ?? 'all';
                  _loadAll();
                },
              ),
              CMSCampusDropdown(
                campuses: _campuses,
                value: _enqCampusFilter,
                width: 170,
                onChanged: (v) {
                  _enqCampusFilter = v ?? 'all';
                  _loadAll();
                },
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (_enquiries.isEmpty)
          const CMSEmptyState(icon: Icons.inbox_outlined, title: 'No matching enquiries', message: 'Public website form submissions will populate this inbox automatically.')
        else
          CMSDataTable(
            columns: const ['Ref #', 'Name', 'Subject', 'Department', 'Received At', 'Status', 'Action'],
            totalCount: _enquiries.length,
            page: _enqPage,
            pageSize: _enqPageSize,
            onPageChanged: (p) => setState(() => _enqPage = p),
            rows: _enquiries.skip((_enqPage - 1) * _enqPageSize).take(_enqPageSize).map((e) => [
                  Text((e['reference_number'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, color: ct.primary, fontSize: 12)),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text((e['full_name'] ?? '').toString(), style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5, color: ct.heading)),
                      Text((e['email'] ?? '').toString(), style: TextStyle(fontSize: 11, color: ct.textMuted)),
                    ],
                  ),
                  ConstrainedBox(constraints: const BoxConstraints(maxWidth: 220), child: Text((e['subject'] ?? '').toString(), maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, color: ct.textDark))),
                  Text((e['assigned_team'] ?? 'Unassigned').toString(), style: TextStyle(fontSize: 12, color: ct.textDark)),
                  Text(
                    DateFormatter.formatDateTime(e['created_at'], fallback: '--'),
                    style: TextStyle(fontSize: 11.5, color: ct.textMuted),
                  ),
                  CMSStatusBadge(status: (e['status'] ?? 'new').toString()),
                  ElevatedButton(
                    onPressed: () => _openEnquiryDetail(e),
                    style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white, visualDensity: VisualDensity.compact),
                    child: const Text('Reply / Manage', style: TextStyle(fontSize: 11.5)),
                  ),
                ]).toList(),
          ),
      ],
    );
  }

  Widget _build3PanelFormBuilder(CmsTheme ct) {
    final rawOpts = ref.read(websiteCmsRepositoryProvider).lookupOptions('CMS_FORM_FIELD_TYPE');
    final fieldOpts = _fieldSearch.trim().isEmpty
        ? rawOpts
        : rawOpts.where((o) => o.label.toLowerCase().contains(_fieldSearch.trim().toLowerCase())).toList();
    final w = MediaQuery.of(context).size.width;
    final wide = w >= 1080;
    final bundle = ref.watch(instituteWebsiteProvider).valueOrNull ??
        const InstituteWebsiteBundle(
          institute: InstituteInfo(id: '', name: 'Institute Portal', code: ''),
          theme: InstituteThemeConfig(),
        );

    final leftLibrary = CMSSectionCard(
      title: 'Field Library',
      icon: Icons.widgets_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CMSSearchField(
            hint: 'Search form fields...',
            onChanged: (q) => setState(() => _fieldSearch = q),
          ),
          const SizedBox(height: 10),
          for (final opt in fieldOpts)
            Container(
              margin: const EdgeInsets.only(bottom: 7),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: ct.surfaceAlt,
                borderRadius: BorderRadius.circular(9),
                border: Border.all(color: ct.border),
              ),
              child: Row(
                children: [
                  Icon(_fieldIcon(opt.code), size: 16, color: ct.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(opt.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.heading)),
                  ),
                  IconButton(
                    icon: Icon(Icons.add_circle_outline, size: 18, color: ct.primary),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => _addField(opt.code, opt.label),
                  ),
                ],
              ),
            ),
        ],
      ),
    );

    final centerCanvas = CMSSectionCard(
      title: '${_formTitleCtrl.text.isEmpty ? 'Form Canvas' : _formTitleCtrl.text} (${_builderFields.length} fields)',
      icon: Icons.edit_note_rounded,
      trailing: Wrap(
        spacing: 8,
        children: [
          OutlinedButton.icon(
            onPressed: _savingForm ? null : () => _saveForm(publish: false),
            icon: const Icon(Icons.save_outlined, size: 15),
            label: const Text('Save Draft', style: TextStyle(fontSize: 12)),
          ),
          ElevatedButton.icon(
            onPressed: _savingForm ? null : () => _saveForm(publish: true),
            icon: const Icon(Icons.rocket_launch_rounded, size: 15),
            label: Text(_savingForm ? 'Saving...' : 'Publish Form', style: const TextStyle(fontSize: 12)),
            style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
          ),
        ],
      ),
      child: SizedBox(
        height: 640,
        child: CMSResponsivePreview(
          mode: _builderPreviewMode,
          onModeChanged: (m) => setState(() => _builderPreviewMode = m),
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Branded Institute Form Banner matching EduSHAMIT Admission Form Builder.png
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Color(0xFF0B3A82), Color(0xFF1D63DC)]),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      WebsiteMediaImage(
                        url: bundle.displayLogoUrl,
                        fallbackAsset: 'brand_crest_logo.png',
                        width: 42,
                        height: 42,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              bundle.displayBrandName.isNotEmpty ? bundle.displayBrandName : 'Institute Portal',
                              style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w900),
                            ),
                            Text(
                              _formTitleCtrl.text.isEmpty ? 'Enquiry Form' : _formTitleCtrl.text,
                              style: const TextStyle(color: Colors.white70, fontSize: 12.5, fontWeight: FontWeight.w600),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                if (_formDescCtrl.text.isNotEmpty) ...[
                  Text(_formDescCtrl.text, style: const TextStyle(fontSize: 12.5, color: Color(0xFF475569))),
                  const SizedBox(height: 12),
                ],
                for (int idx = 0; idx < _builderFields.length; idx++)
                  () {
                    final f = _builderFields[idx];
                    final sel = idx == _selectedFieldIdx;
                    return InkWell(
                      onTap: () {
                        setState(() => _selectedFieldIdx = idx);
                        _syncFieldControllers();
                      },
                      borderRadius: BorderRadius.circular(10),
                      child: Container(
                        key: ValueKey('fld_${f['field_key']}_$idx'),
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: sel ? const Color(0xFFEEF4FF) : Colors.white,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: sel ? const Color(0xFF1D63DC) : const Color(0xFFDDE6F2), width: sel ? 1.8 : 1),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Icon(_fieldIcon((f['field_type'] ?? 'text').toString()), size: 15, color: const Color(0xFF1D63DC)),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    '${f['label']}${f['is_required'] == true ? ' *' : ''}  (${f['field_type']})',
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF0B3A82)),
                                  ),
                                ),
                                IconButton(
                                  icon: const Icon(Icons.arrow_upward_rounded, size: 15, color: Color(0xFF475569)),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: idx > 0
                                      ? () {
                                          setState(() {
                                            final it = _builderFields.removeAt(idx);
                                            _builderFields.insert(idx - 1, it);
                                            _selectedFieldIdx = idx - 1;
                                          });
                                          _syncFieldControllers();
                                        }
                                      : null,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.arrow_downward_rounded, size: 15, color: Color(0xFF475569)),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: idx < _builderFields.length - 1
                                      ? () {
                                          setState(() {
                                            final it = _builderFields.removeAt(idx);
                                            _builderFields.insert(idx + 1, it);
                                            _selectedFieldIdx = idx + 1;
                                          });
                                          _syncFieldControllers();
                                        }
                                      : null,
                                ),
                                IconButton(
                                  icon: const Icon(Icons.copy_rounded, size: 15, color: Color(0xFF475569)),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    final copy = jsonDecode(jsonEncode(f)) as Map<String, dynamic>;
                                    copy['field_key'] = '${f['field_key']}_copy';
                                    setState(() => _builderFields.insert(idx + 1, copy));
                                  },
                                ),
                                IconButton(
                                  icon: const Icon(Icons.delete_outline, size: 16, color: CmsColors.rose),
                                  visualDensity: VisualDensity.compact,
                                  onPressed: () {
                                    setState(() {
                                      _builderFields.removeAt(idx);
                                      if (_selectedFieldIdx >= _builderFields.length) _selectedFieldIdx = (_builderFields.length - 1).clamp(0, 999);
                                    });
                                    _syncFieldControllers();
                                  },
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
                              decoration: BoxDecoration(color: const Color(0xFFF8FAFD), borderRadius: BorderRadius.circular(8), border: Border.all(color: const Color(0xFFDDE6F2))),
                              child: Text((f['placeholder'] ?? 'Input preview').toString(), style: const TextStyle(fontSize: 12, color: Color(0xFF64748B))),
                            ),
                          ],
                        ),
                      ),
                    );
                  }(),
                const SizedBox(height: 8),
                Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 11),
                    decoration: BoxDecoration(color: const Color(0xFF1D63DC), borderRadius: BorderRadius.circular(10)),
                    child: Text(
                      _formSubmitLabelCtrl.text.isEmpty ? 'Submit Enquiry' : _formSubmitLabelCtrl.text,
                      style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );

    final curField = _builderFields.isNotEmpty && _selectedFieldIdx < _builderFields.length ? _builderFields[_selectedFieldIdx] : null;
    final cond = (curField?['conditional_logic'] as Map?)?.cast<String, dynamic>() ?? {};
    final rightSettings = CMSSectionCard(
      title: 'Field Settings',
      icon: Icons.settings_outlined,
      child: curField == null
          ? const CMSEmptyState(icon: Icons.touch_app, title: 'Select a field', message: 'Click a field on the form canvas to edit labels, options, validation & conditional logic.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: [
                    for (final pair in const [(0, 'Content'), (1, 'Validation'), (2, 'Display'), (3, 'Logic')])
                      InkWell(
                        onTap: () => setState(() => _inspectorSubTab = pair.$1),
                        borderRadius: BorderRadius.circular(8),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: _inspectorSubTab == pair.$1 ? ct.primary : ct.surfaceAlt,
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(color: _inspectorSubTab == pair.$1 ? ct.primary : ct.border),
                          ),
                          child: Text(pair.$2, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: _inspectorSubTab == pair.$1 ? Colors.white : ct.textDark)),
                        ),
                      ),
                  ],
                ),
                Divider(height: 20, color: ct.border),
                if (_inspectorSubTab == 0) ...[
                  CMSFormField(label: 'Field Label', controller: _fldLabelCtrl, required: true, onChanged: (v) => _mutateField('label', v)),
                  const SizedBox(height: 8),
                  CMSFormField(label: 'Internal Field Key', controller: _fldKeyCtrl, onChanged: (v) => _mutateField('field_key', v)),
                  const SizedBox(height: 8),
                  CMSLookupDropdown(
                    lookupKey: 'CMS_FORM_FIELD_TYPE',
                    value: (curField['field_type'] ?? 'text').toString(),
                    label: 'Field Type',
                    onChanged: (v) => _mutateField('field_type', v ?? 'text'),
                  ),
                  const SizedBox(height: 8),
                  CMSFormField(label: 'Placeholder Text', controller: _fldPlaceholderCtrl, onChanged: (v) => _mutateField('placeholder', v)),
                  const SizedBox(height: 8),
                  CMSFormField(label: 'Help Text', controller: _fldHelpCtrl, onChanged: (v) => _mutateField('help_text', v)),
                  if (const {'select', 'radio', 'checkbox', 'multi_select'}.contains(curField['field_type'])) ...[
                    const SizedBox(height: 8),
                    CMSFormField(
                      label: 'Options (comma-separated)',
                      controller: _fldOptionsCtrl,
                      maxLines: 2,
                      onChanged: (v) => _mutateField('options', v.split(',').map((e) => e.trim()).where((e) => e.isNotEmpty).toList()),
                    ),
                  ],
                ] else if (_inspectorSubTab == 1) ...[
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    value: curField['is_required'] == true,
                    title: Text('Mark as Required', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: ct.textDark)),
                    onChanged: (v) => _mutateField('is_required', v),
                  ),
                  CMSFormField(label: 'Default Value', controller: _fldDefaultCtrl, onChanged: (v) => _mutateField('default_value', v)),
                  const SizedBox(height: 8),
                  CMSFormField(label: 'Validation Error Message', controller: _fldErrMsgCtrl, onChanged: (v) => _mutateField('error_message', v)),
                ] else if (_inspectorSubTab == 2) ...[
                  AppSearchableDropdown<int>(
                    value: ((curField['width_cols'] as num?)?.toInt() ?? 6).clamp(3, 12),
                    items: const [3, 4, 6, 8, 12],
                    itemLabel: (n) => n == 12 ? 'Full Width (100%)' : (n == 6 ? 'Half Width (50%)' : '$n / 12 Columns'),
                    label: 'Column Width',
                    onChanged: (n) => _mutateField('width_cols', n ?? 6),
                  ),
                ] else ...[
                  Text('Conditional Visibility Logic', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: ct.heading)),
                  const SizedBox(height: 8),
                  CMSLookupDropdown(
                    lookupKey: 'CMS_FORM_CONDITION_OP',
                    value: (cond['operator'] ?? 'equals').toString(),
                    label: 'Condition Operator',
                    onChanged: (v) => _mutateField('conditional_logic', {...cond, 'operator': v ?? 'equals'}),
                  ),
                  const SizedBox(height: 8),
                  CMSFormField(
                    label: 'Show When Field Key = Value (e.g. grade:Class XI)',
                    controller: _fldCondRuleCtrl,
                    onChanged: (v) => _mutateField('conditional_logic', {...cond, 'rule': v}),
                  ),
                ],
              ],
            ),
    );

    if (wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(width: 245, child: leftLibrary),
          const SizedBox(width: 14),
          Expanded(child: centerCanvas),
          const SizedBox(width: 14),
          SizedBox(width: 315, child: rightSettings),
        ],
      );
    }
    return Column(children: [leftLibrary, const SizedBox(height: 14), centerCanvas, const SizedBox(height: 14), rightSettings]);
  }

  Widget _buildFormSettingsTab(CmsTheme ct) {
    return CMSSectionCard(
      title: 'Active Form Settings',
      icon: Icons.tune_rounded,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          CMSFormField(label: 'Form Title', controller: _formTitleCtrl, required: true),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: CMSFormField(label: 'Form Slug', controller: _formSlugCtrl, required: true)),
              const SizedBox(width: 10),
              Expanded(
                child: CMSLookupDropdown(
                  lookupKey: 'CMS_FORM_TYPE',
                  value: _builderFormType,
                  label: 'Form Type',
                  onChanged: (v) => setState(() => _builderFormType = v ?? 'general'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          CMSFormField(label: 'Form Description', controller: _formDescCtrl, maxLines: 2),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(child: CMSFormField(label: 'Submit Button Label', controller: _formSubmitLabelCtrl)),
              const SizedBox(width: 10),
              Expanded(child: CMSFormField(label: 'Notification Email', controller: _formEmailCtrl)),
            ],
          ),
          const SizedBox(height: 10),
          CMSFormField(label: 'Success Confirmation Message', controller: _formSuccessMsgCtrl),
          const SizedBox(height: 10),
          CMSFormField(label: 'Redirect URL (Optional)', controller: _formRedirectCtrl),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _builderMultiStep, title: Text('Enable Multi-Step Wizard Layout', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _builderMultiStep = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _builderCaptcha, title: Text('Enable Spam / CAPTCHA Protection', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _builderCaptcha = v)),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: _builderConsent, title: Text('Require Privacy Consent Checkbox', style: TextStyle(color: ct.textDark)), onChanged: (v) => setState(() => _builderConsent = v)),
          const SizedBox(height: 10),
          Align(
            alignment: Alignment.centerLeft,
            child: ElevatedButton.icon(
              onPressed: _savingForm ? null : () => _saveForm(publish: true),
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save Form Settings & Fields'),
              style: ElevatedButton.styleFrom(backgroundColor: ct.primary, foregroundColor: Colors.white),
            ),
          ),
        ],
      ),
    );
  }

  IconData _fieldIcon(String code) {
    switch (code) {
      case 'email':
        return Icons.mail_outline_rounded;
      case 'phone':
        return Icons.phone_outlined;
      case 'number':
        return Icons.numbers_rounded;
      case 'date':
      case 'time':
        return Icons.calendar_today_outlined;
      case 'select':
      case 'multi_select':
        return Icons.arrow_drop_down_circle_outlined;
      case 'radio':
        return Icons.radio_button_checked_outlined;
      case 'checkbox':
      case 'consent':
        return Icons.check_box_outlined;
      case 'file_upload':
        return Icons.upload_file_outlined;
      case 'textarea':
        return Icons.notes_rounded;
      default:
        return Icons.text_fields_rounded;
    }
  }
}
