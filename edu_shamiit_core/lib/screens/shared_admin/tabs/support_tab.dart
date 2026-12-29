import 'dart:async';

import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:url_launcher/url_launcher.dart';

class SupportTab extends ConsumerStatefulWidget {
  final String? initialTicketId;
  const SupportTab({super.key, this.initialTicketId});

  @override
  ConsumerState<SupportTab> createState() => _SupportTabState();
}

class _SupportTabState extends ConsumerState<SupportTab> {
  bool _canCreateTicket(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canCreate('platform.tickets.screen.main')
      : rbac.canCreate('it_support.screen.main');

  bool _canUpdateTicket(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canUpdate('platform.tickets.screen.main')
      : rbac.canUpdate('it_support.screen.main');

  bool _canDeleteTicket(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canDelete('platform.tickets.screen.main')
      : rbac.canDelete('it_support.screen.main');

  String? _handledInitialTicketId;
  List<dynamic> _tickets = [];
  Map<String, dynamic> _stats = {};
  int _totalRecords = 0;
  bool _isLoading = true;
  String? _loadError;

  dynamic _selectedTicket;
  List<dynamic> _messages = [];
  bool _isLoadingMessages = false;
  bool _isSendingMessage = false;
  bool _isSavingSummary = false;
  bool _isCreatingSubmit = false;
  List<dynamic> _attachments = [];
  bool _isLoadingAttachments = false;
  String _activeTab = 'Conversation'; // 'Conversation', 'Notes', 'Attachments'

  // On-demand right-side drawer state (always closed by default)
  String _drawerMode = 'none'; // 'none', 'details', 'create'

  final _replyController = TextEditingController();
  final _searchController = TextEditingController();
  final _resolutionSummaryController = TextEditingController();
  final _horizontalScrollController = ScrollController();
  final _drawerFocusNode = FocusNode();
  Timer? _searchDebounce;
  String _messageType = 'conversation'; // 'conversation' or 'note'

  // Pagination & Filtering state
  int _currentPage = 0;
  int _pageSize = 10;
  String _searchQuery = '';
  String _selectedStatus = 'All Status';
  String _selectedPriority = 'All Priorities';
  String _selectedCategory = 'All Categories';
  String _selectedInstitution = 'All Institutions';
  String _sortBy = 'updated_at';
  String _sortDir = 'DESC';

  // Bulk selection state
  final Set<String> _selectedTicketIds = {};
  bool _isBulkRunning = false;

  List<dynamic> _institutes = [];
  List<dynamic> _users = [];

  // Create form state variables
  final _createSubjectController = TextEditingController();
  final _createDescriptionController = TextEditingController();
  String? _createSubjectError;
  String _createCategory = 'Login / Access';
  String _createPriority = 'Medium';
  String? _createInstituteId;
  String? _createRequestedById;
  String? _createAssignedToId;

  static const List<String> _defaultCategories = [
    'Login / Access',
    'Academics',
    'Fees',
    'Documents',
    'Notifications',
    'Library',
    'Transport',
    'Performance',
    'User Management',
    'Partner Onboarding',
    'Custom Domain & SSL',
    'Quota & Licensing',
    'Billing & RevShare',
    'API & Webhooks',
    'LiveKit & Media',
    'Security & RBAC',
    'Data & Backups',
    'System',
    'Others',
  ];

  late final List<String> _categories = List<String>.from(_defaultCategories);
  final List<String> _priorities = ['Low', 'Medium', 'High', 'Critical'];
  final List<String> _statuses = [
    'Open',
    'In Progress',
    'Pending User',
    'Escalated',
    'Resolved',
    'Closed',
  ];

  String get _ticketsBasePath =>
      ApiService.isPlatformMode ? '/platform/tickets' : '/admin/tickets';

  Map<String, dynamic>? get _currentActor => ApiService.isPlatformMode
      ? ApiService.platformUser
      : ref.read(authProvider).userData;

  bool get _hasActiveFilters =>
      _searchQuery.isNotEmpty ||
      _selectedStatus != 'All Status' ||
      _selectedPriority != 'All Priorities' ||
      _selectedCategory != 'All Categories' ||
      (ApiService.isPlatformMode && _selectedInstitution != 'All Institutions');

  int? get _ticketSortColIndex {
    final isPlat = ApiService.isPlatformMode;
    return switch (_sortBy) {
      'ticket_number' || 'ticket_code' => 0,
      'subject' => 1,
      'priority' => 2,
      'requested_by' || 'requested_by_name' => 3,
      'institute_name' => isPlat ? 4 : null,
      'assigned_to' || 'assigned_to_name' => isPlat ? 5 : 4,
      'status' => isPlat ? 6 : 5,
      'sla_due_at' => isPlat ? 7 : 6,
      'updated_at' => isPlat ? 8 : 7,
      _ => null,
    };
  }

  @override
  void initState() {
    super.initState();
    _fetchInitialData();
  }

  @override
  void didUpdateWidget(covariant SupportTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTicketId != oldWidget.initialTicketId &&
        widget.initialTicketId != null &&
        widget.initialTicketId!.trim().isNotEmpty) {
      _handledInitialTicketId = null;
      _fetchTickets(keepSelection: false);
    }
  }

  @override
  void dispose() {
    _searchDebounce?.cancel();
    _horizontalScrollController.dispose();
    _drawerFocusNode.dispose();
    _replyController.dispose();
    _searchController.dispose();
    _resolutionSummaryController.dispose();
    _createSubjectController.dispose();
    _createDescriptionController.dispose();
    super.dispose();
  }

  void _onSortTickets(String sortKey, bool ascending) {
    setState(() {
      if (_sortBy == sortKey) {
        _sortDir = _sortDir == 'ASC' ? 'DESC' : 'ASC';
      } else {
        _sortBy = sortKey;
        _sortDir = ascending ? 'ASC' : 'DESC';
      }
      _currentPage = 0;
    });
    _fetchTickets();
  }

  void _onSearchChanged(String val) {
    _searchDebounce?.cancel();
    _searchDebounce = Timer(const Duration(milliseconds: 300), () {
      if (!mounted) return;
      setState(() {
        _searchQuery = val.trim();
        _currentPage = 0;
      });
      _fetchTickets();
    });
  }

  void _clearFilters() {
    _searchDebounce?.cancel();
    _searchController.clear();
    setState(() {
      _searchQuery = '';
      _selectedStatus = 'All Status';
      _selectedPriority = 'All Priorities';
      _selectedCategory = 'All Categories';
      if (ApiService.isPlatformMode) {
        _selectedInstitution = 'All Institutions';
      }
      _currentPage = 0;
    });
    _fetchTickets();
  }

  void _openCreateDrawer() {
    setState(() {
      _drawerMode = 'create';
      _createSubjectError = null;
      if (_createInstituteId == null && _institutes.isNotEmpty) {
        _createInstituteId = _institutes.first['id']?.toString();
      }
      if (_createRequestedById == null) {
        final actorId = _currentActor?['id']?.toString();
        if (actorId != null && actorId.isNotEmpty) {
          _createRequestedById = actorId;
        } else if (_users.isNotEmpty) {
          _createRequestedById = _users.first['id']?.toString();
        }
      }
    });
  }

  void _openTicketDetails(dynamic ticket) {
    setState(() {
      _selectedTicket = Map<String, dynamic>.from(ticket as Map);
      _drawerMode = 'details';
      _activeTab = 'Conversation';
      _messageType = 'conversation';
      _resolutionSummaryController.text =
          (_selectedTicket['resolution_summary'] ?? '').toString();
      _messages = [];
      _attachments = [];
    });
    final id = ticket['id']?.toString();
    if (id != null && id.isNotEmpty) {
      _fetchTicketMessages(id);
    }
  }

  void _closeDrawer() {
    if (_drawerMode == 'none') return;
    setState(() {
      _drawerMode = 'none';
      _createSubjectError = null;
    });
  }

  Future<void> _copyToClipboard(String text, String label) async {
    if (text.isEmpty) return;
    await Clipboard.setData(ClipboardData(text: text));
    if (mounted) {
      _showSnack('Copied $label: $text', isSuccess: true);
    }
  }

  void _showSnack(String message, {bool isError = false, bool isSuccess = false}) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(message),
        backgroundColor: isError
            ? const Color(0xFFDC2626)
            : (isSuccess ? const Color(0xFF10B981) : null),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _fetchInitialData() async {
    final user = _currentActor;
    final sid = user?['institute_id']?.toString();
    if (!ApiService.isPlatformMode && sid != null && sid.isNotEmpty) {
      _selectedInstitution = sid;
      _createInstituteId = sid;
      _institutes = [
        {
          'id': sid,
          'name': user?['institute_name']?.toString() ?? 'My Institute',
        }
      ];
      await _fetchUsers();
    } else {
      await Future.wait([
        _fetchInstitutes(),
        _fetchUsers(),
      ]);
      if (_institutes.isNotEmpty) {
        _createInstituteId = _institutes.first['id'].toString();
      }
    }
    final actorId = user?['id']?.toString();
    if (actorId != null && _users.any((u) => u['id']?.toString() == actorId)) {
      _createRequestedById = actorId;
    } else if (_users.isNotEmpty) {
      _createRequestedById = _users.first['id'].toString();
    }
    await _fetchTickets();
  }

  Future<void> _fetchInstitutes() async {
    try {
      final path =
          ApiService.isPlatformMode ? '/platform/institutes' : '/admin/institutes';
      final res = await ApiService().get(path, useCache: false);
      if (res['success'] == true && mounted) {
        final raw = res['data']?['institutes'] ?? res['data']?['items'] ?? [];
        setState(() {
          _institutes = raw is List ? raw : [];
        });
      }
    } catch (e) {
      debugPrint('Error fetching institutes: $e');
    }
  }

  Future<void> _fetchUsers() async {
    try {
      final path =
          ApiService.isPlatformMode ? '/platform/tickets/assignees' : '/auth/users';
      final res = await ApiService().get(path, useCache: false);
      if (res['success'] == true && mounted) {
        final raw = res['data'];
        final list = raw is List
            ? raw
            : (raw is Map ? (raw['users'] ?? raw['items'] ?? raw['assignees'] ?? const []) : const []);
        setState(() {
          _users = list is List ? list : [];
        });
      }
    } catch (e) {
      debugPrint('Error fetching users: $e');
    }
  }

  Future<void> _fetchTickets({bool keepSelection = true}) async {
    if (!mounted) return;
    setState(() {
      _isLoading = true;
      _loadError = null;
    });
    try {
      final queryParams = <String, String>{
        'page': (_currentPage + 1).toString(),
        'page_size': _pageSize.toString(),
        'sort_by': _sortBy,
        'sort_dir': _sortDir,
        'sort_order': _sortDir.toLowerCase(),
      };
      if (_selectedStatus != 'All Status') {
        queryParams['status'] = _selectedStatus;
      }
      if (_selectedPriority != 'All Priorities') {
        queryParams['priority'] = _selectedPriority;
      }
      if (_selectedCategory != 'All Categories') {
        queryParams['category'] = _selectedCategory;
      }
      if (_selectedInstitution != 'All Institutions') {
        queryParams['institute_id'] = _selectedInstitution;
      }
      if (_searchQuery.isNotEmpty) {
        queryParams['search'] = _searchQuery;
      }

      final uri = Uri(path: _ticketsBasePath, queryParameters: queryParams);
      final res = await ApiService().get(uri.toString(), useCache: false);
      if (!mounted) return;
      if (res['success'] == true) {
        final list = res['data']['tickets'] as List<dynamic>? ?? [];
        final currentIds = list
            .map((t) => t['id']?.toString() ?? '')
            .where((id) => id.isNotEmpty)
            .toSet();
        setState(() {
          _tickets = list;
          _totalRecords = res['data']['total_records'] as int? ?? list.length;
          _stats = Map<String, dynamic>.from(
              res['data']['stats'] as Map? ?? const {});
          _selectedTicketIds.removeWhere((id) => !currentIds.contains(id));

          // Keep currently opened drawer ticket synced with fresh server data,
          // NEVER auto-open the drawer on initial load.
          if (keepSelection && _selectedTicket != null) {
            final currentId = _selectedTicket['id']?.toString();
            final found = list.firstWhere(
              (t) => t['id']?.toString() == currentId,
              orElse: () => null,
            );
            if (found != null) {
              _selectedTicket = Map<String, dynamic>.from(found as Map);
            }
          }
        });
        final deepId = widget.initialTicketId?.trim() ?? '';
        if (deepId.isNotEmpty && _handledInitialTicketId != deepId) {
          _handledInitialTicketId = deepId;
          final hit = list.firstWhere(
            (t) => t is Map && t['id']?.toString() == deepId,
            orElse: () => null,
          );
          if (hit != null) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _openTicketDetails(hit);
            });
          } else {
            try {
              final one = await ApiService().get('$_ticketsBasePath/$deepId', useCache: false);
              if (mounted && one['success'] == true && one['data'] is Map) {
                _openTicketDetails(one['data']);
              }
            } catch (_) {}
          }
        }
      } else {
        setState(() {
          _loadError = res['detail']?.toString() ?? 'Unable to load support tickets.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadError = 'Failed to load tickets: $e';
      });
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _fetchTicketMessages(String ticketId) async {
    if (!mounted) return;
    setState(() {
      _isLoadingMessages = true;
    });
    _fetchTicketAttachments(ticketId);
    try {
      final res = await ApiService()
          .get('$_ticketsBasePath/$ticketId/messages', useCache: false);
      if (!mounted) return;
      if (res['success'] == true) {
        setState(() {
          _messages = res['data'] as List<dynamic>? ?? [];
        });
      }
    } catch (e) {
      debugPrint('Error loading messages: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingMessages = false;
        });
      }
    }
  }

  Future<void> _fetchTicketAttachments(String ticketId) async {
    if (!mounted) return;
    setState(() {
      _isLoadingAttachments = true;
    });
    try {
      final res = await ApiService()
          .get('$_ticketsBasePath/$ticketId/attachments', useCache: false);
      if (!mounted) return;
      if (res['success'] == true) {
        setState(() {
          _attachments = res['data'] as List<dynamic>? ?? [];
        });
      }
    } catch (e) {
      debugPrint('Error loading attachments: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoadingAttachments = false;
        });
      }
    }
  }

  Future<void> _uploadAttachment() async {
    if (_selectedTicket == null) return;
    try {
      final picked = await ImagePicker().pickImage(
        source: ImageSource.gallery,
        maxWidth: 2000,
        imageQuality: 85,
      );
      if (picked == null) return;

      final bytes = await picked.readAsBytes();
      setState(() => _isLoadingAttachments = true);

      final response = await ApiService().multipartPostBytes(
        '$_ticketsBasePath/${_selectedTicket['id']}/attachments',
        bytes,
        picked.name,
        'file',
      );

      if (response['success'] == true) {
        await _fetchTicketAttachments(_selectedTicket['id'].toString());
        _fetchTickets();
        _showSnack('Attachment uploaded successfully!', isSuccess: true);
      } else {
        throw Exception(response['detail'] ?? 'Failed to upload attachment');
      }
    } catch (e) {
      _showSnack('Upload failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isLoadingAttachments = false);
    }
  }

  Future<void> _postMessage() async {
    final messageText = _replyController.text.trim();
    if (messageText.isEmpty || _selectedTicket == null || _isSendingMessage) {
      return;
    }

    final currentUser = _currentActor;
    final senderId = currentUser?['id']?.toString();
    if (senderId == null || senderId.isEmpty) {
      _showSnack('Unable to identify current user.', isError: true);
      return;
    }

    setState(() => _isSendingMessage = true);
    try {
      final payload = {
        'sender_id': senderId,
        'message': messageText,
        'message_type': _messageType,
      };
      final res = await ApiService().post(
        '$_ticketsBasePath/${_selectedTicket['id']}/messages',
        payload,
      );
      if (res['success'] == true && mounted) {
        _replyController.clear();
        setState(() {
          _messages = [..._messages, res['data']];
        });
        _fetchTickets();
        _showSnack(
          _messageType == 'note' ? 'Internal note added.' : 'Reply posted.',
          isSuccess: true,
        );
      } else {
        _showSnack(res['detail']?.toString() ?? 'Failed to send message.',
            isError: true);
      }
    } catch (e) {
      _showSnack('Failed to send reply: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isSendingMessage = false);
    }
  }

  Future<void> _updateTicketField(Map<String, dynamic> payload, String successMsg) async {
    if (_selectedTicket == null) return;
    try {
      final id = _selectedTicket['id'].toString();
      final res = await ApiService().put('$_ticketsBasePath/$id', payload);
      if (res['success'] == true) {
        if (mounted && res['data'] is Map) {
          final updated = Map<String, dynamic>.from(res['data'] as Map);
          setState(() {
            _selectedTicket = {
              ...Map<String, dynamic>.from(_selectedTicket as Map),
              ...updated,
            };
          });
        }
        await _fetchTickets();
        _showSnack(successMsg, isSuccess: true);
      } else {
        _showSnack(res['detail']?.toString() ?? 'Update failed', isError: true);
      }
    } catch (e) {
      _showSnack('Update failed: $e', isError: true);
    }
  }

  Future<void> _saveResolutionSummary() async {
    if (_selectedTicket == null || _isSavingSummary) return;
    setState(() => _isSavingSummary = true);
    try {
      await _updateTicketField(
        {'resolution_summary': _resolutionSummaryController.text.trim()},
        'Resolution summary saved.',
      );
    } finally {
      if (mounted) setState(() => _isSavingSummary = false);
    }
  }

  Future<void> _createTicket() async {
    final subject = _createSubjectController.text.trim();
    if (subject.isEmpty) {
      setState(() => _createSubjectError = 'Subject is required.');
      return;
    }
    if (_isCreatingSubmit) return;
    setState(() {
      _createSubjectError = null;
      _isCreatingSubmit = true;
    });
    try {
      final payload = <String, dynamic>{
        'subject': subject,
        'description': _createDescriptionController.text.trim(),
        'category': _createCategory,
        'priority': _createPriority,
        if (_createInstituteId != null && _createInstituteId!.isNotEmpty)
          'institute_id': _createInstituteId,
        if (_createRequestedById != null && _createRequestedById!.isNotEmpty)
          'requested_by_id': _createRequestedById
        else if (_currentActor?['id'] != null)
          'requested_by_id': _currentActor!['id'].toString(),
        if (_createAssignedToId != null && _createAssignedToId!.isNotEmpty)
          'assigned_to_id': _createAssignedToId,
      };
      final res = await ApiService().post(_ticketsBasePath, payload);
      if (res['success'] == true) {
        final createdId = res['data']?['id']?.toString();
        _createSubjectController.clear();
        _createDescriptionController.clear();
        setState(() {
          _createAssignedToId = null;
          _createPriority = 'Medium';
          _currentPage = 0;
        });
        await _fetchTickets(keepSelection: false);
        if (!mounted) return;
        dynamic createdRow;
        if (createdId != null) {
          createdRow = _tickets.firstWhere(
            (t) => t['id']?.toString() == createdId,
            orElse: () => null,
          );
        }
        if (createdRow != null) {
          _openTicketDetails(createdRow);
        } else {
          _closeDrawer();
        }
        _showSnack('Support ticket created successfully!', isSuccess: true);
      } else {
        _showSnack(res['detail']?.toString() ?? 'Failed to create ticket.',
            isError: true);
      }
    } catch (e) {
      _showSnack('Failed to create ticket: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isCreatingSubmit = false);
    }
  }

  Future<void> _bulkTicketAction(String action, {String? status}) async {
    if (_selectedTicketIds.isEmpty || _isBulkRunning) return;
    setState(() => _isBulkRunning = true);
    final ids = _selectedTicketIds.toList();
    try {
      final res = await ApiService().post('$_ticketsBasePath/bulk-action', {
        'ticket_ids': ids,
        'action': action,
        if (status != null) 'status': status,
      });
      if (res['success'] == true) {
        setState(() {
          _selectedTicketIds.clear();
          if (action == 'delete' &&
              _selectedTicket != null &&
              ids.contains(_selectedTicket['id']?.toString())) {
            _selectedTicket = null;
            _drawerMode = 'none';
          }
        });
        await _fetchTickets();
        _showSnack(
          'Updated ${ids.length} ticket${ids.length == 1 ? '' : 's'} (${status ?? action}).',
          isSuccess: true,
        );
      } else {
        _showSnack(res['detail']?.toString() ?? 'Bulk action failed.',
            isError: true);
      }
    } catch (e) {
      _showSnack('Bulk action failed: $e', isError: true);
    } finally {
      if (mounted) setState(() => _isBulkRunning = false);
    }
  }

  Future<void> _deleteTicket(String id) async {
    try {
      final res = await ApiService().delete('$_ticketsBasePath/$id');
      if (res['success'] == true) {
        setState(() {
          _selectedTicketIds.remove(id);
          if (_selectedTicket?['id']?.toString() == id) {
            _selectedTicket = null;
            _drawerMode = 'none';
          }
        });
        await _fetchTickets(keepSelection: false);
        _showSnack('Ticket deleted successfully!', isSuccess: true);
      } else {
        _showSnack(res['detail']?.toString() ?? 'Failed to delete ticket.',
            isError: true);
      }
    } catch (e) {
      _showSnack('Failed to delete ticket: $e', isError: true);
    }
  }

  String _csvCell(dynamic v) {
    final s = (v ?? '').toString().replaceAll('\r', ' ').replaceAll('\n', ' ');
    if (s.contains(',') || s.contains('"')) {
      return '"${s.replaceAll('"', '""')}"';
    }
    return s;
  }

  void _exportCsv() {
    if (_tickets.isEmpty) {
      _showSnack('No tickets to export.', isError: true);
      return;
    }
    final headers = [
      'Ticket Code',
      'Subject',
      'Category',
      'Priority',
      'Status',
      'Requested By',
      if (ApiService.isPlatformMode) 'Institution',
      'Assigned To',
      'SLA Due At',
      'Messages',
      'Notes',
      'Attachments',
      'Updated At',
    ];
    final buf = StringBuffer()..writeln(headers.map(_csvCell).join(','));
    for (final t in _tickets) {
      final req = (t['requested_by'] as Map?)?['full_name'] ?? '';
      final inst = (t['institute'] as Map?)?['name'] ?? t['institute_name'] ?? '';
      final asg = (t['assigned_to'] as Map?)?['full_name'] ?? 'Unassigned';
      buf.writeln([
        t['ticket_code'],
        t['subject'],
        t['category'],
        t['priority'],
        t['status'],
        req,
        if (ApiService.isPlatformMode) inst,
        asg,
        t['sla_due_at'],
        t['messages_count'] ?? 0,
        t['notes_count'] ?? 0,
        t['attachments_count'] ?? 0,
        t['updated_at'] ?? t['created_at'],
      ].map(_csvCell).join(','));
    }
    downloadFile(
      buf.toString(),
      'support_tickets_${DateTime.now().millisecondsSinceEpoch}.csv',
    );
    _showSnack('Exported ${_tickets.length} tickets to CSV.', isSuccess: true);
  }

  String _slaHintForPriority(String priority) {
    return switch (priority) {
      'Critical' => 'SLA target: 4 hours',
      'High' => 'SLA target: 8 hours',
      'Medium' => 'SLA target: 24 hours',
      _ => 'SLA target: 72 hours',
    };
  }

  ({String label, Color color, IconData icon, bool breached}) _computeSlaInfo(
      dynamic ticket) {
    final status = (ticket['status'] ?? 'Open').toString();
    final slaRaw = ticket['sla_due_at']?.toString();
    if (status == 'Resolved' || status == 'Closed') {
      return (
        label: status == 'Resolved' ? 'Resolved' : 'Closed',
        color: const Color(0xFF10B981),
        icon: Icons.verified_outlined,
        breached: false,
      );
    }
    if (slaRaw == null || slaRaw.isEmpty) {
      return (
        label: 'No SLA',
        color: const Color(0xFF64748B),
        icon: Icons.schedule_outlined,
        breached: false,
      );
    }
    final due = DateTime.tryParse(slaRaw);
    if (due == null) {
      return (
        label: '—',
        color: const Color(0xFF64748B),
        icon: Icons.schedule_outlined,
        breached: false,
      );
    }
    final diff = due.toUtc().difference(DateTime.now().toUtc());
    if (diff.isNegative) {
      final abs = diff.abs();
      final text = abs.inDays > 0
          ? 'Overdue ${abs.inDays}d ${abs.inHours % 24}h'
          : (abs.inHours > 0
              ? 'Overdue ${abs.inHours}h ${abs.inMinutes % 60}m'
              : 'Overdue ${abs.inMinutes.clamp(1, 59)}m');
      return (
        label: text,
        color: const Color(0xFFEF4444),
        icon: Icons.warning_amber_rounded,
        breached: true,
      );
    }
    if (diff.inHours < 2) {
      final mins = diff.inMinutes.clamp(1, 119);
      return (
        label: mins >= 60 ? '${diff.inHours}h ${mins % 60}m left' : '${mins}m left',
        color: const Color(0xFFF59E0B),
        icon: Icons.timer_outlined,
        breached: false,
      );
    }
    final text = diff.inDays > 0
        ? '${diff.inDays}d ${diff.inHours % 24}h left'
        : '${diff.inHours}h left';
    return (
      label: text,
      color: const Color(0xFF10B981),
      icon: Icons.schedule_rounded,
      breached: false,
    );
  }

  // ===========================================================
  // BUILD
  // ===========================================================

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final bgColor = isDark ? const Color(0xFF0B0F19) : const Color(0xFFF8FAFC);

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.escape): _closeDrawer,
      },
      child: Focus(
        focusNode: _drawerFocusNode,
        autofocus: false,
        child: Scaffold(
          backgroundColor: bgColor,
          body: LayoutBuilder(
            builder: (context, constraints) {
              final maxW = constraints.maxWidth;
              final isMobile = maxW < 640;
              final drawerOpen = _drawerMode != 'none';
              final drawerWidth = isMobile
                  ? maxW
                  : (maxW * 0.48).clamp(440.0, 560.0);

              return Stack(
                children: [
                  // FULL-WIDTH TOP-ALIGNED MAIN WORKSPACE
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.topCenter,
                      child: SingleChildScrollView(
                        padding: EdgeInsets.all(isMobile ? 16 : 24),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildHeader(theme, isDark, isMobile),
                            const SizedBox(height: 20),
                            _buildMetricsGrid(theme, isDark, maxW - (isMobile ? 32 : 48)),
                            const SizedBox(height: 20),
                            _buildFiltersRow(theme, isDark),
                            if (_selectedTicketIds.isNotEmpty) ...[
                              const SizedBox(height: 12),
                              _buildBulkActionsBar(theme, isDark),
                            ],
                            if (_loadError != null) ...[
                              const SizedBox(height: 12),
                              _buildErrorBanner(isDark),
                            ],
                            const SizedBox(height: 16),
                            _buildTicketsTable(theme, isDark),
                            const SizedBox(height: 16),
                            _buildPaginationFooter(theme, isDark),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // BACKDROP SCRIM (visible only when drawer is open)
                  Positioned.fill(
                    child: IgnorePointer(
                      ignoring: !drawerOpen,
                      child: AnimatedOpacity(
                        opacity: drawerOpen ? 1.0 : 0.0,
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOut,
                        child: GestureDetector(
                          key: const Key('support_drawer_scrim'),
                          onTap: _closeDrawer,
                          child: Container(
                            color: Colors.black.withValues(alpha: isDark ? 0.55 : 0.32),
                          ),
                        ),
                      ),
                    ),
                  ),

                  // ANIMATED RIGHT-SIDE SLIDE-OVER DRAWER
                  AnimatedPositioned(
                    duration: const Duration(milliseconds: 240),
                    curve: Curves.easeOutCubic,
                    top: 0,
                    bottom: 0,
                    right: drawerOpen ? 0 : -drawerWidth - 24,
                    width: drawerWidth,
                    child: IgnorePointer(
                      ignoring: !drawerOpen,
                      child: Material(
                        key: const Key('support_slide_over_drawer'),
                        elevation: 20,
                        color: isDark ? const Color(0xFF0F172A) : Colors.white,
                        child: Container(
                          decoration: BoxDecoration(
                            border: Border(
                              left: BorderSide(
                                color: isDark
                                    ? Colors.white12
                                    : const Color(0xFFE2E8F0),
                              ),
                            ),
                          ),
                          child: SafeArea(
                            left: false,
                            child: _drawerMode == 'create'
                                ? _buildCreateTicketForm(theme, isDark)
                                : _buildDetailsPanel(theme, isDark),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }

  // ===========================================================
  // HEADER & KPI GRID
  // ===========================================================

  Widget _buildHeader(ThemeData theme, bool isDark, bool isMobile) {
    final subtitle = ApiService.isPlatformMode
        ? 'Track, triage, and resolve technical issues across all institutions with SLA visibility.'
        : 'Manage and resolve technical support tickets for your institute.';

    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      runSpacing: 12,
      spacing: 16,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: isMobile ? double.infinity : 640),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Icon(
                  Icons.support_agent_rounded,
                  color: theme.colorScheme.primary,
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'IT Support Tickets',
                      style: theme.textTheme.headlineSmall?.copyWith(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Outfit',
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: isDark
                            ? const Color(0xFF94A3B8)
                            : const Color(0xFF64748B),
                        fontSize: 13,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Wrap(
          spacing: 10,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Tooltip(
              message: 'Refresh tickets',
              child: OutlinedButton.icon(
                onPressed: _isLoading ? null : () => _fetchTickets(),
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: const Text('Refresh', style: TextStyle(fontSize: 12)),
                style: OutlinedButton.styleFrom(
                  foregroundColor:
                      isDark ? Colors.white70 : const Color(0xFF334155),
                  side: BorderSide(
                      color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                ),
              ),
            ),
            OutlinedButton.icon(
              onPressed: _tickets.isEmpty ? null : _exportCsv,
              icon: const Icon(Icons.download_rounded, size: 16),
              label: const Text('Export CSV', style: TextStyle(fontSize: 12)),
              style: OutlinedButton.styleFrom(
                foregroundColor:
                    isDark ? Colors.white70 : const Color(0xFF334155),
                side: BorderSide(
                    color: isDark ? Colors.white12 : const Color(0xFFCBD5E1)),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
              ),
            ),
            if (_canCreateTicket(UnifiedRbacAccessor.watch(ref)))
              ElevatedButton.icon(
                key: const Key('support_new_ticket_btn'),
                onPressed: _openCreateDrawer,
                icon: const Icon(Icons.add_rounded, size: 18, color: Colors.white),
                label: const Text(
                  'New Ticket',
                  style:
                      TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 12),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  elevation: 0,
                ),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildMetricsGrid(ThemeData theme, bool isDark, double availableWidth) {
    final cardStats = <Map<String, dynamic>>[
      {
        'title': 'Total Tickets',
        'key': 'total',
        'statusFilter': 'All Status',
        'icon': Icons.all_inbox_rounded,
        'color': theme.colorScheme.primary,
      },
      {
        'title': 'Open',
        'key': 'open',
        'statusFilter': 'Open',
        'icon': Icons.folder_open_rounded,
        'color': const Color(0xFF3B82F6),
      },
      {
        'title': 'In Progress',
        'key': 'in_progress',
        'statusFilter': 'In Progress',
        'icon': Icons.loop_rounded,
        'color': const Color(0xFF8B5CF6),
      },
      {
        'title': 'Pending User',
        'key': 'pending',
        'statusFilter': 'Pending User',
        'icon': Icons.hourglass_bottom_rounded,
        'color': const Color(0xFFF59E0B),
      },
      {
        'title': 'Escalated',
        'key': 'escalated',
        'statusFilter': 'Escalated',
        'icon': Icons.priority_high_rounded,
        'color': const Color(0xFFEF4444),
      },
      {
        'title': 'Resolved',
        'key': 'resolved',
        'statusFilter': 'Resolved',
        'icon': Icons.check_circle_outline_rounded,
        'color': const Color(0xFF10B981),
      },
      {
        'title': 'Closed',
        'key': 'closed',
        'statusFilter': 'Closed',
        'icon': Icons.task_alt_rounded,
        'color': const Color(0xFF64748B),
      },
    ];

    const double spacing = 12;
    final int cols = availableWidth >= 1120
        ? 7
        : (availableWidth >= 680 ? 4 : 2);
    final double cardWidth =
        ((availableWidth - (cols - 1) * spacing) / cols).floorToDouble();

    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children: cardStats.map((item) {
        final statKey = item['key'] as String;
        final statusFilter = item['statusFilter'] as String;
        final statData = _stats[statKey];
        final int value = statData is Map
            ? (int.tryParse(statData['value']?.toString() ?? '0') ?? 0)
            : 0;
        final Color accent = item['color'] as Color;
        final bool isActive = _selectedStatus == statusFilter &&
            (statusFilter != 'All Status' || _selectedStatus == 'All Status');
        final bool highlight =
            statusFilter == 'All Status' ? _selectedStatus == 'All Status' : isActive;

        return SizedBox(
          width: cardWidth,
          child: InkWell(
            key: Key('support_kpi_$statKey'),
            borderRadius: BorderRadius.circular(12),
            onTap: () {
              setState(() {
                _selectedStatus =
                    (_selectedStatus == statusFilter && statusFilter != 'All Status')
                        ? 'All Status'
                        : statusFilter;
                _currentPage = 0;
              });
              _fetchTickets();
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
              decoration: BoxDecoration(
                color: highlight
                    ? accent.withValues(alpha: isDark ? 0.14 : 0.08)
                    : (isDark ? const Color(0xFF131B2E) : Colors.white),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: highlight
                      ? accent.withValues(alpha: 0.7)
                      : (isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
                  width: highlight ? 1.5 : 1,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          item['title'] as String,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: isDark
                                ? Colors.white60
                                : const Color(0xFF64748B),
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.all(5),
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        child: Icon(item['icon'] as IconData,
                            color: accent, size: 14),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        value.toString(),
                        style: TextStyle(
                          color: isDark
                              ? Colors.white
                              : const Color(0xFF0F172A),
                          fontSize: 22,
                          fontWeight: FontWeight.w800,
                          fontFamily: 'Outfit',
                        ),
                      ),
                      if (highlight && statusFilter != 'All Status')
                        Text(
                          'Filtered',
                          style: TextStyle(
                            color: accent,
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      }).toList(),
    );
  }

  // ===========================================================
  // FILTERS & BULK BAR
  // ===========================================================

  Widget _buildFiltersRow(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131B2E) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 10,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 220, maxWidth: 340),
            child: Container(
              decoration: BoxDecoration(
                color: isDark
                    ? Colors.white.withValues(alpha: 0.03)
                    : const Color(0xFFF8FAFC),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                    color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
              ),
              child: TextField(
                controller: _searchController,
                style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontSize: 12),
                onChanged: _onSearchChanged,
                decoration: InputDecoration(
                  hintText: 'Search ID, subject, description...',
                  hintStyle:
                      const TextStyle(color: Color(0xFF64748B), fontSize: 12),
                  prefixIcon: const Icon(Icons.search_rounded,
                      color: Color(0xFF64748B), size: 17),
                  suffixIcon: _searchController.text.isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.close_rounded, size: 15),
                          onPressed: () {
                            _searchDebounce?.cancel();
                            _searchController.clear();
                            setState(() {
                              _searchQuery = '';
                              _currentPage = 0;
                            });
                            _fetchTickets();
                          },
                        )
                      : null,
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(vertical: 11),
                ),
              ),
            ),
          ),
          _buildDropdownFilter(
            _selectedStatus,
            ['All Status', ..._statuses],
            (val) {
              setState(() {
                _selectedStatus = val!;
                _currentPage = 0;
              });
              _fetchTickets();
            },
            theme,
            isDark,
          ),
          _buildDropdownFilter(
            _selectedPriority,
            ['All Priorities', ..._priorities],
            (val) {
              setState(() {
                _selectedPriority = val!;
                _currentPage = 0;
              });
              _fetchTickets();
            },
            theme,
            isDark,
          ),
          _buildDropdownFilter(
            _selectedCategory,
            ['All Categories', ..._categories],
            (val) {
              setState(() {
                _selectedCategory = val!;
                _currentPage = 0;
              });
              _fetchTickets();
            },
            theme,
            isDark,
          ),
          if (ApiService.isPlatformMode)
            _buildDropdownFilter(
              _selectedInstitution,
              ['All Institutions', ..._institutes.map((s) => s['id'].toString())],
              (val) {
                setState(() {
                  _selectedInstitution = val!;
                  _currentPage = 0;
                });
                _fetchTickets();
              },
              theme,
              isDark,
              displayMapper: (val) {
                if (val == 'All Institutions') return val;
                final sch = _institutes.firstWhere(
                  (s) => s['id']?.toString() == val,
                  orElse: () => null,
                );
                return sch != null ? sch['name'].toString() : val;
              },
            ),
          if (_hasActiveFilters)
            TextButton.icon(
              onPressed: _clearFilters,
              icon: const Icon(Icons.filter_alt_off_rounded, size: 15),
              label: const Text('Clear Filters',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
            ),
        ],
      ),
    );
  }

  Widget _buildBulkActionsBar(ThemeData theme, bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.primary.withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
            color: theme.colorScheme.primary.withValues(alpha: 0.35)),
      ),
      child: Wrap(
        spacing: 10,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.spaceBetween,
        children: [
          Text(
            '${_selectedTicketIds.length} ticket${_selectedTicketIds.length == 1 ? '' : 's'} selected',
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 12,
              color: isDark ? Colors.white : const Color(0xFF0F172A),
            ),
          ),
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              if (_canUpdateTicket(UnifiedRbacAccessor.read(ref))) ...[
                OutlinedButton.icon(
                  onPressed: _isBulkRunning
                      ? null
                      : () => _bulkTicketAction('status', status: 'In Progress'),
                  icon: const Icon(Icons.loop_rounded, size: 14),
                  label: const Text('In Progress', style: TextStyle(fontSize: 11)),
                ),
                OutlinedButton.icon(
                  onPressed: _isBulkRunning
                      ? null
                      : () => _bulkTicketAction('status', status: 'Resolved'),
                  icon: const Icon(Icons.check_circle_outline_rounded, size: 14),
                  label: const Text('Resolve', style: TextStyle(fontSize: 11)),
                ),
                OutlinedButton.icon(
                  onPressed: _isBulkRunning
                      ? null
                      : () => _bulkTicketAction('status', status: 'Closed'),
                  icon: const Icon(Icons.task_alt_rounded, size: 14),
                  label: const Text('Close', style: TextStyle(fontSize: 11)),
                ),
              ],
              if (_canDeleteTicket(UnifiedRbacAccessor.read(ref)))
                OutlinedButton.icon(
                  onPressed: _isBulkRunning ? null : _showConfirmBulkDeleteDialog,
                  icon: const Icon(Icons.delete_outline_rounded,
                      size: 14, color: Colors.redAccent),
                  label: const Text('Delete',
                      style: TextStyle(fontSize: 11, color: Colors.redAccent)),
                ),
              TextButton(
                onPressed: () => setState(() => _selectedTicketIds.clear()),
                child: const Text('Clear', style: TextStyle(fontSize: 11)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildErrorBanner(bool isDark) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFFEF4444).withValues(alpha: isDark ? 0.14 : 0.08),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: const Color(0xFFEF4444).withValues(alpha: 0.4)),
      ),
      child: Row(
        children: [
          const Icon(Icons.error_outline_rounded,
              color: Color(0xFFEF4444), size: 18),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              _loadError ?? 'Failed to load tickets.',
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF7F1D1D),
                fontSize: 12,
              ),
            ),
          ),
          TextButton.icon(
            onPressed: () => _fetchTickets(),
            icon: const Icon(Icons.refresh_rounded, size: 15),
            label: const Text('Retry', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildDropdownFilter(
    String value,
    List<String> items,
    void Function(String?) onChanged,
    ThemeData theme,
    bool isDark, {
    String Function(String)? displayMapper,
  }) {
    final safeValue =
        items.contains(value) ? value : (items.isNotEmpty ? items.first : value);
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: isDark
            ? Colors.white.withValues(alpha: 0.03)
            : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: safeValue,
          dropdownColor: theme.cardColor,
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
          icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 16),
          onChanged: onChanged,
          items: items.map((String item) {
            return DropdownMenuItem<String>(
              value: item,
              child: Text(displayMapper != null ? displayMapper(item) : item),
            );
          }).toList(),
        ),
      ),
    );
  }

  // ===========================================================
  // FULL-WIDTH DATA TABLE
  // ===========================================================

  Widget _buildTicketsTable(ThemeData theme, bool isDark) {
    if (_isLoading && _tickets.isEmpty) {
      return Container(
        height: 280,
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF131B2E) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
        child: const Center(child: CircularProgressIndicator()),
      );
    }

    if (_tickets.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 56, horizontal: 24),
        decoration: BoxDecoration(
          color: isDark ? const Color(0xFF131B2E) : Colors.white,
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
              color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.08),
                shape: BoxShape.circle,
              ),
              child: Icon(
                Icons.inbox_outlined,
                color: theme.colorScheme.primary,
                size: 36,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              _hasActiveFilters
                  ? 'No tickets match your filters'
                  : 'No support tickets yet',
              style: TextStyle(
                color: isDark ? Colors.white : const Color(0xFF0F172A),
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              _hasActiveFilters
                  ? 'Try adjusting or clearing your search and filter criteria.'
                  : 'Create a ticket to start tracking IT support requests and SLAs.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: isDark ? Colors.white54 : const Color(0xFF64748B),
                fontSize: 12,
              ),
            ),
            const SizedBox(height: 18),
            Wrap(
              spacing: 10,
              runSpacing: 8,
              alignment: WrapAlignment.center,
              children: [
                if (_hasActiveFilters)
                  OutlinedButton.icon(
                    onPressed: _clearFilters,
                    icon: const Icon(Icons.filter_alt_off_rounded, size: 16),
                    label: const Text('Clear Filters'),
                  ),
                ElevatedButton.icon(
                  onPressed: _openCreateDrawer,
                  icon: const Icon(Icons.add_rounded,
                      size: 16, color: Colors.white),
                  label: const Text('Create Ticket',
                      style: TextStyle(color: Colors.white)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: theme.colorScheme.primary,
                    elevation: 0,
                  ),
                ),
              ],
            ),
          ],
        ),
      );
    }

    final headingStyle = TextStyle(
      fontWeight: FontWeight.bold,
      fontSize: 11,
      color: isDark ? Colors.white70 : const Color(0xFF334155),
    );
    final allSelected = _tickets.isNotEmpty &&
        _tickets.every((t) => _selectedTicketIds.contains(t['id']?.toString()));

    return Container(
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF131B2E) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          return Column(
            children: [
              if (_isLoading)
                const LinearProgressIndicator(minHeight: 2),
              SizedBox(
                width: constraints.maxWidth,
                child: DesktopHorizontalScrollbar(
                  controller: _horizontalScrollController,
                  trackVisibility: true,
                  child: SingleChildScrollView(
                    controller: _horizontalScrollController,
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minWidth: constraints.maxWidth > 1180
                            ? constraints.maxWidth
                            : 1180,
                      ),
                      child: ResizableDataTable(
                        storageKey: 'support_tickets_grid_v2',
                        showCheckboxColumn: true,
                        onSelectAll: (checked) {
                          setState(() {
                            if (checked == true) {
                              for (final t in _tickets) {
                                final id = t['id']?.toString();
                                if (id != null && id.isNotEmpty) {
                                  _selectedTicketIds.add(id);
                                }
                              }
                            } else {
                              _selectedTicketIds.clear();
                            }
                          });
                        },
                        columnSpacing: 20,
                        headingRowHeight: 46,
                        dataRowMinHeight: 64,
                        dataRowMaxHeight: 80,
                        sortColumnIndex: _ticketSortColIndex,
                        sortAscending: _sortDir == 'ASC',
                        columns: [
                          DataColumn(
                            label: Text('Ticket ID', style: headingStyle),
                            onSort: (_, asc) =>
                                _onSortTickets('ticket_number', asc),
                          ),
                          DataColumn(
                            label: Text('Subject', style: headingStyle),
                            onSort: (_, asc) => _onSortTickets('subject', asc),
                          ),
                          DataColumn(
                            label: Text('Priority', style: headingStyle),
                            onSort: (_, asc) => _onSortTickets('priority', asc),
                          ),
                          DataColumn(
                            label: Text('Requested By', style: headingStyle),
                            onSort: (_, asc) =>
                                _onSortTickets('requested_by', asc),
                          ),
                          if (ApiService.isPlatformMode)
                            DataColumn(
                              label: Text('Institution', style: headingStyle),
                              onSort: (_, asc) =>
                                  _onSortTickets('institute_name', asc),
                            ),
                          DataColumn(
                            label: Text('Assignee', style: headingStyle),
                            onSort: (_, asc) =>
                                _onSortTickets('assigned_to', asc),
                          ),
                          DataColumn(
                            label: Text('Status', style: headingStyle),
                            onSort: (_, asc) => _onSortTickets('status', asc),
                          ),
                          DataColumn(
                            label: Text('SLA', style: headingStyle),
                            onSort: (_, asc) =>
                                _onSortTickets('sla_due_at', asc),
                          ),
                          DataColumn(
                            label: Text('Updated On', style: headingStyle),
                            onSort: (_, asc) =>
                                _onSortTickets('updated_at', asc),
                          ),
                          DataColumn(
                              label: Text('Actions', style: headingStyle)),
                        ],
                        rows: _tickets.map((ticket) {
                          final tid = ticket['id']?.toString() ?? '';
                          final isRowSelected =
                              _selectedTicketIds.contains(tid) ||
                                  (allSelected && tid.isNotEmpty);
                          final isDrawerActive = _drawerMode == 'details' &&
                              _selectedTicket?['id']?.toString() == tid;
                          final reqUser =
                              ticket['requested_by'] as Map? ?? const {};
                          final assignedUser = ticket['assigned_to'] as Map?;
                          final institute =
                              ticket['institute'] as Map? ?? const {};
                          final msgCount = int.tryParse(
                                  ticket['messages_count']?.toString() ?? '0') ??
                              0;
                          final attCount = int.tryParse(
                                  ticket['attachments_count']?.toString() ??
                                      '0') ??
                              0;
                          final sla = _computeSlaInfo(ticket);
                          final updatedRaw = (ticket['updated_at'] ??
                                  ticket['created_at'] ??
                                  '')
                              .toString();
                          final formattedDate = updatedRaw.isNotEmpty
                              ? DateFormatter.formatDateTime(updatedRaw,
                                  separator: '\n', fallback: updatedRaw)
                              : '—';
                          final ticketCode =
                              (ticket['ticket_code'] ?? '').toString();

                          return DataRow(
                            selected: isRowSelected,
                            color: WidgetStateProperty.resolveWith((states) {
                              if (isDrawerActive) {
                                return theme.colorScheme.primary
                                    .withValues(alpha: isDark ? 0.14 : 0.08);
                              }
                              return null;
                            }),
                            onSelectChanged: (checked) {
                              setState(() {
                                if (checked == true) {
                                  _selectedTicketIds.add(tid);
                                } else {
                                  _selectedTicketIds.remove(tid);
                                }
                              });
                            },
                            cells: [
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      ticketCode,
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 11,
                                        color: theme.colorScheme.primary,
                                      ),
                                    ),
                                    const SizedBox(width: 4),
                                    InkWell(
                                      onTap: () => _copyToClipboard(
                                          ticketCode, 'Ticket ID'),
                                      child: Icon(
                                        Icons.copy_rounded,
                                        size: 13,
                                        color: isDark
                                            ? Colors.white38
                                            : const Color(0xFF94A3B8),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(
                                      minWidth: 220, maxWidth: 320),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      Text(
                                        (ticket['subject'] ?? '').toString(),
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white
                                              : const Color(0xFF0F172A),
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2),
                                            decoration: BoxDecoration(
                                              color: theme.colorScheme.primary
                                                  .withValues(alpha: 0.1),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: Text(
                                              (ticket['category'] ?? 'Others')
                                                  .toString(),
                                              style: TextStyle(
                                                color:
                                                    theme.colorScheme.primary,
                                                fontSize: 9,
                                                fontWeight: FontWeight.bold,
                                              ),
                                            ),
                                          ),
                                          if (msgCount > 0) ...[
                                            const SizedBox(width: 6),
                                            Icon(Icons.chat_bubble_outline_rounded,
                                                size: 11,
                                                color: isDark
                                                    ? Colors.white38
                                                    : const Color(0xFF94A3B8)),
                                            const SizedBox(width: 2),
                                            Text(
                                              '$msgCount',
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Color(0xFF64748B)),
                                            ),
                                          ],
                                          if (attCount > 0) ...[
                                            const SizedBox(width: 6),
                                            Icon(Icons.attach_file_rounded,
                                                size: 11,
                                                color: isDark
                                                    ? Colors.white38
                                                    : const Color(0xFF94A3B8)),
                                            Text(
                                              '$attCount',
                                              style: const TextStyle(
                                                  fontSize: 10,
                                                  color: Color(0xFF64748B)),
                                            ),
                                          ],
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                _buildPriorityBadge(
                                    (ticket['priority'] ?? 'Low').toString()),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                _buildUserChip(reqUser, isDark, theme),
                              ),
                              if (ApiService.isPlatformMode)
                                DataCell(
                                  onTap: () => _openTicketDetails(ticket),
                                  ConstrainedBox(
                                    constraints: const BoxConstraints(
                                        minWidth: 130, maxWidth: 180),
                                    child: Text(
                                      (institute['name'] ??
                                              ticket['institute_name'] ??
                                              'Global System')
                                          .toString(),
                                      style: TextStyle(
                                        color: isDark
                                            ? Colors.white70
                                            : const Color(0xFF334155),
                                        fontSize: 11,
                                      ),
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                assignedUser != null &&
                                        (assignedUser['full_name'] ?? '')
                                            .toString()
                                            .isNotEmpty
                                    ? _buildUserChip(assignedUser, isDark, theme,
                                        showRole: false)
                                    : Text(
                                        'Unassigned',
                                        style: TextStyle(
                                          color: isDark
                                              ? Colors.white38
                                              : const Color(0xFF94A3B8),
                                          fontSize: 11,
                                          fontStyle: FontStyle.italic,
                                        ),
                                      ),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                _buildStatusBadge(
                                    (ticket['status'] ?? 'Open').toString()),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  decoration: BoxDecoration(
                                    color: sla.color.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(sla.icon,
                                          size: 12, color: sla.color),
                                      const SizedBox(width: 4),
                                      Text(
                                        sla.label,
                                        style: TextStyle(
                                          color: sla.color,
                                          fontSize: 10,
                                          fontWeight: FontWeight.bold,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                              DataCell(
                                onTap: () => _openTicketDetails(ticket),
                                Text(
                                  formattedDate,
                                  style: const TextStyle(
                                    color: Color(0xFF64748B),
                                    fontSize: 10,
                                  ),
                                ),
                              ),
                              DataCell(
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Tooltip(
                                      message: 'View Details',
                                      child: IconButton(
                                        icon: Icon(
                                          Icons.open_in_new_rounded,
                                          color: theme.colorScheme.primary,
                                          size: 17,
                                        ),
                                        onPressed: () =>
                                            _openTicketDetails(ticket),
                                      ),
                                    ),
                                    if (_canDeleteTicket(UnifiedRbacAccessor.read(ref)))
                                      Tooltip(
                                        message: 'Delete Ticket',
                                        child: IconButton(
                                          icon: const Icon(
                                            Icons.delete_outline_rounded,
                                            color: Colors.redAccent,
                                            size: 17,
                                          ),
                                          onPressed: () =>
                                              _showConfirmDeleteDialog(tid),
                                        ),
                                      ),
                                  ],
                                ),
                              ),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildUserChip(Map user, bool isDark, ThemeData theme,
      {bool showRole = true}) {
    final name = (user['full_name'] ?? 'Unknown User').toString();
    final role = (user['role'] ?? 'USER').toString().toUpperCase();
    final avatarUrl = AppConfig.resolveUrl(user['avatar_url']?.toString());
    final initial = name.trim().isNotEmpty ? name.trim()[0].toUpperCase() : 'U';

    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 120, maxWidth: 180),
      child: Row(
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor: theme.colorScheme.primary,
            backgroundImage:
                avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
            child: avatarUrl.isEmpty
                ? Text(
                    initial,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 9,
                      fontWeight: FontWeight.bold,
                    ),
                  )
                : null,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  name,
                  style: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xFF0F172A),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                if (showRole)
                  Text(
                    role,
                    style:
                        const TextStyle(color: Color(0xFF64748B), fontSize: 8),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPriorityBadge(String priority) {
    Color color = const Color(0xFF10B981);
    IconData icon = Icons.arrow_downward_rounded;

    switch (priority) {
      case 'Critical':
        color = const Color(0xFFB91C1C);
        icon = Icons.local_fire_department_rounded;
        break;
      case 'High':
        color = const Color(0xFFEF4444);
        icon = Icons.priority_high_rounded;
        break;
      case 'Medium':
        color = const Color(0xFFF59E0B);
        icon = Icons.drag_handle_rounded;
        break;
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: priority == 'Critical' ? 0.16 : 0.11),
        borderRadius: BorderRadius.circular(6),
        border: priority == 'Critical'
            ? Border.all(color: color.withValues(alpha: 0.45))
            : null,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: color),
          const SizedBox(width: 4),
          Text(
            priority,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusBadge(String status) {
    final Color color = switch (status) {
      'Open' => const Color(0xFF3B82F6),
      'In Progress' => const Color(0xFF8B5CF6),
      'Pending User' => const Color(0xFFF59E0B),
      'Escalated' => const Color(0xFFEF4444),
      'Resolved' => const Color(0xFF10B981),
      'Closed' => const Color(0xFF64748B),
      _ => const Color(0xFF3B82F6),
    };

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 5),
          Text(
            status,
            style: TextStyle(
              color: color,
              fontSize: 10,
              fontWeight: FontWeight.bold,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPaginationFooter(ThemeData theme, bool isDark) {
    return AppPaginationBar(
      currentPage: _currentPage + 1,
      totalItems: _totalRecords,
      pageSize: _pageSize,
      pageSizes: const [5, 10, 20, 50],
      itemLabel: 'tickets',
      showContainer: false,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 4),
      onPageChanged: (page1Based) {
        setState(() => _currentPage = page1Based - 1);
        _fetchTickets();
      },
      onPageSizeChanged: (val) {
        setState(() {
          _pageSize = val;
          _currentPage = 0;
        });
        _fetchTickets();
      },
    );
  }

  // ===========================================================
  // RIGHT-SIDE SLIDE-OVER DRAWER: TICKET DETAILS
  // ===========================================================

  Widget _buildDetailsPanel(ThemeData theme, bool isDark) {
    if (_selectedTicket == null) {
      return const SizedBox.shrink();
    }

    final reqUser = _selectedTicket['requested_by'] as Map? ?? const {};
    final institute = _selectedTicket['institute'] as Map? ?? const {};
    final assignedUser = _selectedTicket['assigned_to'] as Map?;
    final ticketCode = (_selectedTicket['ticket_code'] ?? '').toString();
    final status = (_selectedTicket['status'] ?? 'Open').toString();
    final isResolvedOrClosed = status == 'Resolved' || status == 'Closed';
    final sla = _computeSlaInfo(_selectedTicket);
    final convCount =
        _messages.where((m) => m['message_type'] != 'note').length;
    final noteCount =
        _messages.where((m) => m['message_type'] == 'note').length;
    final attCount = _attachments.length;
    final dividerColor = isDark ? Colors.white10 : const Color(0xFFE2E8F0);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sticky Drawer Header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      borderRadius: BorderRadius.circular(6),
                      onTap: () => _copyToClipboard(ticketCode, 'Ticket ID'),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.primary.withValues(alpha: 0.1),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              ticketCode,
                              style: TextStyle(
                                color: theme.colorScheme.primary,
                                fontWeight: FontWeight.w800,
                                fontSize: 12,
                              ),
                            ),
                            const SizedBox(width: 5),
                            Icon(Icons.copy_rounded,
                                size: 12, color: theme.colorScheme.primary),
                          ],
                        ),
                      ),
                    ),
                    _buildStatusBadge(status),
                  ],
                ),
              ),
              if (_canUpdateTicket(UnifiedRbacAccessor.read(ref)))
                TextButton.icon(
                  onPressed: () => _updateTicketField(
                    {'status': isResolvedOrClosed ? 'In Progress' : 'Resolved'},
                    isResolvedOrClosed
                        ? 'Ticket reopened to In Progress.'
                        : 'Ticket marked Resolved.',
                  ),
                  icon: Icon(
                    isResolvedOrClosed
                        ? Icons.replay_rounded
                        : Icons.check_circle_outline_rounded,
                    size: 15,
                    color: isResolvedOrClosed
                        ? const Color(0xFFF59E0B)
                        : const Color(0xFF10B981),
                  ),
                  label: Text(
                    isResolvedOrClosed ? 'Reopen' : 'Resolve',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: isResolvedOrClosed
                          ? const Color(0xFFF59E0B)
                          : const Color(0xFF10B981),
                    ),
                  ),
                ),
              if (_canDeleteTicket(UnifiedRbacAccessor.read(ref)))
                Tooltip(
                  message: 'Delete ticket',
                  child: IconButton(
                    icon: const Icon(Icons.delete_outline_rounded,
                        color: Colors.redAccent, size: 19),
                    onPressed: () => _showConfirmDeleteDialog(
                        _selectedTicket['id'].toString()),
                  ),
                ),
              Tooltip(
                message: 'Close (Esc)',
                child: IconButton(
                  key: const Key('support_drawer_close_btn'),
                  icon: const Icon(Icons.close_rounded, size: 20),
                  onPressed: _closeDrawer,
                ),
              ),
            ],
          ),
        ),

        // Scrollable Details Body + Tabs
        Expanded(
          child: NestedScrollView(
            headerSliverBuilder: (context, innerBoxIsScrolled) => [
              SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 20, 14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            (_selectedTicket['subject'] ?? '').toString(),
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                              fontSize: 18,
                              fontWeight: FontWeight.w800,
                              fontFamily: 'Outfit',
                            ),
                          ),
                          if ((_selectedTicket['description'] ?? '')
                              .toString()
                              .isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              _selectedTicket['description'].toString(),
                              style: TextStyle(
                                color: isDark
                                    ? const Color(0xFFCBD5E1)
                                    : const Color(0xFF475569),
                                fontSize: 12.5,
                                height: 1.45,
                              ),
                            ),
                          ],
                          const SizedBox(height: 12),
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 7),
                            decoration: BoxDecoration(
                              color: sla.color.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color: sla.color.withValues(alpha: 0.3)),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(sla.icon, size: 14, color: sla.color),
                                const SizedBox(width: 6),
                                Text(
                                  sla.label,
                                  style: TextStyle(
                                    color: sla.color,
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                                if (_selectedTicket['created_at'] != null) ...[
                                  Text(
                                    '  •  Opened ${DateFormatter.formatShortDateTime(_selectedTicket['created_at'].toString(), fallback: '')}',
                                    style: const TextStyle(
                                      color: Color(0xFF64748B),
                                      fontSize: 10,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: dividerColor),

                    // Editable Metadata Grid
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 14),
                      child: Column(
                        children: [
                          _buildDetailAttributeRow(
                            'Requested By',
                            (reqUser['full_name'] ?? 'Unknown User').toString(),
                            isDark,
                          ),
                          _buildDetailAttributeRow(
                            'Institution',
                            (institute['name'] ??
                                    _selectedTicket['institute_name'] ??
                                    'Global System')
                                .toString(),
                            isDark,
                          ),
                          _buildDetailAttributeRowWidget(
                            'Category',
                            Builder(builder: (context) {
                              final rawCat =
                                  _selectedTicket['category']?.toString() ??
                                      'Others';
                              final safeCat = _categories.contains(rawCat)
                                  ? rawCat
                                  : _categories.first;
                              return DropdownButtonHideUnderline(
                                child: AppSearchableDropdown<String>
                                    .fromMenuItems(
                                  value: safeCat,
                                  isDense: true,
                                  dropdownColor: theme.cardColor,
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  onChanged: (val) {
                                    if (val != null) {
                                      _updateTicketField(
                                        {'category': val},
                                        'Category updated to $val.',
                                      );
                                    }
                                  },
                                  items: _categories
                                      .map((c) => DropdownMenuItem<String>(
                                          value: c, child: Text(c)))
                                      .toList(),
                                ),
                              );
                            }),
                            isDark,
                          ),
                          _buildDetailAttributeRowWidget(
                            'Priority',
                            Builder(builder: (context) {
                              final rawPri =
                                  _selectedTicket['priority']?.toString() ??
                                      'Medium';
                              final safePri = _priorities.contains(rawPri)
                                  ? rawPri
                                  : _priorities.first;
                              return DropdownButtonHideUnderline(
                                child: AppSearchableDropdown<String>
                                    .fromMenuItems(
                                  value: safePri,
                                  isDense: true,
                                  dropdownColor: theme.cardColor,
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  onChanged: (val) {
                                    if (val != null) {
                                      _updateTicketField(
                                        {'priority': val},
                                        'Priority updated to $val (SLA recalculated).',
                                      );
                                    }
                                  },
                                  items: _priorities
                                      .map((p) => DropdownMenuItem<String>(
                                          value: p, child: Text(p)))
                                      .toList(),
                                ),
                              );
                            }),
                            isDark,
                          ),
                          _buildDetailAttributeRowWidget(
                            'Assigned To',
                            Builder(builder: (context) {
                              final assignedId = assignedUser?['id']?.toString() ??
                                  _selectedTicket['assigned_to_id']?.toString();
                              final userExists = assignedId != null &&
                                  _users.any((u) =>
                                      u['id']?.toString() == assignedId);
                              final safeAssignedValue =
                                  userExists ? assignedId : 'unassigned';
                              return DropdownButtonHideUnderline(
                                child: AppSearchableDropdown<String>
                                    .fromMenuItems(
                                  value: safeAssignedValue,
                                  isDense: true,
                                  dropdownColor: theme.cardColor,
                                  style: TextStyle(
                                    color: isDark
                                        ? Colors.white
                                        : const Color(0xFF0F172A),
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                  onChanged: (val) {
                                    final next =
                                        val == 'unassigned' ? '' : (val ?? '');
                                    _updateTicketField(
                                      {'assigned_to_id': next},
                                      next.isEmpty
                                          ? 'Assignee cleared.'
                                          : 'Ticket assigned successfully.',
                                    );
                                  },
                                  items: [
                                    const DropdownMenuItem<String>(
                                      value: 'unassigned',
                                      child: Text(
                                        'Unassigned',
                                        style: TextStyle(
                                            color: Colors.grey, fontSize: 12),
                                      ),
                                    ),
                                    ..._users.map((u) =>
                                        DropdownMenuItem<String>(
                                          value: u['id'].toString(),
                                          child:
                                              Text(u['full_name'].toString()),
                                        )),
                                  ],
                                ),
                              );
                            }),
                            isDark,
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: dividerColor),

                    // Status Pills
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Status',
                            style: TextStyle(
                                color: Color(0xFF64748B),
                                fontSize: 11,
                                fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 8),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: _statuses.map((s) {
                              final isCurrent = status == s;
                              return InkWell(
                                borderRadius: BorderRadius.circular(7),
                                onTap: () => _updateTicketField(
                                  {'status': s},
                                  'Status updated to $s.',
                                ),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 10, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: isCurrent
                                        ? theme.colorScheme.primary
                                        : (isDark
                                            ? Colors.white.withValues(alpha: 0.05)
                                            : const Color(0xFFF1F5F9)),
                                    borderRadius: BorderRadius.circular(7),
                                    border: Border.all(
                                      color: isCurrent
                                          ? Colors.transparent
                                          : dividerColor,
                                    ),
                                  ),
                                  child: Text(
                                    s,
                                    style: TextStyle(
                                      color: isCurrent
                                          ? Colors.white
                                          : (isDark
                                              ? Colors.white70
                                              : const Color(0xFF334155)),
                                      fontSize: 11,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              );
                            }).toList(),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: dividerColor),

                    // Resolution Summary
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Resolution Summary',
                                style: TextStyle(
                                  color: Color(0xFF64748B),
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                              if (_canUpdateTicket(UnifiedRbacAccessor.read(ref)))
                                TextButton.icon(
                                  onPressed: _isSavingSummary
                                      ? null
                                      : _saveResolutionSummary,
                                  icon: _isSavingSummary
                                      ? const SizedBox(
                                          width: 12,
                                          height: 12,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2),
                                        )
                                      : const Icon(Icons.save_outlined, size: 14),
                                  label: const Text('Save',
                                      style: TextStyle(fontSize: 11)),
                                  style: TextButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 2),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextField(
                            controller: _resolutionSummaryController,
                            maxLines: 2,
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                              fontSize: 12,
                            ),
                            decoration: InputDecoration(
                              hintText:
                                  'Document root cause, fix steps, or outcome...',
                              hintStyle: const TextStyle(
                                  color: Color(0xFF94A3B8), fontSize: 11),
                              filled: true,
                              fillColor: isDark
                                  ? Colors.white.withValues(alpha: 0.03)
                                  : const Color(0xFFF8FAFC),
                              contentPadding: const EdgeInsets.all(10),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: dividerColor),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                    color: theme.colorScheme.primary),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: dividerColor),

                    // Tabs Bar with live counts
                    Row(
                      children: [
                        ('Conversation', convCount, 'conversation'),
                        ('Notes', noteCount, 'note'),
                        ('Attachments', attCount, null),
                      ].map((tab) {
                        final name = tab.$1;
                        final count = tab.$2;
                        final syncType = tab.$3;
                        final isActive = _activeTab == name;
                        return Expanded(
                          child: InkWell(
                            onTap: () {
                              setState(() {
                                _activeTab = name;
                                if (syncType != null) _messageType = syncType;
                              });
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              decoration: BoxDecoration(
                                border: Border(
                                  bottom: BorderSide(
                                    color: isActive
                                        ? theme.colorScheme.primary
                                        : Colors.transparent,
                                    width: 2.5,
                                  ),
                                ),
                              ),
                              child: Center(
                                child: Text(
                                  '$name ($count)',
                                  style: TextStyle(
                                    color: isActive
                                        ? (isDark
                                            ? Colors.white
                                            : const Color(0xFF0F172A))
                                        : const Color(0xFF64748B),
                                    fontSize: 11.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                    Divider(height: 1, color: dividerColor),
                  ],
                ),
              ),
            ],
            body: _buildTabContent(theme, isDark),
          ),
        ),

        // Sticky Reply Composer (hidden on Attachments tab or read-only access)
        if (_activeTab != 'Attachments' &&
            (_canCreateTicket(UnifiedRbacAccessor.watch(ref)) ||
                _canUpdateTicket(UnifiedRbacAccessor.watch(ref))))
          Container(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : Colors.white,
              border: Border(top: BorderSide(color: dividerColor)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Wrap(
                  spacing: 8,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    ChoiceChip(
                      label: const Text('Reply Customer',
                          style: TextStyle(fontSize: 10)),
                      selected: _messageType == 'conversation',
                      onSelected: (_) => setState(() {
                        _messageType = 'conversation';
                        _activeTab = 'Conversation';
                      }),
                      selectedColor:
                          theme.colorScheme.primary.withValues(alpha: 0.2),
                      checkmarkColor: theme.colorScheme.primary,
                      visualDensity: VisualDensity.compact,
                    ),
                    ChoiceChip(
                      label: const Text('Internal Note',
                          style: TextStyle(fontSize: 10)),
                      selected: _messageType == 'note',
                      onSelected: (_) => setState(() {
                        _messageType = 'note';
                        _activeTab = 'Notes';
                      }),
                      selectedColor: Colors.amber.withValues(alpha: 0.2),
                      checkmarkColor: Colors.amber,
                      visualDensity: VisualDensity.compact,
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Expanded(
                      child: CallbackShortcuts(
                        bindings: {
                          const SingleActivator(LogicalKeyboardKey.enter,
                              control: true): _postMessage,
                          const SingleActivator(LogicalKeyboardKey.enter,
                              meta: true): _postMessage,
                        },
                        child: TextField(
                          controller: _replyController,
                          minLines: 1,
                          maxLines: 3,
                          style: TextStyle(
                            color:
                                isDark ? Colors.white : const Color(0xFF0F172A),
                            fontSize: 12,
                          ),
                          decoration: InputDecoration(
                            hintText: _messageType == 'conversation'
                                ? 'Write a reply... (Ctrl+Enter to send)'
                                : 'Add internal staff note... (Ctrl+Enter to save)',
                            hintStyle: const TextStyle(
                                color: Color(0xFF94A3B8), fontSize: 12),
                            filled: true,
                            fillColor: isDark
                                ? Colors.white.withValues(alpha: 0.03)
                                : const Color(0xFFF8FAFC),
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 12, vertical: 10),
                            enabledBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide: BorderSide(color: dividerColor),
                            ),
                            focusedBorder: OutlineInputBorder(
                              borderRadius: BorderRadius.circular(8),
                              borderSide:
                                  BorderSide(color: theme.colorScheme.primary),
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: _isSendingMessage ? null : _postMessage,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _messageType == 'note'
                            ? Colors.amber.shade700
                            : theme.colorScheme.primary,
                        foregroundColor: Colors.white,
                        minimumSize: const Size(44, 42),
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                      child: _isSendingMessage
                          ? const SizedBox(
                              width: 16,
                              height: 16,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white,
                              ),
                            )
                          : const Icon(Icons.send_rounded, size: 17),
                    ),
                  ],
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildDetailAttributeRow(String label, String value, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 11,
                  fontWeight: FontWeight.bold)),
          const SizedBox(width: 12),
          Flexible(
            child: Text(
              value,
              textAlign: TextAlign.end,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: isDark ? Colors.white70 : const Color(0xFF0F172A),
                fontSize: 12,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailAttributeRowWidget(
      String label, Widget valueWidget, bool isDark) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: const TextStyle(
                  color: Color(0xFF64748B),
                  fontSize: 11,
                  fontWeight: FontWeight.bold)),
          Flexible(child: valueWidget),
        ],
      ),
    );
  }

  Widget _buildTabContent(ThemeData theme, bool isDark) {
    if (_isLoadingMessages) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_activeTab == 'Attachments') {
      return _buildAttachmentsTab(theme, isDark);
    }

    final typeFilter = _activeTab == 'Conversation' ? 'conversation' : 'note';
    final filteredMsgs = _messages
        .where((m) =>
            (m['message_type'] ?? 'conversation').toString() == typeFilter)
        .toList();

    if (filteredMsgs.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            _activeTab == 'Conversation'
                ? 'No public replies yet. Use the box below to respond.'
                : 'No internal staff notes yet.',
            textAlign: TextAlign.center,
            style: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.all(16),
      itemCount: filteredMsgs.length,
      itemBuilder: (context, index) {
        final msg = filteredMsgs[index];
        final sender = msg['sender'] as Map? ?? const {};
        final bool isNote = msg['message_type'] == 'note';
        final dateRaw = (msg['created_at'] ?? '').toString();
        final formattedDate = dateRaw.isNotEmpty
            ? DateFormatter.formatShortDateTime(dateRaw, fallback: dateRaw)
            : '';
        final avatarUrl = AppConfig.resolveUrl(sender['avatar_url']?.toString());
        final name = (sender['full_name'] ?? 'Unknown User').toString();

        return Container(
          margin: const EdgeInsets.only(bottom: 10),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: isNote
                ? Colors.amber.withValues(alpha: isDark ? 0.1 : 0.06)
                : (isDark
                    ? Colors.white.withValues(alpha: 0.03)
                    : const Color(0xFFF8FAFC)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isNote
                  ? Colors.amber.withValues(alpha: 0.35)
                  : (isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              CircleAvatar(
                radius: 14,
                backgroundColor:
                    isNote ? Colors.amber.shade700 : theme.colorScheme.primary,
                backgroundImage:
                    avatarUrl.isNotEmpty ? NetworkImage(avatarUrl) : null,
                child: avatarUrl.isEmpty
                    ? Text(
                        name.isNotEmpty ? name[0].toUpperCase() : 'U',
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: 10,
                            fontWeight: FontWeight.bold),
                      )
                    : null,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Flexible(
                          child: Text(
                            isNote ? '$name • Internal Note' : name,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: isDark
                                  ? Colors.white
                                  : const Color(0xFF0F172A),
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          formattedDate,
                          style: const TextStyle(
                              color: Color(0xFF64748B), fontSize: 9),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    SelectableText(
                      (msg['message'] ?? '').toString(),
                      style: TextStyle(
                        color: isDark
                            ? const Color(0xFFE2E8F0)
                            : const Color(0xFF1E293B),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildAttachmentsTab(ThemeData theme, bool isDark) {
    if (_isLoadingAttachments) {
      return const Center(child: CircularProgressIndicator());
    }

    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Files & Documents (${_attachments.length})',
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              ElevatedButton.icon(
                onPressed: _uploadAttachment,
                icon: const Icon(Icons.upload_file_rounded, size: 15),
                label: const Text('Upload File', style: TextStyle(fontSize: 11)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  foregroundColor: Colors.white,
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  elevation: 0,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Expanded(
            child: _attachments.isEmpty
                ? Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.attachment_rounded,
                            size: 32,
                            color: isDark ? Colors.white24 : Colors.black26),
                        const SizedBox(height: 10),
                        Text(
                          'No attachments uploaded yet.',
                          style: TextStyle(
                              color: isDark ? Colors.white54 : Colors.black54,
                              fontSize: 12),
                        ),
                      ],
                    ),
                  )
                : ListView.separated(
                    itemCount: _attachments.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (context, index) {
                      final att = _attachments[index];
                      final uploaderId = att['uploaded_by']?.toString();
                      final uploader = _users.firstWhere(
                        (u) => u['id']?.toString() == uploaderId,
                        orElse: () => <String, dynamic>{},
                      );
                      final dateStr = att['created_at'] != null
                          ? DateFormatter.formatDateTime(
                              att['created_at'].toString(),
                              fallback: '')
                          : '';
                      final sizeKb = att['file_size'] != null
                          ? '${((num.tryParse(att['file_size'].toString()) ?? 0) / 1024).toStringAsFixed(1)} KB'
                          : 'Unknown size';

                      IconData fileIcon = Icons.insert_drive_file_outlined;
                      Color fileColor = const Color(0xFF64748B);
                      final type =
                          att['file_type']?.toString().toLowerCase() ?? '';
                      if (type.contains('image')) {
                        fileIcon = Icons.image_outlined;
                        fileColor = const Color(0xFF10B981);
                      } else if (type.contains('pdf')) {
                        fileIcon = Icons.picture_as_pdf_outlined;
                        fileColor = const Color(0xFFEF4444);
                      } else if (type.contains('zip') || type.contains('tar')) {
                        fileIcon = Icons.folder_zip_outlined;
                        fileColor = const Color(0xFFF59E0B);
                      }

                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: isDark
                              ? Colors.white.withValues(alpha: 0.03)
                              : const Color(0xFFF8FAFC),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                              color: isDark
                                  ? Colors.white10
                                  : const Color(0xFFE2E8F0)),
                        ),
                        child: Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.all(8),
                              decoration: BoxDecoration(
                                color: fileColor.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Icon(fileIcon, color: fileColor, size: 20),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    (att['file_name'] ?? 'attachment')
                                        .toString(),
                                    style: TextStyle(
                                      color: isDark
                                          ? Colors.white
                                          : const Color(0xFF0F172A),
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    '$sizeKb • ${uploader['full_name'] ?? 'Staff'} • $dateStr',
                                    style: const TextStyle(
                                        color: Color(0xFF64748B), fontSize: 10),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(Icons.open_in_new_rounded,
                                  color: theme.colorScheme.primary, size: 18),
                              onPressed: () async {
                                final url = att['file_url']?.toString() ?? '';
                                if (url.isNotEmpty) {
                                  try {
                                    final uri = Uri.parse(url);
                                    if (await canLaunchUrl(uri)) {
                                      await launchUrl(uri,
                                          mode: LaunchMode.externalApplication);
                                    }
                                  } catch (e) {
                                    _showSnack('Could not open file: $e',
                                        isError: true);
                                  }
                                }
                              },
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }

  // ===========================================================
  // RIGHT-SIDE SLIDE-OVER DRAWER: CREATE TICKET
  // ===========================================================

  Widget _buildCreateTicketForm(ThemeData theme, bool isDark) {
    final dividerColor = isDark ? Colors.white10 : const Color(0xFFE2E8F0);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Sticky header
        Container(
          padding: const EdgeInsets.fromLTRB(20, 14, 12, 14),
          decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: dividerColor)),
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: theme.colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(Icons.add_task_rounded,
                    color: theme.colorScheme.primary, size: 18),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Create New Support Ticket',
                      style: TextStyle(
                        color: isDark ? Colors.white : const Color(0xFF0F172A),
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        fontFamily: 'Outfit',
                      ),
                    ),
                    Text(
                      _slaHintForPriority(_createPriority),
                      style: TextStyle(
                        color: theme.colorScheme.primary,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const Key('support_drawer_close_btn'),
                icon: const Icon(Icons.close_rounded, size: 20),
                onPressed: _closeDrawer,
              ),
            ],
          ),
        ),

        // Form fields
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  key: const Key('support_create_subject_input'),
                  controller: _createSubjectController,
                  onChanged: (_) {
                    if (_createSubjectError != null) {
                      setState(() => _createSubjectError = null);
                    }
                  },
                  style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 13),
                  decoration: _buildInputDecoration(
                    'Subject *',
                    'e.g. Custom domain SSL certificate stuck pending',
                    Icons.title_rounded,
                    theme,
                    isDark,
                  ).copyWith(errorText: _createSubjectError),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _createDescriptionController,
                  maxLines: 4,
                  style: TextStyle(
                      color: isDark ? Colors.white : const Color(0xFF0F172A),
                      fontSize: 13),
                  decoration: _buildInputDecoration(
                    'Description',
                    'Describe the issue, affected users, and steps to reproduce...',
                    Icons.description_outlined,
                    theme,
                    isDark,
                  ),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Expanded(
                      child: _buildDialogDropdown(
                        'Category',
                        _createCategory,
                        _categories,
                        (val) => setState(() => _createCategory = val!),
                        theme,
                        isDark,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _buildDialogDropdown(
                        'Priority',
                        _createPriority,
                        _priorities,
                        (val) => setState(() => _createPriority = val!),
                        theme,
                        isDark,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (ref.read(permissionProvider).hasCrossInstitutionAccess &&
                    _institutes.length > 1) ...[
                  _buildDialogDropdown(
                    'Institution',
                    _createInstituteId ?? _institutes.first['id'].toString(),
                    _institutes.map((s) => s['id'].toString()).toList(),
                    (val) => setState(() => _createInstituteId = val!),
                    theme,
                    isDark,
                    displayMapper: (id) {
                      final match = _institutes.firstWhere(
                        (s) => s['id'].toString() == id,
                        orElse: () => null,
                      );
                      return match != null ? match['name'].toString() : id;
                    },
                  ),
                  const SizedBox(height: 16),
                ],
                if (_users.isNotEmpty) ...[
                  _buildDialogDropdown(
                    'Requested By',
                    _createRequestedById ?? _users.first['id'].toString(),
                    _users.map((u) => u['id'].toString()).toList(),
                    (val) => setState(() => _createRequestedById = val!),
                    theme,
                    isDark,
                    displayMapper: (id) {
                      final match = _users.firstWhere(
                        (u) => u['id'].toString() == id,
                        orElse: () => null,
                      );
                      return match != null ? match['full_name'].toString() : id;
                    },
                  ),
                  const SizedBox(height: 16),
                  _buildDialogDropdown(
                    'Assign To (Optional)',
                    _createAssignedToId ?? 'unassigned',
                    ['unassigned', ..._users.map((u) => u['id'].toString())],
                    (val) => setState(() =>
                        _createAssignedToId = val == 'unassigned' ? null : val),
                    theme,
                    isDark,
                    displayMapper: (id) {
                      if (id == 'unassigned') return 'Unassigned';
                      final match = _users.firstWhere(
                        (u) => u['id'].toString() == id,
                        orElse: () => null,
                      );
                      return match != null ? match['full_name'].toString() : id;
                    },
                  ),
                ],
              ],
            ),
          ),
        ),

        // Sticky footer
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: dividerColor)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(
                onPressed: _isCreatingSubmit ? null : _closeDrawer,
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                      color: isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: Text(
                  'Cancel',
                  style: TextStyle(
                    color: isDark ? Colors.white70 : const Color(0xFF64748B),
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              ElevatedButton.icon(
                key: const Key('support_create_submit_btn'),
                onPressed: _isCreatingSubmit ? null : _createTicket,
                icon: _isCreatingSubmit
                    ? const SizedBox(
                        width: 15,
                        height: 15,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(Icons.check_rounded,
                        size: 16, color: Colors.white),
                label: Text(
                  _isCreatingSubmit ? 'Creating...' : 'Create Ticket',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.bold,
                  ),
                ),
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.colorScheme.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 22, vertical: 12),
                  elevation: 0,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ===========================================================
  // DIALOGS & HELPERS
  // ===========================================================

  void _showConfirmDeleteDialog(String id) {
    showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: theme.cardColor,
          title: Text('Delete Ticket',
              style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A))),
          content: Text(
            'Are you sure you want to delete this support ticket permanently? All replies and attachments will be removed.',
            style: TextStyle(
                color: isDark ? Colors.white70 : const Color(0xFF64748B)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel',
                  style: TextStyle(
                      color:
                          isDark ? Colors.white70 : const Color(0xFF64748B))),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _deleteTicket(id);
              },
              style:
                  ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              child:
                  const Text('Delete', style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  void _showConfirmBulkDeleteDialog() {
    final count = _selectedTicketIds.length;
    showDialog(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final isDark = theme.brightness == Brightness.dark;
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: theme.cardColor,
          title: Text('Delete $count Ticket${count == 1 ? '' : 's'}',
              style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A))),
          content: Text(
            'This will permanently delete the selected $count support ticket${count == 1 ? '' : 's'}.',
            style: TextStyle(
                color: isDark ? Colors.white70 : const Color(0xFF64748B)),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: Text('Cancel',
                  style: TextStyle(
                      color:
                          isDark ? Colors.white70 : const Color(0xFF64748B))),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(ctx);
                _bulkTicketAction('delete');
              },
              style:
                  ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
              child: const Text('Delete Selected',
                  style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDialogDropdown(
    String label,
    String value,
    List<String> items,
    void Function(String?) onChanged,
    ThemeData theme,
    bool isDark, {
    String Function(String)? displayMapper,
  }) {
    final safeValue =
        items.contains(value) ? value : (items.isNotEmpty ? items.first : value);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: isDark ? Colors.white70 : const Color(0xFF475569),
            fontSize: 11.5,
            fontWeight: FontWeight.bold,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.03)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: safeValue,
              isExpanded: true,
              dropdownColor: theme.cardColor,
              style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 12),
              onChanged: onChanged,
              items: items.map((String item) {
                return DropdownMenuItem<String>(
                  value: item,
                  child:
                      Text(displayMapper != null ? displayMapper(item) : item),
                );
              }).toList(),
            ),
          ),
        ),
      ],
    );
  }

  InputDecoration _buildInputDecoration(
      String label, String hint, IconData icon, ThemeData theme, bool isDark) {
    return InputDecoration(
      labelText: label,
      hintText: hint,
      prefixIcon: Icon(icon, color: const Color(0xFF64748B), size: 17),
      labelStyle: const TextStyle(color: Color(0xFF64748B), fontSize: 12),
      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 12),
      floatingLabelBehavior: FloatingLabelBehavior.always,
      filled: true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.03)
          : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: theme.colorScheme.primary, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFEF4444)),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: const BorderSide(color: Color(0xFFEF4444), width: 1.5),
      ),
    );
  }
}
