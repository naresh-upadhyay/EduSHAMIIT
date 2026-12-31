import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class ContactQueriesScreen extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialQueryId;
  const ContactQueriesScreen({super.key, this.initialTab = 0, this.initialQueryId});

  @override
  ConsumerState<ContactQueriesScreen> createState() =>
      _ContactQueriesScreenState();
}

class _ContactQueriesScreenState extends ConsumerState<ContactQueriesScreen> {
  String? _handledInitialQueryId;
  static const List<String> _sectionLabels = [
    'Contact Inbox',
    'Departments & Subjects',
    'Contact Channels',
    'Office Locations',
    'Auto Replies',
    'Help Center & Preview',
    'Settings',
    'Reports & Analytics',
    'Audit Log',
  ];

  int _activeSection = 0;

  // Inbox state
  bool _loadingLookups = true;
  bool _loadingInbox = true;
  bool _loadingDetail = false;

  ContactKpis _kpis = const ContactKpis();
  List<ContactQueryItem> _rows = [];
  int _totalRows = 0;
  int _page = 1;
  int _pageSize = 10;
  String _statusTab =
      'ALL'; // ALL, NEW, ASSIGNED_TO_ME, IN_PROGRESS, WAITING, RESOLVED, SPAM, OVERDUE, UNASSIGNED
  String _sortBy = 'created_at';
  String _sortOrder = 'desc';

  final _searchCtrl = TextEditingController();
  String? _filterCategory;
  String? _filterDepartment;
  String? _filterPriority;
  String? _filterStatus;
  String? _filterAssignedTo;
  String? _filterCampusId;
  String? _filterSla;
  String? _filterChannel;

  // Column visibility
  bool _showColDept = false;
  bool _showColSla = true;
  bool _showColChannel = false;

  // Selection for bulk actions
  final Set<String> _selectedIds = {};

  // Selected detail pane
  ContactQueryItem? _selectedItem;
  List<ContactMessageEntry> _timeline = [];
  List<ContactAttachmentItem> _attachments = [];
  List<Map<String, dynamic>> _assignHistory = [];
  String _timelineFilter = 'ALL'; // ALL, REPLIES, INTERNAL

  // Lookup bundles (100% DB)
  List<ContactLookupOption> _statuses = [];
  List<ContactLookupOption> _priorities = [];
  List<ContactLookupOption> _categories = [];
  List<ContactLookupOption> _channels = [];
  List<ContactLookupOption> _assignModes = [];
  List<ContactLookupOption> _departments = [];
  List<ContactCampusOption> _campuses = [];
  List<ContactStaffOption> _staff = [];
  List<Map<String, dynamic>> _templates = [];
  List<Map<String, dynamic>> _savedViews = [];
  Map<String, dynamic> _publishedConfig = {};

  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  @override
  void initState() {
    super.initState();
    _activeSection = widget.initialTab.clamp(0, _sectionLabels.length - 1);
    _bootstrap();
    _tabSyncSub = listenTabSyncForPath('/admin/contact-queries', (tab) {
      if (!mounted) return;
      final idx = tab.clamp(0, _sectionLabels.length - 1);
      if (_activeSection != idx) {
        setState(() => _activeSection = idx);
      }
    });
  }

  @override
  void didUpdateWidget(covariant ContactQueriesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      setState(() => _activeSection =
          widget.initialTab.clamp(0, _sectionLabels.length - 1));
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _searchCtrl.dispose();
    super.dispose();
  }

  void _switchSection(int idx) {
    setState(() => _activeSection = idx);
    updateTabUrl('/admin/contact-queries', idx);
    dispatchTabChanged();
  }

  Future<void> _bootstrap() async {
    await Future.wait(
        [_loadLookups(), _loadTemplates(), _loadConfig(), _loadSavedViews()]);
    await _fetchInbox();
  }

  Future<void> _loadLookups() async {
    try {
      final res = await ContactApiService.instance.fetchAdminLookups();
      if (!mounted) return;
      List<ContactLookupOption> parseOpts(dynamic list) => (list as List? ?? [])
          .whereType<Map>()
          .map(
              (e) => ContactLookupOption.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      setState(() {
        _statuses = parseOpts(res['statuses']);
        _priorities = parseOpts(res['priorities']);
        _categories = parseOpts(res['categories']);
        _channels = parseOpts(res['channels']);
        _assignModes = parseOpts(res['assign_modes']);
        _departments = parseOpts(res['departments']);
        _campuses = (res['campuses'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                ContactCampusOption.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _staff = (res['staff'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                ContactStaffOption.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _loadingLookups = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingLookups = false);
    }
  }

  Future<void> _loadTemplates() async {
    try {
      final res = await ContactApiService.instance.fetchTemplates();
      if (!mounted) return;
      setState(() => _templates = (res['data'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList());
    } catch (_) {}
  }

  Future<void> _loadConfig() async {
    try {
      final res = await ContactApiService.instance.fetchConfig();
      if (!mounted) return;
      setState(() => _publishedConfig =
          Map<String, dynamic>.from((res['published_config'] as Map?) ?? {}));
    } catch (_) {}
  }

  Future<void> _loadSavedViews() async {
    try {
      final res = await ContactApiService.instance.fetchSavedViews();
      if (!mounted) return;
      setState(() => _savedViews = (res['data'] as List? ?? [])
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList());
    } catch (_) {}
  }

  Future<void> _fetchInbox() async {
    setState(() => _loadingInbox = true);
    try {
      final res = await ContactApiService.instance.fetchInbox(
        tab: _statusTab,
        status: _filterStatus,
        priority: _filterPriority,
        categoryCode: _filterCategory,
        departmentCode: _filterDepartment,
        campusId: _filterCampusId,
        slaStatus: _filterSla,
        sourceChannel: _filterChannel,
        assignedTo: _filterAssignedTo,
        search: _searchCtrl.text,
        sortBy: _sortBy,
        sortOrder: _sortOrder,
        page: _page,
        pageSize: _pageSize,
      );
      if (!mounted) return;
      final items = (res['data'] as List? ?? [])
          .whereType<Map>()
          .map((e) => ContactQueryItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      setState(() {
        _kpis = ContactKpis.fromJson(
            res['kpis'] is Map ? Map<String, dynamic>.from(res['kpis']) : null);
        _rows = items;
        _totalRows = (res['total'] as num?)?.toInt() ?? items.length;
        _selectedIds.removeWhere((id) => !items.any((x) => x.id == id));
        _loadingInbox = false;
      });
      final qid = widget.initialQueryId?.trim() ?? '';
      if (qid.isNotEmpty && _handledInitialQueryId != qid) {
        _handledInitialQueryId = qid;
        await _selectQuery(qid);
      } else if (items.isNotEmpty &&
          (_selectedItem == null ||
              !items.any((x) => x.id == _selectedItem!.id))) {
        await _selectQuery(items.first.id);
      } else if (items.isEmpty) {
        setState(() {
          _selectedItem = null;
          _timeline = [];
          _attachments = [];
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _loadingInbox = false);
        _snack('Failed to load inbox: $e', Colors.red);
      }
    }
  }

  Future<void> _selectQuery(String id) async {
    setState(() => _loadingDetail = true);
    try {
      final res = await ContactApiService.instance.fetchQueryDetail(id);
      if (!mounted) return;
      setState(() {
        _selectedItem = ContactQueryItem.fromJson(
            Map<String, dynamic>.from(res['enquiry'] as Map));
        _timeline = (res['timeline'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                ContactMessageEntry.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _attachments = (res['attachments'] as List? ?? [])
            .whereType<Map>()
            .map((e) =>
                ContactAttachmentItem.fromJson(Map<String, dynamic>.from(e)))
            .toList();
        _assignHistory = (res['assignment_history'] as List? ?? [])
            .whereType<Map>()
            .map((e) => Map<String, dynamic>.from(e))
            .toList();
        _loadingDetail = false;
      });
    } catch (e) {
      if (mounted) setState(() => _loadingDetail = false);
    }
  }

  void _snack(String msg, Color color) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(msg),
        backgroundColor: color,
        behavior: SnackBarBehavior.floating));
  }

  Future<void> _updateSelectedMeta(
      {String? status,
      String? priority,
      bool? isSpam,
      bool? isArchived}) async {
    if (_selectedItem == null) return;
    try {
      await ContactApiService.instance.updateStatusAndMeta(_selectedItem!.id, {
        'status': status ?? _selectedItem!.status,
        if (priority != null) 'priority': priority,
        if (isSpam != null) 'is_spam': isSpam,
        if (isArchived != null) 'is_archived': isArchived,
      });
      await _fetchInbox();
      await _selectQuery(_selectedItem!.id);
      _snack('Enquiry updated', Colors.green);
    } catch (e) {
      _snack('Update failed: $e', Colors.red);
    }
  }

  Future<void> _assignSelected(String? staffId) async {
    if (_selectedItem == null) return;
    try {
      await ContactApiService.instance.assignQuery(_selectedItem!.id, {
        'assigned_to': (staffId == null || staffId.isEmpty) ? null : staffId,
        'reason': 'Manual assignment from Contact Inbox',
      });
      await _fetchInbox();
      await _selectQuery(_selectedItem!.id);
      _snack('Assignment updated', Colors.indigo);
    } catch (e) {
      _snack('Assign failed: $e', Colors.red);
    }
  }

  void _openInternalNoteDialog() {
    if (_selectedItem == null) return;
    final ctrl =
        TextEditingController(text: _selectedItem!.internalNotesSummary ?? '');
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Text('Add / Edit Internal Note (Private)'),
        content: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: TextField(
                controller: ctrl,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText:
                      'Only visible to internal staff; never sent to visitor or shown on public tracking.',
                  border: OutlineInputBorder(),
                ),
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (ctrl.text.trim().isEmpty) return;
              await ContactApiService.instance
                  .postReplyOrNote(_selectedItem!.id, {
                'entry_type': 'INTERNAL_NOTE',
                'body_text': ctrl.text.trim(),
              });
              if (ctx.mounted) Navigator.pop(ctx);
              await _fetchInbox();
              await _selectQuery(_selectedItem!.id);
              _snack('Internal note saved', Colors.green);
            },
            child: const Text('Save Private Note'),
          ),
        ],
      ),
    );
  }

  void _openLogOfflineEnquiryDialog() {
    final nameCtrl = TextEditingController();
    final emailCtrl = TextEditingController();
    final mobileCtrl = TextEditingController();
    final subjCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String cat = _categories.isNotEmpty ? _categories.first.code : 'GENERAL';
    String channel = 'Phone';

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Log Offline / Direct Enquiry'),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 460),
            child: SizedBox(
              width: double.maxFinite,
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    TextField(
                        controller: nameCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Sender Full Name *',
                            border: OutlineInputBorder())),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final emailField = TextField(
                            controller: emailCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Email *',
                                border: OutlineInputBorder()));
                        final mobileField = TextField(
                            controller: mobileCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Mobile',
                                border: OutlineInputBorder()));
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              emailField,
                              const SizedBox(height: 8),
                              mobileField,
                            ],
                          );
                        }
                        return Row(children: [
                          Expanded(child: emailField),
                          const SizedBox(width: 8),
                          Expanded(child: mobileField),
                        ]);
                      },
                    ),
                    const SizedBox(height: 8),
                    LayoutBuilder(
                      builder: (context, constraints) {
                        final catField = AppSearchableDropdown<String>.fromMenuItems(
                          value: cat,
                          label: 'Category',
                          items: _categories
                              .map((c) => DropdownMenuItem(
                                  value: c.code, child: Text(c.name)))
                              .toList(),
                          onChanged: (v) => setS(() => cat = v ?? cat),
                        );
                        final chField = AppSearchableDropdown<String>.fromMenuItems(
                          value: channel,
                          label: 'Source Channel',
                          items: (_channels.isNotEmpty
                                  ? _channels.map((c) => c.name).toList()
                                  : ['Phone', 'Email', 'WhatsApp', 'Live Chat'])
                              .map((ch) =>
                                  DropdownMenuItem(value: ch, child: Text(ch)))
                              .toList(),
                          onChanged: (v) => setS(() => channel = v ?? channel),
                        );
                        if (constraints.maxWidth < 360) {
                          return Column(
                            children: [
                              catField,
                              const SizedBox(height: 8),
                              chField,
                            ],
                          );
                        }
                        return Row(children: [
                          Expanded(child: catField),
                          const SizedBox(width: 8),
                          Expanded(child: chField),
                        ]);
                      },
                    ),
                  const SizedBox(height: 8),
                  TextField(
                      controller: subjCtrl,
                      decoration: const InputDecoration(
                          labelText: 'Subject *',
                          border: OutlineInputBorder())),
                  const SizedBox(height: 8),
                  TextField(
                      controller: msgCtrl,
                      maxLines: 3,
                      decoration: const InputDecoration(
                          labelText: 'Enquiry Details *',
                          border: OutlineInputBorder())),
                  ],
                ),
              ),
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (nameCtrl.text.trim().isEmpty ||
                    emailCtrl.text.trim().isEmpty ||
                    subjCtrl.text.trim().isEmpty ||
                    msgCtrl.text.trim().isEmpty) return;
                await ContactApiService.instance.submitPublicEnquiry({
                  'full_name': nameCtrl.text.trim(),
                  'email': emailCtrl.text.trim(),
                  'mobile_number': mobileCtrl.text.trim(),
                  'category_code': cat,
                  'subject': subjCtrl.text.trim(),
                  'message': msgCtrl.text.trim(),
                  'source_channel': channel,
                  'allow_duplicate': true,
                });
                if (ctx.mounted) Navigator.pop(ctx);
                await _fetchInbox();
                _snack('Enquiry logged into Contact Inbox', Colors.green);
              },
              child: const Text('Create Enquiry'),
            ),
          ],
        ),
      ),
    );
  }

  void _openSaveViewDialog() {
    final ctrl = TextEditingController();
    bool shared = false;
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setS) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Save Current Filter View'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                    controller: ctrl,
                    decoration: const InputDecoration(
                        labelText: 'View Name *', border: OutlineInputBorder())),
                CheckboxListTile(
                    title: const Text('Share with team'),
                    value: shared,
                    onChanged: (v) => setS(() => shared = v ?? false)),
              ],
            ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (ctrl.text.trim().isEmpty) return;
                await ContactApiService.instance.createSavedView({
                  'view_name': ctrl.text.trim(),
                  'is_shared': shared,
                  'filters_json': {
                    'tab': _statusTab,
                    'category_code': _filterCategory,
                    'department_code': _filterDepartment,
                    'priority': _filterPriority,
                    'status': _filterStatus,
                    'sla_status': _filterSla,
                  },
                });
                if (ctx.mounted) Navigator.pop(ctx);
                _loadSavedViews();
              },
              child: const Text('Save View'),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runBulk(String action, Map<String, dynamic> extra) async {
    if (_selectedIds.isEmpty) return;
    try {
      await ContactApiService.instance.bulkAction({
        'query_ids': _selectedIds.toList(),
        'action': action,
        ...extra,
      });
      _selectedIds.clear();
      await _fetchInbox();
      _snack('Bulk update applied', Colors.green);
    } catch (e) {
      _snack('Bulk action failed: $e', Colors.red);
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final bg = isDark ? const Color(0xFF0B0E1A) : const Color(0xFFF4F6FA);

    return Scaffold(
      backgroundColor: bg,
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildTopHeader(isDark),
              const SizedBox(height: 14),
              _buildSectionTabsBar(isDark),
              const SizedBox(height: 16),
              _buildActiveSection(),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopHeader(bool isDark) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.primary,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Icon(Icons.mark_email_unread_outlined,
                  color: Colors.white, size: 22),
            ),
            const SizedBox(width: 12),
            Flexible(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Contact Management',
                      style: GoogleFonts.outfit(
                          fontSize: 22, fontWeight: FontWeight.bold)),
                  Text(
                      'Manage public enquiries, SLA compliance, templates, channels, and live Contact Us settings.',
                      style:
                          GoogleFonts.dmSans(fontSize: 12.5, color: Colors.grey)),
                ],
              ),
            ),
          ],
        ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          children: [
            if (ref.watch(permissionProvider).canCreate('contact_management.screen.main'))
              OutlinedButton.icon(
                onPressed: _openLogOfflineEnquiryDialog,
                icon: const Icon(Icons.add_call, size: 16),
                label: const Text('Log Enquiry'),
              ),
            PopupMenuButton<String>(
              onSelected: (fmt) => ContactApiService.instance
                  .exportQueries(
                      format: fmt, tab: _statusTab, search: _searchCtrl.text)
                  .catchError((e) => _snack('Export failed: $e', Colors.red)),
              itemBuilder: (_) => const [
                PopupMenuItem(value: 'csv', child: Text('Export CSV')),
                PopupMenuItem(
                    value: 'xlsx', child: Text('Export Excel (.xlsx)')),
                PopupMenuItem(value: 'json', child: Text('Export JSON')),
              ],
              child: OutlinedButton.icon(
                onPressed: null,
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('Export'),
              ),
            ),
            if (ref.watch(permissionProvider).canUpdate('contact_management.screen.main') &&
                ref.watch(permissionProvider).canViewTab('contact_management.screen.main.tab.help_center.view'))
              ElevatedButton.icon(
                onPressed: () => _switchSection(5),
                icon: const Icon(Icons.settings_suggest_outlined, size: 17),
                label: const Text('Configure Contact Page'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    foregroundColor: Colors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 12)),
              ),
          ],
        ),
      ],
    );
  }

  static const List<String> _sectionPermKeys = [
    'contact_management.screen.main.tab.inbox.view',
    'contact_management.screen.main.tab.departments_subjects.view',
    'contact_management.screen.main.tab.channels.view',
    'contact_management.screen.main.tab.office_locations.view',
    'contact_management.screen.main.tab.auto_replies.view',
    'contact_management.screen.main.tab.help_center.view',
    'contact_management.screen.main.tab.settings.view',
    'contact_management.screen.main.tab.reports.view',
    'contact_management.screen.main.tab.audit_log.view',
  ];

  Widget _buildSectionTabsBar(bool isDark) {
    final perm = ref.watch(permissionProvider);
    final allowed = [
      for (int i = 0; i < _sectionLabels.length; i++)
        if (perm.isSystemRoot || perm.canViewTab(_sectionPermKeys[i])) i,
    ];
    final safeAllowed = allowed.isEmpty ? [0] : allowed;
    if (!safeAllowed.contains(_activeSection)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !safeAllowed.contains(_activeSection)) {
          _switchSection(safeAllowed.first);
        }
      });
    }
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: safeAllowed.map((i) {
          final active = _activeSection == i;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: InkWell(
              onTap: () => _switchSection(i),
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: active
                      ? Theme.of(context).colorScheme.primary
                      : (isDark ? const Color(0xFF15192B) : Colors.white),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                      color: active
                          ? Theme.of(context).colorScheme.primary
                          : (isDark
                              ? Colors.white12
                              : const Color(0xFFE2E8F0))),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      _sectionLabels[i],
                      style: GoogleFonts.dmSans(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: active
                            ? Colors.white
                            : (isDark
                                ? Colors.white70
                                : const Color(0xFF475569)),
                      ),
                    ),
                    if (i == 0 && _kpis.newCount > 0) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 1),
                        decoration: BoxDecoration(
                          color: active
                              ? Colors.white.withValues(alpha: 0.25)
                              : Theme.of(context).colorScheme.primary,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text('${_kpis.newCount}',
                            style: const TextStyle(
                                color: Colors.white,
                                fontSize: 10,
                                fontWeight: FontWeight.bold)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildActiveSection() {
    switch (_activeSection) {
      case 1:
        return DepartmentsSubjectsSubtab(
          categories: _categories,
          departments: _departments,
          priorities: _priorities,
          assignModes: _assignModes,
          staff: _staff,
          onRefresh: _bootstrap,
        );
      case 2:
        return const ContactChannelsSubtab();
      case 3:
        return OfficeLocationsSubtab(onRefresh: _bootstrap);
      case 4:
        return AutoRepliesTemplatesSubtab(onTemplatesChanged: _loadTemplates);
      case 5:
        return PublicConfigPreviewSubtab(onPublished: _loadConfig);
      case 6:
        return ContactSettingsSubtab(
            categories: _categories, priorities: _priorities, staff: _staff);
      case 7:
        return const ContactReportsSubtab();
      case 8:
        return const ContactAuditLogSubtab();
      default:
        return _buildInboxWorkspace();
    }
  }

  Widget _buildInboxWorkspace() {
    final isWide = MediaQuery.of(context).size.width >= 1180;
    final leftPane = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildKpiRow(),
        const SizedBox(height: 14),
        buildContactPanel(
          context,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildStatusTabsRow(),
              const SizedBox(height: 12),
              _buildFiltersBar(),
              if (_selectedIds.isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildBulkActionsBar(),
              ],
              const SizedBox(height: 12),
              _buildEnquiryDataTable(),
              const SizedBox(height: 12),
              _buildPaginationBar(),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _buildBottomPublicConfigPreviewCard(),
      ],
    );

    final rightPane = _buildDetailPane();

    if (isWide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(flex: 11, child: leftPane),
          const SizedBox(width: 16),
          Expanded(flex: 7, child: rightPane),
        ],
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [leftPane, const SizedBox(height: 16), rightPane],
    );
  }

  Widget _buildKpiRow() {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        _kpiCard('Total Messages', _kpis.total, Icons.mail_outline,
            Theme.of(context).colorScheme.primary, 'ALL'),
        _kpiCard('New', _kpis.newCount, Icons.mark_email_unread_outlined,
            const Color(0xFFEC4899), 'NEW'),
        _kpiCard('In Progress', _kpis.inProgress, Icons.autorenew,
            const Color(0xFF3B82F6), 'IN_PROGRESS'),
        _kpiCard('Resolved', _kpis.resolved, Icons.check_circle_outline,
            const Color(0xFF10B981), 'RESOLVED'),
        _kpiCard('Overdue SLA', _kpis.overdue, Icons.warning_amber_rounded,
            const Color(0xFFEF4444), 'OVERDUE'),
      ],
    );
  }

  Widget _kpiCard(
      String title, int count, IconData icon, Color accent, String tabKey) {
    final active = _statusTab == tabKey;
    return InkWell(
      onTap: () {
        setState(() {
          _statusTab = tabKey;
          _page = 1;
        });
        _fetchInbox();
      },
      borderRadius: BorderRadius.circular(14),
      child: SizedBox(
        width: 190,
        child: buildContactPanel(
          context,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: active ? 0.25 : 0.12),
                  borderRadius: BorderRadius.circular(10),
                  border: active ? Border.all(color: accent) : null,
                ),
                child: Icon(icon, color: accent, size: 19),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$count',
                      style: GoogleFonts.outfit(
                          fontSize: 20, fontWeight: FontWeight.bold)),
                  Text(title,
                      style: GoogleFonts.dmSans(
                          fontSize: 11.5, color: Colors.grey)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatusTabsRow() {
    final tabs = [
      ('ALL', 'All Messages (${_kpis.total})'),
      ('NEW', 'New (${_kpis.newCount})'),
      ('ASSIGNED_TO_ME', 'Assigned to Me (${_kpis.assignedToMe})'),
      ('IN_PROGRESS', 'In Progress (${_kpis.inProgress})'),
      ('WAITING', 'Waiting (${_kpis.waitingForResponse})'),
      ('RESOLVED', 'Resolved (${_kpis.resolved})'),
      ('SPAM', 'Spam (${_kpis.spam})'),
      ('ARCHIVED', 'Archived (${_kpis.archived})'),
    ];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: tabs.map((t) {
          final active = _statusTab == t.$1;
          return Padding(
            padding: const EdgeInsets.only(right: 8),
            child: ChoiceChip(
              label: Text(t.$2,
                  style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: active ? Colors.white : null)),
              selected: active,
              selectedColor: Theme.of(context).colorScheme.primary,
              onSelected: (_) {
                setState(() {
                  _statusTab = t.$1;
                  _page = 1;
                });
                _fetchInbox();
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildFiltersBar() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                onSubmitted: (_) {
                  _page = 1;
                  _fetchInbox();
                },
                decoration: InputDecoration(
                  isDense: true,
                  prefixIcon: const Icon(Icons.search, size: 18),
                  hintText:
                      'Search name, email, mobile, CT reference, subject or message...',
                  suffixIcon: _searchCtrl.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.clear, size: 16),
                          onPressed: () {
                            _searchCtrl.clear();
                            _page = 1;
                            _fetchInbox();
                          },
                        )
                      : null,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(10)),
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (_savedViews.isNotEmpty)
              PopupMenuButton<Map<String, dynamic>>(
                tooltip: 'Apply Saved View',
                onSelected: (v) {
                  final f = v['filters_json'] as Map? ?? {};
                  setState(() {
                    _statusTab = f['tab']?.toString() ?? 'ALL';
                    _filterCategory = f['category_code']?.toString();
                    _filterDepartment = f['department_code']?.toString();
                    _filterPriority = f['priority']?.toString();
                    _filterStatus = f['status']?.toString();
                    _filterSla = f['sla_status']?.toString();
                    _page = 1;
                  });
                  _fetchInbox();
                },
                itemBuilder: (_) => _savedViews
                    .map((v) => PopupMenuItem(
                        value: v,
                        child: Text(v['view_name']?.toString() ?? 'View')))
                    .toList(),
                child: OutlinedButton.icon(
                    onPressed: null,
                    icon: const Icon(Icons.bookmarks_outlined, size: 16),
                    label: const Text('Saved Views')),
              ),
            const SizedBox(width: 6),
            IconButton(
                tooltip: 'Save Current Filter View',
                icon: const Icon(Icons.bookmark_add_outlined),
                onPressed: _openSaveViewDialog),
            PopupMenuButton<String>(
              tooltip: 'Toggle Columns',
              onSelected: (col) => setState(() {
                if (col == 'dept') _showColDept = !_showColDept;
                if (col == 'sla') _showColSla = !_showColSla;
                if (col == 'chan') _showColChannel = !_showColChannel;
              }),
              itemBuilder: (_) => [
                CheckedPopupMenuItem(
                    value: 'dept',
                    checked: _showColDept,
                    child: const Text('Show Department')),
                CheckedPopupMenuItem(
                    value: 'sla',
                    checked: _showColSla,
                    child: const Text('Show SLA Status')),
                CheckedPopupMenuItem(
                    value: 'chan',
                    checked: _showColChannel,
                    child: const Text('Show Source Channel')),
              ],
              icon: const Icon(Icons.view_column_outlined),
            ),
            IconButton(
                tooltip: 'Refresh Inbox',
                icon: const Icon(Icons.refresh),
                onPressed: _fetchInbox),
          ],
        ),
        const SizedBox(height: 10),
        if (!_loadingLookups)
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              SizedBox(
                width: 170,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _filterCategory ?? '',
                  label: 'Category',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('All Categories')),
                    ..._categories.map((c) =>
                        DropdownMenuItem(value: c.code, child: Text(c.name))),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _filterCategory = (v == null || v.isEmpty) ? null : v;
                      _page = 1;
                    });
                    _fetchInbox();
                  },
                ),
              ),
              SizedBox(
                width: 170,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _filterDepartment ?? '',
                  label: 'Department',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('All Departments')),
                    ..._departments.map((d) =>
                        DropdownMenuItem(value: d.code, child: Text(d.name))),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _filterDepartment = (v == null || v.isEmpty) ? null : v;
                      _page = 1;
                    });
                    _fetchInbox();
                  },
                ),
              ),
              if (_campuses.isNotEmpty)
                SizedBox(
                  width: 165,
                  child: AppSearchableDropdown<String>.fromMenuItems(
                    value: _filterCampusId ?? '',
                    label: 'Campus',
                    items: [
                      const DropdownMenuItem(
                          value: '', child: Text('All Campuses')),
                      ..._campuses.map((c) =>
                          DropdownMenuItem(value: c.id, child: Text(c.name))),
                    ],
                    onChanged: (v) {
                      setState(() {
                        _filterCampusId = (v == null || v.isEmpty) ? null : v;
                        _page = 1;
                      });
                      _fetchInbox();
                    },
                  ),
                ),
              SizedBox(
                width: 145,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _filterPriority ?? '',
                  label: 'Priority',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('All Priorities')),
                    ..._priorities.map((p) =>
                        DropdownMenuItem(value: p.name, child: Text(p.name))),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _filterPriority = (v == null || v.isEmpty) ? null : v;
                      _page = 1;
                    });
                    _fetchInbox();
                  },
                ),
              ),
              SizedBox(
                width: 155,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _filterStatus ?? '',
                  label: 'Status',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('All Statuses')),
                    ..._statuses.map((s) =>
                        DropdownMenuItem(value: s.name, child: Text(s.name))),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _filterStatus = (v == null || v.isEmpty) ? null : v;
                      _page = 1;
                    });
                    _fetchInbox();
                  },
                ),
              ),
              SizedBox(
                width: 165,
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _filterAssignedTo ?? '',
                  label: 'Assigned To',
                  items: [
                    const DropdownMenuItem(value: '', child: Text('Anyone')),
                    const DropdownMenuItem(
                        value: 'UNASSIGNED', child: Text('Unassigned Only')),
                    ..._staff.map((s) =>
                        DropdownMenuItem(value: s.id, child: Text(s.fullName))),
                  ],
                  onChanged: (v) {
                    setState(() {
                      _filterAssignedTo = (v == null || v.isEmpty) ? null : v;
                      _page = 1;
                    });
                    _fetchInbox();
                  },
                ),
              ),
            ],
          ),
      ],
    );
  }

  Widget _buildBulkActionsBar() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.35)),
      ),
      child: Wrap(
        spacing: 8,
        runSpacing: 6,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text('${_selectedIds.length} selected',
              style:
                  const TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
          OutlinedButton(
              onPressed: () =>
                  _runBulk('SET_STATUS', {'status': 'In Progress'}),
              child: const Text('Mark In Progress',
                  style: TextStyle(fontSize: 11.5))),
          OutlinedButton(
              onPressed: () => _runBulk('SET_STATUS', {'status': 'Resolved'}),
              child: const Text('Mark Resolved',
                  style: TextStyle(fontSize: 11.5))),
          OutlinedButton(
              onPressed: () => _runBulk('MARK_SPAM', {}),
              child: const Text('Mark Spam', style: TextStyle(fontSize: 11.5))),
          if (_statusTab == 'ARCHIVED')
            OutlinedButton.icon(
                onPressed: () => _runBulk('UNARCHIVE', {}),
                icon: const Icon(Icons.unarchive_outlined, size: 14, color: Color(0xFF10B981)),
                label: const Text('Unarchive', style: TextStyle(fontSize: 11.5, color: Color(0xFF10B981))))
          else
            OutlinedButton(
                onPressed: () => _runBulk('ARCHIVE', {}),
                child: const Text('Archive', style: TextStyle(fontSize: 11.5))),
          TextButton(
              onPressed: () => setState(() => _selectedIds.clear()),
              child: const Text('Clear')),
        ],
      ),
    );
  }

  Widget _buildEnquiryDataTable() {
    if (_loadingInbox && _rows.isEmpty) {
      return const Padding(
          padding: EdgeInsets.all(36),
          child: Center(child: CircularProgressIndicator()));
    }
    if (_rows.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(36),
        child: Center(child: Text('No enquiries match your current filters.')),
      );
    }

    final visibleKeys = <String>[
      'full_name',
      'subject',
      if (_showColDept) 'department',
      'created_at',
      'assigned_to',
      'priority',
      'status',
      if (_showColSla) 'sla_status',
      if (_showColChannel) 'source_channel',
    ];
    final activeSortIdx = visibleKeys.indexOf(_sortBy);

    void applyColSort(String key, bool asc) {
      setState(() {
        _sortBy = key;
        _sortOrder = asc ? 'asc' : 'desc';
        _page = 1;
      });
      _fetchInbox();
    }

    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: ResizableDataTable(
        showCheckboxColumn: true,
        sortColumnIndex: activeSortIdx >= 0 ? activeSortIdx : null,
        sortAscending: _sortOrder.toLowerCase() == 'asc',
        onSelectAll: (val) {
          setState(() {
            if (val == true) {
              _selectedIds.addAll(_rows.map((r) => r.id));
            } else {
              _selectedIds.removeAll(_rows.map((r) => r.id));
            }
          });
        },
        columnSpacing: 18,
        columns: [
          DataColumn(
            label: const Text('Sender'),
            onSort: (_, asc) => applyColSort('full_name', asc),
          ),
          DataColumn(
            label: const Text('Subject'),
            onSort: (_, asc) => applyColSort('subject', asc),
          ),
          if (_showColDept)
            DataColumn(
              label: const Text('Department'),
              onSort: (_, asc) => applyColSort('department', asc),
            ),
          DataColumn(
            label: const Text('Received'),
            onSort: (_, asc) => applyColSort('created_at', asc),
          ),
          DataColumn(
            label: const Text('Assigned To'),
            onSort: (_, asc) => applyColSort('assigned_to', asc),
          ),
          DataColumn(
            label: const Text('Priority'),
            onSort: (_, asc) => applyColSort('priority', asc),
          ),
          DataColumn(
            label: const Text('Status'),
            onSort: (_, asc) => applyColSort('status', asc),
          ),
          if (_showColSla)
            DataColumn(
              label: const Text('SLA'),
              onSort: (_, asc) => applyColSort('sla_status', asc),
            ),
          if (_showColChannel)
            DataColumn(
              label: const Text('Channel'),
              onSort: (_, asc) => applyColSort('source_channel', asc),
            ),
          const DataColumn(label: Text('Actions')),
        ],
        rows: _rows.map((r) {
          final isCurrent = _selectedItem?.id == r.id;
          final checked = _selectedIds.contains(r.id);
          final createdDisplay = DateFormatter.formatShortDateTime(r.createdAt, fallback: r.createdAt);
          final initials = r.fullName.trim().isNotEmpty
              ? r.fullName
                  .trim()
                  .split(' ')
                  .take(2)
                  .map((w) => w.isNotEmpty ? w[0].toUpperCase() : '')
                  .join()
              : 'U';

          return DataRow(
            selected: checked,
            color: WidgetStateProperty.resolveWith<Color?>((states) {
              if (isCurrent) {
                return Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.08);
              }
              return null;
            }),
            onSelectChanged: (val) {
              setState(() {
                if (val == true) {
                  _selectedIds.add(r.id);
                } else {
                  _selectedIds.remove(r.id);
                }
              });
            },
            cells: [
              DataCell(
                InkWell(
                  onTap: () => _selectQuery(r.id),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      CircleAvatar(
                          radius: 15,
                          backgroundColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.16),
                          child: Text(initials,
                              style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color:
                                      Theme.of(context).colorScheme.primary))),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(r.fullName,
                              style: const TextStyle(
                                  fontWeight: FontWeight.w600, fontSize: 12.5)),
                          Text('${r.referenceNumber} • ${r.email}',
                              style: const TextStyle(
                                  fontSize: 11, color: Colors.grey)),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
              DataCell(
                InkWell(
                  onTap: () => _selectQuery(r.id),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(r.subject,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontWeight: FontWeight.w600, fontSize: 12.5)),
                        Text(r.categoryLabel,
                            style: const TextStyle(
                                fontSize: 10.5, color: Colors.grey)),
                      ],
                    ),
                  ),
                ),
              ),
              if (_showColDept)
                DataCell(Text(r.departmentLabel,
                    style: const TextStyle(fontSize: 12))),
              DataCell(Text(createdDisplay,
                  style: const TextStyle(fontSize: 11.5))),
              DataCell(Text(r.assigneeDisplay ?? 'Unassigned',
                  style: TextStyle(
                      fontSize: 12,
                      color: r.assigneeDisplay == null ? Colors.grey : null))),
              DataCell(_pill(r.priority, _priorityColor(r.priority))),
              DataCell(_pill(r.status, _statusColor(r.status))),
              if (_showColSla)
                DataCell(_pill(r.slaStatus, _slaColor(r.slaStatus))),
              if (_showColChannel)
                DataCell(Text(r.sourceChannel,
                    style: const TextStyle(fontSize: 11.5))),
              DataCell(Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                      tooltip: 'Open Thread',
                      icon: const Icon(Icons.visibility_outlined, size: 18),
                      onPressed: () => _selectQuery(r.id)),
                ],
              )),
            ],
          );
        }).toList(),
      ),
    );
  }

  Widget _buildPaginationBar() {
    return AppPaginationBar(
      currentPage: _page,
      totalItems: _totalRows,
      pageSize: _pageSize,
      currentItemCount: _rows.length,
      pageSizes: const [10, 25, 50],
      itemLabel: 'messages',
      showContainer: false,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      onPageChanged: (page) {
        setState(() => _page = page);
        _fetchInbox();
      },
      onPageSizeChanged: (val) {
        setState(() {
          _pageSize = val;
          _page = 1;
        });
        _fetchInbox();
      },
    );
  }

  Widget _buildBottomPublicConfigPreviewCard() {
    return buildContactPanel(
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
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Public Contact Page Preview & Configuration',
                      style: GoogleFonts.outfit(
                          fontSize: 15.5, fontWeight: FontWeight.bold)),
                  Text(
                      'Configure the information, channels and settings shown on your public Contact Us page.',
                      style: GoogleFonts.dmSans(
                          fontSize: 11.5, color: Colors.grey)),
                ],
              ),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  OutlinedButton.icon(
                      onPressed: () => context.push('/contact'),
                      icon: const Icon(Icons.open_in_new, size: 15),
                      label: const Text('View Public Page')),
                  const SizedBox(width: 8),
                  ElevatedButton.icon(
                      onPressed: () => _switchSection(5),
                      icon: const Icon(Icons.edit_outlined, size: 15),
                      label: const Text('Edit Configuration')),
                ],
              ),
            ],
          ),
          const Divider(height: 22),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            children: [
              _cfgItem(
                  Icons.email_outlined,
                  'Contact Email',
                  _publishedConfig['contact_email']?.toString() ??
                      'support@instituteerp.com'),
              _cfgItem(
                  Icons.phone_outlined,
                  'Phone Number',
                  _publishedConfig['contact_phone']?.toString() ??
                      '+91 98765 43210'),
              _cfgItem(
                  Icons.access_time,
                  'Support Hours',
                  _publishedConfig['support_hours']?.toString() ??
                      'Mon - Sat: 9:00 AM - 6:00 PM'),
              _cfgItem(
                  Icons.chat_bubble_outline,
                  'Live Chat',
                  _publishedConfig['live_chat_enabled'] != false
                      ? 'Enabled'
                      : 'Disabled'),
              _cfgItem(
                  Icons.notifications_active_outlined,
                  'Auto-Acknowledgement',
                  _publishedConfig['auto_ack_enabled'] != false
                      ? 'Enabled'
                      : 'Disabled'),
              _cfgItem(
                  Icons.location_on_outlined,
                  'Head Office',
                  _publishedConfig['contact_address']?.toString() ??
                      'Main Campus'),
            ],
          ),
        ],
      ),
    );
  }

  Widget _cfgItem(IconData icon, String label, String val) {
    return SizedBox(
      width: 240,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: Theme.of(context).colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(label,
                    style: const TextStyle(fontSize: 11, color: Colors.grey)),
                Text(val,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 12.5, fontWeight: FontWeight.w600)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailPane() {
    if (_loadingDetail) {
      return buildContactPanel(context,
          child: const Padding(
              padding: EdgeInsets.all(40),
              child: Center(child: CircularProgressIndicator())));
    }
    if (_selectedItem == null) {
      return buildContactPanel(context,
          child: const Padding(
              padding: EdgeInsets.all(40),
              child: Center(
                  child: Text(
                      'Select an enquiry from the table to inspect details and reply.'))));
    }
    final q = _selectedItem!;
    final filteredTimeline = _timeline.where((m) {
      if (_timelineFilter == 'REPLIES') return !m.isInternal;
      if (_timelineFilter == 'INTERNAL') return m.isInternal;
      return true;
    }).toList();

    return buildContactPanel(
      context,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // Header + SLA badge
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(q.subject,
                        style: GoogleFonts.outfit(
                            fontSize: 18, fontWeight: FontWeight.bold)),
                    const SizedBox(height: 2),
                    Text(
                        '${q.referenceNumber} • ${q.categoryLabel} • ${q.sourceChannel}',
                        style: const TextStyle(
                            fontSize: 11.5, color: Colors.grey)),
                  ],
                ),
              ),
              _pill('SLA: ${q.slaStatus}', _slaColor(q.slaStatus)),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              CircleAvatar(
                  radius: 17,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .primary
                      .withValues(alpha: 0.16),
                  child: Text(
                      q.fullName.isNotEmpty ? q.fullName[0].toUpperCase() : 'U',
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary))),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(q.fullName,
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13.5)),
                    Row(
                      children: [
                        Text(q.email,
                            style: const TextStyle(
                                fontSize: 11.5, color: Colors.grey)),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () {
                            Clipboard.setData(ClipboardData(text: q.email));
                            _snack('Copied ${q.email}', Colors.indigo);
                          },
                          child: const Icon(Icons.copy,
                              size: 13, color: Colors.grey),
                        ),
                      ],
                    ),
                    if (q.mobileNumber != null && q.mobileNumber!.isNotEmpty)
                      Text('${q.countryCode ?? '+91'} ${q.mobileNumber}',
                          style: const TextStyle(
                              fontSize: 11.5, color: Colors.grey)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Theme.of(context).brightness == Brightness.dark
                  ? Colors.white.withValues(alpha: 0.04)
                  : const Color(0xFFF8FAFC),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Text(q.message,
                style: GoogleFonts.dmSans(fontSize: 13, height: 1.45)),
          ),
          if (_attachments.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _attachments
                  .map((a) => ActionChip(
                        avatar: const Icon(Icons.download_outlined, size: 15),
                        label: Text(a.originalFilename,
                            style: const TextStyle(fontSize: 11)),
                        onPressed: () => ContactApiService.instance
                            .downloadAttachment(a.id, a.originalFilename),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 12),
          // Private Internal Note Banner
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.amber.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                  color: Colors.amber.shade600.withValues(alpha: 0.5)),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(Icons.note_alt_outlined,
                    size: 17, color: Colors.amber),
                const SizedBox(width: 8),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Internal Note (private)',
                          style: TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 12)),
                      const SizedBox(height: 2),
                      Text(
                        q.internalNotesSummary?.isNotEmpty == true
                            ? q.internalNotesSummary!
                            : 'No internal notes yet. Add private notes for staff coordination.',
                        style: const TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
                TextButton(
                    onPressed: _openInternalNoteDialog,
                    child: const Text('Edit')),
              ],
            ),
          ),
          const SizedBox(height: 12),
          // Assign / Priority / Status dropdown row
          Row(
            children: [
              Expanded(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: q.assignedTo ?? '',
                  label: 'Assign To',
                  items: [
                    const DropdownMenuItem(
                        value: '', child: Text('Unassigned')),
                    ..._staff.map((s) =>
                        DropdownMenuItem(value: s.id, child: Text(s.fullName))),
                  ],
                  onChanged: (v) => _assignSelected(v),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: q.priority,
                  label: 'Priority',
                  items: (_priorities.isNotEmpty
                          ? _priorities.map((p) => p.name).toList()
                          : ['Low', 'Medium', 'High', 'Urgent'])
                      .map((p) => DropdownMenuItem(value: p, child: Text(p)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _updateSelectedMeta(priority: v);
                  },
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: q.status,
                  label: 'Status',
                  items: (_statuses.isNotEmpty
                          ? _statuses.map((s) => s.name).toList()
                          : [
                              'New',
                              'Pending',
                              'In Progress',
                              'Resolved',
                              'Closed'
                            ])
                      .map((s) => DropdownMenuItem(value: s, child: Text(s)))
                      .toList(),
                  onChanged: (v) {
                    if (v != null) _updateSelectedMeta(status: v);
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          // Rich Text Reply Editor
          ContactReplyComposer(
            query: q,
            templates: _templates,
            staffName: 'Support Team',
            onSent: () async {
              await _fetchInbox();
              await _selectQuery(q.id);
            },
          ),
          const SizedBox(height: 10),
          // Quick Actions
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              OutlinedButton.icon(
                onPressed: () => _updateSelectedMeta(status: 'Resolved'),
                icon: const Icon(Icons.check_circle_outline,
                    size: 15, color: Colors.green),
                label:
                    const Text('Mark Resolved', style: TextStyle(fontSize: 12)),
              ),
              OutlinedButton.icon(
                onPressed: () =>
                    _updateSelectedMeta(status: 'Spam', isSpam: true),
                icon: const Icon(Icons.report_gmailerrorred_outlined,
                    size: 15, color: Colors.orange),
                label: const Text('Mark Spam', style: TextStyle(fontSize: 12)),
              ),
              OutlinedButton.icon(
                onPressed: () => _updateSelectedMeta(isArchived: !q.isArchived),
                icon: Icon(
                  q.isArchived ? Icons.unarchive_outlined : Icons.archive_outlined,
                  size: 15,
                  color: q.isArchived ? const Color(0xFF10B981) : null,
                ),
                label: Text(
                  q.isArchived ? 'Unarchive' : 'Archive',
                  style: TextStyle(
                    fontSize: 12,
                    color: q.isArchived ? const Color(0xFF10B981) : null,
                  ),
                ),
              ),
            ],
          ),
          const Divider(height: 24),
          // Conversation Timeline
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Conversation Timeline',
                  style: GoogleFonts.outfit(
                      fontSize: 14.5, fontWeight: FontWeight.bold)),
              AppSearchableDropdown<String>.fromMenuItems(
                value: _timelineFilter,
                isDense: true,
                items: [const DropdownMenuItem(value: 'ALL', child: Text('All Activity', overflow: TextOverflow.ellipsis)), ...SystemLookupService.instance.cachedOptions('CONTACT_THREAD_FILTER', platformMode: false, fallback: const [SystemLookupOption(code: 'REPLIES', label: 'Public & Replies'), SystemLookupOption(code: 'INTERNAL', label: 'Internal Notes')]).map((o) => DropdownMenuItem(value: o.code, child: Text(o.label, overflow: TextOverflow.ellipsis)))],
                onChanged: (v) => setState(() => _timelineFilter = v ?? 'ALL'),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...filteredTimeline.reversed.map((m) {
            final msgTimeDisplay = DateFormatter.formatShortDateTime(m.createdAt, fallback: '');
            return Container(
              margin: const EdgeInsets.only(bottom: 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: m.isInternal
                    ? Colors.amber.withValues(alpha: 0.08)
                    : Theme.of(context).brightness == Brightness.dark
                        ? Colors.white.withValues(alpha: 0.03)
                        : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: Theme.of(context).brightness == Brightness.dark
                        ? Colors.white12
                        : const Color(0xFFE2E8F0)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('${m.entryType} • ${m.senderName ?? 'System'}',
                          style: const TextStyle(
                              fontWeight: FontWeight.bold, fontSize: 11.5)),
                      Text(msgTimeDisplay,
                          style: const TextStyle(
                              fontSize: 10.5, color: Colors.grey)),
                    ],
                  ),
                  if ((m.bodyText ?? '').isNotEmpty) ...[
                    const SizedBox(height: 4),
                    Text(m.bodyText!, style: const TextStyle(fontSize: 12)),
                  ],
                ],
              ),
            );
          }),
          if (_assignHistory.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text('Assignment Audit Trail (${_assignHistory.length})',
                style: const TextStyle(
                    fontSize: 11.5,
                    color: Colors.grey,
                    fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }

  Widget _pill(String label, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(label,
          style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.bold, color: color)),
    );
  }

  Color _priorityColor(String p) {
    switch (p.toLowerCase()) {
      case 'urgent':
        return Colors.redAccent;
      case 'high':
        return Colors.deepOrange;
      case 'medium':
        return Colors.amber.shade700;
      default:
        return Colors.teal;
    }
  }

  Color _statusColor(String s) {
    switch (s.toLowerCase()) {
      case 'resolved':
      case 'closed':
        return Colors.green;
      case 'in progress':
      case 'assigned':
        return Colors.blueAccent;
      case 'waiting for response':
        return Colors.purple;
      case 'spam':
        return Colors.redAccent;
      default:
        return Theme.of(context).colorScheme.primary;
    }
  }

  Color _slaColor(String s) {
    switch (s.toLowerCase()) {
      case 'overdue':
        return Colors.redAccent;
      case 'due soon':
        return Colors.orange;
      case 'met':
        return Colors.green;
      default:
        return Colors.teal;
    }
  }
}
