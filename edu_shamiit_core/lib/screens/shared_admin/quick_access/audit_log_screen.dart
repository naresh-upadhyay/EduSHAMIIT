import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:shared_preferences/shared_preferences.dart';

class AuditLogScreen extends StatefulWidget {
  final String? initialSearch;
  const AuditLogScreen({super.key, this.initialSearch});

  @override
  State<AuditLogScreen> createState() => _AuditLogScreenState();
}

class _AuditLogScreenState extends State<AuditLogScreen> {
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _scaffoldBg => _isDark ? const Color(0xFF090B15) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF13182C) : Colors.white;
  Color get _selectedRowBg => _isDark ? const Color(0xFF1E204A) : const Color(0xFFEEF2F6);
  Color get _borderColor => _isDark ? Colors.white10 : const Color(0xFFE2E8F0);
  Color get _textPrimary => _isDark ? Colors.white : Colors.black87;
  Color get _textSecondary => _isDark ? Colors.white70 : Colors.black54;
  Color get _textFaded => _isDark ? Colors.white54 : Colors.black45;
  Color get _textMuted => _isDark ? Colors.white30 : Colors.black38;

  // Loading and pagination states
  bool _isLoading = true;
  int _currentPage = 1;
  int _pageSize = 10;
  int _totalEvents = 0;

  // Data lists
  List<dynamic> _logs = [];
  List<dynamic> _users = [];
  Map<String, dynamic> _stats = {};
  Map<String, dynamic>? _selectedLog;

  // Selection state for export multiselect
  final Set<String> _selectedLogs = {};

  // Active filter values
  String _selectedEventType = 'All Event Types';
  String _selectedUser = 'All Users';
  String _selectedModule = 'All Modules';
  String _selectedStatus = 'All Status';
  DateTimeRange? _dateRange;

  // Search controller
  final TextEditingController _searchController = TextEditingController();

  // Sorting
  String _sortBy = 'created_at';
  bool _sortAscending = false;

  // Constant Dropdown Options
  final List<String> _eventTypes = [
    'All Event Types',
    'Create',
    'Update',
    'Delete',
    'Login',
    'Login Failed',
    'Export',
    'Backup',
    'Permission Change',
    'Bulk Update'
  ];

  final List<String> _modules = [
    'All Modules',
    'Institutions',
    'Users',
    'Students',
    'Teachers',
    'Authentication',
    'Settings',
    'Reports',
    'System'
  ];

  final List<String> _statuses = ['All Status', 'Success', 'Failed'];

  @override
  void initState() {
    super.initState();
    if (widget.initialSearch != null) {
      _searchController.text = widget.initialSearch!;
    }
    _fetchFilterData();
    _fetchLogs();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  // Fetch users to populate dropdown filter
  Future<void> _fetchFilterData() async {
    try {
      final usersRes = await ApiService().get('/admin/audit-logs/users', useCache: false);
      if (!mounted) return;
      final dynamic rawUsers = usersRes['data'];
      final List<dynamic> parsedUsers = rawUsers is List
          ? rawUsers
          : (rawUsers is Map
              ? ((rawUsers['users'] ?? rawUsers['items'] ?? const []) as List<dynamic>)
              : const <dynamic>[]);
      setState(() {
        if (usersRes['success'] == true) {
          _users = parsedUsers;
        }
      });
    } catch (e) {
      debugPrint('Error loading filter dropdown data: $e');
    }
  }

  // Fetch the actual audit logs list and the summary metrics
  Future<void> _fetchLogs() async {
    setState(() {
      _isLoading = true;
    });
    try {
      final queryParams = {
        'page': _currentPage,
        'page_size': _pageSize,
        'sort_by': _sortBy,
        'sort_order': _sortAscending ? 'asc' : 'desc',
        if (_searchController.text.isNotEmpty) 'search': _searchController.text,
        if (_selectedEventType != 'All Event Types') 'event_type': _selectedEventType,
        if (_selectedModule != 'All Modules') 'module': _selectedModule,
        if (_selectedStatus != 'All Status') 'status': _selectedStatus,
        if (_selectedUser != 'All Users') 'user_email': _selectedUser,
        if (_dateRange != null) 'start_date': DateFormat('yyyy-MM-dd').format(_dateRange!.start),
        if (_dateRange != null) 'end_date': DateFormat('yyyy-MM-dd').format(_dateRange!.end),
      };

      final res = await ApiService().get('/admin/audit-logs', query: queryParams, useCache: false);

      if (res['success'] == true && res['data'] != null) {
        final data = res['data'];
        if (!mounted) return;
        setState(() {
          _logs = data['logs'] ?? [];
          _totalEvents = data['total'] ?? 0;
          _stats = data['stats'] ?? {};

          // Auto-select first log on wide screens if none selected
          if (_logs.isNotEmpty && _selectedLog == null) {
            _selectedLog = _logs.first;
          }
        });
      }
    } catch (e) {
      debugPrint('Error fetching audit logs: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  Widget _buildSortableAuditHeader(String label, String colKey) {
    final isActive = _sortBy == colKey;
    return InkWell(
      onTap: () {
        setState(() {
          if (_sortBy == colKey) {
            _sortAscending = !_sortAscending;
          } else {
            _sortBy = colKey;
            _sortAscending = colKey != 'created_at';
          }
          _currentPage = 1;
        });
        _fetchLogs();
      },
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: Text(
              label,
              style: TextStyle(
                color: isActive ? Theme.of(context).colorScheme.primary : _textSecondary,
                fontSize: 11,
                fontWeight: FontWeight.bold,
              ),
              overflow: TextOverflow.ellipsis,
            ),
          ),
          const SizedBox(width: 4),
          Icon(
            isActive
                ? (_sortAscending ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded)
                : Icons.unfold_more_rounded,
            size: 11,
            color: isActive ? Theme.of(context).colorScheme.primary : _textFaded,
          ),
        ],
      ),
    );
  }

  // Export logs to CSV or Excel
  Future<void> _exportLogs([String format = 'csv']) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final token = prefs.getString('auth_token');

      final queryParams = <String, String>{
        if (token != null) 'token': token,
        if (_selectedLogs.isNotEmpty) 'ids': _selectedLogs.join(','),
        if (_searchController.text.isNotEmpty) 'search': _searchController.text,
        if (_selectedEventType != 'All Event Types') 'event_type': _selectedEventType,
        if (_selectedModule != 'All Modules') 'module': _selectedModule,
        if (_selectedStatus != 'All Status') 'status': _selectedStatus,
        if (_selectedUser != 'All Users') 'user_email': _selectedUser,
        if (_dateRange != null) 'start_date': DateFormat('yyyy-MM-dd').format(_dateRange!.start),
        if (_dateRange != null) 'end_date': DateFormat('yyyy-MM-dd').format(_dateRange!.end),
        'format': format,
      };

      final queryString = Uri(queryParameters: queryParams).query;
      final exportPath = ApiService.rewriteEndpoint('/admin/audit-logs/export');
      final exportUrl = '${AppConfig.apiBaseUrl}$exportPath?$queryString';
      final uri = Uri.parse(exportUrl);

      if (await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not download/export logs.')),
        );
      }
    } catch (e) {
      debugPrint('Error exporting logs: $e');
    }
  }

  Future<void> _showDatePicker() async {
    final result = await PremiumDateRangeDialog.show(
      context,
      initialStartDate: _dateRange?.start,
      initialEndDate: _dateRange?.end,
      firstDate: DateTime(2020),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      title: 'Filter Audit Logs by Date Range',
    );
    if (result == null) return;
    if (result.isCleared) {
      setState(() {
        _dateRange = null;
        _currentPage = 1;
      });
      _fetchLogs();
      return;
    }
    final range = result.toDateTimeRange();
    if (range != null) {
      setState(() {
        _dateRange = range;
        _currentPage = 1;
      });
      _fetchLogs();
    }
  }

  void _resetFilters() {
    setState(() {
      _searchController.clear();
      _selectedEventType = 'All Event Types';
      _selectedUser = 'All Users';
      _selectedModule = 'All Modules';
      _selectedStatus = 'All Status';
      _dateRange = null;
      _currentPage = 1;
    });
    _fetchLogs();
  }

  @override
  Widget build(BuildContext context) {
    final isDesktop = Responsive.isDesktop(context);
    final isMobile = Responsive.isMobile(context);
    final theme = Theme.of(context);

    final themeData = _isDark
        ? ThemeData.dark().copyWith(
            scaffoldBackgroundColor: _scaffoldBg,
            cardColor: _cardBg,
            primaryColor: theme.primaryColor,
            dividerColor: _borderColor,
          )
        : ThemeData.light().copyWith(
            scaffoldBackgroundColor: _scaffoldBg,
            cardColor: _cardBg,
            primaryColor: theme.primaryColor,
            dividerColor: _borderColor,
          );

    return Theme(
      data: themeData,
      child: Scaffold(
        backgroundColor: _scaffoldBg,
        body: SafeArea(
          child: SingleChildScrollView(
            child: Padding(
              padding: EdgeInsets.all(Responsive.horizontalPadding(context)),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeader(),
                  const SizedBox(height: 20),
                  _buildStatsRow(),
                  const SizedBox(height: 24),
                  _buildFilterAndSearchRow(),
                  const SizedBox(height: 16),
                  SizedBox(
                    height: isMobile ? 700 : 650,
                    child: isDesktop
                        ? Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Expanded(child: _buildLogsTableContainer()),
                              if (_selectedLog != null) ...[
                                const SizedBox(width: 20),
                                SizedBox(
                                  width: 380,
                                  child: _buildEventDetailsPanel(),
                                ),
                              ]
                            ],
                          )
                        : _buildLogsTableContainer(),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  // --- UI Components ---

  Widget _buildHeader() {
    final isMobile = Responsive.isMobile(context);

    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Audit Logs',
          style: TextStyle(
            color: _textPrimary,
            fontSize: 26,
            fontWeight: FontWeight.bold,
            fontFamily: 'Outfit',
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Track and review all system activities and changes across the platform.',
          style: TextStyle(
            color: Colors.grey[400],
            fontSize: 12,
            fontFamily: 'Outfit',
          ),
        ),
      ],
    );
    final filterActions = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Date picker button
        OutlinedButton.icon(
          onPressed: _showDatePicker,
          icon: Icon(
            Icons.date_range_rounded,
            size: isMobile ? 14 : 16,
            color: _dateRange != null
                ? Theme.of(context).colorScheme.primary
                : _textSecondary,
          ),
          label: Text(
            _dateRange == null
                ? 'Select Dates'
                : '${DateFormatter.formatDate(_dateRange!.start)} - ${DateFormatter.formatDate(_dateRange!.end)}',
            style: TextStyle(
              fontSize: isMobile ? 11 : 12,
              fontWeight: _dateRange != null ? FontWeight.w600 : FontWeight.w500,
              color: _dateRange != null
                  ? Theme.of(context).colorScheme.primary
                  : _textPrimary,
            ),
          ),
          style: OutlinedButton.styleFrom(
            backgroundColor: _dateRange != null
                ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.08)
                : _cardBg,
            side: BorderSide(
              color: _dateRange != null
                  ? Theme.of(context).colorScheme.primary.withValues(alpha: 0.45)
                  : _borderColor,
            ),
            padding: EdgeInsets.symmetric(
              horizontal: isMobile ? 10 : 14,
              vertical: isMobile ? 10 : 13,
            ),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
        const SizedBox(width: 8),
        // Reset filters button
        IconButton(
          icon: Icon(Icons.refresh, color: _textSecondary),
          tooltip: 'Reset Filters',
          onPressed: _resetFilters,
          style: IconButton.styleFrom(
            backgroundColor: _cardBg,
            side: BorderSide(color: _borderColor),
            padding: EdgeInsets.all(isMobile ? 8 : 12),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
          ),
        ),
      ],
    );

    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          titleColumn,
          const SizedBox(height: 16),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: filterActions,
          ),
        ],
      );
    }

    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(child: titleColumn),
        const SizedBox(width: 16),
        filterActions,
      ],
    );
  }

  Widget _buildDropdownButton({
    required String value,
    required IconData icon,
    required List<String> items,
    required ValueChanged<String?> onChanged,
    double? width,
  }) {
    final isMobile = Responsive.isMobile(context);
    final finalWidth = width ?? (isMobile ? 140.0 : 160.0);

    return AppSearchableDropdown<String>(
      width: finalWidth,
      value: value,
      icon: icon,
      items: items,
      pinAllOption: true,
      onChanged: onChanged,
    );
  }

  Widget _buildStatsRow() {
    final list = [
      _buildStatCard(
        title: 'Total Events',
        value: _stats['total_events']?['value']?.toString() ?? '24,589',
        change: _stats['total_events']?['change']?.toString() ?? '18.6',
        isIncrease: _stats['total_events']?['is_increase'] ?? true,
        icon: Icons.article_outlined,
        color: Theme.of(context).colorScheme.primary,
      ),
      _buildStatCard(
        title: 'Critical Events',
        value: _stats['critical_events']?['value']?.toString() ?? '128',
        change: _stats['critical_events']?['change']?.toString() ?? '8.3',
        isIncrease: _stats['critical_events']?['is_increase'] ?? true,
        icon: Icons.shield_outlined,
        color: const Color(0xFF0EA5E9),
      ),
      _buildStatCard(
        title: 'Users Involved',
        value: _stats['users_involved']?['value']?.toString() ?? '342',
        change: _stats['users_involved']?['change']?.toString() ?? '12.4',
        isIncrease: _stats['users_involved']?['is_increase'] ?? true,
        icon: Icons.people_outline_rounded,
        color: const Color(0xFF10B981),
      ),
      _buildStatCard(
        title: 'Failed Attempts',
        value: _stats['failed_attempts']?['value']?.toString() ?? '89',
        change: _stats['failed_attempts']?['change']?.toString() ?? '-4.7',
        isIncrease: _stats['failed_attempts']?['is_increase'] ?? false,
        icon: Icons.lock_outline_rounded,
        color: const Color(0xFFF59E0B),
      ),
      _buildStatCard(
        title: 'Data Changes',
        value: _stats['data_changes']?['value']?.toString() ?? '5,672',
        change: _stats['data_changes']?['change']?.toString() ?? '20.1',
        isIncrease: _stats['data_changes']?['is_increase'] ?? true,
        icon: Icons.storage_outlined,
        color: const Color(0xFF8B5CF6),
      ),
    ];

    return LayoutBuilder(builder: (context, constraints) {
      final width = constraints.maxWidth;
      final int cols;
      const double spacing = 12.0;
      if (width >= 820) {
        cols = 5;
      } else if (width >= 540) {
        cols = 3;
      } else if (width >= 360) {
        cols = 2;
      } else {
        cols = 1;
      }
      final double totalSpacing = (cols - 1) * spacing;
      final double cardWidth = ((width - totalSpacing) / cols).floorToDouble();

      return Wrap(
        spacing: spacing,
        runSpacing: spacing,
        children: list.map((item) => SizedBox(width: cardWidth, child: item)).toList(),
      );
    });
  }

  Widget _buildStatCard({
    required String title,
    required String value,
    required String change,
    required bool isIncrease,
    required IconData icon,
    required Color color,
  }) {
    final changeText = isIncrease ? '↑ $change%' : '↓ ${change.replaceAll('-', '')}%';
    final trendColor = isIncrease ? const Color(0xFF10B981) : const Color(0xFFEF4444);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _borderColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  title,
                  style: TextStyle(color: _textFaded, fontSize: 11, fontFamily: 'Outfit'),
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 6),
                Text(
                  value,
                  style: TextStyle(color: _textPrimary, fontSize: 20, fontWeight: FontWeight.bold, fontFamily: 'Outfit'),
                ),
                const SizedBox(height: 4),
                Text(
                  '$changeText vs last 7 days',
                  style: TextStyle(color: trendColor, fontSize: 9, fontWeight: FontWeight.w500, fontFamily: 'Outfit'),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: color.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: color, size: 20),
          )
        ],
      ),
    );
  }

  Widget _buildFilterAndSearchRow() {
    final isMobile = Responsive.isMobile(context);

    final searchField = TextField(
      controller: _searchController,
      onSubmitted: (_) {
        setState(() {
          _currentPage = 1;
        });
        _fetchLogs();
      },
      style: TextStyle(color: _textPrimary, fontSize: isMobile ? 11 : 12),
      decoration: InputDecoration(
        hintText: 'Search...',
        hintStyle: TextStyle(color: _textMuted, fontSize: 11),
        prefixIcon: Icon(Icons.search, color: _textFaded, size: isMobile ? 12 : 14),
        fillColor: _cardBg,
        filled: true,
        contentPadding: EdgeInsets.symmetric(horizontal: 10, vertical: isMobile ? 6 : 8),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _borderColor),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(8),
          borderSide: BorderSide(color: _borderColor),
        ),
      ),
    );

    final exportButton = PopupMenuButton<String>(
      onSelected: (String format) {
        _exportLogs(format);
      },
      color: _cardBg,
      itemBuilder: (BuildContext context) => <PopupMenuEntry<String>>[
        PopupMenuItem<String>(
          value: 'csv',
          child: Row(
            children: [
              Icon(Icons.description_outlined, size: 16, color: _textSecondary),
              const SizedBox(width: 8),
              Text('Export as CSV', style: TextStyle(color: _textPrimary, fontSize: 12)),
            ],
          ),
        ),
        PopupMenuItem<String>(
          value: 'excel',
          child: Row(
            children: [
              Icon(Icons.table_chart_outlined, size: 16, color: _textSecondary),
              const SizedBox(width: 8),
              Text('Export as Excel', style: TextStyle(color: _textPrimary, fontSize: 12)),
            ],
          ),
        ),
      ],
      child: Container(
        padding: EdgeInsets.symmetric(horizontal: isMobile ? 10 : 12, vertical: isMobile ? 8 : 10),
        decoration: BoxDecoration(
          color: _selectedRowBg,
          border: Border.all(color: const Color(0xFF373A7A)),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.file_download_outlined, size: isMobile ? 12 : 14, color: const Color(0xFF818CF8)),
            const SizedBox(width: 6),
            Text('Export', style: TextStyle(color: const Color(0xFF818CF8), fontSize: isMobile ? 10 : 11, fontWeight: FontWeight.bold)),
          ],
        ),
      ),
    );

    final eventTypeDropdown = _buildDropdownButton(
      value: _selectedEventType,
      icon: Icons.category_outlined,
      items: _eventTypes,
      onChanged: (val) {
        setState(() {
          _selectedEventType = val!;
          _currentPage = 1;
        });
        _fetchLogs();
      },
      width: isMobile ? 130.0 : 160.0,
    );

    final userDropdown = _buildDropdownButton(
      value: _selectedUser,
      icon: Icons.person_outline,
      items: ['All Users', ..._users.map((u) => (u['user_email'] ?? 'Unknown User') as String)],
      onChanged: (val) {
        setState(() {
          _selectedUser = val!;
          _currentPage = 1;
        });
        _fetchLogs();
      },
      width: isMobile ? 160.0 : 220.0,
    );

    final moduleDropdown = _buildDropdownButton(
      value: _selectedModule,
      icon: Icons.view_module_outlined,
      items: _modules,
      onChanged: (val) {
        setState(() {
          _selectedModule = val!;
          _currentPage = 1;
        });
        _fetchLogs();
      },
      width: isMobile ? 130.0 : 160.0,
    );

    final statusDropdown = _buildDropdownButton(
      value: _selectedStatus,
      icon: Icons.check_circle_outline_rounded,
      items: _statuses,
      onChanged: (val) {
        setState(() {
          _selectedStatus = val!;
          _currentPage = 1;
        });
        _fetchLogs();
      },
      width: isMobile ? 120.0 : 150.0,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (isMobile || constraints.maxWidth < 1060) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: searchField),
                  const SizedBox(width: 8),
                  exportButton,
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  eventTypeDropdown,
                  userDropdown,
                  moduleDropdown,
                  statusDropdown,
                ],
              ),
            ],
          );
        }

        return Row(
          children: [
            Expanded(flex: 2, child: searchField),
            const SizedBox(width: 12),
            eventTypeDropdown,
            const SizedBox(width: 12),
            userDropdown,
            const SizedBox(width: 12),
            moduleDropdown,
            const SizedBox(width: 12),
            statusDropdown,
            const SizedBox(width: 12),
            exportButton,
          ],
        );
      },
    );
  }

  Widget _buildLogsTableContainer() {
    final theme = Theme.of(context);
    final isMobile = Responsive.isMobile(context);
    final allSelected = _logs.isNotEmpty &&
        _logs.every((l) => _selectedLogs.contains(l['id']?.toString() ?? ''));
    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _borderColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: _isLoading
                ? Center(
                    child: CircularProgressIndicator(color: theme.primaryColor))
                : SingleChildScrollView(
                    child: ResizableFlexTable(
                      storageKey: 'edu_audit_logs_table_${isMobile ? "m" : "d"}',
                      headerHeight: 40,
                      headerColor: _cardBg,
                      divider: Divider(height: 1, color: _borderColor),
                      leadingWidth: 44,
                      leadingHeader: Center(
                        child: Checkbox(
                          value: allSelected,
                          activeColor: theme.colorScheme.primary,
                          checkColor: Colors.white,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                for (final l in _logs) {
                                  final logId = l['id']?.toString();
                                  if (logId != null) _selectedLogs.add(logId);
                                }
                              } else {
                                for (final l in _logs) {
                                  final logId = l['id']?.toString();
                                  if (logId != null) {
                                    _selectedLogs.remove(logId);
                                  }
                                }
                              }
                            });
                          },
                        ),
                      ),
                      leadingCellBuilder: (_, idx) {
                        final log = _logs[idx];
                        final logId = log['id']?.toString() ?? '';
                        return Center(
                          child: Checkbox(
                            value: _selectedLogs.contains(logId),
                            activeColor: theme.colorScheme.primary,
                            checkColor: Colors.white,
                            onChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _selectedLogs.add(logId);
                                } else {
                                  _selectedLogs.remove(logId);
                                }
                              });
                            },
                          ),
                        );
                      },
                      columns: [
                        const ResizableFlexColumn(key: 'time', flex: 2, initialWidth: 120, minWidth: 72),
                        const ResizableFlexColumn(key: 'user', flex: 3, initialWidth: 170, minWidth: 90),
                        if (!isMobile) ...[
                          const ResizableFlexColumn(key: 'event_type', flex: 2, initialWidth: 120, minWidth: 72),
                          const ResizableFlexColumn(key: 'module', flex: 2, initialWidth: 110, minWidth: 72),
                        ],
                        const ResizableFlexColumn(key: 'action', flex: 2, initialWidth: 115, minWidth: 72),
                        if (!isMobile) ...[
                          const ResizableFlexColumn(key: 'resource', flex: 3, initialWidth: 165, minWidth: 80),
                          const ResizableFlexColumn(key: 'ip', flex: 2, initialWidth: 110, minWidth: 72),
                        ],
                        const ResizableFlexColumn(key: 'status', flex: 2, initialWidth: 90, minWidth: 64),
                      ],
                      headerCellsBuilder: (_, __) => [
                        _buildSortableAuditHeader('Time', 'created_at'),
                        _buildSortableAuditHeader('User', 'user_name'),
                        if (!isMobile) ...[
                          _buildSortableAuditHeader('Event Type', 'event_type'),
                          _buildSortableAuditHeader('Module', 'module'),
                        ],
                        _buildSortableAuditHeader('Action', 'action'),
                        if (!isMobile) ...[
                          _buildSortableAuditHeader('Resource', 'resource'),
                          _buildSortableAuditHeader('IP Address', 'ip_address'),
                        ],
                        _buildSortableAuditHeader('Status', 'status'),
                      ],
                      rowCount: _logs.length,
                      emptyState: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 48),
                        child: Center(
                          child: Text('No audit logs found.',
                              style: TextStyle(color: _textFaded)),
                        ),
                      ),
                      rowWrapper: (_, idx, rowWidget) {
                        final log = _logs[idx];
                        final isSelected = _selectedLog != null &&
                            _selectedLog!['id'] == log['id'];
                        return InkWell(
                          onTap: () {
                            setState(() => _selectedLog = log);
                            if (isMobile) _showEventDetailsBottomSheet(log);
                          },
                          child: Container(
                            color: isSelected
                                ? _selectedRowBg
                                : Colors.transparent,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: rowWidget,
                          ),
                        );
                      },
                      rowCellsBuilder: (_, idx, __) =>
                          _buildAuditRowCells(_logs[idx], isMobile),
                    ),
                  ),
          ),
          Divider(height: 1, color: _borderColor),
          _buildTableFooter(),
        ],
      ),
    );
  }

  List<Widget> _buildAuditRowCells(Map<String, dynamic> log, bool isMobile) {
    final timeStr = log['created_at'] != null
        ? DateFormatter.formatDateTime(log['created_at'],
            withSeconds: true, separator: '\n', fallback: '-')
        : '-';

    Color badgeColor = const Color(0xFF6366F1);
    IconData badgeIcon = Icons.info_outline;

    final evType = log['event_type']?.toString().toLowerCase() ?? '';
    if (evType.contains('create')) {
      badgeColor = const Color(0xFF0EA5E9);
      badgeIcon = Icons.add;
    } else if (evType.contains('update')) {
      badgeColor = const Color(0xFF10B981);
      badgeIcon = Icons.edit_outlined;
    } else if (evType.contains('delete')) {
      badgeColor = const Color(0xFFEF4444);
      badgeIcon = Icons.delete_outline;
    } else if (evType.contains('login')) {
      badgeColor = const Color(0xFF8B5CF6);
      badgeIcon = Icons.login;
    } else if (evType.contains('failed')) {
      badgeColor = const Color(0xFFF59E0B);
      badgeIcon = Icons.warning_amber_rounded;
    } else if (evType.contains('backup')) {
      badgeColor = const Color(0xFF10B981);
      badgeIcon = Icons.backup_outlined;
    } else if (evType.contains('export')) {
      badgeColor = const Color(0xFF8B5CF6);
      badgeIcon = Icons.file_download_outlined;
    }

    final isSuccess = log['status']?.toString().toLowerCase() == 'success';

    return [
      Text(timeStr,
          style: TextStyle(color: _textPrimary, fontSize: 11, fontFamily: 'Outfit')),
      Row(
        children: [
          CircleAvatar(
            radius: 12,
            backgroundColor:
                Theme.of(context).colorScheme.primary.withValues(alpha: 0.15),
            child: Text(
              (log['user_name'] ?? 'U')[0].toUpperCase(),
              style: TextStyle(
                  color: Theme.of(context).colorScheme.primary,
                  fontSize: 9,
                  fontWeight: FontWeight.bold),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  log['user_name'] ?? 'Unknown User',
                  style: TextStyle(
                      color: _textPrimary,
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      fontFamily: 'Outfit'),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  log['user_role'] ?? 'User',
                  style: TextStyle(color: _textMuted, fontSize: 9),
                  overflow: TextOverflow.ellipsis,
                ),
              ],
            ),
          ),
        ],
      ),
      if (!isMobile)
        Align(
          alignment: Alignment.centerLeft,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: badgeColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(color: badgeColor.withValues(alpha: 0.24)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(badgeIcon, color: badgeColor, size: 10),
                const SizedBox(width: 4),
                Flexible(
                  child: Text(
                    log['event_type'] ?? 'Info',
                    style: TextStyle(
                        color: badgeColor,
                        fontSize: 8,
                        fontWeight: FontWeight.bold,
                        fontFamily: 'Outfit'),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
      if (!isMobile)
        Text(log['module'] ?? 'System',
            style: TextStyle(
                color: _textSecondary, fontSize: 11, fontFamily: 'Outfit'),
            overflow: TextOverflow.ellipsis),
      Text(log['action'] ?? '-',
          style: TextStyle(
              color: _textSecondary, fontSize: 11, fontFamily: 'Outfit'),
          overflow: TextOverflow.ellipsis),
      if (!isMobile)
        Text(log['resource'] ?? '-',
            style: TextStyle(
                color: _textFaded, fontSize: 11, fontFamily: 'Outfit'),
            overflow: TextOverflow.ellipsis),
      if (!isMobile)
        Text(log['ip_address'] ?? '-',
            style: TextStyle(
                color: _textMuted, fontSize: 11, fontFamily: 'Outfit'),
            overflow: TextOverflow.ellipsis),
      Align(
        alignment: Alignment.centerLeft,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
          decoration: BoxDecoration(
            color: isSuccess
                ? const Color(0xFF10B981).withValues(alpha: 0.12)
                : const Color(0xFFEF4444).withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: isSuccess
                  ? const Color(0xFF10B981).withValues(alpha: 0.24)
                  : const Color(0xFFEF4444).withValues(alpha: 0.24),
            ),
          ),
          child: Text(
            isSuccess ? 'Success' : 'Failed',
            style: TextStyle(
              color: isSuccess
                  ? const Color(0xFF10B981)
                  : const Color(0xFFEF4444),
              fontSize: 8,
              fontWeight: FontWeight.bold,
              fontFamily: 'Outfit',
            ),
          ),
        ),
      ),
    ];
  }

  Widget _buildTableFooter() {
    final isMobile = Responsive.isMobile(context);
    return AppPaginationBar(
      currentPage: _currentPage,
      totalItems: _totalEvents,
      pageSize: _pageSize,
      currentItemCount: _logs.length,
      pageSizes: const [10, 25, 50, 100],
      itemLabel: 'events',
      showContainer: false,
      padding: EdgeInsets.symmetric(
        horizontal: isMobile ? 16 : 20,
        vertical: 12,
      ),
      onPageChanged: (page) {
        setState(() => _currentPage = page);
        _fetchLogs();
      },
      onPageSizeChanged: (val) {
        setState(() {
          _pageSize = val;
          _currentPage = 1;
        });
        _fetchLogs();
      },
    );
  }

  Widget _buildEventDetailsPanel() {
    final log = _selectedLog;
    if (log == null) return const SizedBox.shrink();

    // Parse time
    final timeStr = log['created_at'] != null
        ? DateFormatter.formatFullDateTime(log['created_at'],
            withSeconds: true, fallback: '-')
        : '-';

    final isSuccess = log['status']?.toString().toLowerCase() == 'success';

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _borderColor),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                'Event Details',
                style: TextStyle(color: _textPrimary, fontSize: 15, fontWeight: FontWeight.bold, fontFamily: 'Outfit'),
              ),
              IconButton(
                icon: Icon(Icons.close, color: _textFaded, size: 18),
                onPressed: () {
                  setState(() {
                    _selectedLog = null;
                  });
                },
              ),
            ],
          ),
          const SizedBox(height: 10),
          // Action & status row
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Row(
                children: [
                  const Icon(Icons.edit_note, color: Color(0xFF10B981), size: 16),
                  const SizedBox(width: 6),
                  Text(
                    log['event_type'] ?? 'Action',
                    style: const TextStyle(color: Color(0xFF10B981), fontWeight: FontWeight.bold, fontSize: 12),
                  ),
                ],
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: isSuccess ? const Color(0xFF10B981).withValues(alpha: 0.1) : const Color(0xFFEF4444).withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  isSuccess ? 'Successful' : 'Failed',
                  style: TextStyle(color: isSuccess ? const Color(0xFF10B981) : const Color(0xFFEF4444), fontSize: 9, fontWeight: FontWeight.bold),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Expanded(
            child: SingleChildScrollView(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDetailRow('Event ID', log['id'] ?? '-', canCopy: true),
                  _buildDetailRow('Time', timeStr),
                  _buildDetailRow('User', log['user_name'] ?? 'Unknown User', subtitle: log['user_email']),
                  _buildDetailRow('Role', log['user_role'] ?? 'User'),
                  _buildDetailRow('IP Address', log['ip_address'] ?? '-', canCopy: true),
                  _buildDetailRow('Module', log['module'] ?? '-'),
                  _buildDetailRow('Action', log['action'] ?? '-'),
                  _buildDetailRow('Resource Type', log['resource_type'] ?? '-'),
                  _buildDetailRow('Resource', log['resource'] ?? '-'),
                  const SizedBox(height: 16),
                  Text('Changes', style: TextStyle(color: _textSecondary, fontSize: 11, fontWeight: FontWeight.bold)),
                  const SizedBox(height: 6),
                  _buildChangesCodeBlock(log['changes']),
                  const SizedBox(height: 16),
                  _buildDetailRow('User Agent', log['user_agent'] ?? 'unknown', isMonospace: true),
                  _buildDetailRow('Session ID', log['session_id'] ?? 'unknown', isMonospace: true),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              onPressed: () {
                final sessionId = log['session_id']?.toString();
                final hasSession = sessionId != null &&
                    sessionId.trim().isNotEmpty &&
                    sessionId != '-' &&
                    sessionId.toLowerCase() != 'unknown';
                setState(() {
                  _searchController.text = hasSession
                      ? sessionId
                      : (log['user_email']?.toString() ??
                          log['user_name']?.toString() ??
                          '');
                  _selectedEventType = 'All Event Types';
                  _selectedUser = 'All Users';
                  _selectedModule = 'All Modules';
                  _selectedStatus = 'All Status';
                  _currentPage = 1;
                });
                _fetchLogs();
              },
              icon: const Icon(Icons.manage_search_rounded, size: 17, color: Colors.white),
              label: const Text(
                'View Related Events',
                style: TextStyle(color: Colors.white, fontSize: 12.5, fontWeight: FontWeight.w700),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                elevation: 0,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
          )
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {String? subtitle, bool canCopy = false, bool isMonospace = false}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(label, style: TextStyle(color: _textFaded, fontSize: 10, fontFamily: 'Outfit')),
              if (canCopy)
                InkWell(
                  onTap: () {
                    Clipboard.setData(ClipboardData(text: value));
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Copied $label to clipboard!'), duration: const Duration(seconds: 1)),
                    );
                  },
                  child: Icon(Icons.copy, color: _textFaded, size: 10),
                )
            ],
          ),
          const SizedBox(height: 2),
          Text(
            value,
            style: TextStyle(
              color: _textPrimary,
              fontSize: 11,
              fontFamily: isMonospace ? 'monospace' : 'Outfit',
            ),
          ),
          if (subtitle != null) ...[
            const SizedBox(height: 1),
            Text(subtitle, style: TextStyle(color: _textMuted, fontSize: 9)),
          ],
        ],
      ),
    );
  }

  Widget _buildChangesCodeBlock(dynamic changes) {
    if (changes is Map && changes.isNotEmpty) {
      final before = changes['old_values'] ?? changes['before'] ?? changes['previous'];
      final after = changes['new_values'] ?? changes['after'] ?? changes['changes'];
      if (before is Map && after is Map) {
        final keys = {...before.keys.map((e) => '$e'), ...after.keys.map((e) => '$e')}.toList()..sort();
        return Container(
          width: double.infinity,
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: _scaffoldBg,
            border: Border.all(color: _borderColor),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: keys.map((k) {
              final bVal = before[k];
              final aVal = after[k];
              final changed = '$bVal' != '$aVal';
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 3),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(k, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: _textSecondary)),
                    if (changed) ...[
                      Text('- $bVal', style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: Color(0xFFEF4444))),
                      Text('+ $aVal', style: const TextStyle(fontSize: 10, fontFamily: 'monospace', color: Color(0xFF10B981))),
                    ] else
                      Text('  $aVal', style: TextStyle(fontSize: 10, fontFamily: 'monospace', color: _textPrimary)),
                  ],
                ),
              );
            }).toList(),
          ),
        );
      }
    }

    String prettyStr = '-';
    if (changes != null) {
      if (changes is Map && changes.isNotEmpty) {
        final buffer = StringBuffer();
        int lineNum = 1;
        changes.forEach((key, val) {
          buffer.writeln(' $lineNum  $key : $val');
          lineNum++;
        });
        prettyStr = buffer.toString().trimRight();
      } else {
        prettyStr = jsonEncode(changes);
      }
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _scaffoldBg,
        border: Border.all(color: _borderColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        prettyStr,
        style: const TextStyle(
          color: Color(0xFF10B981),
          fontSize: 10,
          fontFamily: 'monospace',
          height: 1.4,
        ),
      ),
    );
  }

  void _showEventDetailsBottomSheet(Map<String, dynamic> log) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) {
        return AppModalSheetWrapper(
          backgroundColor: _cardBg,
          maxHeightFactor: 0.92,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(20),
            child: _buildEventDetailsPanel(),
          ),
        );
      },
    );
  }
}
