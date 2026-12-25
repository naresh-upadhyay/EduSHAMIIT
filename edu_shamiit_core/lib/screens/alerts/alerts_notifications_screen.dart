import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import '../../providers/auth_provider.dart';
import '../../providers/permission_provider.dart';
import '../../services/api_service.dart';
import '../../utils/date_formatter.dart';
import '../../utils/nav_helper.dart';
import '../../utils/notification_nav_helper.dart';
import '../../widgets/shamiit_route_link.dart';
import '../../widgets/dropdowns/dropdowns.dart';
import '../../widgets/pagination/app_pagination_bar.dart';

class AlertsNotificationsScreen extends ConsumerStatefulWidget {
  final bool isAcademicPortal;
  final bool isPlatformPortal;
  final String supportRoute;

  const AlertsNotificationsScreen({
    super.key,
    this.isAcademicPortal = false,
    this.isPlatformPortal = false,
    this.supportRoute = '/admin/support',
  });

  @override
  ConsumerState<AlertsNotificationsScreen> createState() =>
      _AlertsNotificationsScreenState();
}

class _AlertsNotificationsScreenState
    extends ConsumerState<AlertsNotificationsScreen> {
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _scaffoldBg =>
      _isDark ? const Color(0xFF090B15) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF13182C) : Colors.white;
  Color get _borderColor => _isDark ? Colors.white10 : const Color(0xFFE2E8F0);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get _inputBg =>
      _isDark ? const Color(0xFF0A0D1A) : const Color(0xFFF8FAFC);

  static const _accent = Color(0xFF4F46E5);
  static const _green = Color(0xFF10B981);
  static const _blue = Color(0xFF3B82F6);
  static const _orange = Color(0xFFF59E0B);
  static const _red = Color(0xFFEF4444);

  String get _portalPrefix {
    if (widget.isPlatformPortal) return '/platform';
    try {
      final loc = GoRouterState.of(context).uri.toString();
      if (loc.startsWith('/platform')) return '/platform';
      if (loc.startsWith('/student')) return '/student';
      if (loc.startsWith('/teacher')) return '/teacher';
    } catch (_) {}
    return widget.isAcademicPortal ? '/student' : '/admin';
  }

  String _resolveAlertTargetUrl(Map<String, dynamic> alert) {
    return NotificationDeepLinkResolver.resolveFromMap(
      alert,
      portalPrefix: _portalPrefix,
    );
  }

  bool _hasSpecificTarget(Map<String, dynamic> alert) {
    final target = _resolveAlertTargetUrl(alert);
    return target != '/admin/alerts-notifications' &&
        target != '/platform/notifications' &&
        target != '/student/alerts-notifications' &&
        target != '/teacher/notifications';
  }

  Future<void> _openRelatedEntity(Map<String, dynamic> alert) async {
    if (!(alert['is_read'] ?? false)) {
      _toggleAlertRead(alert, forceValue: true);
    }
    final target = _resolveAlertTargetUrl(alert);
    if (!mounted) return;
    shamiitSmartNavigate(context, target);
  }

  List<Map<String, String>> get _presetSlugTargets {
    final p = _portalPrefix;
    if (p == '/platform') {
      return const [
        {'label': 'Calendar', 'slug': '/platform/calendar'},
        {'label': 'Work Board', 'slug': '/platform/work/board'},
        {'label': 'Tickets', 'slug': '/platform/tickets'},
        {'label': 'Institutes', 'slug': '/platform/institutes'},
        {'label': 'Announcements', 'slug': '/platform/announcements'},
        {'label': 'HR Leave', 'slug': '/platform/hr/attendance?tab=2'},
        {'label': 'Infra', 'slug': '/platform/infra'},
        {'label': 'Notifications', 'slug': '/platform/notifications'},
      ];
    }
    if (p == '/student') {
      return const [
        {'label': 'Fees', 'slug': '/student/fees'},
        {'label': 'Work', 'slug': '/student/work'},
        {'label': 'Notices', 'slug': '/student/notices'},
        {'label': 'Calendar', 'slug': '/student/calendar'},
        {'label': 'Transport', 'slug': '/student/transport'},
      ];
    }
    return const [
      {'label': 'Calendar', 'slug': '/admin/calendar'},
      {'label': 'Work', 'slug': '/admin/work'},
      {'label': 'Leave', 'slug': '/admin/attendance?tab=2'},
      {'label': 'Notices', 'slug': '/admin/notices'},
      {'label': 'Fees / Pay', 'slug': '/admin/fees'},
      {'label': 'Tickets', 'slug': '/admin/tickets'},
      {'label': 'Messages', 'slug': '/admin/messaging'},
    ];
  }

  void _copyTargetSlug(String slug) {
    Clipboard.setData(ClipboardData(text: slug));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Copied slug: $slug'),
        duration: const Duration(seconds: 2),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  String get _currentUserId =>
      (ref.read(authProvider).userData?['id'] ?? '').toString();

  bool get _canCreateAlerts {
    final perm = ref.read(permissionProvider);
    if (!widget.isAcademicPortal) return true;
    return perm.isSystemRoot ||
        perm.hasPermission('alerts_notifications.screen.main.create');
  }

  bool _canEditAlert(Map<String, dynamic> alert) {
    final perm = ref.read(permissionProvider);
    if (!widget.isAcademicPortal) return true;
    return perm.isSystemRoot ||
        perm.hasPermission('alerts_notifications.screen.main.update');
  }

  bool _canDeleteAlert(Map<String, dynamic> alert) {
    final perm = ref.read(permissionProvider);
    if (!widget.isAcademicPortal) return true;
    if (perm.isSystemRoot ||
        perm.hasPermission('alerts_notifications.screen.main.delete')) {
      return true;
    }
    return alert['user_id']?.toString() == _currentUserId;
  }

  String _normalizeCategory(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return widget.isAcademicPortal ? "Academic" : "System";
    }
    final l = raw.trim().toLowerCase();
    if (l.contains("inst")) return "Institutions";
    if (l.contains("user")) return "Users";
    if (l.contains("exam")) return "Examinations";
    if (l.contains("pay") || l.contains("fee")) return "Payments";
    if (l.contains("lms")) return "LMS";
    if (l.contains("announc") || l.contains("notice")) return "Announcement";
    if (l.contains("acad") || l.contains("homework") || l.contains("assign"))
      return "Academic";
    if (l.contains("sys")) return "System";
    return widget.isAcademicPortal ? "Academic" : "System";
  }

  String _displayCategory(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return widget.isAcademicPortal ? "Academic" : "System";
    }
    final l = raw.trim().toLowerCase();
    if (l == "system_alert" || (l.contains("sys") && l.contains("alert")))
      return "System Alert";
    return _normalizeCategory(raw);
  }

  String _normalizePriority(String? raw) {
    if (raw == null || raw.trim().isEmpty) return "Info";
    final l = raw.trim().toLowerCase();
    if (l == "critical") return "Critical";
    if (l == "high") return "High";
    if (l == "warning" || l == "warn") return "Warning";
    if (l == "normal" || l == "info" || l == "low") return "Info";
    return "Info";
  }

  String _displayPriority(String? raw) {
    if (raw == null || raw.trim().isEmpty) return "Info";
    final l = raw.trim().toLowerCase();
    if (l == "normal") return "Normal";
    if (l == "critical") return "Critical";
    if (l == "high") return "High";
    if (l == "warning") return "Warning";
    return "Info";
  }

  String _normalizeStatus(String? raw, [bool? isRead]) {
    if (raw != null && raw.trim().isNotEmpty) {
      final l = raw.trim().toLowerCase();
      if (l == "resolved" || l == "completed") return "Resolved";
      if (l == "in progress" || l == "in_progress") return "In Progress";
      if (l == "new" || l == "unread" || l == "active") return "New";
    }
    return "New";
  }

  bool _isLoading = true;
  List<dynamic> _alerts = [];
  int _totalAlerts = 0;
  int _currentPage = 1;
  int _pageSize = 10;
  String _searchQuery = "";
  String _sortBy = "created_at";
  bool _sortAsc = false;

  // Selected Filters
  String _selectedTab =
      "All Alerts"; // All Alerts, Unread, Critical, Warning, Info, Resolved
  String _selectedCategory = "All Categories";
  String _selectedStatus = "All Status";

  // Stats & Breakdown (hydrated from live API)
  Map<String, dynamic> _stats = {
    "total_alerts": 0,
    "unread_alerts": 0,
    "critical_alerts": 0,
    "high_alerts": 0,
    "warning_alerts": 0,
    "info_alerts": 0,
    "resolved_alerts": 0,
    "in_progress_alerts": 0,
    "resolved_today_alerts": 0,
  };

  Map<String, dynamic> _breakdown = {
    "critical": 0,
    "high": 0,
    "warning": 0,
    "info": 0
  };

  Map<String, dynamic> _settings = {
    "email_notifications": true,
    "sms_alerts": true,
    "push_notifications": true,
    "system_alert_sounds": false
  };

  // Selection for bulk actions
  final Set<String> _selectedIds = {};

  final TextEditingController _searchController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _fetchAlertsData();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _fetchAlertsData() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final queryParams = {
        "page": _currentPage,
        "page_size": _pageSize,
        "sort_by": _sortBy,
        "sort_order": _sortAsc ? "asc" : "desc",
        if (_searchQuery.isNotEmpty) "search": _searchQuery,
        if (_selectedCategory != "All Categories")
          "category": _selectedCategory,
        if (_selectedTab != "All Alerts") "priority": _selectedTab,
        if (_selectedStatus != "All Status") "status": _selectedStatus,
      };

      if (widget.isAcademicPortal && !widget.isPlatformPortal) {
        queryParams["scope"] = "personal";
      }
      final listEndpoint = widget.isPlatformPortal
          ? '/platform/notifications/inbox'
          : '/admin/system-alerts';
      final res =
          await ApiService().get(listEndpoint, query: queryParams, useCache: false);
      if (res['success'] == true && res['data'] != null) {
        final data = res['data'];
        if (!mounted) return;
        setState(() {
          _alerts = data['alerts'] ?? [];
          _totalAlerts = data['total'] ?? 0;
          _stats = data['stats'] ?? _stats;
          if (data['breakdown'] != null) {
            _breakdown = Map<String, dynamic>.from(data['breakdown']);
          } else {
            int crit = 0, high = 0, warn = 0, info = 0;
            for (var a in _alerts) {
              final p = (a['priority'] ?? '').toString().toLowerCase();
              if (p == 'critical') {
                crit++;
              } else if (p == 'high') {
                high++;
              } else if (p == 'warning') {
                warn++;
              } else {
                info++;
              }
            }
            _breakdown = {
              "critical": crit,
              "high": high,
              "warning": warn,
              "info": info
            };
          }
          _settings = data['settings'] ?? _settings;
        });
      }
    } catch (e) {
      debugPrint("Error fetching system alerts: $e");
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Future<void> _updateSettings(String key, bool value) async {
    if (!mounted) return;
    setState(() {
      _settings[key] = value;
    });
    try {
      await ApiService().put('/admin/system-alerts/settings/update', {
        "email_notifications": _settings["email_notifications"] ?? true,
        "sms_alerts": _settings["sms_alerts"] ?? false,
        "push_notifications": _settings["push_notifications"] ?? true,
        "system_alert_sounds": _settings["system_alert_sounds"] ?? false
      });
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text("Notification settings updated!"),
          backgroundColor: Color(0xFF10B981),
          duration: Duration(seconds: 1),
        ),
      );
    } catch (e) {
      debugPrint("Error updating settings: $e");
    }
  }

  Future<void> _deleteAlert(String alertId) async {
    try {
      final endpoint = widget.isPlatformPortal
          ? '/platform/notifications/inbox/$alertId'
          : '/admin/system-alerts/$alertId';
      final res = await ApiService().delete(endpoint);
      if (res['success'] == true) {
        _fetchAlertsData();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text("Alert deleted successfully."),
              backgroundColor: Color(0xFF10B981)),
        );
      }
    } catch (e) {
      debugPrint("Error deleting alert: $e");
    }
  }

  Future<void> _toggleAlertRead(Map<String, dynamic> alert,
      {bool? forceValue}) async {
    final originalIsRead = alert['is_read'] ?? false;
    final newIsRead = forceValue ?? !originalIsRead;
    if (originalIsRead == newIsRead) return;

    // 1. Optimistic local update
    setState(() {
      alert['is_read'] = newIsRead;
      final int currentUnread = _stats['unread_alerts'] ?? 0;
      if (newIsRead) {
        _stats['unread_alerts'] = (currentUnread - 1).clamp(0, 999999);
      } else {
        _stats['unread_alerts'] = currentUnread + 1;
      }
    });

    try {
      // 2. Background API call
      final endpoint = widget.isPlatformPortal
          ? '/platform/notifications/inbox/${alert['id']}'
          : '/admin/system-alerts/${alert['id']}';
      final res = await ApiService().put(endpoint, {"is_read": newIsRead});
      if (res['success'] != true) {
        // Revert on failure
        setState(() {
          alert['is_read'] = originalIsRead;
          final int currentUnread = _stats['unread_alerts'] ?? 0;
          if (newIsRead) {
            _stats['unread_alerts'] = currentUnread + 1;
          } else {
            _stats['unread_alerts'] = (currentUnread - 1).clamp(0, 999999);
          }
        });
      }
    } catch (e) {
      debugPrint("Error toggling read state: $e");
      // Revert on error
      setState(() {
        alert['is_read'] = originalIsRead;
        final int currentUnread = _stats['unread_alerts'] ?? 0;
        if (newIsRead) {
          _stats['unread_alerts'] = currentUnread + 1;
        } else {
          _stats['unread_alerts'] = (currentUnread - 1).clamp(0, 999999);
        }
      });
    }
  }

  Future<void> _bulkAction(String action) async {
    if (_selectedIds.isEmpty) return;
    try {
      final endpoint = widget.isPlatformPortal
          ? '/platform/notifications/inbox/bulk-update'
          : '/admin/system-alerts/bulk-update';
      final res = await ApiService()
          .post(endpoint, {"ids": _selectedIds.toList(), "action": action});
      if (res['success'] == true) {
        setState(() {
          _selectedIds.clear();
        });
        _fetchAlertsData();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text("Bulk action '$action' completed successfully."),
            backgroundColor: const Color(0xFF10B981),
          ),
        );
      }
    } catch (e) {
      debugPrint("Error on bulk action: $e");
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool isDesktop = MediaQuery.of(context).size.width > 1200;

    return Scaffold(
      backgroundColor: _scaffoldBg,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Sidebar Spacer is handled by Router Shell layout
          Expanded(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeaderSection(),
                  const SizedBox(height: 24),
                  _buildMetricsGrid(),
                  const SizedBox(height: 24),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Main List Section
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildFiltersSection(),
                            const SizedBox(height: 16),
                            _buildAlertsTableSection(),
                          ],
                        ),
                      ),
                      // Right Details Sidebar (only visible on Desktop screens)
                      if (isDesktop) ...[
                        const SizedBox(width: 24),
                        Expanded(
                          flex: 1,
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              _buildDonutChartCard(),
                              const SizedBox(height: 20),
                              _buildQuickFiltersCard(),
                              const SizedBox(height: 20),
                              _buildNotificationSettingsCard(),
                              const SizedBox(height: 20),
                              _buildHelpCard(),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildHeaderSection() {
    final shellBar = hasShellTopBar(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!shellBar) ...[
                Text(
                  'Alerts & Notifications',
                  style: GoogleFonts.outfit(
                    fontSize: 24,
                    fontWeight: FontWeight.bold,
                    color: _textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
              ],
              Text(
                widget.isAcademicPortal
                    ? 'View and manage your personal notifications and institute alerts in one place.'
                    : 'View and manage all system alerts and notifications in one place.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: _isDark ? Colors.white60 : const Color(0xFF64748B),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        if (_canCreateAlerts)
          ElevatedButton.icon(
            onPressed: _showCreateAlertDialog,
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: const Icon(Icons.add, size: 16, color: Colors.white),
            label: const Text('Create New Alert',
                style: TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.bold,
                    fontSize: 13)),
          )
        else
          IconButton(
            onPressed: _fetchAlertsData,
            tooltip: 'Refresh Alerts & Notifications',
            style: IconButton.styleFrom(
              backgroundColor: _cardBg,
              side: BorderSide(color: _borderColor),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
            icon: Icon(Icons.refresh_rounded, color: _textPrimary, size: 18),
          ),
      ],
    );
  }

  Widget _buildMetricsGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final int cols;
        const double spacing = 12.0;
        if (width >= 660) {
          cols = 4;
        } else if (width >= 380) {
          cols = 2;
        } else {
          cols = 1;
        }
        final double totalSpacing = (cols - 1) * spacing;
        final double cardWidth =
            ((width - totalSpacing) / cols).floorToDouble();

        final cards = [
          _buildMetricCard(
            title: 'Total Alerts',
            value: '${_stats['total_alerts'] ?? 0}',
            subtitle: 'All time alerts',
            color: const Color(0xFF8B5CF6),
            icon: Icons.notifications_none_outlined,
            isSelected:
                _selectedTab == 'All Alerts' && _selectedStatus == 'All Status',
            onTap: () {
              setState(() {
                _selectedTab = 'All Alerts';
                _selectedStatus = 'All Status';
                _currentPage = 1;
              });
              _fetchAlertsData();
            },
          ),
          _buildMetricCard(
            title: 'Unread Alerts',
            value: '${_stats['unread_alerts'] ?? 0}',
            subtitle: 'Require attention',
            color: const Color(0xFF3B82F6),
            icon: Icons.mark_email_unread_outlined,
            isSelected: _selectedTab == 'Unread',
            onTap: () {
              setState(() {
                _selectedTab = 'Unread';
                _selectedStatus = 'All Status';
                _currentPage = 1;
              });
              _fetchAlertsData();
            },
          ),
          _buildMetricCard(
            title: 'Critical Alerts',
            value: '${_stats['critical_alerts'] ?? 0}',
            subtitle: 'High priority issues',
            color: const Color(0xFFEF4444),
            icon: Icons.error_outline_rounded,
            isSelected: _selectedTab == 'Critical',
            onTap: () {
              setState(() {
                _selectedTab = 'Critical';
                _selectedStatus = 'All Status';
                _currentPage = 1;
              });
              _fetchAlertsData();
            },
          ),
          _buildMetricCard(
            title: 'Resolved Alerts',
            value: '${_stats['resolved_alerts'] ?? 0}',
            subtitle: 'Successfully resolved',
            color: const Color(0xFF10B981),
            icon: Icons.check_circle_outline_rounded,
            isSelected: _selectedTab == 'Resolved',
            onTap: () {
              setState(() {
                _selectedTab = 'Resolved';
                _selectedStatus = 'All Status';
                _currentPage = 1;
              });
              _fetchAlertsData();
            },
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
    bool isSelected = false,
    VoidCallback? onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        hoverColor: color.withValues(alpha: 0.04),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: isSelected
                ? color.withValues(alpha: _isDark ? 0.12 : 0.06)
                : _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isSelected ? color : _borderColor,
              width: isSelected ? 1.5 : 1.0,
            ),
            boxShadow: isSelected
                ? [
                    BoxShadow(
                      color: color.withValues(alpha: 0.15),
                      blurRadius: 8,
                      offset: const Offset(0, 3),
                    )
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: isSelected ? 0.20 : 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: 18),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text(
                      value,
                      style: GoogleFonts.outfit(
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                          color: _textPrimary),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.bold,
                          color: _textPrimary),
                    ),
                    Text(
                      subtitle,
                      style: GoogleFonts.inter(
                          fontSize: 10, color: _textSecondary),
                    ),
                  ],
                ),
              ),
              if (isSelected)
                Container(
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check, size: 12, color: Colors.white),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFiltersSection() {
    final tabs = [
      {
        'label': 'All Alerts',
        'icon': Icons.notifications_none_rounded,
        'count': _stats['total_alerts']
      },
      {
        'label': 'Unread',
        'icon': Icons.mark_email_unread_outlined,
        'count': _stats['unread_alerts']
      },
      {
        'label': 'Critical',
        'icon': Icons.error_outline_rounded,
        'count': _stats['critical_alerts']
      },
      {
        'label': 'Warning',
        'icon': Icons.warning_amber_rounded,
        'count': _stats['warning_alerts']
      },
      {
        'label': 'Info',
        'icon': Icons.info_outline_rounded,
        'count': _stats['info_alerts']
      },
      {
        'label': 'Resolved',
        'icon': Icons.check_circle_outline_rounded,
        'count': _stats['resolved_alerts']
      },
    ];

    final bool hasActiveFilters = _selectedTab != "All Alerts" ||
        _selectedCategory != "All Categories" ||
        _selectedStatus != "All Status" ||
        _searchQuery.isNotEmpty;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.2 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              return Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 10,
                children: [
                  // Scope Segmented Pills
                  Container(
                    padding: const EdgeInsets.all(3),
                    decoration: BoxDecoration(
                      color: _isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF1F5F9),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: _borderColor),
                    ),
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: tabs.map((tab) {
                          final label = tab['label'] as String;
                          final icon = tab['icon'] as IconData;
                          final count = tab['count'];
                          final isSelected = _selectedTab == label;

                          return InkWell(
                            onTap: () {
                              setState(() {
                                _selectedTab = label;
                                _currentPage = 1;
                              });
                              _fetchAlertsData();
                            },
                            borderRadius: BorderRadius.circular(7),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 150),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 11, vertical: 6),
                              decoration: BoxDecoration(
                                color: isSelected
                                    ? Theme.of(context).colorScheme.primary
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(7),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    icon,
                                    size: 13,
                                    color: isSelected
                                        ? Colors.white
                                        : _textSecondary,
                                  ),
                                  const SizedBox(width: 5),
                                  Text(
                                    label,
                                    style: GoogleFonts.inter(
                                      fontSize: 11.5,
                                      fontWeight: isSelected
                                          ? FontWeight.bold
                                          : FontWeight.w500,
                                      color: isSelected
                                          ? Colors.white
                                          : (_isDark
                                              ? const Color(0xFFCBD5E1)
                                              : const Color(0xFF475569)),
                                    ),
                                  ),
                                  if (count != null && count > 0) ...[
                                    const SizedBox(width: 5),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 5, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: isSelected
                                            ? Colors.white
                                                .withValues(alpha: 0.25)
                                            : (_isDark
                                                ? const Color(0xFF1E293B)
                                                : const Color(0xFFE2E8F0)),
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: Text(
                                        '$count',
                                        style: TextStyle(
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.bold,
                                          color: isSelected
                                              ? Colors.white
                                              : _textSecondary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),

                  // Dropdowns & Search Toolbar
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      // Category Dropdown
                      _buildDropdownFilter(
                        value: _selectedCategory,
                        width: 145,
                        items: widget.isAcademicPortal
                            ? const [
                                "All Categories",
                                "Academic",
                                "Examinations",
                                "LMS",
                                "Payments",
                                "Announcement",
                                "System",
                              ]
                            : const [
                                "All Categories",
                                "Institutions",
                                "Users",
                                "System",
                                "Examinations",
                                "Payments",
                              ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedCategory = val;
                              _currentPage = 1;
                            });
                            _fetchAlertsData();
                          }
                        },
                      ),

                      // Status Dropdown
                      _buildDropdownFilter(
                        value: _selectedStatus,
                        width: 130,
                        items: const [
                          "All Status",
                          "New",
                          "In Progress",
                          "Resolved"
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setState(() {
                              _selectedStatus = val;
                              _currentPage = 1;
                            });
                            _fetchAlertsData();
                          }
                        },
                      ),

                      // Search Input
                      SizedBox(
                        width: 190,
                        height: 36,
                        child: TextField(
                          controller: _searchController,
                          style: TextStyle(fontSize: 12, color: _textPrimary),
                          decoration: InputDecoration(
                            hintText: 'Search alerts...',
                            hintStyle:
                                TextStyle(fontSize: 12, color: _textSecondary),
                            prefixIcon: Icon(Icons.search,
                                size: 14, color: _textSecondary),
                            suffixIcon: _searchController.text.isNotEmpty
                                ? InkWell(
                                    onTap: () {
                                      setState(() {
                                        _searchController.clear();
                                        _searchQuery = "";
                                        _currentPage = 1;
                                      });
                                      _fetchAlertsData();
                                    },
                                    child: Icon(Icons.close_rounded,
                                        size: 14, color: _textSecondary),
                                  )
                                : null,
                            isDense: true,
                            contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 8),
                            fillColor: _isDark
                                ? const Color(0xFF0F172A)
                                : const Color(0xFFF8FAFC),
                            filled: true,
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: _borderColor)),
                            enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(color: _borderColor)),
                            focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                                borderSide: BorderSide(
                                    color:
                                        Theme.of(context).colorScheme.primary,
                                    width: 1.2)),
                          ),
                          onChanged: (val) {
                            setState(() {});
                            if (val.isEmpty && _searchQuery.isNotEmpty) {
                              setState(() {
                                _searchQuery = "";
                                _currentPage = 1;
                              });
                              _fetchAlertsData();
                            }
                          },
                          onSubmitted: (val) {
                            setState(() {
                              _searchQuery = val.trim();
                              _currentPage = 1;
                            });
                            _fetchAlertsData();
                          },
                        ),
                      ),

                      // Reset Filters Button
                      if (hasActiveFilters)
                        InkWell(
                          onTap: () {
                            setState(() {
                              _selectedTab = "All Alerts";
                              _selectedCategory = "All Categories";
                              _selectedStatus = "All Status";
                              _searchQuery = "";
                              _searchController.clear();
                              _currentPage = 1;
                            });
                            _fetchAlertsData();
                          },
                          borderRadius: BorderRadius.circular(8),
                          child: Container(
                            height: 36,
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            decoration: BoxDecoration(
                              color: Colors.redAccent.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(
                                  color:
                                      Colors.redAccent.withValues(alpha: 0.3)),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.clear_rounded,
                                    size: 13, color: Colors.redAccent),
                                SizedBox(width: 4),
                                Text(
                                  'Reset',
                                  style: TextStyle(
                                      fontSize: 11,
                                      fontWeight: FontWeight.bold,
                                      color: Colors.redAccent),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildDropdownFilter({
    required String value,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    double width = 145,
  }) {
    final uniqueItems = <String>[];
    for (final item in items) {
      final trimmed = item.trim();
      if (trimmed.isNotEmpty && !uniqueItems.contains(trimmed)) {
        uniqueItems.add(trimmed);
      }
    }
    final effectiveValue = uniqueItems.contains(value.trim())
        ? value.trim()
        : (uniqueItems.isNotEmpty ? uniqueItems.first : null);

    return Container(
      width: width,
      height: 36,
      decoration: BoxDecoration(
        color: _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _borderColor),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: effectiveValue,
          width: width,
          isExpanded: false,
          compact: true,
          isDense: true,
          itemHeight: 32,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 0),
          dropdownColor: _cardBg,
          style: GoogleFonts.inter(
            fontSize: 12,
            color: _isDark ? const Color(0xFFCBD5E1) : const Color(0xFF334155),
            fontWeight: FontWeight.w500,
          ),
          items: uniqueItems.map((item) {
            return DropdownMenuItem<String>(
              value: item,
              child: Text(
                item,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: _isDark
                      ? const Color(0xFFCBD5E1)
                      : const Color(0xFF334155),
                ),
              ),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildAlertsTableSection() {
    if (_isLoading) {
      return Container(
        height: 300,
        alignment: Alignment.center,
        child: const CircularProgressIndicator(),
      );
    }

    final tableBody = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (_selectedIds.isNotEmpty) _buildBulkActionBar(),
        _buildTableHeader(),
        const Divider(height: 1),
        if (_alerts.isEmpty)
          Container(
            height: 200,
            alignment: Alignment.center,
            child: const Text('No alerts found matching filters.',
                style: TextStyle(color: Colors.grey)),
          )
        else
          ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _alerts.length,
            separatorBuilder: (context, index) => const Divider(height: 1),
            itemBuilder: (context, index) {
              final alert = _alerts[index];
              return _buildAlertRow(alert);
            },
          ),
      ],
    );

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              if (constraints.maxWidth < 1020) {
                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SizedBox(
                    width: 1020,
                    child: tableBody,
                  ),
                );
              }
              return tableBody;
            },
          ),
          const Divider(height: 1),
          _buildTableFooter(),
        ],
      ),
    );
  }

  Widget _buildBulkActionBar() {
    final canBulkDelete = _canCreateAlerts ||
        _alerts
            .where((a) => _selectedIds.contains(a['id']))
            .any((a) => _canDeleteAlert(Map<String, dynamic>.from(a as Map)));

    return Container(
      color: Theme.of(context).colorScheme.primary.withValues(alpha: 0.08),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        children: [
          Text(
            '${_selectedIds.length} items selected',
            style: TextStyle(
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.primary,
                fontSize: 12),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Wrap(
              alignment: WrapAlignment.end,
              spacing: 4,
              runSpacing: 4,
              children: [
                TextButton.icon(
                  icon: const Icon(Icons.mark_email_read_outlined, size: 14),
                  label:
                      const Text('Mark Read', style: TextStyle(fontSize: 11)),
                  onPressed: () => _bulkAction('read'),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.mark_email_unread_outlined, size: 14),
                  label:
                      const Text('Mark Unread', style: TextStyle(fontSize: 11)),
                  onPressed: () => _bulkAction('unread'),
                ),
                TextButton.icon(
                  icon: const Icon(Icons.check_circle_outline, size: 14),
                  label: const Text('Resolve', style: TextStyle(fontSize: 11)),
                  onPressed: () => _bulkAction('resolve'),
                ),
                if (canBulkDelete)
                  TextButton.icon(
                    icon: const Icon(Icons.delete_outline,
                        size: 14, color: Colors.red),
                    label: const Text('Delete',
                        style: TextStyle(fontSize: 11, color: Colors.red)),
                    onPressed: () => _bulkAction('delete'),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        children: [
          SizedBox(
            width: 48,
            child: Center(
              child: Checkbox(
                tristate: true,
                value: _alerts.isNotEmpty &&
                        _alerts
                            .every((a) => _selectedIds.contains(a['id'].toString()))
                    ? true
                    : (_alerts
                            .any((a) => _selectedIds.contains(a['id'].toString()))
                        ? null
                        : false),
                activeColor: Theme.of(context).colorScheme.primary,
                onChanged: (_) {
                  final allSel = _alerts.isNotEmpty &&
                      _alerts
                          .every((a) => _selectedIds.contains(a['id'].toString()));
                  setState(() {
                    if (allSel) {
                      _selectedIds
                          .removeAll(_alerts.map((a) => a['id'].toString()));
                    } else {
                      _selectedIds
                          .addAll(_alerts.map((a) => a['id'].toString()));
                    }
                  });
                },
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                Expanded(
                    flex: 3,
                    child: _buildSortableAlertHeader('Alert Title', 'title',
                        alignLeft: true)),
                Expanded(
                    flex: 2,
                    child: _buildSortableAlertHeader('Category', 'category')),
                Expanded(
                    flex: 3,
                    child: _buildSortableAlertHeader('Slug / URL', 'action_url',
                        alignLeft: true)),
                Expanded(
                    flex: 2,
                    child: _buildSortableAlertHeader('Priority', 'priority')),
                Expanded(
                    flex: 2,
                    child:
                        _buildSortableAlertHeader('Created At', 'created_at')),
                Expanded(
                    flex: 2,
                    child: _buildSortableAlertHeader('Status', 'status')),
              ],
            ),
          ),
          const SizedBox(
              width: 88,
              child: Center(
                  child: Text('Action',
                      style: TextStyle(
                          fontWeight: FontWeight.bold, fontSize: 12)))),
        ],
      ),
    );
  }

  Widget _buildSortableAlertHeader(String label, String colKey,
      {bool alignLeft = false}) {
    final isActive = _sortBy == colKey;
    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: Text(
            label,
            style: TextStyle(
              fontWeight: FontWeight.bold,
              fontSize: 12,
              color: isActive ? Theme.of(context).colorScheme.primary : null,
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
          color: isActive ? Theme.of(context).colorScheme.primary : Colors.grey,
        ),
      ],
    );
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
        _fetchAlertsData();
      },
      child: alignLeft
          ? Align(alignment: Alignment.centerLeft, child: row)
          : Center(child: row),
    );
  }

  Widget _buildAlertRow(Map<String, dynamic> alert) {
    final isSelected = _selectedIds.contains(alert['id']);
    final isUnread = !(alert['is_read'] ?? false);
    final displayCategory = _displayCategory(alert['category']?.toString());
    final displayPriority = _displayPriority(alert['priority']?.toString());
    final priority = _normalizePriority(alert['priority']?.toString());
    final status =
        _normalizeStatus(alert['status']?.toString(), alert['is_read'] == true);
    final alertDesc =
        (alert['description'] ?? alert['message'] ?? '').toString().trim();

    // ── Category icon & color ──────────────────────────────────────────
    IconData categoryIcon = Icons.info_outline;
    Color categoryColor = const Color(0xFF3B82F6);
    final cat = (alert['category'] ?? '').toString().toLowerCase();
    if (cat.contains('inst')) {
      categoryIcon = Icons.domain_outlined;
      categoryColor = const Color(0xFFEF4444);
    } else if (cat.contains('user')) {
      categoryIcon = Icons.people_outline_rounded;
      categoryColor = const Color(0xFFF59E0B);
    } else if (cat.contains('sys')) {
      categoryIcon = Icons.dns_outlined;
      categoryColor = const Color(0xFF3B82F6);
    } else if (cat.contains('exam')) {
      categoryIcon = Icons.school_outlined;
      categoryColor = const Color(0xFF8B5CF6);
    } else if (cat.contains('pay') || cat.contains('fee')) {
      categoryIcon = Icons.currency_rupee_rounded;
      categoryColor = const Color(0xFF10B981);
    } else if (cat.contains('lms')) {
      categoryIcon = Icons.auto_stories_outlined;
      categoryColor = const Color(0xFF6366F1);
    } else if (cat.contains('announc') || cat.contains('notice')) {
      categoryIcon = Icons.campaign_outlined;
      categoryColor = const Color(0xFFF59E0B);
    } else if (cat.contains('acad') || widget.isAcademicPortal) {
      categoryIcon = Icons.menu_book_outlined;
      categoryColor = const Color(0xFF4F46E5);
    }

    // ── Priority chip — theme-aware ────────────────────────────────────
    Color priorityBg;
    Color priorityText;
    if (priority == 'Critical') {
      priorityBg = _isDark
          ? const Color(0xFFEF4444).withValues(alpha: 0.18)
          : const Color(0xFFFEE2E2);
      priorityText =
          _isDark ? const Color(0xFFFCA5A5) : const Color(0xFFEF4444);
    } else if (priority == 'High') {
      priorityBg = _isDark
          ? const Color(0xFFF97316).withValues(alpha: 0.18)
          : const Color(0xFFFFEDD5);
      priorityText =
          _isDark ? const Color(0xFFFDBA74) : const Color(0xFFF97316);
    } else if (priority == 'Warning') {
      priorityBg = _isDark
          ? const Color(0xFFF59E0B).withValues(alpha: 0.18)
          : const Color(0xFFFEF3C7);
      priorityText =
          _isDark ? const Color(0xFFFCD34D) : const Color(0xFFD97706);
    } else {
      priorityBg = _isDark
          ? const Color(0xFF3B82F6).withValues(alpha: 0.18)
          : const Color(0xFFDBEAFE);
      priorityText = _isDark
          ? const Color(0xFF93C5FD)
          : Theme.of(context).colorScheme.primary;
    }

    // ── Status chip — theme-aware ──────────────────────────────────────
    Color statusBg;
    Color statusText;
    if (status == 'New') {
      statusBg = _isDark
          ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.22)
          : const Color(0xFFEEF2FF);
      statusText = _isDark
          ? const Color(0xFFA5B4FC)
          : Theme.of(context).colorScheme.primary;
    } else if (status == 'In Progress') {
      statusBg = _isDark
          ? const Color(0xFF0284C7).withValues(alpha: 0.22)
          : const Color(0xFFE0F2FE);
      statusText = _isDark ? const Color(0xFF7DD3FC) : const Color(0xFF0284C7);
    } else if (status == 'Resolved') {
      statusBg = _isDark
          ? const Color(0xFF10B981).withValues(alpha: 0.18)
          : const Color(0xFFD1FAE5);
      statusText = _isDark ? const Color(0xFF6EE7B7) : const Color(0xFF059669);
    } else {
      statusBg = _isDark
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFFF1F5F9);
      statusText = _isDark ? Colors.white54 : const Color(0xFF64748B);
    }

    // ── Row background & left accent ───────────────────────────────────
    final Color rowBg = isUnread
        ? (_isDark
            ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.10)
            : const Color(0xFFEEF2FF))
        : Colors.transparent;
    final Color accentBorder =
        isUnread ? Theme.of(context).colorScheme.primary : Colors.transparent;

    // ── Date formatting ────────────────────────────────────────────────
    final formattedTime = alert['created_at'] != null
        ? DateFormatter.formatDateTime(alert['created_at'])
        : DateFormatter.formatDateTime(DateTime.now().toUtc());

    return Container(
      decoration: BoxDecoration(
        color: isSelected
            ? (_isDark
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.15)
                : const Color(0xFFE0E7FF))
            : rowBg,
        border: Border(
          left: BorderSide(color: accentBorder, width: 3),
          bottom: BorderSide(
            color: _isDark
                ? Colors.white.withValues(alpha: 0.04)
                : const Color(0xFFF1F5F9),
          ),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 48,
            child: Center(
              child: Checkbox(
                value: isSelected,
                activeColor: Theme.of(context).colorScheme.primary,
                onChanged: (val) {
                  setState(() {
                    if (val == true) {
                      _selectedIds.add(alert['id']);
                    } else {
                      _selectedIds.remove(alert['id']);
                    }
                  });
                },
              ),
            ),
          ),
          const SizedBox(width: 8),

          // ── Clickable Alert Row Content (tapping opens details & auto-marks as read) ──
          Expanded(
            child: InkWell(
              onTap: () => _showViewAlertDialog(alert),
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    // ── Alert Title + description ──────────────────────────────
                    Expanded(
                      flex: 3,
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: categoryColor.withValues(
                                  alpha: _isDark ? 0.18 : 0.10),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(categoryIcon,
                                size: 16, color: categoryColor),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Flexible(
                                      child: Text(
                                        alert['title'] ?? 'Title',
                                        style: GoogleFonts.inter(
                                          fontWeight: isUnread
                                              ? FontWeight.w700
                                              : FontWeight.w600,
                                          fontSize: 13,
                                          color: isUnread
                                              ? (_isDark
                                                  ? const Color(0xFFC7D2FE)
                                                  : const Color(0xFF3730A3))
                                              : _textPrimary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    if (isUnread) ...[
                                      const SizedBox(width: 6),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                          color: Theme.of(context)
                                              .colorScheme
                                              .primary,
                                          borderRadius:
                                              BorderRadius.circular(4),
                                        ),
                                        child: Text(
                                          'NEW',
                                          style: GoogleFonts.inter(
                                            fontSize: 8,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                            letterSpacing: 0.6,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                                if (alertDesc.isNotEmpty) ...[
                                  const SizedBox(height: 2),
                                  Text(
                                    alertDesc,
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      color: _isDark
                                          ? (isUnread
                                              ? Colors.white54
                                              : Colors.white38)
                                          : (isUnread
                                              ? Theme.of(context)
                                                  .colorScheme
                                                  .primary
                                              : Colors.grey.shade600),
                                    ),
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 1,
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),

                    // ── Category badge (CENTER ALIGNED) ─────────────────────────
                    Expanded(
                      flex: 2,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: categoryColor.withValues(
                                alpha: _isDark ? 0.15 : 0.08),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: categoryColor.withValues(
                                  alpha: _isDark ? 0.30 : 0.20),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(categoryIcon,
                                  size: 12, color: categoryColor),
                              const SizedBox(width: 5),
                              Text(
                                displayCategory,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: categoryColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // ── Priority badge (CENTER ALIGNED) ─────────────────────────
                    // (Slug / URL rendered right before Priority)
                    Expanded(
                      flex: 3,
                      child: Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Builder(builder: (_) {
                          final slugUrl = _resolveAlertTargetUrl(alert);
                          return Row(
                            children: [
                              Expanded(
                                child: Tooltip(
                                  message: 'Open $slugUrl',
                                  child: ShamiitRouteLink(
                                    route: slugUrl,
                                    onTapOverride: () =>
                                        _openRelatedEntity(alert),
                                    child: InkWell(
                                      onTap: () {
                                        if (!shamiitShouldHandleNormalTap()) {
                                          return;
                                        }
                                        _openRelatedEntity(alert);
                                      },
                                      borderRadius: BorderRadius.circular(6),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                          color: _accent.withValues(
                                              alpha: _isDark ? 0.14 : 0.07),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: _accent.withValues(
                                                alpha: _isDark ? 0.28 : 0.18),
                                          ),
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.link_rounded,
                                                size: 12, color: _accent),
                                            const SizedBox(width: 4),
                                            Expanded(
                                              child: Text(
                                                slugUrl,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.jetBrainsMono(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.w600,
                                                  color: _isDark
                                                      ? const Color(0xFFA5B4FC)
                                                      : _accent,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 2),
                              Tooltip(
                                message: 'Copy slug URL',
                                child: InkWell(
                                  onTap: () => _copyTargetSlug(slugUrl),
                                  borderRadius: BorderRadius.circular(4),
                                  child: Padding(
                                    padding: const EdgeInsets.all(4),
                                    child: Icon(
                                      Icons.copy_rounded,
                                      size: 12,
                                      color: _textSecondary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          );
                        }),
                      ),
                    ),

                    Expanded(
                      flex: 2,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: priorityBg,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: priorityText,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                displayPriority,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: priorityText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                    // ── Created At (CENTER ALIGNED) ─────────────────────────────
                    Expanded(
                      flex: 2,
                      child: Center(
                        child: Text(
                          formattedTime,
                          textAlign: TextAlign.center,
                          style: GoogleFonts.inter(
                            fontSize: 11,
                            color: isUnread
                                ? (_isDark
                                    ? Colors.white70
                                    : Theme.of(context).colorScheme.primary)
                                : (_isDark
                                    ? Colors.white54
                                    : Colors.grey.shade700),
                            fontWeight:
                                isUnread ? FontWeight.w600 : FontWeight.normal,
                          ),
                        ),
                      ),
                    ),

                    // ── Status badge (CENTER ALIGNED) ───────────────────────────
                    Expanded(
                      flex: 2,
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: statusText,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                status,
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: statusText,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // ── Actions (CENTER ALIGNED) ────────────────────────────────
          SizedBox(
            width: 118,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                if (_hasSpecificTarget(alert)) ...[
                  Tooltip(
                    message: 'Open related screen',
                    child: ShamiitRouteLink(
                      route: _resolveAlertTargetUrl(alert),
                      onTapOverride: () => _openRelatedEntity(alert),
                      child: InkWell(
                        onTap: () {
                          if (!shamiitShouldHandleNormalTap()) return;
                          _openRelatedEntity(alert);
                        },
                        borderRadius: BorderRadius.circular(6),
                        child: Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: _accent.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Icon(
                            Icons.open_in_new_rounded,
                            size: 14,
                            color: _accent,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 4),
                ],
                Tooltip(
                  message: 'View details',
                  child: InkWell(
                    onTap: () {
                      _showViewAlertDialog(alert);
                    },
                    borderRadius: BorderRadius.circular(6),
                    child: Container(
                      width: 30,
                      height: 30,
                      decoration: BoxDecoration(
                        color: isUnread
                            ? Theme.of(context)
                                .colorScheme
                                .primary
                                .withValues(alpha: 0.15)
                            : Colors.transparent,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Icon(
                        Icons.visibility_outlined,
                        size: 16,
                        color: isUnread
                            ? Theme.of(context).colorScheme.primary
                            : (_isDark ? Colors.white60 : Colors.black54),
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                PopupMenuButton<String>(
                  icon: Icon(
                    Icons.more_vert,
                    size: 16,
                    color: _isDark ? Colors.white60 : Colors.black54,
                  ),
                  color: _isDark ? const Color(0xFF1E293B) : Colors.white,
                  onSelected: (val) {
                    if (val == 'view') {
                      _showViewAlertDialog(alert);
                    } else if (val == 'toggle_read') {
                      _toggleAlertRead(alert);
                    } else if (val == 'edit') {
                      _showEditAlertDialog(alert);
                    } else if (val == 'delete') {
                      _deleteAlert(alert['id']);
                    }
                  },
                  itemBuilder: (context) => [
                    const PopupMenuItem(
                      value: 'view',
                      child: Row(
                        children: [
                          Icon(Icons.visibility_outlined,
                              size: 14, color: Color(0xFF3B82F6)),
                          SizedBox(width: 8),
                          Text('View Details', style: TextStyle(fontSize: 11)),
                        ],
                      ),
                    ),
                    PopupMenuItem(
                      value: 'toggle_read',
                      child: Row(
                        children: [
                          Icon(
                            isUnread
                                ? Icons.mark_email_read_outlined
                                : Icons.mark_email_unread_outlined,
                            size: 14,
                            color: Theme.of(context).colorScheme.primary,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            isUnread ? 'Mark as Read' : 'Mark as Unread',
                            style: const TextStyle(fontSize: 11),
                          ),
                        ],
                      ),
                    ),
                    if (_canEditAlert(alert))
                      const PopupMenuItem(
                        value: 'edit',
                        child: Row(
                          children: [
                            Icon(Icons.edit_outlined,
                                size: 14, color: Colors.orange),
                            SizedBox(width: 8),
                            Text('Edit / Resolve',
                                style: TextStyle(fontSize: 11)),
                          ],
                        ),
                      ),
                    if (_canDeleteAlert(alert))
                      const PopupMenuItem(
                        value: 'delete',
                        child: Row(
                          children: [
                            Icon(Icons.delete_outline_rounded,
                                size: 14, color: Color(0xFFEF4444)),
                            SizedBox(width: 8),
                            Text('Delete',
                                style: TextStyle(
                                    fontSize: 11, color: Color(0xFFEF4444))),
                          ],
                        ),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTableFooter() {
    return AppPaginationBar(
      currentPage: _currentPage,
      totalItems: _totalAlerts,
      pageSize: _pageSize,
      currentItemCount: _alerts.length,
      pageSizes: const [5, 10, 20, 50, 100],
      itemLabel: 'alerts',
      showContainer: false,
      surfaceColor: _cardBg,
      borderColor: _borderColor,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      onPageChanged: (page) {
        setState(() => _currentPage = page);
        _fetchAlertsData();
      },
      onPageSizeChanged: (val) {
        setState(() {
          _pageSize = val;
          _currentPage = 1;
        });
        _fetchAlertsData();
      },
    );
  }

  Widget _buildDonutChartCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Alert Summary',
            style: GoogleFonts.outfit(
                fontSize: 13, fontWeight: FontWeight.bold, color: _textPrimary),
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 100,
                height: 100,
                child: CustomPaint(
                  painter: AlertsDonutPainter(
                    breakdown: _breakdown,
                    isDark: _isDark,
                  ),
                  child: Center(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Text(
                          '${_stats['total_alerts'] ?? 0}',
                          style: GoogleFonts.outfit(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _textPrimary),
                        ),
                        const Text('Total',
                            style: TextStyle(fontSize: 9, color: Colors.grey)),
                      ],
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  children: [
                    _buildDonutLegendRow('Critical',
                        _breakdown['critical'] ?? 0, const Color(0xFFEF4444)),
                    const SizedBox(height: 4),
                    _buildDonutLegendRow('High', _breakdown['high'] ?? 0,
                        const Color(0xFFF59E0B)),
                    const SizedBox(height: 4),
                    _buildDonutLegendRow('Warning', _breakdown['warning'] ?? 0,
                        const Color(0xFFD97706)),
                    const SizedBox(height: 4),
                    _buildDonutLegendRow('Info', _breakdown['info'] ?? 0,
                        const Color(0xFF3B82F6)),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDonutLegendRow(String name, int val, Color color) {
    final int total = ((_stats['total_alerts'] ?? 0) as num).toInt();
    final String pct =
        total > 0 ? ((val / total) * 100).toStringAsFixed(0) : '0';

    return Row(
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(
            child: Text(name,
                style: const TextStyle(fontSize: 10, color: Colors.grey))),
        Text('$val ($pct%)',
            style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  Widget _buildQuickFiltersCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Quick Filters',
            style: GoogleFonts.outfit(
                fontSize: 13, fontWeight: FontWeight.bold, color: _textPrimary),
          ),
          const SizedBox(height: 12),
          _buildQuickFilterRow('New Alerts', _stats['unread_alerts'] ?? 0, () {
            setState(() {
              _selectedTab = "Unread";
              _currentPage = 1;
            });
            _fetchAlertsData();
          }),
          _buildQuickFilterRow('In Progress', _stats['in_progress_alerts'] ?? 0,
              () {
            setState(() {
              _selectedStatus = "In Progress";
              _currentPage = 1;
            });
            _fetchAlertsData();
          }),
          _buildQuickFilterRow(
              'Resolved Today', _stats['resolved_today_alerts'] ?? 0, () {
            setState(() {
              _selectedTab = "Resolved";
              _currentPage = 1;
            });
            _fetchAlertsData();
          }),
          _buildQuickFilterRow(
              'Critical Alerts', _stats['critical_alerts'] ?? 0, () {
            setState(() {
              _selectedTab = "Critical";
              _currentPage = 1;
            });
            _fetchAlertsData();
          }),
        ],
      ),
    );
  }

  Widget _buildQuickFilterRow(String label, int count, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 8.0),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 11)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: Theme.of(context)
                    .colorScheme
                    .primary
                    .withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text(
                '$count',
                style: TextStyle(
                    color: Theme.of(context).colorScheme.primary,
                    fontSize: 9,
                    fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildNotificationSettingsCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Notification Settings',
            style: GoogleFonts.outfit(
                fontSize: 13, fontWeight: FontWeight.bold, color: _textPrimary),
          ),
          const SizedBox(height: 12),
          _buildSettingsSwitchRow('Email Notifications', 'email_notifications'),
          _buildSettingsSwitchRow('SMS Notifications', 'sms_alerts'),
          _buildSettingsSwitchRow(
              'Browser Notifications', 'push_notifications'),
          _buildSettingsSwitchRow('System Alert Sounds', 'system_alert_sounds'),
        ],
      ),
    );
  }

  Widget _buildSettingsSwitchRow(String label, String settingsKey) {
    final isEnabled = _settings[settingsKey] ?? false;

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11),
            ),
          ),
          const SizedBox(width: 8),
          Switch(
            value: isEnabled,
            activeThumbColor: Colors.white,
            onChanged: (val) => _updateSettings(settingsKey, val),
            activeTrackColor: const Color(0xFF10B981),
          ),
        ],
      ),
    );
  }

  Widget _buildHelpCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: const Color(0xFFEEF2FF),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.help_outline,
                  color: Theme.of(context).colorScheme.primary, size: 20),
              const SizedBox(width: 8),
              Text(
                'Need Help?',
                style: GoogleFonts.outfit(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: const Color(0xFF0F172A)),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'If you need help with alerts or notifications, our support team is here.',
            style: TextStyle(fontSize: 11, color: Color(0xFF374151)),
          ),
          const SizedBox(height: 12),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.primary,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              minimumSize: const Size.fromHeight(36),
            ),
            onPressed: () => context.go(widget.supportRoute),
            child: const Text('Contact Support',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 11,
                    fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  // ===========================================================
  // Create / Read / Update Dialogs (Matching Driver Management Style)
  // ===========================================================

  void _showCreateAlertDialog() {
    final titleController = TextEditingController();
    final descController = TextEditingController();
    final actionUrlController = TextEditingController(
      text: widget.isPlatformPortal
          ? '/platform/notifications'
          : '/admin/alerts-notifications',
    );
    String category = "System";
    String priority = "Critical";
    String status = "New";
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Dialog(
              backgroundColor: _cardBg,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Header ──
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                      color: _isDark
                          ? Colors.white.withValues(alpha: 0.03)
                          : const Color(0xFFF8FAFC),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: _accent.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.add_alert_rounded,
                                color: _accent, size: 22),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Create New Alert',
                                  style: GoogleFonts.inter(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: _textPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Broadcast a new system alert across the platform',
                                  style: GoogleFonts.inter(
                                      fontSize: 12, color: _textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded,
                                size: 20, color: _textSecondary),
                            onPressed: () => Navigator.pop(ctx),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: _borderColor),

                    // ── Body ──
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(22),
                        child: Form(
                          key: formKey,
                          child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextFormField(
                              controller: titleController,
                              style: GoogleFonts.inter(
                                  fontSize: 13, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Alert Title *',
                                hintText:
                                    'e.g. Scheduled Maintenance or Examination Update',
                                hintStyle: GoogleFonts.inter(
                                    fontSize: 12,
                                    color:
                                        _textSecondary.withValues(alpha: 0.6)),
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.campaign_outlined,
                                    color: _accent, size: 20),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                              validator: (val) =>
                                  val == null || val.trim().isEmpty
                                      ? 'Please enter a title'
                                      : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: descController,
                              maxLines: 3,
                              style: GoogleFonts.inter(
                                  fontSize: 13, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Description / Message',
                                hintText:
                                    'Enter detailed notification message for administrators and staff...',
                                hintStyle: GoogleFonts.inter(
                                    fontSize: 12,
                                    color:
                                        _textSecondary.withValues(alpha: 0.6)),
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.notes_rounded,
                                    color: _accent, size: 20),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildDialogDropdown(
                                    label: 'Category',
                                    value: category,
                                    icon: Icons.category_outlined,
                                    items: [
                                      "System",
                                      "Institutions",
                                      "Users",
                                      "Examinations",
                                      "Payments"
                                    ],
                                    onChanged: (val) {
                                      if (val != null)
                                        setDialogState(() => category = val);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildDialogDropdown(
                                    label: 'Priority Level',
                                    value: priority,
                                    icon: Icons.flag_outlined,
                                    items: [
                                      "Critical",
                                      "High",
                                      "Warning",
                                      "Info"
                                    ],
                                    onChanged: (val) {
                                      if (val != null)
                                        setDialogState(() => priority = val);
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            _buildDialogDropdown(
                              label: 'Initial Status',
                              value: status,
                              icon: Icons.timelapse_rounded,
                              items: ["New", "In Progress", "Resolved"],
                              onChanged: (val) {
                                if (val != null)
                                  setDialogState(() => status = val);
                              },
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: actionUrlController,
                              style: GoogleFonts.jetBrainsMono(
                                  fontSize: 12, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Target Slug / URL',
                                hintText: widget.isPlatformPortal
                                    ? '/platform/calendar'
                                    : '/admin/work',
                                hintStyle: GoogleFonts.jetBrainsMono(
                                    fontSize: 11.5,
                                    color:
                                        _textSecondary.withValues(alpha: 0.6)),
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.link_rounded,
                                    color: _accent, size: 19),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _presetSlugTargets.map((preset) {
                                final slug = preset['slug']!;
                                final selected =
                                    actionUrlController.text.trim() == slug;
                                return ChoiceChip(
                                  label: Text(preset['label']!,
                                      style: const TextStyle(fontSize: 11)),
                                  selected: selected,
                                  onSelected: (_) => setDialogState(
                                      () => actionUrlController.text = slug),
                                  visualDensity: VisualDensity.compact,
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ),
                    Divider(height: 1, color: _borderColor),

                    // ── Footer ──
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 14),
                      color: _isDark
                          ? Colors.white.withValues(alpha: 0.02)
                          : const Color(0xFFF8FAFC),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _textSecondary,
                              side: BorderSide(color: _borderColor),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                              elevation: 0,
                            ),
                            icon: const Icon(Icons.check_circle_outline,
                                size: 16),
                            label: const Text('Create Alert',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            onPressed: () async {
                              if (!formKey.currentState!.validate()) return;
                              try {
                                final endpoint = widget.isPlatformPortal
                                    ? '/platform/notifications/inbox'
                                    : '/admin/system-alerts';
                                final res = await ApiService().post(endpoint, {
                                  "title": titleController.text.trim(),
                                  "description": descController.text.trim(),
                                  "category": category,
                                  "priority": priority,
                                  "status": status,
                                  "action_url": actionUrlController.text.trim(),
                                });
                                if (res['success'] == true) {
                                  if (!mounted) return;
                                  Navigator.pop(ctx);
                                  _fetchAlertsData();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content:
                                          Text('Alert created successfully!'),
                                      backgroundColor: Color(0xFF10B981),
                                    ),
                                  );
                                }
                              } catch (e) {
                                debugPrint("Error creating alert: $e");
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showViewAlertDialog(Map<String, dynamic> alert) {
    // Automatically mark as read if currently unread
    if (!(alert['is_read'] ?? false)) {
      _toggleAlertRead(alert, forceValue: true);
    }
    bool isRead = alert['is_read'] == true;

    final alertDesc =
        (alert['description'] ?? alert['message'] ?? '').toString().trim();
    final displayCategory = _displayCategory(alert['category']?.toString());
    final displayPriority = _displayPriority(alert['priority']?.toString());
    final priority = _normalizePriority(alert['priority']?.toString());
    final status =
        _normalizeStatus(alert['status']?.toString(), alert['is_read'] == true);

    final formattedTime = alert['created_at'] != null
        ? DateFormatter.formatFullDateTime(alert['created_at'],
            separator: ' • ')
        : DateFormatter.formatFullDateTime(DateTime.now().toUtc(),
            separator: ' • ');

    // Category styling
    IconData categoryIcon = Icons.info_outline;
    Color categoryColor = _blue;
    final cat = alert['category'].toString().toLowerCase();
    if (cat.contains('inst')) {
      categoryIcon = Icons.domain_outlined;
      categoryColor = _red;
    } else if (cat.contains('user')) {
      categoryIcon = Icons.people_outline_rounded;
      categoryColor = _orange;
    } else if (cat.contains('sys')) {
      categoryIcon = Icons.dns_outlined;
      categoryColor = _blue;
    } else if (cat.contains('exam')) {
      categoryIcon = Icons.school_outlined;
      categoryColor = const Color(0xFF8B5CF6);
    } else if (cat.contains('pay')) {
      categoryIcon = Icons.currency_rupee_rounded;
      categoryColor = _green;
    }

    // Priority styling
    Color priorityColor = _blue;
    if (priority == 'Critical') {
      priorityColor = _red;
    } else if (priority == 'High') {
      priorityColor = const Color(0xFFF97316);
    } else if (priority == 'Warning') {
      priorityColor = _orange;
    }

    // Status styling
    Color statusColor = _accent;
    if (status == 'Resolved') {
      statusColor = _green;
    } else if (status == 'In Progress') {
      statusColor = const Color(0xFF0284C7);
    }

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (dialogCtx, setDialogState) {
            return Dialog(
              backgroundColor: _cardBg,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 540),
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      // ── Header ──
                      Container(
                        padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                        color: _isDark
                            ? Colors.white.withValues(alpha: 0.03)
                            : const Color(0xFFF8FAFC),
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Container(
                              width: 44,
                              height: 44,
                              decoration: BoxDecoration(
                                color: categoryColor.withValues(alpha: 0.12),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Icon(categoryIcon,
                                  color: categoryColor, size: 22),
                            ),
                            const SizedBox(width: 14),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    alert['title'] ?? 'Alert Details',
                                    style: GoogleFonts.inter(
                                        fontSize: 16,
                                        fontWeight: FontWeight.bold,
                                        color: _textPrimary),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    formattedTime,
                                    style: GoogleFonts.inter(
                                        fontSize: 11, color: _textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              icon: Icon(Icons.close_rounded,
                                  size: 20, color: _textSecondary),
                              onPressed: () => Navigator.pop(ctx),
                              tooltip: 'Close',
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: _borderColor),

                      // ── Body ──
                      Padding(
                        padding: const EdgeInsets.all(20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Message card
                            Container(
                              width: double.infinity,
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: _inputBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _borderColor),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      const Icon(Icons.format_quote_rounded,
                                          size: 16, color: _accent),
                                      const SizedBox(width: 6),
                                      Text(
                                        'ALERT MESSAGE',
                                        style: GoogleFonts.inter(
                                            fontSize: 11,
                                            fontWeight: FontWeight.bold,
                                            color: _textSecondary,
                                            letterSpacing: 0.6),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    alertDesc.isNotEmpty
                                        ? alertDesc
                                        : 'No description provided.',
                                    style: GoogleFonts.inter(
                                      fontSize: 13,
                                      height: 1.5,
                                      color: alertDesc.isNotEmpty
                                          ? _textPrimary
                                          : _textSecondary,
                                      fontStyle: alertDesc.isNotEmpty
                                          ? FontStyle.normal
                                          : FontStyle.italic,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 16),

                            // Metadata Details
                            Container(
                              padding: const EdgeInsets.all(16),
                              decoration: BoxDecoration(
                                color: _cardBg,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: _borderColor),
                              ),
                              child: Column(
                                children: [
                                  _buildDetailRowItem(
                                    icon: Icons.category_outlined,
                                    label: 'Category',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: categoryColor.withValues(
                                            alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                            color: categoryColor.withValues(
                                                alpha: 0.25)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(categoryIcon,
                                              size: 12, color: categoryColor),
                                          const SizedBox(width: 5),
                                          Text(displayCategory,
                                              style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: categoryColor)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Divider(
                                      height: 18,
                                      color:
                                          _borderColor.withValues(alpha: 0.5)),
                                  _buildDetailRowItem(
                                    icon: Icons.flag_outlined,
                                    label: 'Priority Level',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: priorityColor.withValues(
                                            alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                  color: priorityColor,
                                                  shape: BoxShape.circle)),
                                          const SizedBox(width: 6),
                                          Text(displayPriority,
                                              style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: priorityColor)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Divider(
                                      height: 18,
                                      color:
                                          _borderColor.withValues(alpha: 0.5)),
                                  _buildDetailRowItem(
                                    icon: Icons.timelapse_rounded,
                                    label: 'Current Status',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color:
                                            statusColor.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(14),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                              width: 6,
                                              height: 6,
                                              decoration: BoxDecoration(
                                                  color: statusColor,
                                                  shape: BoxShape.circle)),
                                          const SizedBox(width: 6),
                                          Text(status,
                                              style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: statusColor)),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Divider(
                                      height: 18,
                                      color:
                                          _borderColor.withValues(alpha: 0.5)),
                                  _buildDetailRowItem(
                                    icon: isRead
                                        ? Icons.mark_email_read_outlined
                                        : Icons.mark_email_unread_outlined,
                                    label: 'Delivery Status',
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 10, vertical: 4),
                                      decoration: BoxDecoration(
                                        color: isRead
                                            ? _green.withValues(alpha: 0.12)
                                            : _accent.withValues(alpha: 0.12),
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: isRead
                                              ? _green.withValues(alpha: 0.25)
                                              : _accent.withValues(alpha: 0.25),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            isRead
                                                ? Icons
                                                    .check_circle_outline_rounded
                                                : Icons
                                                    .mark_email_unread_outlined,
                                            size: 13,
                                            color: isRead ? _green : _accent,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            isRead
                                                ? 'Read'
                                                : 'Unread (Action Required)',
                                            style: GoogleFonts.inter(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w600,
                                              color: isRead ? _green : _accent,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                  Divider(
                                      height: 18,
                                      color:
                                          _borderColor.withValues(alpha: 0.5)),
                                  _buildDetailRowItem(
                                    icon: Icons.link_rounded,
                                    label: 'Target Slug / URL',
                                    child: Builder(builder: (_) {
                                      final targetSlug =
                                          _resolveAlertTargetUrl(alert);
                                      return Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          InkWell(
                                            onTap: () {
                                              Navigator.pop(ctx);
                                              _openRelatedEntity(alert);
                                            },
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            child: Container(
                                              constraints:
                                                  const BoxConstraints(
                                                      maxWidth: 260),
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                color: _accent.withValues(
                                                    alpha: 0.1),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                                border: Border.all(
                                                    color: _accent.withValues(
                                                        alpha: 0.25)),
                                              ),
                                              child: Text(
                                                targetSlug,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.jetBrainsMono(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: _accent,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          InkWell(
                                            onTap: () =>
                                                _copyTargetSlug(targetSlug),
                                            child: Icon(Icons.copy_rounded,
                                                size: 14,
                                                color: _textSecondary),
                                          ),
                                        ],
                                      );
                                    }),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                      Divider(height: 1, color: _borderColor),

                      // ── Footer ──
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 20, vertical: 14),
                        color: _isDark
                            ? Colors.white.withValues(alpha: 0.02)
                            : const Color(0xFFF8FAFC),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            TextButton.icon(
                              onPressed: () {
                                final targetState = !isRead;
                                setDialogState(() {
                                  isRead = targetState;
                                });
                                _toggleAlertRead(alert,
                                    forceValue: targetState);
                              },
                              icon: Icon(
                                isRead
                                    ? Icons.mark_email_unread_outlined
                                    : Icons.mark_email_read_outlined,
                                size: 16,
                                color: isRead ? _accent : _green,
                              ),
                              label: Text(
                                isRead ? 'Mark as Unread' : 'Mark as Read',
                                style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: isRead ? _accent : _green),
                              ),
                            ),
                            Row(
                              children: [
                                if (_hasSpecificTarget(alert)) ...[
                                  FilledButton.icon(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: _accent,
                                      foregroundColor: Colors.white,
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 10),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8)),
                                    ),
                                    icon: const Icon(
                                        Icons.open_in_new_rounded,
                                        size: 14),
                                    label: const Text('Open Item',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12)),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      _openRelatedEntity(alert);
                                    },
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                if (_canEditAlert(alert)) ...[
                                  OutlinedButton.icon(
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.orange,
                                      side: BorderSide(
                                          color: Colors.orange
                                              .withValues(alpha: 0.4)),
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 14, vertical: 10),
                                      shape: RoundedRectangleBorder(
                                          borderRadius:
                                              BorderRadius.circular(8)),
                                    ),
                                    icon: const Icon(Icons.edit_outlined,
                                        size: 14),
                                    label: const Text('Edit',
                                        style: TextStyle(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 12)),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      _showEditAlertDialog(alert);
                                    },
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                ElevatedButton(
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _cardBg,
                                    foregroundColor: _textPrimary,
                                    side: BorderSide(color: _borderColor),
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 18, vertical: 10),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                    elevation: 0,
                                  ),
                                  onPressed: () => Navigator.pop(ctx),
                                  child: const Text('Close',
                                      style: TextStyle(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 12)),
                                ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDetailRowItem({
    required IconData icon,
    required String label,
    required Widget child,
  }) {
    return Row(
      children: [
        Icon(icon, size: 16, color: _textSecondary),
        const SizedBox(width: 10),
        Text(
          label,
          style: GoogleFonts.inter(
              fontSize: 12, color: _textSecondary, fontWeight: FontWeight.w500),
        ),
        const Spacer(),
        child,
      ],
    );
  }

  void _showEditAlertDialog(Map<String, dynamic> alert) {
    final titleController = TextEditingController(text: alert['title'] ?? '');
    final descController = TextEditingController(
        text: (alert['description'] ?? alert['message'] ?? '').toString());
    final actionUrlController =
        TextEditingController(text: _resolveAlertTargetUrl(alert));
    String category = _normalizeCategory(alert['category']?.toString());
    String priority = _normalizePriority(alert['priority']?.toString());
    String status =
        _normalizeStatus(alert['status']?.toString(), alert['is_read'] == true);
    final formKey = GlobalKey<FormState>();

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return Dialog(
              backgroundColor: _cardBg,
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 580),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    // ── Header ──
                    Container(
                      padding: const EdgeInsets.fromLTRB(20, 18, 16, 18),
                      color: _isDark
                          ? Colors.white.withValues(alpha: 0.03)
                          : const Color(0xFFF8FAFC),
                      child: Row(
                        children: [
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: Colors.orange.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(Icons.edit_note_rounded,
                                color: Colors.orange, size: 22),
                          ),
                          const SizedBox(width: 14),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Edit / Resolve Alert',
                                  style: GoogleFonts.inter(
                                      fontSize: 16,
                                      fontWeight: FontWeight.bold,
                                      color: _textPrimary),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Update alert details, priority level, or mark as resolved',
                                  style: GoogleFonts.inter(
                                      fontSize: 12, color: _textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            icon: Icon(Icons.close_rounded,
                                size: 20, color: _textSecondary),
                            onPressed: () => Navigator.pop(ctx),
                            tooltip: 'Close',
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: _borderColor),

                    // ── Body ──
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.all(22),
                        child: Form(
                          key: formKey,
                          child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            TextFormField(
                              controller: titleController,
                              style: GoogleFonts.inter(
                                  fontSize: 13, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Alert Title *',
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.campaign_outlined,
                                    color: _accent, size: 20),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                              validator: (val) =>
                                  val == null || val.trim().isEmpty
                                      ? 'Please enter a title'
                                      : null,
                            ),
                            const SizedBox(height: 16),
                            TextFormField(
                              controller: descController,
                              maxLines: 3,
                              style: GoogleFonts.inter(
                                  fontSize: 13, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Description / Message',
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.notes_rounded,
                                    color: _accent, size: 20),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Expanded(
                                  child: _buildDialogDropdown(
                                    label: 'Category',
                                    value: category,
                                    icon: Icons.category_outlined,
                                    items: [
                                      "System",
                                      "Institutions",
                                      "Users",
                                      "Examinations",
                                      "Payments"
                                    ],
                                    onChanged: (val) {
                                      if (val != null)
                                        setDialogState(() => category = val);
                                    },
                                  ),
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: _buildDialogDropdown(
                                    label: 'Priority Level',
                                    value: priority,
                                    icon: Icons.flag_outlined,
                                    items: [
                                      "Critical",
                                      "High",
                                      "Warning",
                                      "Info"
                                    ],
                                    onChanged: (val) {
                                      if (val != null)
                                        setDialogState(() => priority = val);
                                    },
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 16),
                            _buildDialogDropdown(
                              label: 'Status',
                              value: status,
                              icon: Icons.timelapse_rounded,
                              items: ["New", "In Progress", "Resolved"],
                              onChanged: (val) {
                                if (val != null)
                                  setDialogState(() => status = val);
                              },
                            ),
                            const SizedBox(height: 14),
                            TextFormField(
                              controller: actionUrlController,
                              style: GoogleFonts.jetBrainsMono(
                                  fontSize: 12, color: _textPrimary),
                              decoration: InputDecoration(
                                labelText: 'Target Slug / URL',
                                hintStyle: GoogleFonts.jetBrainsMono(
                                    fontSize: 11.5,
                                    color:
                                        _textSecondary.withValues(alpha: 0.6)),
                                labelStyle: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                prefixIcon: const Icon(Icons.link_rounded,
                                    color: _accent, size: 19),
                                filled: true,
                                fillColor: _inputBg,
                                border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide:
                                        BorderSide(color: _borderColor)),
                                focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(10),
                                    borderSide: const BorderSide(
                                        color: _accent, width: 1.5)),
                                contentPadding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 12),
                              ),
                            ),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: _presetSlugTargets.map((preset) {
                                final slug = preset['slug']!;
                                final selected =
                                    actionUrlController.text.trim() == slug;
                                return ChoiceChip(
                                  label: Text(preset['label']!,
                                      style: const TextStyle(fontSize: 11)),
                                  selected: selected,
                                  onSelected: (_) => setDialogState(
                                      () => actionUrlController.text = slug),
                                  visualDensity: VisualDensity.compact,
                                );
                              }).toList(),
                            ),
                          ],
                        ),
                      ),
                    ),
                    ),
                    Divider(height: 1, color: _borderColor),

                    // ── Footer ──
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 14),
                      color: _isDark
                          ? Colors.white.withValues(alpha: 0.02)
                          : const Color(0xFFF8FAFC),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _textSecondary,
                              side: BorderSide(color: _borderColor),
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 18, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            onPressed: () => Navigator.pop(ctx),
                            child: const Text('Cancel',
                                style: TextStyle(
                                    fontWeight: FontWeight.w600, fontSize: 13)),
                          ),
                          const SizedBox(width: 12),
                          ElevatedButton.icon(
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 20, vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                              elevation: 0,
                            ),
                            icon: const Icon(Icons.save_rounded, size: 16),
                            label: const Text('Save Changes',
                                style: TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 13)),
                            onPressed: () async {
                              if (!formKey.currentState!.validate()) return;
                              try {
                                final bool newIsRead = (status == "Resolved")
                                    ? true
                                    : (status == "New"
                                        ? false
                                        : (alert['is_read'] ?? false));
                                final endpoint = widget.isPlatformPortal
                                    ? '/platform/notifications/inbox/${alert['id']}'
                                    : '/admin/system-alerts/${alert['id']}';
                                final res = await ApiService().put(endpoint, {
                                  "title": titleController.text.trim(),
                                  "description": descController.text.trim(),
                                  "category": category,
                                  "priority": priority,
                                  "status": status,
                                  "is_read": newIsRead,
                                  "action_url": actionUrlController.text.trim(),
                                });
                                if (res['success'] == true) {
                                  if (!mounted) return;
                                  Navigator.pop(ctx);
                                  _fetchAlertsData();
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content:
                                          Text('Alert updated successfully!'),
                                      backgroundColor: Color(0xFF10B981),
                                    ),
                                  );
                                }
                              } catch (e) {
                                debugPrint("Error updating alert: $e");
                              }
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildDialogDropdown({
    required String label,
    required String value,
    required List<String> items,
    required IconData icon,
    required ValueChanged<String?> onChanged,
  }) {
    // CRITICAL: Defensive guard to ensure value exists in items
    final safeItems = List<String>.from(items);
    if (!safeItems.contains(value)) {
      if (value.isNotEmpty) {
        safeItems.insert(0, value);
      } else if (safeItems.isNotEmpty) {
        value = safeItems.first;
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 12,
            color: _textSecondary,
          ),
        ),
        const SizedBox(height: 6),
        Container(
          height: 48,
          decoration: BoxDecoration(
            color: _inputBg,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: _borderColor),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              Icon(icon, size: 18, color: _accent),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonHideUnderline(
                  child: AppSearchableDropdown<String>.fromMenuItems(
                    value: value,
                    isExpanded: true,
                    style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: _textPrimary,
                    ),
                    dropdownColor: _cardBg,
                    icon: Icon(Icons.arrow_drop_down_rounded,
                        color: _textSecondary),
                    onChanged: onChanged,
                    items: safeItems.map((item) {
                      return DropdownMenuItem<String>(
                        value: item,
                        child: Text(item),
                      );
                    }).toList(),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class AlertsDonutPainter extends CustomPainter {
  final Map<String, dynamic> breakdown;
  final bool isDark;

  AlertsDonutPainter({required this.breakdown, required this.isDark});

  @override
  void paint(Canvas canvas, Size size) {
    final double critical = (breakdown['critical'] ?? 0).toDouble();
    final double high = (breakdown['high'] ?? 0).toDouble();
    final double warning = (breakdown['warning'] ?? 0).toDouble();
    final double info = (breakdown['info'] ?? 0).toDouble();

    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.width - 10) / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    // Draw background track ring
    final bgPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9
      ..color = isDark
          ? Colors.white.withValues(alpha: 0.08)
          : const Color(0xFFE2E8F0);
    canvas.drawCircle(center, radius, bgPaint);

    final double total = critical + high + warning + info;
    if (total == 0) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 9;

    double startAngle = -3.14159 / 2; // Start from top 12 o'clock

    // Critical (Red)
    if (critical > 0) {
      paint.color = const Color(0xFFEF4444);
      final sweepAngle = (critical / total) * 2 * 3.14159;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }

    // High (Orange)
    if (high > 0) {
      paint.color = const Color(0xFFF59E0B);
      final sweepAngle = (high / total) * 2 * 3.14159;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }

    // Warning (Amber)
    if (warning > 0) {
      paint.color = const Color(0xFFD97706);
      final sweepAngle = (warning / total) * 2 * 3.14159;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }

    // Info (Blue)
    if (info > 0) {
      paint.color = const Color(0xFF3B82F6);
      final sweepAngle = (info / total) * 2 * 3.14159;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
