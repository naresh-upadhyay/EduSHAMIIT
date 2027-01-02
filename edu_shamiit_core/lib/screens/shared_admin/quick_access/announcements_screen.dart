import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';

class AnnouncementsScreen extends ConsumerStatefulWidget {
  final String? initialNoticeId;
  const AnnouncementsScreen({super.key, this.initialNoticeId});

  @override
  ConsumerState<AnnouncementsScreen> createState() => _AnnouncementsScreenState();
}

class _AdminFormControllers {
  final title = TextEditingController();
  final description = TextEditingController();
  final scheduledAt = TextEditingController();
  final expiresAt = TextEditingController();

  void clear() {
    title.clear();
    description.clear();
    scheduledAt.clear();
    expiresAt.clear();
  }

  void dispose() {
    title.dispose();
    description.dispose();
    scheduledAt.dispose();
    expiresAt.dispose();
  }
}

class _AnnouncementsScreenState extends ConsumerState<AnnouncementsScreen> {
  bool _canCreateNotice(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canCreate('platform.announcements.screen.main')
      : rbac.canCreate('notices.screen.main');

  bool _canUpdateNotice(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canUpdate('platform.announcements.screen.main')
      : rbac.canUpdate('notices.screen.main');

  bool _canDeleteNotice(UnifiedRbacAccessor rbac) => rbac.isPlatformMode
      ? rbac.canDelete('platform.announcements.screen.main')
      : rbac.canDelete('notices.screen.main');

  final _leftScrollController = ScrollController();
  final _rightScrollController = ScrollController();
  final _formControllers = _AdminFormControllers();

  bool _isLoading = true;
  bool _isActionLoading = false;
  List<dynamic> _announcements = [];
  List<dynamic> _institutes = [];
  List<dynamic> _roles = [];
  List<dynamic> _recentAnnouncements = [];
  Map<String, dynamic> _stats = {
    "total": 0,
    "published": 0,
    "scheduled": 0,
    "draft": 0,
    "expired": 0,
    "audience_breakdown": {}
  };

  // Pagination & Filtering state
  int _currentPage = 1;
  int _pageSize = 10;
  int _totalRecords = 0;
  String _sortBy = 'created_at';
  bool _sortAsc = false;
  String _searchQuery = "";
  String _selectedStatus = "All Status";
  String _selectedPriority = "All Priority";
  String _selectedAudience = "All Audience";
  String _selectedInstitution = "All Institutions";

  // Create/Edit Announcement state
  bool _isCreatingOrEditing = false;
  bool _deepLinkHandled = false;
  Map<String, dynamic>? _editingAnnouncement;
  List<String> _formAudiences = [];
  String? _formInstituteId; // NULL means 'All Institutions'
  String _formPriority = "Medium";
  String _formStatus = "Draft";
  DateTime? _formScheduledAt;
  DateTime? _formExpiresAt;

  bool _formIsPublic = false;
  String _formPublicCategory = 'Notices';
  String _formAcademicSession = '2026-27';

  @override
  void initState() {
    super.initState();
    final perm = ref.read(permissionProvider);
    final user = ref.read(authProvider).userData;
    final sid = user?['institute_id']?.toString();
    if (!ApiService.isPlatformMode && sid != null && sid.isNotEmpty) {
      _selectedInstitution = sid;
    }
    _fetchStats();
    _fetchAnnouncements();
    _fetchRecentAnnouncements();
    if (ApiService.isPlatformMode && perm.hasCrossInstitutionAccess) {
      _fetchInstitutes();
    } else if (sid != null && sid.isNotEmpty) {
      _institutes = [
        {
          'id': sid,
          'name': user?['institute_name']?.toString() ?? 'My Institute',
        }
      ];
    }
    _fetchRoles();
  }

  Future<void> _fetchRecentAnnouncements() async {
    try {
      final res = await ApiService()
          .get('/admin/announcements?page=1&page_size=4', useCache: false);
      if (res['success'] == true) {
        setState(() {
          _recentAnnouncements = res['data']['announcements'] ?? [];
        });
      }
    } catch (e) {
      print("Error fetching recent announcements: $e");
    }
  }

  void _refreshData() {
    _fetchStats();
    _fetchAnnouncements();
    _fetchRecentAnnouncements();
  }

  @override
  void dispose() {
    _leftScrollController.dispose();
    _rightScrollController.dispose();
    _formControllers.dispose();
    super.dispose();
  }

  Future<void> _fetchStats() async {
    try {
      final res =
          await ApiService().get('/admin/announcements/stats', useCache: false);
      if (res['success'] == true) {
        setState(() {
          _stats = Map<String, dynamic>.from(res['data'] ?? _stats);
        });
      }
    } catch (e) {
      print("Error fetching stats: $e");
    }
  }

  Future<void> _fetchInstitutes() async {
    try {
      final res = await ApiService().get('/admin/institutes');
      if (res['success'] == true) {
        setState(() {
          _institutes = res['data']['institutes'] ?? [];
        });
      }
    } catch (e) {
      print("Error fetching institutes: $e");
    }
  }

  Future<void> _fetchRoles() async {
    try {
      final res = await ApiService().get('/admin/institutes/roles?status=Active');
      if (res['success'] == true && res['data'] != null) {
        final rolesList = List<Map<String, dynamic>>.from(res['data'])
            .where((r) =>
                (r['status'] ?? 'Active').toString().toLowerCase() == 'active')
            .toList();
        setState(() {
          _roles = rolesList;
        });
      }
    } catch (e) {
      print("Error fetching roles: $e");
    }
  }

  Future<void> _fetchAnnouncements() async {
    setState(() {
      _isLoading = true;
    });

    String queryPath =
        '/admin/announcements?page=$_currentPage&page_size=$_pageSize&sort_by=$_sortBy&sort_order=${_sortAsc ? 'asc' : 'desc'}';
    if (_searchQuery.trim().isNotEmpty) {
      queryPath += '&search=${Uri.encodeComponent(_searchQuery.trim())}';
    }
    if (_selectedStatus != "All Status") {
      queryPath += '&status=$_selectedStatus';
    }
    if (_selectedPriority != "All Priority") {
      queryPath += '&priority=$_selectedPriority';
    }
    if (_selectedAudience != "All Audience") {
      queryPath += '&audience=$_selectedAudience';
    }
    if (_selectedInstitution != "All Institutions") {
      queryPath += '&institute_id=$_selectedInstitution';
    }

    try {
      final res = await ApiService().get(queryPath, useCache: false);
      if (res['success'] == true) {
        setState(() {
          _announcements = res['data']['announcements'] ?? [];
          _totalRecords = res['data']['total_records'] ?? 0;
          _isLoading = false;
        });
        if (!_deepLinkHandled && (widget.initialNoticeId ?? '').trim().isNotEmpty) {
          _deepLinkHandled = true;
          final targetId = widget.initialNoticeId!.trim();
          final match = _announcements
              .whereType<Map>()
              .map((m) => Map<String, dynamic>.from(m))
              .where((m) => (m['id'] ?? '').toString() == targetId)
              .firstOrNull;
          if (match != null) {
            _openEditForm(match);
          }
        }
      }
    } catch (e) {
      setState(() {
        _isLoading = false;
      });
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to load announcements: $e')),
        );
      }
    }
  }

  void _openCreateForm() {
    _formControllers.clear();
    setState(() {
      _editingAnnouncement = null;
      _formAudiences = [];
      _formInstituteId = null;
      _formPriority = "Medium";
      _formStatus = "Draft";
      _formScheduledAt = null;
      _formExpiresAt = null;
      _formIsPublic = false;
      _formPublicCategory = 'Notices';
      _formAcademicSession = '2026-27';
      _isCreatingOrEditing = true;
    });
  }

  void _openEditForm(Map<String, dynamic> announcement) {
    _formControllers.clear();
    _formControllers.title.text = announcement['title'] ?? "";
    _formControllers.description.text = announcement['description'] ?? "";

    DateTime? scheduled = announcement['scheduled_at'] != null
        ? DateFormatter.parseUtc(announcement['scheduled_at'])
        : null;
    DateTime? expires = announcement['expires_at'] != null
        ? DateFormatter.parseUtc(announcement['expires_at'])
        : null;

    if (scheduled != null) {
      _formControllers.scheduledAt.text = DateFormatter.formatDateTime(scheduled);
    }
    if (expires != null) {
      _formControllers.expiresAt.text = DateFormatter.formatDateTime(expires);
    }

    setState(() {
      _editingAnnouncement = announcement;
      final rawAudience = announcement['audience'];
      if (rawAudience is List) {
        _formAudiences = List<String>.from(rawAudience);
      } else if (rawAudience is String) {
        _formAudiences = [rawAudience];
      } else {
        _formAudiences = [];
      }
      _formInstituteId = announcement['institute_id'];
      _formPriority = _matchPriorityCase(
          '${announcement['priority'] ?? 'Medium'}', ["Low", "Medium", "High", "Urgent"]);
      _formStatus = announcement['status'] ?? "Draft";
      _formScheduledAt = scheduled;
      _formExpiresAt = expires;
      _formIsPublic = announcement['is_public'] == true ||
          _formAudiences.any((a) => a.toLowerCase() == 'public');
      _formPublicCategory =
          (announcement['public_category'] ?? 'Notices').toString();
      _formAcademicSession =
          (announcement['academic_session'] ?? '2026-27').toString();
      _isCreatingOrEditing = true;
    });
  }

  Future<void> _saveAnnouncement() async {
    if (_formControllers.title.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text("Title is required")),
      );
      return;
    }
    if (_formAudiences.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text("At least one audience role must be selected")),
      );
      return;
    }

    setState(() {
      _isActionLoading = true;
    });

    final payload = {
      "title": _formControllers.title.text.trim(),
      "description": _formControllers.description.text.trim().isEmpty
          ? null
          : _formControllers.description.text.trim(),
      "audience": _formAudiences,
      "institute_id": _formInstituteId,
      "priority": _formPriority,
      "status": _formStatus,
      "is_public": _formIsPublic,
      "public_category": _formPublicCategory,
      "academic_session": _formAcademicSession,
      "scheduled_at": _formScheduledAt?.toUtc().toIso8601String(),
      "expires_at": _formExpiresAt?.toUtc().toIso8601String()
    };

    try {
      dynamic res;
      if (_editingAnnouncement == null) {
        // Create
        res = await ApiService().post('/admin/announcements', payload);
      } else {
        // Update
        res = await ApiService().put(
            '/admin/announcements/${_editingAnnouncement!['id']}', payload);
      }

      if (res['success'] == true) {
        setState(() {
          _isCreatingOrEditing = false;
        });
        _refreshData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(_editingAnnouncement == null
                  ? "Announcement created successfully!"
                  : "Announcement updated successfully!"),
              backgroundColor: const Color(0xFF10B981),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text("Failed to save announcement: $e"),
              backgroundColor: Colors.redAccent),
        );
      }
    } finally {
      setState(() {
        _isActionLoading = false;
      });
    }
  }

  Future<void> _deleteAnnouncement(String id) async {
    try {
      final res = await ApiService().delete('/admin/announcements/$id');
      if (res['success'] == true) {
        _refreshData();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text("Announcement deleted successfully!"),
              backgroundColor: Color(0xFFEF4444),
            ),
          );
        }
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text("Delete failed: $e"),
              backgroundColor: Colors.redAccent),
        );
      }
    }
  }

  Future<void> _pickDateTime(BuildContext context, bool isScheduled) async {
    final date = await showDatePicker(
      context: context,
      initialDate: DateTime.now(),
      firstDate: DateTime.now().subtract(const Duration(days: 365)),
      lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
    );
    if (date == null) return;

    if (!context.mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.now(),
    );
    if (time == null) return;

    final selected =
        DateTime(date.year, date.month, date.day, time.hour, time.minute);
    setState(() {
      if (isScheduled) {
        _formScheduledAt = selected;
        _formControllers.scheduledAt.text =
            DateFormatter.formatDateTime(selected);
      } else {
        _formExpiresAt = selected;
        _formControllers.expiresAt.text =
            DateFormatter.formatDateTime(selected);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final screenWidth = MediaQuery.of(context).size.width;
    final isDesktop = screenWidth > 1100;
    final isMobile = screenWidth < 700;

    return Scaffold(
      backgroundColor:
          isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Main Panel
          Expanded(
            flex: 7,
            child: SingleChildScrollView(
              controller: _leftScrollController,
              padding: EdgeInsets.all(isMobile ? 14 : 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(theme, isDark),
                  const SizedBox(height: 16),
                  _buildMetricsGrid(isDark),
                  const SizedBox(height: 16),
                  _isCreatingOrEditing
                      ? _buildFormCard(theme, isDark)
                      : _buildTableCard(theme, isDark),
                ],
              ),
            ),
          ),

          // Right Sidebar Panel (desktop only)
          if (isDesktop)
            Container(
              width: 290,
              decoration: BoxDecoration(
                border: Border(
                    left: BorderSide(
                        color:
                            isDark ? Colors.white10 : const Color(0xFFE2E8F0))),
                color: isDark ? const Color(0xFF0B0F19) : Colors.white,
              ),
              child: SingleChildScrollView(
                controller: _rightScrollController,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    _buildDoughnutCard(isDark),
                    const SizedBox(height: 16),
                    _buildRecentAnnouncements(isDark),
                    const SizedBox(height: 16),
                    _buildQuickActionsCard(isDark),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildHeader(ThemeData theme, bool isDark) {
    final titleCol = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Announcements',
          style: TextStyle(
            color: isDark ? Colors.white : const Color(0xFF0F172A),
            fontSize: 22,
            fontWeight: FontWeight.bold,
            fontFamily: 'Outfit',
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Create, manage and publish important announcements for institutions, staff, students and parents.',
          style: TextStyle(
            color: isDark
                ? const Color(0xFF94A3B8)
                : const Color(0xFF64748B),
            fontSize: 12,
          ),
        ),
      ],
    );
    final rbac = UnifiedRbacAccessor.watch(ref);
    final createBtn = (_isCreatingOrEditing || !_canCreateNotice(rbac))
        ? const SizedBox.shrink()
        : ElevatedButton.icon(
            onPressed: _openCreateForm,
            icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
            label: const Text('Create Announcement',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 12)),
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            ),
          );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 540) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              titleCol,
              if (!_isCreatingOrEditing) ...[
                const SizedBox(height: 12),
                createBtn,
              ],
            ],
          );
        }
        return Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(child: titleCol),
            if (!_isCreatingOrEditing) ...[
              const SizedBox(width: 12),
              createBtn,
            ],
          ],
        );
      },
    );
  }

  Widget _buildMetricsGrid(bool isDark) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        const spacing = 10.0;
        final int cols;
        if (width >= 680) {
          cols = 5;
        } else if (width >= 480) {
          cols = 3;
        } else if (width >= 310) {
          cols = 2;
        } else {
          cols = 1;
        }

        final double totalSpacing = (cols - 1) * spacing;
        final double cardWidth =
            ((width - totalSpacing) / cols).floorToDouble();

        final cards = [
          _buildMetricCard(
            title: "Total",
            value: "${_stats['total']}",
            subtitle: "All time",
            color: Theme.of(context).colorScheme.primary,
            icon: Icons.campaign_rounded,
            isDark: isDark,
          ),
          _buildMetricCard(
            title: "Published",
            value: "${_stats['published']}",
            subtitle: "Live now",
            color: const Color(0xFF3B82F6),
            icon: Icons.send_rounded,
            isDark: isDark,
          ),
          _buildMetricCard(
            title: "Scheduled",
            value: "${_stats['scheduled']}",
            subtitle: "Upcoming",
            color: const Color(0xFF10B981),
            icon: Icons.timer_rounded,
            isDark: isDark,
          ),
          _buildMetricCard(
            title: "Drafts",
            value: "${_stats['draft']}",
            subtitle: "Unpublished",
            color: const Color(0xFFF59E0B),
            icon: Icons.edit_rounded,
            isDark: isDark,
          ),
          _buildMetricCard(
            title: "Expired",
            value: "${_stats['expired']}",
            subtitle: "Past expiry",
            color: const Color(0xFFEF4444),
            icon: Icons.cancel_rounded,
            isDark: isDark,
          ),
        ];

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children:
              cards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
        );
      },
    );
  }

  Widget _buildMetricCard({
    required String title,
    required String value,
    required String subtitle,
    required Color color,
    required IconData icon,
    required bool isDark,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
        boxShadow: [
          if (!isDark)
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.02),
              blurRadius: 6,
              offset: const Offset(0, 2),
            ),
        ],
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(9),
            ),
            child: Icon(icon, color: color, size: 17),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  value,
                  style: TextStyle(
                    color: isDark ? Colors.white : const Color(0xFF0F172A),
                    fontSize: 18,
                    fontWeight: FontWeight.w800,
                    fontFamily: 'Outfit',
                    height: 1.1,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  style: TextStyle(
                    color: isDark
                        ? const Color(0xFF94A3B8)
                        : const Color(0xFF64748B),
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableCard(ThemeData theme, bool isDark) {
    final filteredAnnouncements = _announcements;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFilterBar(theme, isDark),
          const SizedBox(height: 20),
          _isLoading
              ? SizedBox(
                  height: 300,
                  child: Center(
                      child: CircularProgressIndicator(
                          color: Theme.of(context).colorScheme.primary)),
                )
              : LayoutBuilder(
                  builder: (context, constraints) {
                    final tableWidth = constraints.maxWidth < 950
                        ? 950.0
                        : constraints.maxWidth;
                    return SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: SizedBox(
                        width: tableWidth,
                        child: ResizableTable(
                          columnWidths: const {
                            0: FlexColumnWidth(2.5),
                            1: FlexColumnWidth(1.0),
                            2: FlexColumnWidth(1.8),
                            3: FlexColumnWidth(1.0),
                            4: FlexColumnWidth(1.0),
                            5: FlexColumnWidth(1.8),
                            6: FlexColumnWidth(1.0),
                          },
                          children: [
                            TableRow(
                              decoration: BoxDecoration(
                                border: Border(
                                    bottom: BorderSide(
                                        color: isDark
                                            ? Colors.white10
                                            : const Color(0xFFF1F5F9))),
                              ),
                              children: [
                                _buildSortableHeader("Title", "title"),
                                const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 12),
                                    child: Text("Audience",
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                            color: Color(0xFF64748B)))),
                                _buildSortableHeader(
                                    "Institution", "institute_id"),
                                _buildSortableHeader("Priority", "priority"),
                                _buildSortableHeader("Status", "status"),
                                _buildSortableHeader(
                                    "Published / Scheduled On", "created_at"),
                                const Padding(
                                    padding: EdgeInsets.symmetric(vertical: 12),
                                    child: Text("Actions",
                                        style: TextStyle(
                                            fontWeight: FontWeight.bold,
                                            fontSize: 11,
                                            color: Color(0xFF64748B)))),
                              ],
                            ),
                            ...filteredAnnouncements.map((ann) {
                              return TableRow(
                                decoration: BoxDecoration(
                                  border: Border(
                                      bottom: BorderSide(
                                          color: isDark
                                              ? Colors.white10
                                              : const Color(0xFFF1F5F9))),
                                ),
                                children: [
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Flexible(
                                              child: Text(
                                                ann['title'] ?? "",
                                                style: const TextStyle(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 12),
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                              ),
                                            ),
                                            if (ann['is_public'] == true) ...[
                                              const SizedBox(width: 6),
                                              Container(
                                                padding: const EdgeInsets.symmetric(
                                                    horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: const Color(0xFFDBEAFE),
                                                  borderRadius: BorderRadius.circular(4),
                                                ),
                                                child: const Text(
                                                  'PUBLIC WEBSITE',
                                                  style: TextStyle(
                                                    fontSize: 9,
                                                    fontWeight: FontWeight.w800,
                                                    color: Color(0xFF1D4ED8),
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          ann['description'] ??
                                              "No description",
                                          style: const TextStyle(
                                              fontSize: 10,
                                              color: Color(0xFF64748B)),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child:
                                        _buildAudienceBadges(ann['audience']),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: Text(
                                      ann['institute'] != null
                                          ? ann['institute']['name']
                                          : "All Institutions",
                                      style: TextStyle(
                                          fontSize: 11,
                                          color: ann['institute'] != null
                                              ? null
                                              : const Color(0xFF64748B)),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: _buildPriorityBadge(ann['priority']),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: _buildStatusBadge(ann['status']),
                                  ),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                    child: Text(
                                      _formatDate(ann),
                                      style: const TextStyle(fontSize: 11),
                                    ),
                                  ),
                                  Padding(
                                    padding:
                                        const EdgeInsets.symmetric(vertical: 8),
                                    child: Row(
                                      children: [
                                        if ('${ann['status'] ?? ''}'.toLowerCase() == 'archived' &&
                                            _canUpdateNotice(UnifiedRbacAccessor.read(ref)))
                                          IconButton(
                                            icon: const Icon(
                                                Icons.restore_from_trash_rounded,
                                                size: 16,
                                                color: Color(0xFF10B981)),
                                            onPressed: () async {
                                              await ApiService().put('/admin/announcements/${ann['id']}', {'status': 'Draft'});
                                              _refreshData();
                                            },
                                            tooltip: "Restore to Draft",
                                          ),
                                        if (_canUpdateNotice(UnifiedRbacAccessor.read(ref)))
                                          IconButton(
                                            icon: Icon(Icons.edit_rounded,
                                                size: 14,
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .primary),
                                            onPressed: () => _openEditForm(ann),
                                            tooltip: "Edit",
                                          ),
                                        if (_canDeleteNotice(UnifiedRbacAccessor.read(ref)))
                                          IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline_rounded,
                                                size: 14,
                                                color: Color(0xFFEF4444)),
                                            onPressed: () =>
                                                _showConfirmDelete(ann['id']),
                                            tooltip: "Delete",
                                          ),
                                      ],
                                    ),
                                  ),
                                ],
                              );
                            }),
                          ],
                        ),
                      ),
                    );
                  },
                ),
          const SizedBox(height: 20),
          _buildPaginationFooter(isDark),
        ],
      ),
    );
  }

  Widget _buildFilterBar(ThemeData theme, bool isDark) {
    return Wrap(
      spacing: 12,
      runSpacing: 12,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        Container(
          width: 220,
          height: 36,
          decoration: BoxDecoration(
            color: isDark ? Colors.white10 : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
          ),
          child: TextField(
            onChanged: (val) {
              setState(() {
                _searchQuery = val;
                _currentPage = 1;
              });
              _fetchAnnouncements();
            },
            decoration: const InputDecoration(
              hintText: "Search announcements...",
              hintStyle: TextStyle(fontSize: 11, color: Colors.grey),
              prefixIcon:
                  Icon(Icons.search_rounded, size: 14, color: Colors.grey),
              border: InputBorder.none,
              contentPadding:
                  EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            ),
            style: const TextStyle(fontSize: 12),
          ),
        ),
        _buildDropdownFilter(
          _selectedStatus,
          ["All Status", "Draft", "Published", "Scheduled", "Expired"],
          (val) {
            if (val != null) {
              setState(() {
                _selectedStatus = val;
                _currentPage = 1;
              });
              _fetchAnnouncements();
            }
          },
          theme,
          isDark,
        ),
        if (ApiService.isPlatformMode)
          _buildDropdownFilter(
            _selectedInstitution,
            ["All Institutions", "Global"] +
                _institutes.map((s) => s['id'].toString()).toList(),
            (val) {
              if (val != null) {
                setState(() {
                  _selectedInstitution = val;
                  _currentPage = 1;
                });
                _fetchAnnouncements();
              }
            },
            theme,
            isDark,
            displayMapper: (id) {
              if (id == "All Institutions" || id == "Global") return id;
              final match = _institutes.firstWhere((s) => s['id'].toString() == id,
                  orElse: () => null);
              return match != null ? match['name'].toString() : id;
            },
          ),
        _buildDropdownFilter(
          _selectedAudience,
          ["All Audience"] +
              _roles.map((r) => r['name'].toString()).toList() +
              ["public"],
          (val) {
            if (val != null) {
              setState(() {
                _selectedAudience = val;
                _currentPage = 1;
              });
              _fetchAnnouncements();
            }
          },
          theme,
          isDark,
          displayMapper: (aud) {
            if (aud == "All Audience") return aud;
            return aud.toUpperCase();
          },
        ),
        _buildDropdownFilter(
          _selectedPriority,
          ["All Priority", "Low", "Medium", "High"],
          (val) {
            if (val != null) {
              setState(() {
                _selectedPriority = val;
                _currentPage = 1;
              });
              _fetchAnnouncements();
            }
          },
          theme,
          isDark,
        ),
      ],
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
    final activeValue =
        items.contains(value) ? value : (items.isNotEmpty ? items.first : null);

    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: isDark ? Colors.white10 : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: activeValue,
          dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
          style: TextStyle(
              color: isDark ? Colors.white : const Color(0xFF0F172A),
              fontSize: 11,
              fontWeight: FontWeight.bold),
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

  Widget _buildSortableHeader(String label, String colKey) {
    final isActive = _sortBy == colKey;
    return InkWell(
      onTap: () {
        setState(() {
          if (_sortBy == colKey) {
            _sortAsc = !_sortAsc;
          } else {
            _sortBy = colKey;
            _sortAsc = colKey != 'created_at';
          }
          _currentPage = 1;
        });
        _fetchAnnouncements();
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 11,
                  color: isActive
                      ? Theme.of(context).colorScheme.primary
                      : const Color(0xFF64748B),
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            const SizedBox(width: 4),
            Icon(
              isActive
                  ? (_sortAsc
                      ? Icons.arrow_upward_rounded
                      : Icons.arrow_downward_rounded)
                  : Icons.unfold_more_rounded,
              size: 13,
              color: isActive
                  ? Theme.of(context).colorScheme.primary
                  : const Color(0xFF94A3B8),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAudienceBadges(dynamic audienceData) {
    List<dynamic> audiences = [];
    if (audienceData is List) {
      audiences = audienceData;
    } else if (audienceData is String) {
      audiences = [audienceData];
    }
    if (audiences.isEmpty) {
      return const Text("None",
          style: TextStyle(fontSize: 10, color: Colors.grey));
    }
    return Wrap(
      spacing: 4,
      runSpacing: 4,
      children: audiences.map<Widget>((aud) {
        final label = aud.toString();
        Color bg = Colors.blue.withValues(alpha: 0.1);
        Color text = Colors.blue;

        if (label.toLowerCase() == 'parents' ||
            label.toLowerCase() == 'parent') {
          bg = Colors.purple.withValues(alpha: 0.1);
          text = Colors.purple;
        } else if (label.toLowerCase() == 'staff' ||
            label.toLowerCase() == 'teacher' ||
            label.toLowerCase() == 'admin' ||
            label.toLowerCase() == 'super_admin') {
          bg = Colors.teal.withValues(alpha: 0.1);
          text = Colors.teal;
        } else if (label.toLowerCase() == 'public') {
          bg = Colors.amber.withValues(alpha: 0.1);
          text = Colors.amber;
        }

        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
          decoration:
              BoxDecoration(color: bg, borderRadius: BorderRadius.circular(4)),
          child: Text(
            label.toUpperCase(),
            style: TextStyle(
                color: text, fontSize: 9, fontWeight: FontWeight.bold),
          ),
        );
      }).toList(),
    );
  }

  String _matchPriorityCase(String raw, List<String> opts) {
    final low = raw.trim().toLowerCase();
    if (low == 'normal' || low == 'medium') return 'Medium';
    for (final o in opts) {
      if (o.toLowerCase() == low) return o;
    }
    return raw.trim().isNotEmpty
        ? '${raw.trim()[0].toUpperCase()}${raw.trim().substring(1).toLowerCase()}'
        : 'Medium';
  }

  Widget _buildPriorityBadge(String? priority) {
    final low = (priority ?? 'Medium').trim().toLowerCase();
    Color color = Colors.blue;
    String label = 'Medium';
    if (low == 'high' || low == 'urgent' || low == 'critical') {
      color = Colors.red;
      label = low == 'urgent' ? 'Urgent' : (low == 'critical' ? 'Critical' : 'High');
    } else if (low == 'medium' || low == 'normal') {
      color = Colors.orange;
      label = 'Medium';
    } else if (low == 'low') {
      color = Colors.blue;
      label = 'Low';
    } else if ((priority ?? '').trim().isNotEmpty) {
      label = priority!.trim();
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(6),
        ),
        child: Text(
          label,
          style: TextStyle(
              color: color, fontSize: 10, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  Widget _buildStatusBadge(String? status) {
    final low = (status ?? 'Draft').trim().toLowerCase();
    Color bg = Colors.grey.withValues(alpha: 0.1);
    Color text = Colors.grey;
    String label = 'Draft';

    if (low == 'published') {
      bg = const Color(0xFF10B981).withValues(alpha: 0.1);
      text = const Color(0xFF10B981);
      label = 'Published';
    } else if (low == 'scheduled') {
      bg = const Color(0xFF8B5CF6).withValues(alpha: 0.1);
      text = const Color(0xFF8B5CF6);
      label = 'Scheduled';
    } else if (low == 'expired' || low == 'archived') {
      bg = const Color(0xFFEF4444).withValues(alpha: 0.1);
      text = const Color(0xFFEF4444);
      label = low == 'archived' ? 'Archived' : 'Expired';
    } else if ((status ?? '').trim().isNotEmpty) {
      label = status!.trim()[0].toUpperCase() + status.trim().substring(1);
    }

    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration:
            BoxDecoration(color: bg, borderRadius: BorderRadius.circular(6)),
        child: Text(
          label,
          style:
              TextStyle(color: text, fontSize: 10, fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  String _formatDate(Map<String, dynamic> ann) {
    final dateStr = ann['published_at'] ?? ann['scheduled_at'];
    if (dateStr == null) return "--";
    return DateFormatter.formatDateTime(dateStr, separator: '\n', fallback: '--');
  }

  Widget _buildPaginationFooter(bool isDark) {
    return AppPaginationBar(
      currentPage: _currentPage,
      totalItems: _totalRecords,
      pageSize: _pageSize,
      currentItemCount: _announcements.length,
      pageSizes: const [5, 10, 20, 50],
      itemLabel: 'announcements',
      showContainer: false,
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 6),
      onPageChanged: (page) {
        setState(() => _currentPage = page);
        _fetchAnnouncements();
      },
      onPageSizeChanged: (val) {
        setState(() {
          _pageSize = val;
          _currentPage = 1;
        });
        _fetchAnnouncements();
      },
    );
  }

  Widget _buildDoughnutCard(bool isDark) {
    final breakdown =
        Map<String, dynamic>.from(_stats['audience_breakdown'] ?? {});
    final total = breakdown.values.fold(0, (sum, val) => sum + (val as int));

    List<PieChartSectionData> sections = [];
    final List<Color> colors = [
      const Color(0xFF3B82F6),
      const Color(0xFF8B5CF6),
      const Color(0xFF14B8A6),
      const Color(0xFFF59E0B)
    ];
    int colorIdx = 0;

    breakdown.forEach((key, val) {
      sections.add(
        PieChartSectionData(
          value: (val as int).toDouble(),
          title: "",
          color: colors[colorIdx % colors.length],
          radius: 18,
        ),
      );
      colorIdx++;
    });

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Audience Overview",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit')),
          const SizedBox(height: 20),
          SizedBox(
            height: 140,
            child: Stack(
              children: [
                PieChart(
                  PieChartData(
                    sections: sections.isEmpty
                        ? [
                            PieChartSectionData(
                                value: 1,
                                color: Colors.grey.withValues(alpha: 0.2),
                                radius: 10)
                          ]
                        : sections,
                    centerSpaceRadius: 40,
                    sectionsSpace: 3,
                  ),
                ),
                Center(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text(
                        "$total",
                        style: TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color:
                              isDark ? Colors.white : const Color(0xFF0F172A),
                          fontFamily: 'Outfit',
                        ),
                      ),
                      const Text("Total",
                          style: TextStyle(
                              fontSize: 10, color: Color(0xFF64748B))),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
          ...List.generate(breakdown.keys.length, (idx) {
            final key = breakdown.keys.elementAt(idx);
            final val = breakdown[key];
            final pct =
                total > 0 ? (val / total * 100).toStringAsFixed(2) : "0.00";
            return InkWell(
              onTap: () {
                setState(() {
                  _selectedAudience = key.toUpperCase();
                  _currentPage = 1;
                });
                _fetchAnnouncements();
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 8,
                          height: 8,
                          decoration: BoxDecoration(
                            color: colors[idx % colors.length],
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(key,
                            style: const TextStyle(
                                fontSize: 11, fontWeight: FontWeight.w600)),
                      ],
                    ),
                    Text("$val ($pct%)",
                        style: const TextStyle(
                            fontSize: 11, color: Color(0xFF64748B))),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildRecentAnnouncements(bool isDark) {
    final recent = _recentAnnouncements;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Recent Announcements",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit')),
          const SizedBox(height: 16),
          recent.isEmpty
              ? const Text("No announcements found",
                  style: TextStyle(fontSize: 11, color: Color(0xFF64748B)))
              : ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: recent.length,
                  separatorBuilder: (_, __) => const SizedBox(height: 12),
                  itemBuilder: (context, idx) {
                    final ann = recent[idx];
                    return InkWell(
                      onTap: _canUpdateNotice(UnifiedRbacAccessor.read(ref))
                          ? () => _openEditForm(ann)
                          : null,
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                              color: Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(Icons.campaign_rounded,
                                color: Theme.of(context).colorScheme.primary,
                                size: 14),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  ann['title'] ?? "",
                                  style: const TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold),
                                  overflow: TextOverflow.ellipsis,
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  ann['published_at'] != null
                                      ? DateFormatter.formatDate(
                                          ann['published_at'],
                                          fallback: 'Draft')
                                      : "Draft",
                                  style: const TextStyle(
                                      fontSize: 9, color: Color(0xFF64748B)),
                                ),
                              ],
                            ),
                          ),
                          _buildStatusBadge(ann['status']),
                        ],
                      ),
                    );
                  },
                ),
        ],
      ),
    );
  }

  Widget _buildQuickActionsCard(bool isDark) {
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Quick Actions",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit')),
          const SizedBox(height: 12),
          _buildQuickActionTile("Announcement Templates",
              "Use pre-built templates", Icons.file_copy_outlined, isDark),
          const SizedBox(height: 8),
          _buildQuickActionTile("Audience Groups", "Manage audience lists",
              Icons.groups_outlined, isDark),
          const SizedBox(height: 8),
          _buildQuickActionTile(
              "Notification Settings",
              "Configure delivery preferences",
              Icons.notifications_none_rounded,
              isDark),
        ],
      ),
    );
  }

  Widget _buildQuickActionTile(
      String title, String desc, IconData icon, bool isDark) {
    return InkWell(
      onTap: () {
        if (title == "Announcement Templates") {
          _showTemplatesDialog();
        } else if (title == "Audience Groups") {
          _showAudienceGroupsDialog();
        } else if (title == "Notification Settings") {
          context.go('/admin/alerts-notifications');
        }
      },
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Icon(icon, size: 16, color: const Color(0xFF64748B)),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title,
                      style: const TextStyle(
                          fontSize: 11, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 2),
                  Text(desc,
                      style: const TextStyle(
                          fontSize: 9, color: Color(0xFF64748B))),
                ],
              ),
            ),
            const Icon(Icons.chevron_right_rounded,
                size: 16, color: Color(0xFF64748B)),
          ],
        ),
      ),
    );
  }

  void _showTemplatesDialog() {
    showDialog(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
        final subtitleColor = isDark ? Colors.white60 : const Color(0xFF64748B);

        final templates = [
          {
            "title": "Sports Day Announcement",
            "description":
                "Annual sports day will be held on June 20 at main ground. Attend and support!",
            "audience": ["STUDENT", "TEACHER"],
            "priority": "Low",
            "status": "Scheduled"
          },
          {
            "title": "PTM Schedule Notice",
            "description":
                "Parent Teacher Meeting is scheduled for next Saturday from 9 AM to 1 PM.",
            "audience": ["PARENT", "ADMIN"],
            "priority": "Medium",
            "status": "Published"
          },
          {
            "title": "Holiday Notice",
            "description":
                "Institute will remain closed on upcoming Monday on account of national holiday.",
            "audience": ["STUDENT", "TEACHER", "PARENT"],
            "priority": "High",
            "status": "Scheduled"
          },
          {
            "title": "Staff Meeting Invitation",
            "description":
                "Weekly staff review meeting is scheduled on Friday at 3:00 PM in conference hall.",
            "audience": ["TEACHER"],
            "priority": "Medium",
            "status": "Draft"
          }
        ];

        return AlertDialog(
          backgroundColor: cardColor,
          insetPadding: const ResponsiveInsetPadding(),
          title: Text("Select Announcement Template",
              style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit')),
          content: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 400),
            child: SizedBox(
              width: double.maxFinite,
              child: ListView.separated(
                shrinkWrap: true,
                itemCount: templates.length,
                separatorBuilder: (_, __) => const Divider(),
                itemBuilder: (context, idx) {
                  final t = templates[idx];
                  return ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(t['title'] as String,
                        style: TextStyle(
                            color: textColor,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
                    subtitle: Text(t['description'] as String,
                        style: TextStyle(color: subtitleColor, fontSize: 10),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis),
                    trailing: const Icon(Icons.arrow_forward_ios, size: 10),
                    onTap: () {
                      Navigator.of(context).pop();
                      _openCreateForm();
                      // Populate fields
                      _formControllers.title.text = t['title'] as String;
                      _formControllers.description.text =
                          t['description'] as String;
                      setState(() {
                        _formAudiences = List<String>.from(t['audience'] as List);
                        _formPriority = t['priority'] as String;
                        _formStatus = t['status'] as String;
                      });
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                          content: Text("Template '${t['title']}' loaded!"),
                          backgroundColor: Theme.of(context).colorScheme.primary,
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text("Cancel", style: TextStyle(fontSize: 12)),
            ),
          ],
        );
      },
    );
  }

  void _showAudienceGroupsDialog() {
    showDialog(
      context: context,
      builder: (context) {
        final isDark = Theme.of(context).brightness == Brightness.dark;
        final cardColor = isDark ? const Color(0xFF1E293B) : Colors.white;
        final textColor = isDark ? Colors.white : const Color(0xFF0F172A);
        final subtitleColor = isDark ? Colors.white60 : const Color(0xFF64748B);

        final breakdown =
            Map<String, dynamic>.from(_stats['audience_breakdown'] ?? {});

        return AlertDialog(
          backgroundColor: cardColor,
          insetPadding: const ResponsiveInsetPadding(),
          title: Text("Audience Groups Overview",
              style: TextStyle(
                  color: textColor,
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit')),
          content: SizedBox(
            width: 320,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
              children: [
                _buildGroupTile("Students", breakdown['Student'] ?? 0,
                    Icons.school_outlined, textColor, subtitleColor),
                const Divider(),
                _buildGroupTile("Teachers", breakdown['Teacher'] ?? 0,
                    Icons.people_outline, textColor, subtitleColor),
                const Divider(),
                _buildGroupTile("Parents", breakdown['Parent'] ?? 0,
                    Icons.family_restroom_outlined, textColor, subtitleColor),
                const Divider(),
                _buildGroupTile(
                    "Admins",
                    breakdown['Admin'] ?? 0,
                    Icons.admin_panel_settings_outlined,
                    textColor,
                    subtitleColor),
                const Divider(),
                _buildGroupTile("Directors", breakdown['Director'] ?? 0,
                    Icons.work_outline, textColor, subtitleColor),
              ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text("Close", style: TextStyle(fontSize: 12)),
            ),
          ],
        );
      },
    );
  }

  Widget _buildGroupTile(String name, int count, IconData icon, Color textColor,
      Color subtitleColor) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading:
          Icon(icon, color: Theme.of(context).colorScheme.primary, size: 16),
      title: Text(name,
          style: TextStyle(
              color: textColor, fontSize: 12, fontWeight: FontWeight.bold)),
      trailing: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12),
        ),
        child: Text(
          "$count Active",
          style: TextStyle(
              color: Theme.of(context).colorScheme.primary,
              fontSize: 9,
              fontWeight: FontWeight.bold),
        ),
      ),
    );
  }

  void _showConfirmDelete(String id) {
    showDialog(
      context: context,
      builder: (context) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor:
              isDarkTheme(context) ? const Color(0xFF1E293B) : Colors.white,
          title: const Text("Delete Announcement"),
          content: const Text(
              "Are you sure you want to permanently delete this announcement?"),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text("Cancel"),
            ),
            ElevatedButton(
              onPressed: () {
                Navigator.pop(context);
                _deleteAnnouncement(id);
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444)),
              child:
                  const Text("Delete", style: TextStyle(color: Colors.white)),
            ),
          ],
        );
      },
    );
  }

  bool isDarkTheme(BuildContext context) {
    return Theme.of(context).brightness == Brightness.dark;
  }

  Widget _buildFormCard(ThemeData theme, bool isDark) {
    final titleLabel =
        _editingAnnouncement == null ? 'New Announcement' : 'Edit Announcement';

    return Container(
      padding: const EdgeInsets.all(24),
      decoration: BoxDecoration(
        color: isDark ? const Color(0xFF1E293B) : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
            color: isDark ? Colors.white10 : const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                titleLabel,
                style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  fontFamily: 'Outfit',
                ),
              ),
              IconButton(
                icon: const Icon(Icons.close_rounded),
                onPressed: () => setState(() => _isCreatingOrEditing = false),
              ),
            ],
          ),
          const SizedBox(height: 20),
          TextField(
            controller: _formControllers.title,
            decoration: _buildInputDecoration(
                "Announcement Title",
                "Enter announcement title...",
                Icons.title_rounded,
                theme,
                isDark),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _formControllers.description,
            maxLines: 4,
            decoration: _buildInputDecoration(
                "Description / Body",
                "Compose announcement body...",
                Icons.description_outlined,
                theme,
                isDark),
            style: const TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      "Audience (Select multiple)",
                      style: TextStyle(
                        color:
                            isDark ? Colors.white70 : const Color(0xFF64748B),
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Outfit',
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children:
                          (_roles.map((r) => r['name'].toString()).toList() +
                                  ["public"])
                              .map<Widget>((roleName) {
                        final isSelected = _formAudiences.contains(roleName);
                        return FilterChip(
                          label: Text(roleName.toUpperCase(),
                              style: const TextStyle(
                                  fontSize: 10, fontWeight: FontWeight.bold)),
                          selected: isSelected,
                          selectedColor: Theme.of(context)
                              .colorScheme
                              .primary
                              .withValues(alpha: 0.2),
                          checkmarkColor: Theme.of(context).colorScheme.primary,
                          onSelected: (bool selected) {
                            setState(() {
                              if (selected) {
                                _formAudiences.add(roleName);
                                if (roleName.toLowerCase() == 'public') {
                                  _formIsPublic = true;
                                }
                              } else {
                                _formAudiences.remove(roleName);
                                if (roleName.toLowerCase() == 'public') {
                                  _formIsPublic = false;
                                }
                              }
                            });
                          },
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              if (ApiService.isPlatformMode)
                Expanded(
                  child: _buildFormDropdown(
                    "Institution",
                    _formInstituteId ?? "All Institutions",
                    ["All Institutions"] +
                        _institutes.map((s) => s['id'].toString()).toList(),
                    (val) {
                      setState(() {
                        _formInstituteId = val == "All Institutions" ? null : val;
                      });
                    },
                    theme,
                    isDark,
                    displayMapper: (id) {
                      if (id == "All Institutions") return id;
                      final match = _institutes.firstWhere(
                          (s) => s['id'].toString() == id,
                          orElse: () => null);
                      return match != null ? match['name'].toString() : id;
                    },
                  ),
                ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _buildFormDropdown(
                  "Priority",
                  _formPriority,
                  ["Low", "Medium", "High"],
                  (val) {
                    if (val != null) setState(() => _formPriority = val);
                  },
                  theme,
                  isDark,
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: _buildFormDropdown(
                  "Status",
                  _formStatus,
                  ["Draft", "Published", "Scheduled", "Expired"],
                  (val) {
                    if (val != null) setState(() => _formStatus = val);
                  },
                  theme,
                  isDark,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: InkWell(
                  onTap: () => _pickDateTime(context, true),
                  child: IgnorePointer(
                    child: TextField(
                      controller: _formControllers.scheduledAt,
                      decoration: _buildInputDecoration(
                          "Scheduled Publish Time",
                          "Pick publish time...",
                          Icons.calendar_today_rounded,
                          theme,
                          isDark),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: InkWell(
                  onTap: () => _pickDateTime(context, false),
                  child: IgnorePointer(
                    child: TextField(
                      controller: _formControllers.expiresAt,
                      decoration: _buildInputDecoration(
                          "Expiry Date & Time",
                          "Pick expiry time...",
                          Icons.event_busy_rounded,
                          theme,
                          isDark),
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: isDark ? const Color(0xFF0F172A) : const Color(0xFFF0F6FF),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: _formIsPublic
                    ? theme.colorScheme.primary.withValues(alpha: 0.45)
                    : (isDark ? Colors.white12 : const Color(0xFFDDE6F2)),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.public_rounded,
                        size: 18, color: theme.colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Publish to Public Website',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: isDark ? Colors.white : const Color(0xFF0F172A),
                            ),
                          ),
                          const Text(
                            'When enabled and status is Published, this announcement automatically appears on the public Announcements page.',
                            style: TextStyle(fontSize: 11, color: Color(0xFF64748B)),
                          ),
                        ],
                      ),
                    ),
                    Switch(
                      value: _formIsPublic,
                      onChanged: (v) {
                        setState(() {
                          _formIsPublic = v;
                          if (v && !_formAudiences.any((a) => a.toLowerCase() == 'public')) {
                            _formAudiences.add('public');
                          } else if (!v) {
                            _formAudiences.removeWhere((a) => a.toLowerCase() == 'public');
                          }
                        });
                      },
                    ),
                  ],
                ),
                if (_formIsPublic) ...[
                  const SizedBox(height: 12),
                  Row(
                    children: [
                      Expanded(
                        child: CMSLookupDropdown(
                          lookupKey: 'ANNOUNCEMENT_CATEGORY',
                          label: 'Public Website Category',
                          value: _formPublicCategory,
                          extraFallbackOptions: const [
                            SystemLookupOption(code: 'Circulars', label: 'Circulars'),
                            SystemLookupOption(code: 'Notices', label: 'Notices'),
                            SystemLookupOption(code: 'Academic Updates', label: 'Academic Updates'),
                            SystemLookupOption(code: 'Examinations', label: 'Examinations'),
                            SystemLookupOption(code: 'Holidays', label: 'Holidays'),
                          ],
                          onChanged: (v) {
                            if (v != null && v.isNotEmpty) {
                              setState(() => _formPublicCategory = v);
                            }
                          },
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: CMSLookupDropdown(
                          lookupKey: 'ACADEMIC_YEAR',
                          label: 'Academic Session',
                          value: _formAcademicSession,
                          extraFallbackOptions: const [
                            SystemLookupOption(code: '2026-27', label: '2026-27'),
                            SystemLookupOption(code: '2025-26', label: '2025-26'),
                          ],
                          onChanged: (v) {
                            if (v != null && v.isNotEmpty) {
                              setState(() => _formAcademicSession = v);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 24),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              OutlinedButton(
                onPressed: () => setState(() => _isCreatingOrEditing = false),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(
                      color: isDark ? Colors.white24 : const Color(0xFFCBD5E1)),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                ),
                child: Text('Cancel',
                    style: TextStyle(
                        color:
                            isDark ? Colors.white70 : const Color(0xFF64748B),
                        fontSize: 12,
                        fontWeight: FontWeight.bold)),
              ),
              const SizedBox(width: 12),
              ElevatedButton(
                onPressed: _isActionLoading ? null : _saveAnnouncement,
                style: ElevatedButton.styleFrom(
                  backgroundColor: Theme.of(context).colorScheme.primary,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                ),
                child: _isActionLoading
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const Text('Save',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.bold)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFormDropdown(
    String label,
    String value,
    List<String> items,
    void Function(String?) onChanged,
    ThemeData theme,
    bool isDark, {
    String Function(String)? displayMapper,
  }) {
    final activeValue =
        items.contains(value) ? value : (items.isNotEmpty ? items.first : null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: isDark ? Colors.white70 : const Color(0xFF64748B),
            fontSize: 11,
            fontWeight: FontWeight.bold,
            fontFamily: 'Outfit',
          ),
        ),
        const SizedBox(height: 6),
        Container(
          width: double.infinity,
          height: 38,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: isDark
                ? Colors.white.withValues(alpha: 0.02)
                : const Color(0xFFF8FAFC),
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
                color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
          ),
          child: DropdownButtonHideUnderline(
            child: AppSearchableDropdown<String>.fromMenuItems(
              value: activeValue,
              isExpanded: true,
              dropdownColor: isDark ? const Color(0xFF1E293B) : Colors.white,
              style: TextStyle(
                  color: isDark ? Colors.white : const Color(0xFF0F172A),
                  fontSize: 12),
              onChanged: onChanged,
              items: items.map((String item) {
                return DropdownMenuItem<String>(
                  value: item,
                  child: Text(
                      displayMapper != null ? displayMapper(item) : item,
                      style: const TextStyle(fontSize: 12)),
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
      prefixIcon: Icon(icon, color: const Color(0xFF64748B), size: 16),
      labelStyle: const TextStyle(
          color: Color(0xFF64748B), fontSize: 11, fontWeight: FontWeight.bold),
      hintStyle: const TextStyle(color: Color(0xFF94A3B8), fontSize: 11),
      floatingLabelBehavior: FloatingLabelBehavior.always,
      filled: true,
      fillColor: isDark
          ? Colors.white.withValues(alpha: 0.02)
          : const Color(0xFFF8FAFC),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: isDark ? Colors.white10 : const Color(0xFFCBD5E1)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(
            color: Theme.of(context).colorScheme.primary, width: 1.5),
      ),
    );
  }
}
