import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_admin/core/file_download_helper.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;

class DriverManagementTab extends ConsumerStatefulWidget {
  final String? instituteId;
  final int initialTab;
  final String? initialLeaveId;
  const DriverManagementTab({
    super.key,
    this.instituteId,
    this.initialTab = 0,
    this.initialLeaveId,
  });

  @override
  ConsumerState<DriverManagementTab> createState() => DriverManagementTabState();
}

class DriverManagementTabState extends ConsumerState<DriverManagementTab>
    with TickerProviderStateMixin {
  // ═══════════════════ State ═══════════════════
  late TabController _tabController;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  List<dynamic> _drivers = [];
  List<dynamic> _vehicles = [];
  List<dynamic> _routes = [];
  List<dynamic> _driverDocuments = [];
  List<dynamic> _driverPerformance = [];
  List<dynamic> _driverTrainings = [];
  List<dynamic> _driverViolations = [];
  List<dynamic> _driverLeaves = [];
  bool _isLoading = true;
  bool _leaveDeciding = false;

  // Selected items for details panes
  dynamic _selectedDriver;
  dynamic _selectedDocument;
  dynamic _selectedTraining;
  dynamic _selectedViolation;

  // Search & Filters state (Driver List)
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'All';
  String _licenseTypeFilter = 'All';
  String _assignmentFilter = 'All';
  int _currentPage = 1;
  int _pageSize = 10;

  // Document Filters state (License & Documents)
  final TextEditingController _docSearchController = TextEditingController();
  String _docSearchQuery = '';
  String _docDriverFilter = 'All';
  String _docTypeFilter = 'All';
  String _docStatusFilter = 'All';
  int _docCurrentPage = 1;
  int _docPageSize = 10;

  // Performance Filters state (Performance)
  String _perfDriverFilter = 'All';
  String _perfVehicleFilter = 'All';
  String _perfTimePeriod = 'This Month';
  int _perfCurrentPage = 1;
  int _perfPageSize = 10;

  // Training state & filters
  final TextEditingController _trainSearchController = TextEditingController();
  String _trainSearchQuery = '';
  String _trainStatusFilter = 'All';
  String _trainTypeFilter = 'All';
  int _trainCurrentPage = 1;
  int _trainPageSize = 10;

  // Violations state & filters
  final TextEditingController _violSearchController = TextEditingController();
  String _violSearchQuery = '';
  String _violStatusFilter = 'All';
  String _violSeverityFilter = 'All';
  int _violCurrentPage = 1;
  int _violPageSize = 10;

  // Leaves state & filters
  final TextEditingController _leaveSearchController = TextEditingController();
  String _leaveSearchQuery = '';
  String _leaveStatusFilter = 'All';

  // DB sorting state per tab
  String _drvSortBy = 'name';
  String _drvSortDir = 'ASC';
  int? _drvSortColIdx = 0;

  String _docSortBy = 'expiry_date';
  String _docSortDir = 'ASC';
  int? _docSortColIdx = 4;

  String _perfSortBy = 'updated_at';
  String _perfSortDir = 'DESC';
  int? _perfSortColIdx = 2;

  String _trainSortBy = 'start_date';
  String _trainSortDir = 'DESC';
  int? _trainSortColIdx = 4;

  String _violSortBy = 'date_time';
  String _violSortDir = 'DESC';
  int? _violSortColIdx = 2;

  // Theme Constants matching fleet management mockup
  static const _accent = Color(0xFF4F46E5);
  static const _green = Color(0xFF22C55E);
  static const _blue = Color(0xFF3B82F6);
  static const _orange = Color(0xFFF59E0B);
  static const _red = Color(0xFFEF4444);
  static const _gray = Color(0xFF94A3B8);
  bool get _isDark => Theme.of(context).brightness == Brightness.dark;
  Color get _bg => _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC);
  Color get _cardBg => _isDark ? const Color(0xFF1E293B) : Colors.white;
  Color get _border => _isDark ? Colors.white10 : const Color(0xFFE2E8F0);
  Color get _textPrimary => _isDark ? Colors.white : const Color(0xFF0F172A);
  Color get _textSecondary =>
      _isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
  Color get _inputBg =>
      _isDark ? const Color(0xFF0F172A) : const Color(0xFFF1F5F9);

  final Set<int> _loadedTabs = {};
  final Set<int> _visitedTabs = {};

  @override
  void initState() {
    super.initState();
    final initIdx = ((widget.initialLeaveId ?? '').trim().isNotEmpty && widget.initialTab == 0)
        ? 5
        : widget.initialTab.clamp(0, 5);
    _visitedTabs.add(initIdx);
    _tabController =
        TabController(length: 6, vsync: this, initialIndex: initIdx);
    _tabController.addListener(() {
      if (mounted && !_tabController.indexIsChanging) {
        _loadTabIfNeeded(_tabController.index);
        if (kIsWeb) {
          Future.microtask(() {
            try {
              final idx = _tabController.index;
              updateTabUrl('/admin/driver-management', idx);
              dispatchTabChanged();
            } catch (_) {}
          });
        }
        setState(() {});
      }
    });
    _loadTabIfNeeded(initIdx);
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
        _currentPage = 1;
      });
    });
    _docSearchController.addListener(() {
      setState(() {
        _docSearchQuery = _docSearchController.text;
        _docCurrentPage = 1;
      });
    });
    _trainSearchController.addListener(() {
      setState(() {
        _trainSearchQuery = _trainSearchController.text;
        _trainCurrentPage = 1;
      });
    });
    _violSearchController.addListener(() {
      setState(() {
        _violSearchQuery = _violSearchController.text;
        _violCurrentPage = 1;
      });
    });
    _leaveSearchController.addListener(() {
      setState(() {
        _leaveSearchQuery = _leaveSearchController.text;
      });
    });
    _tabSyncSub = listenTabSyncForPath('/admin/driver-management', (tab) {
      if (!mounted) return;
      final targetIdx = tab.clamp(0, 5);
      _visitedTabs.add(targetIdx);
      if (_tabController.index != targetIdx) {
        _tabController.animateTo(targetIdx);
      }
      _loadTabIfNeeded(targetIdx);
    });
  }

  @override
  void didUpdateWidget(DriverManagementTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final target = widget.initialTab.clamp(0, 5);
          _tabController.animateTo(target);
          _loadTabIfNeeded(target);
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    _docSearchController.dispose();
    _trainSearchController.dispose();
    _violSearchController.dispose();
    _leaveSearchController.dispose();
    super.dispose();
  }

  Future<void> _loadData() async {
    await _loadTabIfNeeded(_tabController.index, forceReload: true);
  }

  Future<void> _loadTabIfNeeded(int tabIndex,
      {bool forceReload = false}) async {
    if (!mounted) return;
    if (!forceReload && _loadedTabs.contains(tabIndex)) return;

    final instituteId = widget.instituteId;
    if (_loadedTabs.isEmpty) {
      setState(() => _isLoading = true);
    }

    try {
      // Lazy load shared lookups (vehicles, routes, and drivers)
      await _ensureLookupsLoaded(forceReload: forceReload);

      switch (tabIndex) {
        case 0: // Drivers
          final drvEndpoint = instituteId != null
              ? '/transport/drivers?institute_id=$instituteId&sort_by=$_drvSortBy&sort_dir=$_drvSortDir'
              : '/transport/drivers?sort_by=$_drvSortBy&sort_dir=$_drvSortDir';
          final drvRes = await ApiService().get(drvEndpoint, useCache: false);
          final rawDrivers = drvRes['data'];
          _drivers = (rawDrivers is List) ? rawDrivers : [];
          if (_drivers.isNotEmpty && _selectedDriver == null) {
            _selectedDriver = _drivers[0];
          }
          break;
        case 1: // Documents
          final docsEndpoint = instituteId != null
              ? '/transport/drivers/documents?institute_id=$instituteId&sort_by=$_docSortBy&sort_dir=$_docSortDir'
              : '/transport/drivers/documents?sort_by=$_docSortBy&sort_dir=$_docSortDir';
          final docsRes = await ApiService().get(docsEndpoint, useCache: false);
          final rawDocs = docsRes['data'];
          _driverDocuments = (rawDocs is List) ? rawDocs : [];
          break;
        case 2: // Performance
          final perfEndpoint = instituteId != null
              ? '/transport/drivers/performance?institute_id=$instituteId&sort_by=$_perfSortBy&sort_dir=$_perfSortDir'
              : '/transport/drivers/performance?sort_by=$_perfSortBy&sort_dir=$_perfSortDir';
          final perfRes = await ApiService().get(perfEndpoint, useCache: false);
          final rawPerf = perfRes['data'];
          _driverPerformance = (rawPerf is List) ? rawPerf : [];
          break;
        case 3: // Training
          final trainEndpoint = instituteId != null
              ? '/transport/drivers/training?institute_id=$instituteId&sort_by=$_trainSortBy&sort_dir=$_trainSortDir'
              : '/transport/drivers/training?sort_by=$_trainSortBy&sort_dir=$_trainSortDir';
          final trainRes =
              await ApiService().get(trainEndpoint, useCache: false);
          final rawTrain = trainRes['data'];
          _driverTrainings = (rawTrain is List) ? rawTrain : [];
          break;
        case 4: // Violations
          final violEndpoint = instituteId != null
              ? '/transport/drivers/violations?institute_id=$instituteId&sort_by=$_violSortBy&sort_dir=$_violSortDir'
              : '/transport/drivers/violations?sort_by=$_violSortBy&sort_dir=$_violSortDir';
          final violRes = await ApiService().get(violEndpoint, useCache: false);
          final rawViol = violRes['data'];
          _driverViolations = (rawViol is List) ? rawViol : [];
          break;
        case 5: // Leaves & Requests
          final leaveEndpoint = instituteId != null
              ? '/transport/drivers/leaves?institute_id=$instituteId'
              : '/transport/drivers/leaves';
          final leaveRes = await ApiService().get(leaveEndpoint, useCache: false);
          final rawLeaves = leaveRes['data'];
          _driverLeaves = (rawLeaves is List) ? rawLeaves : [];
          break;
      }
      _loadedTabs.add(tabIndex);
    } catch (e) {
      debugPrint('Error loading tab $tabIndex: $e');
    } finally {
      if (mounted) setState(() => _isLoading = false);
    }
  }

  Future<void> _ensureLookupsLoaded({bool forceReload = false}) async {
    if (!forceReload &&
        _vehicles.isNotEmpty &&
        _routes.isNotEmpty &&
        _drivers.isNotEmpty) {
      return;
    }
    final instituteId = widget.instituteId;
    try {
      final drvEndpoint = instituteId != null
          ? '/transport/drivers?institute_id=$instituteId'
          : '/transport/drivers';
      final lookups = await Future.wait([
        (_vehicles.isEmpty || forceReload)
            ? ApiService().get('/transport/vehicles?page_size=100',
                useCache: !forceReload)
            : Future.value(null),
        (_routes.isEmpty || forceReload)
            ? ApiService()
                .get('/transport/routes?page_size=100', useCache: !forceReload)
            : Future.value(null),
        (_drivers.isEmpty || forceReload)
            ? ApiService().get(drvEndpoint, useCache: !forceReload)
            : Future.value(null),
      ]);

      final vRes = lookups[0];
      if (vRes != null) {
        final rawVehicles = vRes['data'];
        if (rawVehicles is Map && rawVehicles['vehicles'] is List) {
          _vehicles = rawVehicles['vehicles'] as List;
        } else if (rawVehicles is List) {
          _vehicles = rawVehicles;
        }
      }

      final rRes = lookups[1];
      if (rRes != null) {
        final rawRoutes = rRes['data'];
        _routes = (rawRoutes is List) ? rawRoutes : [];
      }

      final dRes = lookups[2];
      if (dRes != null) {
        final rawDrivers = dRes['data'];
        if (rawDrivers is List) {
          _drivers = rawDrivers;
        } else if (rawDrivers is Map && rawDrivers['drivers'] is List) {
          _drivers = rawDrivers['drivers'] as List;
        }
        if (_drivers.isNotEmpty && _selectedDriver == null) {
          _selectedDriver = _drivers[0];
        }
      }
    } catch (e) {
      debugPrint('Lookup load error: $e');
    }
  }

  String _safeInitial(dynamic name) {
    final s = (name ?? '').toString().trim();
    return s.isNotEmpty ? s.substring(0, 1).toUpperCase() : 'D';
  }

  String? _resolvedPhotoUrl(dynamic item) {
    final resolved = AppConfig.resolveUrl(item?['photo_url']?.toString());
    return resolved.isNotEmpty ? resolved : null;
  }

  double _toDouble(dynamic v, [double fallback = 0.0]) =>
      double.tryParse('${v ?? ''}') ?? fallback;

  int _toInt(dynamic v, [int fallback = 0]) =>
      int.tryParse('${v ?? ''}') ?? fallback;

  // ═══════════════════ Document File Download ═══════════════════
  Future<void> _downloadDocumentFile(dynamic doc) async {
    if (doc == null) return;
    final fileName =
        (doc['file_name'] ?? '${doc['document_type'] ?? "document"}.txt')
            .toString();
    final fileUrl = doc['file_url']?.toString();

    if (fileUrl != null &&
        fileUrl.trim().isNotEmpty &&
        (fileUrl.startsWith('http://') || fileUrl.startsWith('https://'))) {
      final uri = Uri.tryParse(fileUrl);
      if (uri != null && await canLaunchUrl(uri)) {
        await launchUrl(uri, mode: LaunchMode.externalApplication);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Opening $fileName...'),
                backgroundColor: _green,
                behavior: SnackBarBehavior.floating),
          );
        }
        return;
      }
    }

    try {
      final drv = doc['drivers'] ?? {};
      final drvName = (drv['name'] ?? 'Driver').toString();
      final docType = (doc['document_type'] ?? 'Official Document').toString();
      final docNo = (doc['document_no'] ?? '—').toString();
      final issueDate = _formatDate(doc['issued_date']);
      final expiryDate = _formatDate(doc['expiry_date']);
      final authority =
          (doc['issuing_authority'] ?? 'Transport Department').toString();
      final status = (doc['status'] ?? 'Valid').toString();
      final effectiveFileName =
          fileName.endsWith('.txt') || fileName.endsWith('.pdf')
              ? '${fileName.replaceAll('.pdf', '')}.txt'
              : '$fileName.txt';

      final content = '''
================================================================================
                        EDUSHAMIIT FLEET MANAGEMENT
                        OFFICIAL DRIVER DOCUMENT
================================================================================

Driver Name:          $drvName
Document Type:        $docType
Document Number:      $docNo
Issue Date:           $issueDate
Expiry Date:          $expiryDate
Issuing Authority:    $authority
Verification Status:  $status

--------------------------------------------------------------------------------
Generated on: ${DateFormatter.formatDateTime(DateTime.now().toUtc(), withSeconds: true)}
================================================================================
''';

      downloadBytes(utf8.encode(content), effectiveFileName,
          mimeType: 'text/plain');

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Downloaded $effectiveFileName'),
            backgroundColor: _green,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to download document: $e'),
            backgroundColor: _red,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  // Helper date selection
  Future<void> _selectDate(
    BuildContext context,
    TextEditingController controller, {
    DateTime? firstDate,
    DateTime? lastDate,
    DateTime? initialDate,
    VoidCallback? onPicked,
  }) async {
    final minDate = firstDate ?? DateTime(1950);
    final maxDate = lastDate ?? DateTime(2100);
    DateTime init = DateTime.tryParse(controller.text.trim()) ??
        initialDate ??
        DateTime.now();
    if (init.isBefore(minDate)) init = minDate;
    if (init.isAfter(maxDate)) init = maxDate;
    final DateTime? picked = await showDatePicker(
      context: context,
      initialDate: init,
      firstDate: minDate,
      lastDate: maxDate,
    );
    if (picked != null) {
      controller.text = DateFormat('yyyy-MM-dd').format(picked);
      onPicked?.call();
    }
  }

  // ═══════════════════ Filter Getter ═══════════════════
  List<dynamic> get _filteredDrivers {
    return _drivers.where((driver) {
      // 1. Search Query
      if (_searchQuery.isNotEmpty) {
        final query = _searchQuery.toLowerCase();
        final name = (driver['name'] ?? '').toLowerCase();
        final code = (driver['driver_code'] ?? '').toLowerCase();
        final phone = (driver['phone'] ?? '').toLowerCase();
        final lic = (driver['license_no'] ?? '').toLowerCase();
        if (!name.contains(query) &&
            !code.contains(query) &&
            !phone.contains(query) &&
            !lic.contains(query)) {
          return false;
        }
      }

      // 2. Status Filter
      if (_statusFilter != 'All') {
        final status = driver['status'] ?? 'Inactive';
        if (status.toString().toLowerCase() != _statusFilter.toLowerCase()) {
          return false;
        }
      }

      // 3. Category (License Type) Filter
      if (_licenseTypeFilter != 'All') {
        final type = driver['license_type'] ?? 'LMV';
        if (type.toString().toLowerCase() != _licenseTypeFilter.toLowerCase()) {
          return false;
        }
      }

      // 4. Assignment Filter
      if (_assignmentFilter != 'All') {
        final isAssigned = driver['assigned_vehicle_id'] != null;
        if (_assignmentFilter == 'Assigned' && !isAssigned) return false;
        if (_assignmentFilter == 'Unassigned' && isAssigned) return false;
      }

      return true;
    }).toList();
  }

  List<dynamic> get _filteredTrainings {
    return _driverTrainings.where((train) {
      // 1. Search Query
      if (_trainSearchQuery.isNotEmpty) {
        final query = _trainSearchQuery.toLowerCase();
        final drv = train['drivers'] ?? {};
        final name = (drv['name'] ?? '').toLowerCase();
        final prog = (train['training_program'] ?? '').toLowerCase();
        if (!name.contains(query) && !prog.contains(query)) {
          return false;
        }
      }

      // 2. Status Filter
      if (_trainStatusFilter != 'All') {
        if (train['status'] != _trainStatusFilter) {
          return false;
        }
      }

      // 3. Type Filter
      if (_trainTypeFilter != 'All') {
        if (train['training_type'] != _trainTypeFilter) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  List<dynamic> get _filteredViolations {
    return _driverViolations.where((viol) {
      // 1. Search Query
      if (_violSearchQuery.isNotEmpty) {
        final query = _violSearchQuery.toLowerCase();
        final drv = viol['drivers'] ?? {};
        final name = (drv['name'] ?? '').toLowerCase();
        final type = (viol['violation_type'] ?? '').toLowerCase();
        if (!name.contains(query) && !type.contains(query)) {
          return false;
        }
      }

      // 2. Status Filter
      if (_violStatusFilter != 'All') {
        if (viol['status'] != _violStatusFilter) {
          return false;
        }
      }

      // 3. Severity Filter
      if (_violSeverityFilter != 'All') {
        if (viol['severity'] != _violSeverityFilter) {
          return false;
        }
      }

      return true;
    }).toList();
  }

  // ═══════════════════ build ═══════════════════
  String _getMonthName(int month) {
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec'
    ];
    if (month >= 1 && month <= 12) return months[month - 1];
    return '';
  }

  Widget _buildHeader() {
    String title = 'Driver List';
    String desc =
        'Manage driver information, profiles, licenses, and performance.';

    switch (_tabController.index) {
      case 0:
        title = 'Driver List';
        desc =
            'Manage driver information, profiles, licenses, and performance.';
        break;
      case 1:
        title = 'License & Documents';
        desc =
            'Track driver licenses, badges, medical certificates, and expiry dates.';
        break;
      case 2:
        title = 'Driver Performance';
        desc =
            'Monitor driver behavior, safety ratings, and performance metrics.';
        break;
      case 3:
        title = 'Training & Certifications';
        desc =
            'Manage driver training programs, safety certifications, and retrainings.';
        break;
      case 4:
        title = 'Violations & Incidents';
        desc =
            'Log, review, and track traffic violations and incident reports.';
        break;
    }

    final now = DateTime.now();
    final dateStr = 'Today, ${now.day} ${_getMonthName(now.month)} ${now.year}';

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 12,
        runSpacing: 10,
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(minWidth: 200, maxWidth: 680),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                    fontSize: 21,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  desc,
                  style: GoogleFonts.inter(
                    fontSize: 13,
                    color: _textSecondary,
                  ),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _border),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.calendar_today_rounded,
                    size: 14, color: _textSecondary),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    dateStr,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: _textPrimary,
                    ),
                  ),
                ),
                const SizedBox(width: 4),
                Icon(Icons.keyboard_arrow_down_rounded,
                    size: 16, color: _textSecondary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ═══════════════════ build ═══════════════════
  @override
  Widget build(BuildContext context) {
    if (_isLoading && _loadedTabs.isEmpty) {
      return const Padding(
        padding: EdgeInsets.all(40),
        child: Center(
          child: CircularProgressIndicator(
              valueColor: AlwaysStoppedAnimation<Color>(_accent)),
        ),
      );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final isDesktop = availableWidth >= 1100;
        final double hPad = availableWidth < 700 ? 12 : 24;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Dynamic Header Row
            Padding(
              padding: EdgeInsets.fromLTRB(
                  hPad, availableWidth < 700 ? 14 : 24, hPad, 0),
              child: _buildHeader(),
            ),
            SizedBox(height: availableWidth < 700 ? 14 : 20),

            // Floating custom TabBar Card
            Padding(
              padding: EdgeInsets.symmetric(horizontal: hPad),
              child: _buildTabBar(),
            ),
            const SizedBox(height: 14),

            // Tab content switcher
            Expanded(
              child: _buildTabContent(isDesktop, availableWidth),
            ),
          ],
        );
      },
    );
  }

  static const List<String> _driverTabPermKeys = [
    'bus_tracking.screen.drivers.tab.driver_list.view',
    'bus_tracking.screen.drivers.tab.licenses.view',
    'bus_tracking.screen.drivers.tab.performance.view',
    'bus_tracking.screen.drivers.tab.training.view',
    'bus_tracking.screen.drivers.tab.violations.view',
    'bus_tracking.screen.drivers.tab.leaves.view',
  ];

  // Custom Floating TabBar Widget
  Widget _buildTabBar() {
    final perm = ref.watch(permissionProvider);
    final visible = [
      for (int i = 0; i < _driverTabPermKeys.length; i++)
        if (perm.isSystemRoot ||
            perm.canViewTab(_driverTabPermKeys[i]) ||
            (i == 5 && perm.canViewTab(_driverTabPermKeys[0])))
          i,
    ];
    final safeVisible = visible.isEmpty ? [0] : visible;
    if (!safeVisible.contains(_tabController.index)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !safeVisible.contains(_tabController.index)) {
          _tabController.animateTo(safeVisible.first);
        }
      });
    }
    final allTabs = [
      _buildTabItem(Icons.person_outline_rounded, 'Driver List'),
      _buildTabItem(Icons.description_outlined, 'License & Documents'),
      _buildTabItem(Icons.speed_rounded, 'Performance'),
      _buildTabItem(Icons.school_outlined, 'Training'),
      _buildTabItem(Icons.warning_amber_rounded, 'Violations'),
      _buildTabItem(Icons.event_busy_rounded, 'Leaves & Requests'),
    ];
    final currentPos = safeVisible.indexOf(_tabController.index);
    final activePos = currentPos >= 0 ? currentPos : 0;

    return DefaultTabController(
      key: ValueKey('driver_tabs_${safeVisible.join("_")}_$activePos'),
      length: safeVisible.length,
      initialIndex: activePos,
      child: Container(
        height: 48,
        decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _border),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: TabBar(
            onTap: (pos) {
              if (pos < 0 || pos >= safeVisible.length) return;
              final index = safeVisible[pos];
              if (_tabController.index != index) {
                _tabController.animateTo(index);
              }
              if (kIsWeb) {
                updateTabUrl('/admin/driver-management', index);
                dispatchTabChanged();
              }
            },
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: EdgeInsets.zero,
            labelColor: _isDark
                ? const Color(0xFF818CF8)
                : const Color(0xFF4F46E5), // Indigo 400 / 600
            unselectedLabelColor: _textSecondary,
            indicatorColor:
                _isDark ? const Color(0xFF818CF8) : const Color(0xFF4F46E5),
            indicatorWeight: 2.5,
            indicatorSize: TabBarIndicatorSize.tab,
            labelStyle:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
            unselectedLabelStyle:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500),
            tabs: [for (final i in safeVisible) allTabs[i]],
          ),
        ),
      ),
    );
  }

  Widget _buildTabItem(IconData icon, String text) {
    return Tab(
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16),
          const SizedBox(width: 8),
          Text(text),
        ],
      ),
    );
  }

  Widget _buildTabContent(bool isDesktop, double availableWidth) {
    final activeIdx = _tabController.index.clamp(0, 5);
    _visitedTabs.add(activeIdx);

    return IndexedStack(
      index: activeIdx,
      children: [
        _visitedTabs.contains(0)
            ? _buildDriverListTab(isDesktop, availableWidth)
            : const SizedBox.shrink(),
        _visitedTabs.contains(1)
            ? _buildLicenseDocumentsTab(availableWidth)
            : const SizedBox.shrink(),
        _visitedTabs.contains(2)
            ? _buildPerformanceTab(availableWidth)
            : const SizedBox.shrink(),
        _visitedTabs.contains(3)
            ? _buildTrainingTab(availableWidth)
            : const SizedBox.shrink(),
        _visitedTabs.contains(4)
            ? _buildViolationsTab(availableWidth)
            : const SizedBox.shrink(),
        _visitedTabs.contains(5)
            ? _buildDriverLeavesTab(availableWidth)
            : const SizedBox.shrink(),
      ],
    );
  }

  // ─────── Tab 0: Driver List split view ───────
  Widget _buildDriverListTab(bool isDesktop, double availableWidth) {
    // Stats calculation
    final totalDrivers = _drivers.length;
    final activeCount = _drivers
        .where((d) => ['active', 'on duty', 'on leave']
            .contains((d['status'] ?? '').toLowerCase()))
        .length;
    final onDutyCount = _drivers
        .where((d) => (d['status'] ?? '').toLowerCase() == 'on duty')
        .length;
    final onLeaveCount = _drivers
        .where((d) => (d['status'] ?? '').toLowerCase() == 'on leave')
        .length;
    final inactiveCount = _drivers
        .where((d) => (d['status'] ?? '').toLowerCase() == 'inactive')
        .length;

    final activePct =
        totalDrivers > 0 ? (activeCount / totalDrivers * 100) : 0.0;
    final onDutyPct =
        totalDrivers > 0 ? (onDutyCount / totalDrivers * 100) : 0.0;
    final onLeavePct =
        totalDrivers > 0 ? (onLeaveCount / totalDrivers * 100) : 0.0;
    final inactivePct =
        totalDrivers > 0 ? (inactiveCount / totalDrivers * 100) : 0.0;

    final double hPad = availableWidth < 700 ? 12 : 24;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 1. Responsive Grid KPI Row
          _buildKpiSection([
            _buildKpiCard('Total Drivers', '$totalDrivers', 'All drivers',
                const Color(0xFF8B5CF6), Icons.people_outline),
            _buildKpiCard(
                'Active Drivers',
                '$activeCount',
                '${activePct.toStringAsFixed(2)}%',
                const Color(0xFF10B981),
                Icons.verified_user_outlined,
                _green),
            _buildKpiCard(
                'On Duty',
                '$onDutyCount',
                '${onDutyPct.toStringAsFixed(2)}%',
                const Color(0xFFF59E0B),
                Icons.directions_bus_filled_outlined,
                _orange),
            _buildKpiCard(
                'On Leave',
                '$onLeaveCount',
                '${onLeavePct.toStringAsFixed(2)}%',
                const Color(0xFFEF4444),
                Icons.time_to_leave_outlined,
                _red),
            _buildKpiCard(
                'Inactive Drivers',
                '$inactiveCount',
                '${inactivePct.toStringAsFixed(2)}%',
                const Color(0xFF94A3B8),
                Icons.block_flipped,
                _gray),
          ]),
          const SizedBox(height: 20),

          // 2. Filters & Grid Content Section
          if (isDesktop) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: _selectedDriver != null ? 65 : 100,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildFiltersSection(availableWidth),
                        _buildTableSection(),
                      ],
                    ),
                  ),
                ),
                if (_selectedDriver != null) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 35,
                    child: _buildDetailsPanelSection(),
                  ),
                ],
              ],
            ),
          ] else ...[
            Container(
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildFiltersSection(availableWidth),
                  _buildTableSection(),
                ],
              ),
            ),
            if (_selectedDriver != null) ...[
              const SizedBox(height: 16),
              _buildDetailsPanelSection(),
            ],
          ],
        ],
      ),
    );
  }

  // ═══════════════════ KPI Section Grid ═══════════════════
  Widget _buildKpiSection(List<Widget> cards) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        int columns = 5;
        if (width < 340) {
          columns = 1;
        } else if (width < 720) {
          columns = 2;
        } else if (width < 1100) {
          columns = 3;
        }
        const spacing = 10.0;
        final cardWidth =
            ((width - ((columns - 1) * spacing)) / columns).floorToDouble();
        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: cards
              .map((card) => SizedBox(width: cardWidth, child: card))
              .toList(),
        );
      },
    );
  }

  // ═══════════════════ KPI Card Widget ═══════════════════
  Widget _buildKpiCard(
      String title, String value, String subtitle, Color color, IconData icon,
      [Color? valueColor, double? width]) {
    return LayoutBuilder(
      builder: (context, c) {
        final isCompact = c.maxWidth < 200;
        return Container(
          width: width,
          padding: EdgeInsets.symmetric(
              horizontal: isCompact ? 10 : 14, vertical: isCompact ? 10 : 12),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _border),
          ),
          child: Row(
            children: [
              Container(
                padding: EdgeInsets.all(isCompact ? 7 : 10),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: color, size: isCompact ? 18 : 22),
              ),
              SizedBox(width: isCompact ? 8 : 12),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      style: GoogleFonts.inter(
                          fontSize: isCompact ? 11 : 12,
                          fontWeight: FontWeight.w600,
                          color: _textSecondary),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 4),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                                fontSize: isCompact ? 15 : 18,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary),
                          ),
                        ),
                        const SizedBox(width: 4),
                        Flexible(
                          child: Text(
                            subtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                                fontSize: isCompact ? 9.5 : 10,
                                fontWeight: FontWeight.bold,
                                color: valueColor ?? _textSecondary),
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
      },
    );
  }

  // ═══════════════════ Shared Uniform UI Helpers ═══════════════════
  static const double _kCtrlH = 36;
  static final BorderRadius _kRadius = BorderRadius.circular(8);

  /// Uniform 36px-tall dropdown — replaces DropdownButtonFormField everywhere
  Widget _uDropdown({
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
    IconData? prefixIcon,
  }) {
    return Container(
      height: _kCtrlH,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: _kRadius,
        border: Border.all(color: _border),
      ),
      padding: EdgeInsets.only(left: prefixIcon != null ? 8 : 12, right: 4),
      child: Row(
        children: [
          if (prefixIcon != null) ...[
            Icon(prefixIcon, size: 14, color: _textSecondary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: value,
                isExpanded: true,
                isDense: true,
                dropdownColor: _cardBg,
                icon: Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: _textSecondary),
                style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
                items: items,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Uniform 36px-tall search field matching route management standard
  Widget _uSearch(
      {required TextEditingController controller, String hint = 'Search...'}) {
    return SizedBox(
      height: _kCtrlH,
      child: TextField(
        controller: controller,
        textAlignVertical: TextAlignVertical.center,
        style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
        decoration: InputDecoration(
          hintText: hint,
          hintStyle: GoogleFonts.inter(fontSize: 12, color: _textSecondary),
          prefixIcon:
              Icon(Icons.search_rounded, size: 18, color: _textSecondary),
          filled: true,
          fillColor: _inputBg,
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: _kRadius,
            borderSide: BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: _kRadius,
            borderSide: BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: _kRadius,
            borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
      ),
    );
  }

  /// Uniform 36px primary button (accent / custom colour)
  Widget _uBtn(
      {required String label,
      required IconData icon,
      required VoidCallback onPressed,
      Color? color}) {
    return SizedBox(
      height: _kCtrlH,
      child: ElevatedButton.icon(
        onPressed: onPressed,
        icon: Icon(icon, size: 16, color: Colors.white),
        label: Text(label,
            style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white)),
        style: ElevatedButton.styleFrom(
          backgroundColor: color ?? _accent,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: _kRadius),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          fixedSize: const Size.fromHeight(_kCtrlH),
        ),
      ),
    );
  }

  /// Uniform 36px reset button (outlined)
  Widget _uResetBtn(VoidCallback onPressed) {
    return SizedBox(
      height: _kCtrlH,
      child: OutlinedButton.icon(
        onPressed: onPressed,
        icon: const Icon(Icons.filter_list_rounded, size: 15),
        label: Text('Reset',
            style:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500)),
        style: OutlinedButton.styleFrom(
          foregroundColor: _textSecondary,
          side: BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: _kRadius),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          fixedSize: const Size.fromHeight(_kCtrlH),
        ),
      ),
    );
  }

  /// Uniform 36x36 refresh icon button
  Widget _uRefreshBtn(VoidCallback onPressed, [String tooltip = 'Refresh']) {
    return SizedBox(
      width: _kCtrlH,
      height: _kCtrlH,
      child: Material(
        color: _cardBg,
        shape: RoundedRectangleBorder(
            borderRadius: _kRadius, side: BorderSide(color: _border)),
        child: InkWell(
          borderRadius: _kRadius,
          onTap: onPressed,
          child: Center(
              child:
                  Icon(Icons.refresh_rounded, size: 18, color: _textSecondary)),
        ),
      ),
    );
  }

  void _onSortDrivers(int tab, int colIdx, String field, bool asc) {
    setState(() {
      switch (tab) {
        case 0:
          _drvSortColIdx = colIdx;
          _drvSortBy = field;
          _drvSortDir = asc ? 'ASC' : 'DESC';
          _currentPage = 1;
          break;
        case 1:
          _docSortColIdx = colIdx;
          _docSortBy = field;
          _docSortDir = asc ? 'ASC' : 'DESC';
          _docCurrentPage = 1;
          break;
        case 2:
          _perfSortColIdx = colIdx;
          _perfSortBy = field;
          _perfSortDir = asc ? 'ASC' : 'DESC';
          _perfCurrentPage = 1;
          break;
        case 3:
          _trainSortColIdx = colIdx;
          _trainSortBy = field;
          _trainSortDir = asc ? 'ASC' : 'DESC';
          _trainCurrentPage = 1;
          break;
        case 4:
          _violSortColIdx = colIdx;
          _violSortBy = field;
          _violSortDir = asc ? 'ASC' : 'DESC';
          _violCurrentPage = 1;
          break;
      }
    });
    _loadTabIfNeeded(tab, forceReload: true);
  }

  /// Uniform DataColumn header
  DataColumn _dataCol(String label, {void Function(int, bool)? onSort}) {
    return DataColumn(
      onSort: onSort,
      label: Text(
        label,
        style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 12,
            color: _textSecondary,
            letterSpacing: 0.2),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
    );
  }

  // ═══════════════════ Tab 0 Filters Row ═══════════════════
  Widget _buildFiltersSection(double availableWidth) {
    final searchField = _uSearch(
        controller: _searchController,
        hint: 'Search by name, phone, license...');

    final statusFilter = _uDropdown(
      value: _statusFilter,
      items: SystemLookupService.instance.cachedLabels('DRIVER_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['On Duty', 'On Leave', 'Inactive', 'Active'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Status' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _statusFilter = val!;
        _currentPage = 1;
      }),
    );

    final categoryFilter = _uDropdown(
      value: _licenseTypeFilter,
      items: SystemLookupService.instance.cachedCodes('LICENSE_TYPE', platformMode: false, includeAll: true, allValue: 'All', fallback: const ['LMV', 'HMV'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Categories' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _licenseTypeFilter = val!;
        _currentPage = 1;
      }),
    );

    final assignmentFilter = _uDropdown(
      value: _assignmentFilter,
      items: SystemLookupService.instance.cachedLabels('ASSIGNMENT_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Assigned', 'Unassigned'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Assignments' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _assignmentFilter = val!;
        _currentPage = 1;
      }),
    );

    final resetButton = _uResetBtn(() {
      setState(() {
        _searchController.clear();
        _statusFilter = 'All';
        _licenseTypeFilter = 'All';
        _assignmentFilter = 'All';
        _currentPage = 1;
      });
    });

    final refreshButton = _uRefreshBtn(_loadData, 'Refresh Drivers Data');
    final addDriverBtn = _uBtn(
        label: 'Add Driver',
        icon: Icons.person_add_alt_1_rounded,
        onPressed: showAddDriverDialog);

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          if (w >= 1120) {
            return Row(
              children: [
                Expanded(child: searchField),
                const SizedBox(width: 10),
                SizedBox(width: 120, child: statusFilter),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: categoryFilter),
                const SizedBox(width: 8),
                SizedBox(width: 140, child: assignmentFilter),
                const SizedBox(width: 8),
                resetButton,
                const SizedBox(width: 6),
                refreshButton,
                const SizedBox(width: 8),
                addDriverBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: w < 320 ? w : 130, child: statusFilter),
                  SizedBox(width: w < 320 ? w : 136, child: categoryFilter),
                  SizedBox(width: w < 320 ? w : 144, child: assignmentFilter),
                  resetButton,
                  refreshButton,
                  addDriverBtn,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  // ═══════════════════ Data Table ═══════════════════
  Widget _buildTableSection() {
    final filtered = _filteredDrivers;
    final totalCount = filtered.length;
    final startIndex = (_currentPage - 1) * _pageSize;
    final paginated = filtered.skip(startIndex).take(_pageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minWidth: math.max(constraints.maxWidth, 1000)),
              child: ResizableDataTable(
                showCheckboxColumn: false,
                sortColumnIndex: _drvSortColIdx,
                sortAscending: _drvSortDir == 'ASC',
                headingRowColor: WidgetStateProperty.all(
                    _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
                headingRowHeight: 44,
                horizontalMargin: 16,
                columnSpacing: 20,
                dataRowMinHeight: 52,
                dataRowMaxHeight: 56,
              columns: [
                _dataCol('Driver',
                    onSort: (i, a) => _onSortDrivers(0, i, 'name', a)),
                _dataCol('License',
                    onSort: (i, a) => _onSortDrivers(0, i, 'license_no', a)),
                _dataCol('Contact',
                    onSort: (i, a) => _onSortDrivers(0, i, 'phone', a)),
                _dataCol('Exp.',
                    onSort: (i, a) =>
                        _onSortDrivers(0, i, 'experience_years', a)),
                _dataCol('Status',
                    onSort: (i, a) => _onSortDrivers(0, i, 'status', a)),
                _dataCol('Assignment',
                    onSort: (i, a) =>
                        _onSortDrivers(0, i, 'assigned_vehicle', a)),
                _dataCol('Actions'),
              ],
              rows: paginated.map((dev) {
                final isSelected = _selectedDriver != null &&
                    _selectedDriver['id'] == dev['id'];
                final status = (dev['status'] ?? 'Inactive').toString();
                final experience = '${dev['experience_years'] ?? 0} Yrs';

                // Status chip styling
                Color statusColor;
                Color statusBg;
                switch (status.toLowerCase()) {
                  case 'on duty':
                    statusColor = _green;
                    statusBg = _green.withValues(alpha: 0.12);
                    break;
                  case 'on leave':
                    statusColor = _orange;
                    statusBg = _orange.withValues(alpha: 0.12);
                    break;
                  case 'inactive':
                    statusColor = _gray;
                    statusBg = _gray.withValues(alpha: 0.12);
                    break;
                  default:
                    statusColor = _blue;
                    statusBg = _blue.withValues(alpha: 0.12);
                }

                // Assignment details
                final veh = dev['transport_routes'] ??
                    dev['bus_routes'] ??
                    dev['vehicle'];
                final vehicleText = veh != null
                    ? (veh['vehicle_no'] ??
                        veh['registration_no'] ??
                        veh['bus_number'] ??
                        'Assigned')
                    : '—';
                final vehicleType =
                    veh != null ? (veh['vehicle_type'] ?? 'Bus') : '';

                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (val) {
                    setState(() {
                      _selectedDriver = dev;
                    });
                  },
                  cells: [
                    // Driver info
                    DataCell(
                      SizedBox(
                        width: 180,
                        child: Row(
                          children: [
                            CircleAvatar(
                              radius: 16,
                              backgroundColor: _accent.withValues(alpha: 0.1),
                              backgroundImage: _resolvedPhotoUrl(dev) != null
                                  ? NetworkImage(_resolvedPhotoUrl(dev)!)
                                  : null,
                              child: _resolvedPhotoUrl(dev) == null
                                  ? Text(_safeInitial(dev['name']),
                                      style: GoogleFonts.inter(
                                          color: _accent,
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13))
                                  : null,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(dev['name'] ?? 'Driver',
                                      style: GoogleFonts.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: _textPrimary),
                                      overflow: TextOverflow.ellipsis),
                                  Text(dev['driver_code'] ?? 'Code',
                                      style: GoogleFonts.inter(
                                          fontSize: 10, color: _textSecondary),
                                      overflow: TextOverflow.ellipsis),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    // License info
                    DataCell(
                      SizedBox(
                        width: 140,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(dev['license_no'] ?? '—',
                                style: GoogleFonts.inter(
                                    fontSize: 12, fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis),
                            Text(dev['license_type'] ?? '—',
                                style: GoogleFonts.inter(
                                    fontSize: 10, color: _textSecondary),
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ),
                    // Contact
                    DataCell(
                      SizedBox(
                        width: 160,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(dev['phone'] ?? '—',
                                style: GoogleFonts.inter(
                                    fontSize: 12, fontWeight: FontWeight.w500),
                                overflow: TextOverflow.ellipsis),
                            Text(dev['email'] ?? '—',
                                style: GoogleFonts.inter(
                                    fontSize: 10, color: _textSecondary),
                                overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ),
                    // Experience
                    DataCell(
                      SizedBox(
                        width: 90,
                        child: Text(experience,
                            style: GoogleFonts.inter(fontSize: 12)),
                      ),
                    ),
                    // Status
                    DataCell(
                      SizedBox(
                        width: 95,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 6),
                          decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(16),
                          ),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (status.toLowerCase() != 'inactive') ...[
                                Container(
                                  width: 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    color: statusColor,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                              Text(
                                status,
                                style: GoogleFonts.inter(
                                  color: statusColor,
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 0.1,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    // Assignment
                    DataCell(
                      SizedBox(
                        width: 140,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(vehicleText,
                                style: GoogleFonts.inter(
                                    fontSize: 12, fontWeight: FontWeight.w600),
                                overflow: TextOverflow.ellipsis),
                            if (vehicleType.isNotEmpty)
                              Text(vehicleType,
                                  style: GoogleFonts.inter(
                                      fontSize: 10, color: _textSecondary),
                                  overflow: TextOverflow.ellipsis),
                          ],
                        ),
                      ),
                    ),
                    // Actions
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: Icon(Icons.remove_red_eye_outlined,
                                size: 16, color: _textSecondary),
                            onPressed: () {
                              setState(() {
                                _selectedDriver = dev;
                              });
                              if (MediaQuery.of(context).size.width < 1100) {
                                _showDriverDetailsDialog(dev);
                              }
                            },
                            tooltip: 'View Details',
                          ),
                          if (ref.watch(permissionProvider).canUpdate('bus_tracking.screen.drivers'))
                            IconButton(
                              icon: const Icon(Icons.edit_outlined,
                                  size: 16, color: _accent),
                              onPressed: () => showEditDriverDialog(dev),
                              tooltip: 'Edit Driver',
                            ),
                          if (ref.watch(permissionProvider).canDelete('bus_tracking.screen.drivers'))
                            IconButton(
                              icon: const Icon(Icons.delete_outline,
                                  size: 16, color: _red),
                              onPressed: () => _deleteDriver(dev),
                              tooltip: 'Delete Driver',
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
        _buildPaginationRow(
          totalCount,
          startIndex,
          paginated.length,
          _pageSize,
          _currentPage,
          (newPage) => setState(() => _currentPage = newPage),
          (newSize) => setState(() {
            _pageSize = newSize;
            _currentPage = 1;
          }),
        ),
      ],
    );
  }

  // ═══════════════════ Details Panel ═══════════════════
  Widget _buildDetailsPanelSection() {
    final dev = _selectedDriver;
    if (dev == null) return Container();

    final status = (dev['status'] ?? 'Inactive').toString();
    Color statusColor;
    Color statusBg;
    switch (status.toLowerCase()) {
      case 'on duty':
        statusColor = _green;
        statusBg = _green.withValues(alpha: 0.12);
        break;
      case 'on leave':
        statusColor = _orange;
        statusBg = _orange.withValues(alpha: 0.12);
        break;
      case 'inactive':
        statusColor = _gray;
        statusBg = _gray.withValues(alpha: 0.12);
        break;
      default:
        statusColor = _blue;
        statusBg = _blue.withValues(alpha: 0.12);
    }

    final veh = dev['transport_routes'] ?? dev['bus_routes'] ?? dev['vehicle'];

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header: Name & Status
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: _accent.withValues(alpha: 0.1),
                backgroundImage: _resolvedPhotoUrl(dev) != null
                    ? NetworkImage(_resolvedPhotoUrl(dev)!)
                    : null,
                child: _resolvedPhotoUrl(dev) == null
                    ? Text(_safeInitial(dev['name']),
                        style: GoogleFonts.inter(
                            color: _accent,
                            fontWeight: FontWeight.bold,
                            fontSize: 20))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(dev['name'] ?? 'Driver',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    const SizedBox(height: 2),
                    Text(dev['driver_code'] ?? 'Code',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                  ],
                ),
              ),
              const SizedBox(width: 6),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    color: statusBg, borderRadius: BorderRadius.circular(20)),
                child: Text(status,
                    style: GoogleFonts.inter(
                        fontSize: 10.5,
                        fontWeight: FontWeight.bold,
                        color: statusColor)),
              ),
              IconButton(
                icon: Icon(Icons.close, size: 20, color: _textSecondary),
                onPressed: () => setState(() => _selectedDriver = null),
                tooltip: 'Close details panel',
              ),
            ],
          ),
          const Divider(height: 32),

          // Contact Info
          _buildDetailRow('Phone', dev['phone'] ?? '—'),
          _buildDetailRow('Email', dev['email'] ?? '—'),
          _buildDetailRow('Joined Date', _formatDate(dev['joined_date'])),
          const SizedBox(height: 16),

          // License Section
          Text('License Details',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _border)),
            child: Column(
              children: [
                _buildDetailRow('License Number', dev['license_no'] ?? '—'),
                _buildDetailRow('License Type', dev['license_type'] ?? '—'),
                _buildDetailRow(
                    'Issue Date', _formatDate(dev['license_issue_date'])),
                _buildDetailRow(
                    'Expiry Date', _formatDate(dev['license_expiry_date'])),
                _buildDetailRow('Authority', dev['issuing_authority'] ?? '—'),
                const SizedBox(height: 6),
                Row(
                  children: [
                    const Icon(Icons.check_circle_outline,
                        color: _green, size: 14),
                    const SizedBox(width: 6),
                    Text('License is valid',
                        style: GoogleFonts.inter(
                            fontSize: 11,
                            color: _green,
                            fontWeight: FontWeight.bold)),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),

          // Personal Section
          Text('Other Details',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 8),
          _buildDetailRow('Date of Birth', _formatDate(dev['date_of_birth'])),
          _buildDetailRow(
              'Experience', '${dev['experience_years'] ?? 0} Years'),
          _buildDetailRow('Blood Group', dev['blood_group'] ?? '—'),
          _buildDetailRow('Aadhar Number', dev['aadhar_no'] ?? '—'),
          _buildDetailRow('Address', dev['address'] ?? '—'),
          const Divider(height: 32),

          // Assigned vehicle details
          Text('Current Assignment',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 8),
          if (veh != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: _accent.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: _accent.withValues(alpha: 0.2))),
              child: Row(
                children: [
                  const Icon(Icons.directions_bus_outlined,
                      color: _accent, size: 24),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(veh['registration_no'] ?? 'Assigned Vehicle',
                            style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary)),
                        Text(veh['vehicle_type'] ?? 'Bus',
                            style: GoogleFonts.inter(
                                fontSize: 11, color: _textSecondary)),
                      ],
                    ),
                  ),
                  TextButton(
                    onPressed: () {
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(
                            content:
                                Text('Navigating to vehicle live dashboard...'),
                            backgroundColor: _accent),
                      );
                    },
                    child: Text('View Vehicle',
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _accent)),
                  ),
                ],
              ),
            ),
          ] else ...[
            Text('Unassigned',
                style: GoogleFonts.inter(
                    fontSize: 12,
                    color: _textSecondary,
                    fontStyle: FontStyle.italic)),
          ],
          const SizedBox(height: 24),

          // Action Buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: () => _showDriverDetailsDialog(dev),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _accent,
                    side: const BorderSide(color: _accent),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text('View Full Profile',
                      style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: ElevatedButton(
                  onPressed: () => showEditDriverDialog(dev),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text('Edit Driver',
                      style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String value, {Color? valueColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          const SizedBox(width: 16),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: valueColor ?? _textPrimary),
              textAlign: TextAlign.right,
              overflow: TextOverflow.ellipsis,
              maxLines: 2,
            ),
          ),
        ],
      ),
    );
  }

  // ─────── Tab 1: License & Documents view ───────
  Widget _buildLicenseDocumentsTab(double availableWidth) {
    // 1. Get filtered list of documents
    final filteredDocs = _driverDocuments.where((doc) {
      if (_docSearchQuery.isNotEmpty) {
        final query = _docSearchQuery.toLowerCase();
        final drvName = (doc['drivers']?['name'] ?? '').toLowerCase();
        final docType = (doc['document_type'] ?? '').toLowerCase();
        if (!drvName.contains(query) && !docType.contains(query)) return false;
      }
      if (_docDriverFilter != 'All') {
        final drvName = doc['drivers']?['name'] ?? '';
        if (drvName != _docDriverFilter) return false;
      }
      if (_docTypeFilter != 'All') {
        final type = doc['document_type'] ?? '';
        if (type != _docTypeFilter) return false;
      }
      if (_docStatusFilter != 'All') {
        final status = doc['status'] ?? 'Valid';
        if (status.toString().toLowerCase() != _docStatusFilter.toLowerCase()) {
          return false;
        }
      }
      return true;
    }).toList();

    // 2. Summary stats from ALL documents
    final totalDocs = _driverDocuments.length;
    final validDocs = _driverDocuments
        .where((d) => ['valid', 'permanent']
            .contains(d['status']?.toString().toLowerCase()))
        .length;
    final expiringDocs = _driverDocuments
        .where((d) => d['status']?.toString().toLowerCase() == 'expiring soon')
        .length;
    final expiredDocs = _driverDocuments
        .where((d) => d['status']?.toString().toLowerCase() == 'expired')
        .length;

    // Drivers with all valid docs
    final allDriverIds = _drivers.map((d) => d['id']).toSet();
    int driversWithAllValid = 0;
    for (final drvId in allDriverIds) {
      final drvDocs = _driverDocuments.where((d) => d['driver_id'] == drvId);
      final hasIssues = drvDocs.any((d) => ['expired', 'expiring soon']
          .contains(d['status']?.toString().toLowerCase()));
      if (drvDocs.isNotEmpty && !hasIssues) {
        driversWithAllValid++;
      }
    }

    final validPct = totalDocs > 0 ? (validDocs / totalDocs * 100) : 0.0;
    final expiringPct = totalDocs > 0 ? (expiringDocs / totalDocs * 100) : 0.0;
    final expiredPct = totalDocs > 0 ? (expiredDocs / totalDocs * 100) : 0.0;
    final driversAllValidPct = _drivers.isNotEmpty
        ? (driversWithAllValid / _drivers.length * 100)
        : 0.0;

    final bool isDesktop = availableWidth > 1100;

    final double hPad = availableWidth < 700 ? 12 : 24;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // KPI cards grid
          _buildKpiSection([
            _buildKpiCard('Total Documents', '$totalDocs', 'All Documents',
                const Color(0xFF8B5CF6), Icons.description_outlined),
            _buildKpiCard(
                'Valid Documents',
                '$validDocs',
                '${validPct.toStringAsFixed(2)}%',
                const Color(0xFF10B981),
                Icons.verified_user_outlined,
                _green),
            _buildKpiCard(
                'Expiring Soon (30 Days)',
                '$expiringDocs',
                '${expiringPct.toStringAsFixed(2)}%',
                const Color(0xFFF59E0B),
                Icons.warning_amber_rounded,
                _orange),
            _buildKpiCard(
                'Expired Documents',
                '$expiredDocs',
                '${expiredPct.toStringAsFixed(2)}%',
                const Color(0xFFEF4444),
                Icons.cancel_outlined,
                _red),
            _buildKpiCard(
                'Drivers with All Valid Docs',
                '$driversWithAllValid',
                '${driversAllValidPct.toStringAsFixed(2)}%',
                const Color(0xFF3B82F6),
                Icons.people_outline,
                _blue),
          ]),
          const SizedBox(height: 20),

          // Main split view / stacked layout
          if (isDesktop) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: _selectedDocument != null ? 65 : 100,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildDocFiltersSection(availableWidth),
                        _buildDocTableSection(filteredDocs, availableWidth),
                      ],
                    ),
                  ),
                ),
                if (_selectedDocument != null) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 35,
                    child: _buildDocDetailsPanelSection(),
                  ),
                ],
              ],
            ),
          ] else ...[
            Container(
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildDocFiltersSection(availableWidth),
                  _buildDocTableSection(filteredDocs, availableWidth),
                ],
              ),
            ),
            if (_selectedDocument != null) ...[
              const SizedBox(height: 16),
              _buildDocDetailsPanelSection(),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildDocFiltersSection(double availableWidth) {
    final driverNames =
        _drivers.map((d) => (d['name'] ?? '').toString()).toSet().toList();
    driverNames.sort();

    final docTypes = [
      'Driving License',
      'Badge',
      'Police Verification',
      'Aadhaar Card',
      'Medical Certificate',
      'PAN Card'
    ];
    final effectiveDocTypeFilter =
        docTypes.contains(_docTypeFilter) ? _docTypeFilter : 'All';

    final searchField = _uSearch(
        controller: _docSearchController, hint: 'Search driver or document...');

    final driverFilter = _uDropdown(
      value: _docDriverFilter,
      items: ['All', ...driverNames]
          .map((drv) => DropdownMenuItem(
              value: drv,
              child: Text(
                  drv == 'All'
                      ? 'All Drivers'
                      : (drv.length > 16 ? '${drv.substring(0, 14)}…' : drv),
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _docDriverFilter = val!;
        _docCurrentPage = 1;
      }),
    );

    final typeFilter = _uDropdown(
      value: effectiveDocTypeFilter,
      items: ['All', ...docTypes]
          .map((t) => DropdownMenuItem(
              value: t,
              child: Text(t == 'All' ? 'All Types' : t,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _docTypeFilter = val!;
        _docCurrentPage = 1;
      }),
    );

    final statusFilter = _uDropdown(
      value: _docStatusFilter,
      items: SystemLookupService.instance.cachedLabels('DOCUMENT_EXPIRY_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Valid', 'Expiring Soon', 'Expired', 'Permanent'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Status' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _docStatusFilter = val!;
        _docCurrentPage = 1;
      }),
    );

    final resetButton = _uResetBtn(() {
      setState(() {
        _docSearchController.clear();
        _docSearchQuery = '';
        _docDriverFilter = 'All';
        _docTypeFilter = 'All';
        _docStatusFilter = 'All';
        _docCurrentPage = 1;
      });
    });

    final refreshButton = _uRefreshBtn(_loadData, 'Refresh Documents');

    final viewAllBtn = SizedBox(
      height: _kCtrlH,
      child: OutlinedButton.icon(
        onPressed: () {
          String? drvId;
          if (_docDriverFilter != 'All') {
            final matched = _drivers.cast<dynamic>().firstWhere(
                  (d) => (d['name'] ?? '') == _docDriverFilter,
                  orElse: () => null,
                );
            drvId = matched?['id']?.toString();
          }
          _showAllDocumentsModal(filterDriverId: drvId);
        },
        icon: const Icon(Icons.list_alt, size: 15),
        label: Text('View All',
            style:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500)),
        style: OutlinedButton.styleFrom(
          side: BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: _kRadius),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          fixedSize: const Size.fromHeight(_kCtrlH),
        ),
      ),
    );

    final uploadBtn = _uBtn(
        label: 'Upload',
        icon: Icons.cloud_upload_outlined,
        onPressed: () => _showDocumentFormDialog(null));

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          if (w >= 1120) {
            return Row(
              children: [
                SizedBox(width: 200, child: searchField),
                const SizedBox(width: 8),
                SizedBox(width: 140, child: driverFilter),
                const SizedBox(width: 8),
                SizedBox(width: 155, child: typeFilter),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: statusFilter),
                const SizedBox(width: 8),
                resetButton,
                const SizedBox(width: 6),
                refreshButton,
                const Spacer(),
                viewAllBtn,
                const SizedBox(width: 8),
                uploadBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: 140, child: driverFilter),
                  SizedBox(width: 155, child: typeFilter),
                  SizedBox(width: 130, child: statusFilter),
                  resetButton,
                  refreshButton,
                  viewAllBtn,
                  uploadBtn,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildDocTableSection(List<dynamic> docs, double availableWidth) {
    if (_isLoading && docs.isEmpty) {
      return const SizedBox(
          height: 200, child: Center(child: CircularProgressIndicator()));
    }
    if (docs.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.description_outlined, color: _textSecondary, size: 36),
              const SizedBox(height: 12),
              Text('No documents found',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 14)),
            ],
          ),
        ),
      );
    }

    final totalCount = docs.length;
    final startIndex = (_docCurrentPage - 1) * _docPageSize;
    final paginated = docs.skip(startIndex).take(_docPageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minWidth: math.max(availableWidth, 1000)),
            child: ResizableDataTable(
              showCheckboxColumn: false,
              sortColumnIndex: _docSortColIdx,
              sortAscending: _docSortDir == 'ASC',
              headingRowColor: WidgetStateProperty.all(
                  _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
              dividerThickness: 1.0,
              headingRowHeight: 44,
              horizontalMargin: 16,
              columnSpacing: 20,
              dataRowMinHeight: 52,
              dataRowMaxHeight: 56,
              columns: [
                _dataCol('Driver',
                    onSort: (i, a) => _onSortDrivers(1, i, 'driver_name', a)),
                _dataCol('Type',
                    onSort: (i, a) => _onSortDrivers(1, i, 'document_type', a)),
                _dataCol('Doc No.',
                    onSort: (i, a) => _onSortDrivers(1, i, 'document_no', a)),
                _dataCol('Issued',
                    onSort: (i, a) => _onSortDrivers(1, i, 'issued_date', a)),
                _dataCol('Expiry',
                    onSort: (i, a) => _onSortDrivers(1, i, 'expiry_date', a)),
                _dataCol('Status',
                    onSort: (i, a) => _onSortDrivers(1, i, 'status', a)),
                _dataCol('Days Left',
                    onSort: (i, a) => _onSortDrivers(1, i, 'expiry_date', a)),
                _dataCol('Actions'),
              ],
              rows: paginated.map((doc) {
                final drv = doc['drivers'] ?? {};
                final drvName = drv['name'] ?? 'Driver';
                final drvCode = drv['driver_code'] ?? '';
                final isSelected = _selectedDocument != null &&
                    _selectedDocument['id'] == doc['id'];

                final String docType =
                    doc['document_type'] ?? 'Driving License';
                final String docNo = doc['document_no'] ?? '—';
                final String issueDate = _formatDate(doc['issued_date']);
                final String expiryDate = _formatDate(doc['expiry_date']);

                final status = (doc['status'] ?? 'Valid').toString();
                Color statusColor;
                Color statusBg;
                String daysLeftStr = '—';
                Color daysLeftColor = _textPrimary;

                switch (status.toLowerCase()) {
                  case 'valid':
                    statusColor = _green;
                    statusBg = _green.withValues(alpha: 0.12);
                    break;
                  case 'expiring soon':
                    statusColor = _orange;
                    statusBg = _orange.withValues(alpha: 0.12);
                    break;
                  case 'expired':
                    statusColor = _red;
                    statusBg = _red.withValues(alpha: 0.12);
                    break;
                  case 'permanent':
                    statusColor = _blue;
                    statusBg = _blue.withValues(alpha: 0.12);
                    break;
                  default:
                    statusColor = _blue;
                    statusBg = _blue.withValues(alpha: 0.12);
                }

                // Days left computation
                if (status.toLowerCase() == 'permanent') {
                  daysLeftStr = 'Permanent';
                  daysLeftColor = _blue;
                } else if (doc['expiry_date'] != null) {
                  try {
                    final expiry = DateTime.parse(doc['expiry_date']);
                    final diff = expiry.difference(DateTime.now()).inDays;
                    if (diff < 0) {
                      daysLeftStr = '${diff.abs()} Days Overdue';
                      daysLeftColor = _red;
                    } else {
                      daysLeftStr = '$diff Days';
                      daysLeftColor =
                          diff <= 30 ? _red : (diff <= 90 ? _orange : _green);
                    }
                  } catch (_) {}
                }

                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (val) {
                    setState(() {
                      _selectedDocument = doc;
                    });
                  },
                  cells: [
                    // Driver
                    DataCell(
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 16,
                            backgroundColor: _accent.withValues(alpha: 0.1),
                            backgroundImage: _resolvedPhotoUrl(drv) != null
                                ? NetworkImage(_resolvedPhotoUrl(drv)!)
                                : null,
                            child: _resolvedPhotoUrl(drv) == null
                                ? Text(_safeInitial(drvName),
                                    style: GoogleFonts.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.bold,
                                        color: _accent))
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(drvName,
                                  style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.bold,
                                      color: _textPrimary)),
                              Text(drvCode,
                                  style: GoogleFonts.inter(
                                      fontSize: 10, color: _textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Document Type
                    DataCell(Text(docType,
                        style: GoogleFonts.inter(
                            fontSize: 12, fontWeight: FontWeight.w500))),
                    // Document Number
                    DataCell(
                        Text(docNo, style: GoogleFonts.inter(fontSize: 12))),
                    // Issue Date
                    DataCell(Text(issueDate,
                        style: GoogleFonts.inter(fontSize: 12))),
                    // Expiry Date
                    DataCell(Text(doc['expiry_date'] != null ? expiryDate : '—',
                        style: GoogleFonts.inter(fontSize: 12))),
                    // Status
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(16)),
                        child: Text(status,
                            style: GoogleFonts.inter(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.bold)),
                      ),
                    ),
                    // Days Left
                    DataCell(Text(daysLeftStr,
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            color: daysLeftColor,
                            fontWeight: FontWeight.bold))),
                    // Actions
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon:
                                const Icon(Icons.visibility_outlined, size: 18),
                            onPressed: () {
                              setState(() => _selectedDocument = doc);
                              if (availableWidth <= 1100) {
                                // On small screens, show dialog details
                                _showDocumentDetailsDialog(doc);
                              }
                            },
                          ),
                          IconButton(
                            icon: const Icon(Icons.download_outlined,
                                size: 18, color: _accent),
                            onPressed: () => _downloadDocumentFile(doc),
                            tooltip: 'Download Document PDF',
                          ),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 18),
                            onSelected: (val) {
                              if (val == 'edit') {
                                _showDocumentFormDialog(doc);
                              } else if (val == 'delete') {
                                _deleteDocument(doc);
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(
                                  value: 'edit',
                                  child: Row(children: [
                                    Icon(Icons.edit_outlined, size: 16),
                                    SizedBox(width: 8),
                                    Text('Edit Document')
                                  ])),
                              const PopupMenuItem(
                                  value: 'delete',
                                  child: Row(children: [
                                    Icon(Icons.delete_outline,
                                        size: 16, color: _red),
                                    SizedBox(width: 8),
                                    Text('Delete Document')
                                  ])),
                            ],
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
        _buildPaginationRow(
          totalCount,
          startIndex,
          paginated.length,
          _docPageSize,
          _docCurrentPage,
          (newPage) => setState(() => _docCurrentPage = newPage),
          (newSize) => setState(() {
            _docPageSize = newSize;
            _docCurrentPage = 1;
          }),
        ),
      ],
    );
  }

  Widget _buildDocDetailsPanelSection() {
    final doc = _selectedDocument;
    if (doc == null) return Container();

    final drv = doc['drivers'] ?? {};
    final drvName = drv['name'] ?? 'Driver';
    final drvCode = drv['driver_code'] ?? '';

    // Calculate selected driver's documents counts for Donut Chart
    final driverId = doc['driver_id'];
    final driverDocs =
        _driverDocuments.where((d) => d['driver_id'] == driverId).toList();
    final validCount = driverDocs
        .where((d) => ['valid', 'permanent']
            .contains(d['status']?.toString().toLowerCase()))
        .length;
    final expiringCount = driverDocs
        .where((d) => d['status']?.toString().toLowerCase() == 'expiring soon')
        .length;
    final expiredCount = driverDocs
        .where((d) => d['status']?.toString().toLowerCase() == 'expired')
        .length;
    final totalCount = driverDocs.length;

    final double validPct =
        totalCount > 0 ? (validCount / totalCount * 100) : 0.0;
    final double expiringPct =
        totalCount > 0 ? (expiringCount / totalCount * 100) : 0.0;
    final double expiredPct =
        totalCount > 0 ? (expiredCount / totalCount * 100) : 0.0;

    final String docType = doc['document_type'] ?? 'Driving License';
    final String docNo = doc['document_no'] ?? '—';
    final String issueDate = _formatDate(doc['issued_date']);
    final String expiryDate = _formatDate(doc['expiry_date']);
    final String authority = doc['issuing_authority'] ?? '—';
    final String status = doc['status'] ?? 'Valid';

    String daysLeftStr = '—';
    Color daysLeftColor = _textPrimary;
    if (status.toLowerCase() == 'permanent') {
      daysLeftStr = 'Permanent';
      daysLeftColor = _blue;
    } else if (doc['expiry_date'] != null) {
      try {
        final expiry = DateTime.parse(doc['expiry_date']);
        final diff = expiry.difference(DateTime.now()).inDays;
        if (diff < 0) {
          daysLeftStr = '${diff.abs()} Days Overdue';
          daysLeftColor = _red;
        } else {
          daysLeftStr = '$diff Days';
          daysLeftColor = diff <= 30 ? _red : (diff <= 90 ? _orange : _green);
        }
      } catch (_) {}
    }

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Profile header
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: _accent.withValues(alpha: 0.1),
                backgroundImage: _resolvedPhotoUrl(drv) != null
                    ? NetworkImage(_resolvedPhotoUrl(drv)!)
                    : null,
                child: _resolvedPhotoUrl(drv) == null
                    ? Text(_safeInitial(drvName),
                        style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: _accent))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(drvName,
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    Text(drvCode,
                        style: GoogleFonts.inter(
                            fontSize: 11, color: _textSecondary)),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, size: 20, color: _textSecondary),
                onPressed: () => setState(() => _selectedDocument = null),
                tooltip: 'Close details panel',
              ),
            ],
          ),
          const Divider(height: 24),

          // Document Summary (Donut Chart)
          Text('Document Summary',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          Row(
            children: [
              // Donut Chart
              SizedBox(
                width: 70,
                height: 70,
                child: PieChart(
                  PieChartData(
                    sectionsSpace: 1,
                    centerSpaceRadius: 20,
                    startDegreeOffset: 270,
                    sections: [
                      PieChartSectionData(
                          color: _green,
                          value: validCount.toDouble(),
                          radius: 8,
                          showTitle: false),
                      PieChartSectionData(
                          color: _orange,
                          value: expiringCount.toDouble(),
                          radius: 8,
                          showTitle: false),
                      PieChartSectionData(
                          color: _red,
                          value: expiredCount.toDouble(),
                          radius: 8,
                          showTitle: false),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 20),
              // Legend
              Expanded(
                child: Column(
                  children: [
                    _buildDocSummaryLegendRow(
                        'Valid',
                        '$validCount (${validPct.toStringAsFixed(0)}%)',
                        _green),
                    const SizedBox(height: 4),
                    _buildDocSummaryLegendRow(
                        'Expiring Soon',
                        '$expiringCount (${expiringPct.toStringAsFixed(0)}%)',
                        _orange),
                    const SizedBox(height: 4),
                    _buildDocSummaryLegendRow(
                        'Expired',
                        '$expiredCount (${expiredPct.toStringAsFixed(0)}%)',
                        _red),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24),

          // Document Details Table
          Text('Document Details',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 8),
          _buildDetailRow('Document Type', docType),
          _buildDetailRow('Document Number', docNo),
          _buildDetailRow('Issue Date', issueDate),
          _buildDetailRow(
              'Expiry Date', doc['expiry_date'] != null ? expiryDate : '—'),
          _buildDetailRow('Issuing Authority', authority),
          _buildDetailRow('Status', status),
          _buildDetailRow('Days Left', daysLeftStr, valueColor: daysLeftColor),
          const SizedBox(height: 16),

          // Attachment block
          if (doc['file_name'] != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _border),
              ),
              child: Row(
                children: [
                  const Icon(Icons.picture_as_pdf, color: _red, size: 24),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(doc['file_name'],
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary),
                            overflow: TextOverflow.ellipsis),
                        Text(
                            doc['file_size'] != null
                                ? '${(doc['file_size'] / 1024).toStringAsFixed(0)} KB'
                                : '245 KB',
                            style: GoogleFonts.inter(
                                fontSize: 10, color: _textSecondary)),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(Icons.download_outlined,
                        color: _accent, size: 18),
                    onPressed: () => _downloadDocumentFile(doc),
                    tooltip: 'Download Document PDF',
                  ),
                ],
              ),
            ),
            const SizedBox(height: 20),
          ],

          // Action Buttons
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _directUploadDocument(doc),
                  icon: const Icon(Icons.upload_file_outlined, size: 14),
                  label: Text('Upload Document',
                      style: GoogleFonts.inter(
                          fontSize: 12, fontWeight: FontWeight.bold)),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: _accent,
                    side: const BorderSide(color: _accent),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () => _showAllDocumentsModal(
                      filterDriverId: doc['driver_id']?.toString()),
                  icon: const Icon(Icons.list_alt_outlined, size: 14),
                  label: Text('View All Documents',
                      style: GoogleFonts.inter(
                          fontSize: 12, fontWeight: FontWeight.bold)),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _showDocumentDetailsDialog(dynamic doc) {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 460),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Container(
            width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 32),
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: _buildDocDetailsPanelSection(),
            ),
          ),
        );
      },
    );
  }

  Widget _buildDocSummaryLegendRow(String title, String value, Color color) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title,
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
        ),
        Text(value,
            style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  // ─────── Tab 2: Performance view ───────
  Widget _buildPerformanceTab(double availableWidth) {
    // 1. Filtered Performance list
    final now = DateTime.now();
    final filteredPerf = _driverPerformance.where((perf) {
      if (_perfDriverFilter != 'All') {
        final name = perf['drivers']?['name'] ?? '';
        if (name != _perfDriverFilter) return false;
      }
      if (_perfVehicleFilter != 'All') {
        final drv = perf['drivers'] ?? {};
        final hasVeh = perf['vehicles'] != null ||
            perf['vehicle_id'] != null ||
            drv['assigned_vehicle_id'] != null ||
            drv['transport_routes'] != null ||
            drv['bus_routes'] != null;
        if (_perfVehicleFilter == 'Assigned' && !hasVeh) return false;
        if (_perfVehicleFilter == 'Unassigned' && hasVeh) return false;
      }
      final createdAt = DateTime.tryParse(
          '${perf['created_at'] ?? perf['updated_at'] ?? ''}');
      if (createdAt != null) {
        if (_perfTimePeriod == 'This Month' &&
            (createdAt.year != now.year || createdAt.month != now.month)) {
          return false;
        }
        if (_perfTimePeriod == 'Last Month') {
          final lastMonth = DateTime(now.year, now.month - 1);
          if (createdAt.year != lastMonth.year ||
              createdAt.month != lastMonth.month) {
            return false;
          }
        }
        if (_perfTimePeriod == 'This Quarter' &&
            now.difference(createdAt).inDays > 90) {
          return false;
        }
      }
      return true;
    }).toList();

    // 2. Aggregate statistics
    int totalCount = filteredPerf.length;
    double avgScore = 0.0;
    int excellent = 0;
    int good = 0;
    int needsImprovement = 0;
    int poor = 0;

    if (totalCount > 0) {
      double totalSum = 0.0;
      for (final r in filteredPerf) {
        final double score = (_toDouble(r['attendance_score']) * 0.20 +
            _toDouble(r['safety_score']) * 0.30 +
            _toDouble(r['route_adherence_score']) * 0.20 +
            _toDouble(r['vehicle_care_score']) * 0.15 +
            _toDouble(r['feedback_score']) * 0.15);
        totalSum += score;
        if (score >= 4.5) {
          excellent++;
        } else if (score >= 3.5) {
          good++;
        } else if (score >= 2.5) {
          needsImprovement++;
        } else {
          poor++;
        }
      }
      avgScore = totalSum / totalCount;
    }

    final double excellentPct =
        totalCount > 0 ? (excellent.toDouble() / totalCount * 100) : 0.0;
    final double goodPct =
        totalCount > 0 ? (good.toDouble() / totalCount * 100) : 0.0;
    final double improvementPct =
        totalCount > 0 ? (needsImprovement.toDouble() / totalCount * 100) : 0.0;
    final double poorPct =
        totalCount > 0 ? (poor.toDouble() / totalCount * 100) : 0.0;

    // Find performance score of selected driver for details panel
    dynamic selectedPerf;
    if (_selectedDriver != null) {
      selectedPerf = _driverPerformance.firstWhere(
        (perf) => perf['driver_id'] == _selectedDriver['id'],
        orElse: () => null,
      );
    }

    final bool isDesktop = availableWidth > 1100;

    final double hPad = availableWidth < 700 ? 12 : 24;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // KPI cards grid
          _buildKpiSection([
            _buildKpiCard(
                'Average Performance Score',
                '${avgScore.toStringAsFixed(1)} / 5.0',
                'Out of 5',
                const Color(0xFF8B5CF6),
                Icons.star),
            _buildKpiCard(
                'Excellent Drivers',
                '$excellent',
                '${excellentPct.toStringAsFixed(2)}%',
                const Color(0xFF10B981),
                Icons.verified_user_outlined,
                _green),
            _buildKpiCard(
                'Good Drivers',
                '$good',
                '${goodPct.toStringAsFixed(2)}%',
                const Color(0xFF3B82F6),
                Icons.thumb_up_alt_outlined,
                _blue),
            _buildKpiCard(
                'Needs Improvement',
                '$needsImprovement',
                '${improvementPct.toStringAsFixed(2)}%',
                const Color(0xFFF59E0B),
                Icons.warning_amber_rounded,
                _orange),
            _buildKpiCard(
                'Poor Performance',
                '$poor',
                '${poorPct.toStringAsFixed(2)}%',
                const Color(0xFFEF4444),
                Icons.cancel_outlined,
                _red),
          ]),
          const SizedBox(height: 20),

          // Main content grid
          if (isDesktop) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: selectedPerf != null ? 65 : 100,
                  child: Column(
                    children: [
                      Row(
                        children: [
                          Expanded(
                              child: _buildScoreDistributionCard(excellent,
                                  good, needsImprovement, poor, totalCount)),
                          const SizedBox(width: 12),
                          Expanded(child: _buildTrendLineCard()),
                          const SizedBox(width: 12),
                          Expanded(child: _buildFactorsProgressCard()),
                        ],
                      ),
                      const SizedBox(height: 16),
                      Container(
                        decoration: BoxDecoration(
                          color: _cardBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _buildPerfFiltersSection(availableWidth),
                            _buildPerfTableSection(
                                filteredPerf, availableWidth),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                if (selectedPerf != null) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 35,
                    child: _buildPerfDetailsPanelSection(selectedPerf),
                  ),
                ],
              ],
            ),
          ] else ...[
            Column(
              children: [
                _buildScoreDistributionCard(
                    excellent, good, needsImprovement, poor, totalCount),
                const SizedBox(height: 12),
                _buildTrendLineCard(),
                const SizedBox(height: 12),
                _buildFactorsProgressCard(),
                const SizedBox(height: 16),
                Container(
                  decoration: BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _border),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      _buildPerfFiltersSection(availableWidth),
                      _buildPerfTableSection(filteredPerf, availableWidth),
                    ],
                  ),
                ),
              ],
            ),
            if (selectedPerf != null) ...[
              const SizedBox(height: 16),
              _buildPerfDetailsPanelSection(selectedPerf),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildScoreDistributionCard(
      int exc, int gd, int avg, int pr, int total) {
    return Container(
      constraints: const BoxConstraints(minHeight: 220),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Performance Score Distribution',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 16),
          Row(
            children: [
              SizedBox(
                width: 90,
                height: 90,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    PieChart(
                      PieChartData(
                        sectionsSpace: 1,
                        centerSpaceRadius: 28,
                        startDegreeOffset: 270,
                        sections: [
                          PieChartSectionData(
                              color: _green,
                              value: exc.toDouble(),
                              radius: 8,
                              showTitle: false),
                          PieChartSectionData(
                              color: _blue,
                              value: gd.toDouble(),
                              radius: 8,
                              showTitle: false),
                          PieChartSectionData(
                              color: _orange,
                              value: avg.toDouble(),
                              radius: 8,
                              showTitle: false),
                          PieChartSectionData(
                              color: _red,
                              value: pr.toDouble(),
                              radius: 8,
                              showTitle: false),
                        ],
                      ),
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text('$total',
                            style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary)),
                        Text('Drivers',
                            style: GoogleFonts.inter(
                                fontSize: 9, color: _textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    _buildDocSummaryLegendRow(
                        'Excellent (4.5 - 5.0)', '$exc', _green),
                    const SizedBox(height: 6),
                    _buildDocSummaryLegendRow('Good (3.5 - 4.4)', '$gd', _blue),
                    const SizedBox(height: 6),
                    _buildDocSummaryLegendRow(
                        'Average (2.5 - 3.4)', '$avg', _orange),
                    const SizedBox(height: 6),
                    _buildDocSummaryLegendRow('Poor (Below 2.5)', '$pr', _red),
                  ],
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTrendLineCard() {
    return Container(
      constraints: const BoxConstraints(minHeight: 220),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Performance Trend',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                decoration: BoxDecoration(
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(6)),
                child: Text('Daily',
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          SizedBox(
            height: 150,
            child: _driverPerformance.isEmpty
                ? Center(
                    child: Text(
                      'No performance scores recorded yet.',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: _textSecondary),
                    ),
                  )
                : Builder(
                    builder: (context) {
                      final spots = <FlSpot>[];
                      final count = math.min(10, _driverPerformance.length);
                      for (int i = 0; i < count; i++) {
                        final p = _driverPerformance[i];
                        final s = _toDouble(p['attendance_score']) * 0.2 +
                            _toDouble(p['safety_score']) * 0.3 +
                            _toDouble(p['route_adherence_score']) * 0.2 +
                            _toDouble(p['vehicle_care_score']) * 0.15 +
                            _toDouble(p['feedback_score']) * 0.15;
                        spots
                            .add(FlSpot((i + 1).toDouble(), s.clamp(1.0, 5.0)));
                      }
                      return LineChart(
                        LineChartData(
                          gridData: const FlGridData(show: false),
                          titlesData: FlTitlesData(
                            leftTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            rightTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            topTitles: const AxisTitles(
                                sideTitles: SideTitles(showTitles: false)),
                            bottomTitles: AxisTitles(
                              sideTitles: SideTitles(
                                showTitles: true,
                                reservedSize: 22,
                                interval: 1,
                                getTitlesWidget: (val, meta) {
                                  final idx = val.toInt() - 1;
                                  if (idx >= 0 && idx < count) {
                                    final drvName = (_driverPerformance[idx]
                                                ['drivers']?['name'] ??
                                            '#${idx + 1}')
                                        .toString();
                                    return Text(
                                      drvName.length > 6
                                          ? '${drvName.substring(0, 5)}…'
                                          : drvName,
                                      style: GoogleFonts.inter(
                                          fontSize: 8, color: _textSecondary),
                                    );
                                  }
                                  return const SizedBox.shrink();
                                },
                              ),
                            ),
                          ),
                          borderData: FlBorderData(show: false),
                          minX: 1,
                          maxX: math.max(2, count).toDouble(),
                          minY: 1,
                          maxY: 5,
                          lineBarsData: [
                            LineChartBarData(
                              spots: spots,
                              isCurved: true,
                              color: _accent,
                              barWidth: 3,
                              isStrokeCapRound: true,
                              dotData: const FlDotData(show: true),
                              belowBarData: BarAreaData(
                                show: true,
                                color: _accent.withValues(alpha: 0.1),
                              ),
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

  Widget _buildFactorsProgressCard() {
    return Container(
      constraints: const BoxConstraints(minHeight: 220),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Top Performance Factors',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 14),
          _buildFactorRow('Timely Reporting', 4.6),
          const SizedBox(height: 8),
          _buildFactorRow('Safety Compliance', 4.5),
          const SizedBox(height: 8),
          _buildFactorRow('Route Adherence', 4.2),
          const SizedBox(height: 8),
          _buildFactorRow('Vehicle Care', 4.1),
          const SizedBox(height: 8),
          _buildFactorRow('Student Feedback', 4.0),
        ],
      ),
    );
  }

  Widget _buildFactorRow(String factor, double score) {
    final double pct = score / 5.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Expanded(
              child: Text(factor,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(fontSize: 11, color: _textPrimary)),
            ),
            const SizedBox(width: 8),
            Text('$score',
                style: GoogleFonts.inter(
                    fontSize: 11, fontWeight: FontWeight.bold, color: _accent)),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            backgroundColor: _border,
            color: _accent,
            minHeight: 6,
          ),
        ),
      ],
    );
  }

  // --- Shared dropdown builder for premium uniform height ---
  Widget _buildPerfDropdown({
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
    IconData? prefixIcon,
  }) {
    return Container(
      height: 36,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
      ),
      padding: EdgeInsets.only(left: prefixIcon != null ? 8 : 12, right: 4),
      child: Row(
        children: [
          if (prefixIcon != null) ...[
            Icon(prefixIcon, size: 14, color: _textSecondary),
            const SizedBox(width: 6),
          ],
          Expanded(
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: value,
                isExpanded: true,
                isDense: true,
                dropdownColor: _cardBg,
                icon: Icon(Icons.keyboard_arrow_down_rounded,
                    size: 18, color: _textSecondary),
                style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
                items: items,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPerfFiltersSection(double availableWidth) {
    final driverNames =
        _drivers.map((d) => (d['name'] ?? '').toString()).toSet().toList();
    driverNames.sort();

    // Shared button style constants
    const double kH = 36;
    final borderRadius = BorderRadius.circular(8);

    // 1. Driver Filter Dropdown
    final perfDriverFilterDropdown = _buildPerfDropdown(
      value: _perfDriverFilter,
      items: ['All', ...driverNames].map((drv) {
        return DropdownMenuItem<String>(
          value: drv,
          child: Text(drv == 'All' ? 'All Drivers' : drv,
              overflow: TextOverflow.ellipsis),
        );
      }).toList(),
      onChanged: (val) => setState(() => _perfDriverFilter = val!),
    );

    // 2. Vehicle Filter Dropdown
    final perfVehicleFilterDropdown = _buildPerfDropdown(
      value: _perfVehicleFilter,
      items: const [
        DropdownMenuItem(
            value: 'All',
            child: Text('All Vehicles', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
            value: 'Assigned',
            child: Text('Assigned Only', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
            value: 'Unassigned',
            child: Text('Unassigned Only', overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (val) => setState(() => _perfVehicleFilter = val!),
    );

    // 3. Time Period Dropdown
    final perfTimePeriodDropdown = _buildPerfDropdown(
      value: _perfTimePeriod,
      prefixIcon: Icons.calendar_today_outlined,
      items: const [
        DropdownMenuItem(
            value: 'This Month',
            child: Text('This Month', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
            value: 'Last Month',
            child: Text('Last Month', overflow: TextOverflow.ellipsis)),
        DropdownMenuItem(
            value: 'This Quarter',
            child: Text('This Quarter', overflow: TextOverflow.ellipsis)),
      ],
      onChanged: (val) => setState(() => _perfTimePeriod = val!),
    );

    // 4. Reset Button
    final resetButton = SizedBox(
      height: kH,
      child: OutlinedButton.icon(
        onPressed: () {
          setState(() {
            _perfDriverFilter = 'All';
            _perfVehicleFilter = 'All';
            _perfTimePeriod = 'This Month';
          });
        },
        icon: const Icon(Icons.filter_list_rounded, size: 15),
        label: Text('Reset',
            style:
                GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w500)),
        style: OutlinedButton.styleFrom(
          foregroundColor: _textSecondary,
          side: BorderSide(color: _border),
          shape: RoundedRectangleBorder(borderRadius: borderRadius),
          padding: const EdgeInsets.symmetric(horizontal: 14),
          fixedSize: const Size.fromHeight(kH),
        ),
      ),
    );

    // 5. Refresh Button
    final refreshButton = SizedBox(
      width: kH,
      height: kH,
      child: Material(
        color: _cardBg,
        shape: RoundedRectangleBorder(
            borderRadius: borderRadius, side: BorderSide(color: _border)),
        child: InkWell(
          borderRadius: borderRadius,
          onTap: _loadData,
          child: Center(
              child:
                  Icon(Icons.refresh_rounded, size: 18, color: _textSecondary)),
        ),
      ),
    );

    // 6. Add Record Button
    final addButton = SizedBox(
      height: kH,
      child: ElevatedButton.icon(
        onPressed: () => _showPerformanceFormDialog(null),
        icon: const Icon(Icons.add_rounded, size: 16, color: Colors.white),
        label: Text('Add Record',
            style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white)),
        style: ElevatedButton.styleFrom(
          backgroundColor: _accent,
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: borderRadius),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          fixedSize: const Size.fromHeight(kH),
        ),
      ),
    );

    // 7. Export Report Button
    final exportButton = SizedBox(
      height: kH,
      child: ElevatedButton.icon(
        onPressed: _exportPerformanceReport,
        icon:
            const Icon(Icons.download_outlined, size: 16, color: Colors.white),
        label: Text('Export Report',
            style: GoogleFonts.inter(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white)),
        style: ElevatedButton.styleFrom(
          backgroundColor: const Color(0xFF6366F1),
          elevation: 0,
          shape: RoundedRectangleBorder(borderRadius: borderRadius),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          fixedSize: const Size.fromHeight(kH),
        ),
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;

          if (w >= 1060) {
            // Desktop: single row only when width comfortably fits all controls
            return Row(
              children: [
                SizedBox(width: 150, child: perfDriverFilterDropdown),
                const SizedBox(width: 8),
                SizedBox(width: 150, child: perfVehicleFilterDropdown),
                const SizedBox(width: 8),
                SizedBox(width: 155, child: perfTimePeriodDropdown),
                const SizedBox(width: 8),
                resetButton,
                const SizedBox(width: 6),
                refreshButton,
                const Spacer(),
                addButton,
                const SizedBox(width: 8),
                exportButton,
              ],
            );
          }

          // Narrower or split-pane widths: wrap gracefully without overflow
          return Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: w < 320 ? w : 145, child: perfDriverFilterDropdown),
                  SizedBox(width: w < 320 ? w : 145, child: perfVehicleFilterDropdown),
                  SizedBox(width: w < 320 ? w : 150, child: perfTimePeriodDropdown),
                  resetButton,
                  refreshButton,
                ],
              ),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  addButton,
                  exportButton,
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  // --- Column header helper for premium table ---
  DataColumn _perfCol(String label, {void Function(int, bool)? onSort}) {
    return DataColumn(
      onSort: onSort,
      label: Text(
        label,
        style: GoogleFonts.inter(
            fontWeight: FontWeight.w600,
            fontSize: 12,
            color: _textSecondary,
            letterSpacing: 0.2),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
    );
  }

  Widget _buildPerfTableSection(List<dynamic> records, double availableWidth) {
    if (_isLoading && records.isEmpty) {
      return const SizedBox(
          height: 200, child: Center(child: CircularProgressIndicator()));
    }
    if (records.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.star_outline_rounded,
                  color: _textSecondary.withValues(alpha: 0.5), size: 40),
              const SizedBox(height: 12),
              Text('No performance records found',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 14)),
            ],
          ),
        ),
      );
    }

    final totalCount = records.length;
    final startIndex = (_perfCurrentPage - 1) * _perfPageSize;
    final paginated = records.skip(startIndex).take(_perfPageSize).toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Divider(height: 1, color: _border.withValues(alpha: 0.5)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints: BoxConstraints(
                minWidth: availableWidth > 1200 ? availableWidth : 1200),
            child: ResizableDataTable(
              showCheckboxColumn: false,
              sortColumnIndex: _perfSortColIdx,
              sortAscending: _perfSortDir == 'ASC',
              headingRowColor: WidgetStateProperty.all(
                  _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
              headingRowHeight: 44,
              dividerThickness: 0.5,
              columnSpacing: 20,
              horizontalMargin: 16,
              dataRowMinHeight: 56,
              dataRowMaxHeight: 56,
              columns: [
                _perfCol('Driver',
                    onSort: (i, a) => _onSortDrivers(2, i, 'driver_name', a)),
                _perfCol('Vehicle',
                    onSort: (i, a) => _onSortDrivers(2, i, 'vehicle_no', a)),
                _perfCol('Score',
                    onSort: (i, a) => _onSortDrivers(2, i, 'overall_rating', a)),
                _perfCol('Attend.',
                    onSort: (i, a) =>
                        _onSortDrivers(2, i, 'attendance_score', a)),
                _perfCol('Safety',
                    onSort: (i, a) => _onSortDrivers(2, i, 'safety_score', a)),
                _perfCol('Route',
                    onSort: (i, a) =>
                        _onSortDrivers(2, i, 'route_adherence_score', a)),
                _perfCol('Care',
                    onSort: (i, a) =>
                        _onSortDrivers(2, i, 'vehicle_care_score', a)),
                _perfCol('Feedback',
                    onSort: (i, a) => _onSortDrivers(2, i, 'feedback_score', a)),
                _perfCol('Trips',
                    onSort: (i, a) =>
                        _onSortDrivers(2, i, 'trips_completed', a)),
                _perfCol('Status',
                    onSort: (i, a) => _onSortDrivers(2, i, 'status', a)),
                _perfCol('Actions'),
              ],
              rows: paginated.map((perf) {
                final drv = perf['drivers'] ?? {};
                final drvName = drv['name'] ?? 'Driver';
                final drvCode = drv['driver_code'] ?? '';
                final isSelected = _selectedDriver != null &&
                    _selectedDriver['id'] == drv['id'];

                final veh = perf['vehicles'] ??
                    perf['bus_routes'] ??
                    perf['transport_routes'] ??
                    drv['transport_routes'] ??
                    drv['bus_routes'] ??
                    drv['vehicle'] ??
                    {};
                final String vehNo = veh['vehicle_no'] ??
                    veh['registration_no'] ??
                    veh['bus_number'] ??
                    '—';

                final double att = _toDouble(perf['attendance_score'], 5.0);
                final double saf = _toDouble(perf['safety_score'], 5.0);
                final double rt = _toDouble(perf['route_adherence_score'], 5.0);
                final double vc = _toDouble(perf['vehicle_care_score'], 5.0);
                final double fb = _toDouble(perf['feedback_score'], 5.0);
                final int trips = _toInt(perf['trips_completed'], 0);

                // Average score
                final double score = (att * 0.20 +
                    saf * 0.30 +
                    rt * 0.20 +
                    vc * 0.15 +
                    fb * 0.15);

                String status = 'Good';
                Color statusColor = _blue;
                Color statusBg = _blue.withValues(alpha: 0.08);
                if (score >= 4.5) {
                  status = 'Excellent';
                  statusColor = _green;
                  statusBg = _green.withValues(alpha: 0.08);
                } else if (score >= 3.5) {
                  status = 'Good';
                  statusColor = _blue;
                  statusBg = _blue.withValues(alpha: 0.08);
                } else if (score >= 2.5) {
                  status = 'Average';
                  statusColor = _orange;
                  statusBg = _orange.withValues(alpha: 0.08);
                } else {
                  status = 'Poor';
                  statusColor = _red;
                  statusBg = _red.withValues(alpha: 0.08);
                }

                return DataRow(
                  selected: isSelected,
                  color: WidgetStateProperty.resolveWith((states) {
                    if (states.contains(WidgetState.selected)) {
                      return _accent.withValues(alpha: 0.04);
                    }
                    if (states.contains(WidgetState.hovered)) {
                      return _isDark
                          ? const Color(0xFF334155)
                          : const Color(0xFFF8FAFC);
                    }
                    return null;
                  }),
                  onSelectChanged: (val) {
                    setState(() {
                      _selectedDriver = drv;
                    });
                  },
                  cells: [
                    // Driver
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 15,
                            backgroundColor: _accent.withValues(alpha: 0.1),
                            backgroundImage: _resolvedPhotoUrl(drv) != null
                                ? NetworkImage(_resolvedPhotoUrl(drv)!)
                                : null,
                            child: _resolvedPhotoUrl(drv) == null
                                ? Text(_safeInitial(drvName),
                                    style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.w700,
                                        color: _accent))
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(drvName,
                                  style: GoogleFonts.inter(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary),
                                  overflow: TextOverflow.ellipsis),
                              Text(drvCode,
                                  style: GoogleFonts.inter(
                                      fontSize: 10, color: _textSecondary)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Vehicle No.
                    DataCell(Text(vehNo,
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _textPrimary))),
                    // Total Score
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.star_rounded,
                              color: Colors.amber, size: 14),
                          const SizedBox(width: 3),
                          Text(score.toStringAsFixed(1),
                              style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: _textPrimary)),
                        ],
                      ),
                    ),
                    // Components
                    DataCell(Text(att.toStringAsFixed(1),
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary))),
                    DataCell(Text(saf.toStringAsFixed(1),
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary))),
                    DataCell(Text(rt.toStringAsFixed(1),
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary))),
                    DataCell(Text(vc.toStringAsFixed(1),
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary))),
                    DataCell(Text(fb.toStringAsFixed(1),
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary))),
                    // Trips Completed
                    DataCell(Text('$trips',
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: _textPrimary))),
                    // Status
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 4),
                        decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(20)),
                        child: Text(status,
                            style: GoogleFonts.inter(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.w600)),
                      ),
                    ),
                    // Actions
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _miniActionBtn(
                              Icons.visibility_outlined,
                              _textSecondary,
                              'View',
                              () => setState(() => _selectedDriver = drv)),
                          const SizedBox(width: 2),
                          _miniActionBtn(Icons.edit_outlined, _accent, 'Edit',
                              () => _showPerformanceFormDialog(perf)),
                          const SizedBox(width: 2),
                          _miniActionBtn(Icons.delete_outline, _red, 'Delete',
                              () => _deletePerformance(perf)),
                        ],
                      ),
                    ),
                  ],
                );
              }).toList(),
            ),
          ),
        ),

        // Pagination row
        _buildPaginationRow(
          totalCount,
          startIndex,
          paginated.length,
          _perfPageSize,
          _perfCurrentPage,
          (newPage) => setState(() => _perfCurrentPage = newPage),
          (newSize) => setState(() {
            _perfPageSize = newSize;
            _perfCurrentPage = 1;
          }),
        ),
      ],
    );
  }

  Widget _miniActionBtn(
      IconData icon, Color color, String tooltip, VoidCallback onPressed) {
    return SizedBox(
      width: 30,
      height: 30,
      child: IconButton(
        icon: Icon(icon, size: 16, color: color),
        tooltip: tooltip,
        onPressed: onPressed,
        padding: EdgeInsets.zero,
        splashRadius: 14,
        constraints: const BoxConstraints(maxWidth: 30, maxHeight: 30),
      ),
    );
  }

  Widget _buildPerfDetailsPanelSection(dynamic perf) {
    final drv = perf['drivers'] ?? {};
    final drvName = drv['name'] ?? 'Driver';
    final drvCode = drv['driver_code'] ?? '';

    final double att = _toDouble(perf['attendance_score'], 5.0);
    final double saf = _toDouble(perf['safety_score'], 5.0);
    final double rt = _toDouble(perf['route_adherence_score'], 5.0);
    final double vc = _toDouble(perf['vehicle_care_score'], 5.0);
    final double fb = _toDouble(perf['feedback_score'], 5.0);
    final int trips = _toInt(perf['trips_completed'], 0);

    final double score =
        (att * 0.20 + saf * 0.30 + rt * 0.20 + vc * 0.15 + fb * 0.15);

    // Calculate rank safely
    final sortedPerf = List.from(_driverPerformance);
    sortedPerf.sort((a, b) {
      final double sa = _toDouble(a['attendance_score']) * 0.2 +
          _toDouble(a['safety_score']) * 0.3 +
          _toDouble(a['route_adherence_score']) * 0.2 +
          _toDouble(a['vehicle_care_score']) * 0.15 +
          _toDouble(a['feedback_score']) * 0.15;
      final double sb = _toDouble(b['attendance_score']) * 0.2 +
          _toDouble(b['safety_score']) * 0.3 +
          _toDouble(b['route_adherence_score']) * 0.2 +
          _toDouble(b['vehicle_care_score']) * 0.15 +
          _toDouble(b['feedback_score']) * 0.15;
      return sb.compareTo(sa);
    });
    final int totalRanked = sortedPerf.length;
    final int rawIdx = sortedPerf.indexWhere((p) => p['id'] == perf['id']);
    final int rank = rawIdx >= 0 ? rawIdx + 1 : 1;
    final double percentile =
        totalRanked > 0 ? (1.0 - (rank.toDouble() / totalRanked)) * 100 : 100.0;
    final String percentileStr = percentile >= 95
        ? 'Top 5%'
        : 'Top ${(100 - percentile).clamp(1, 100).toStringAsFixed(0)}%';

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Profile header
          Row(
            children: [
              CircleAvatar(
                radius: 24,
                backgroundColor: _accent.withValues(alpha: 0.1),
                backgroundImage: _resolvedPhotoUrl(drv) != null
                    ? NetworkImage(_resolvedPhotoUrl(drv)!)
                    : null,
                child: _resolvedPhotoUrl(drv) == null
                    ? Text(_safeInitial(drvName),
                        style: GoogleFonts.inter(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: _accent))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(drvName,
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    Text(drvCode,
                        style: GoogleFonts.inter(
                            fontSize: 11, color: _textSecondary)),
                  ],
                ),
              ),
              IconButton(
                icon: Icon(Icons.close, size: 20, color: _textSecondary),
                onPressed: () => setState(() => _selectedDriver = null),
                tooltip: 'Close details panel',
              ),
            ],
          ),
          const Divider(height: 24),

          // Performance Score Indicator
          Text('Performance Summary',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 16),
          Row(
            children: [
              // Circular progress
              SizedBox(
                width: 75,
                height: 75,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CircularProgressIndicator(
                      value: score / 5.0,
                      strokeWidth: 6,
                      backgroundColor: _border,
                      color: _green,
                    ),
                    Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(score.toStringAsFixed(1),
                            style: GoogleFonts.inter(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary)),
                        Text('Out of 5',
                            style: GoogleFonts.inter(
                                fontSize: 8, color: _textSecondary)),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 20),
              // Details
              Expanded(
                child: Column(
                  children: [
                    _buildPerformanceMetricRow(
                        'Rank',
                        '$rank of ${sortedPerf.length}',
                        Icons.emoji_events_outlined),
                    const SizedBox(height: 4),
                    _buildPerformanceMetricRow(
                        'Percentile', percentileStr, Icons.trending_up),
                    const SizedBox(height: 4),
                    _buildPerformanceMetricRow('Trips Completed', '$trips',
                        Icons.directions_bus_outlined),
                  ],
                ),
              ),
            ],
          ),
          const Divider(height: 24),

          // Score breakdown
          Text('Score Breakdown',
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildScoreBreakdownProgressBar('Attendance (20%)', att),
          const SizedBox(height: 10),
          _buildScoreBreakdownProgressBar('Safety (30%)', saf),
          const SizedBox(height: 10),
          _buildScoreBreakdownProgressBar('Route Adherence (20%)', rt),
          const SizedBox(height: 10),
          _buildScoreBreakdownProgressBar('Vehicle Care (15%)', vc),
          const SizedBox(height: 10),
          _buildScoreBreakdownProgressBar('Feedback (15%)', fb),
          const Divider(height: 24),

          // Recent Feedback
          if ((perf['recent_feedback'] ?? perf['remarks']) != null &&
              '${perf['recent_feedback'] ?? perf['remarks']}'
                  .trim()
                  .isNotEmpty) ...[
            Text('Recent Feedback & Remarks',
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: _textPrimary)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _bg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '"${perf['recent_feedback'] ?? perf['remarks']}"',
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        fontStyle: FontStyle.italic,
                        color: _textPrimary),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('— Review Note',
                          style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: _textSecondary)),
                      Text(
                          _formatDate((perf['recent_feedback_date'] ??
                                  perf['updated_at'] ??
                                  perf['created_at'])
                              ?.toString()),
                          style: GoogleFonts.inter(
                              fontSize: 9, color: _textSecondary)),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
          ],

          // View Full Profile button
          SizedBox(
            width: double.infinity,
            child: OutlinedButton(
              onPressed: () {
                final drvId = perf['driver_id']?.toString() ?? perf['id']?.toString();
                final matched = _drivers.cast<dynamic>().firstWhere(
                      (d) => d is Map && d['id']?.toString() == drvId,
                      orElse: () => perf,
                    );
                _showDriverDetailsDialog(matched);
              },
              style: OutlinedButton.styleFrom(
                foregroundColor: _accent,
                side: const BorderSide(color: _accent),
                padding: const EdgeInsets.symmetric(vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
              child: Text('View Full Profile',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold, fontSize: 13)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPerformanceMetricRow(String title, String value, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 14, color: _textSecondary),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title,
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
        ),
        Text(value,
            style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  Widget _buildScoreBreakdownProgressBar(String label, double val) {
    // ─────── Tab 3: Training view ───────
    final double pct = val / 5.0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label,
                style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
            Row(
              children: [
                const Icon(Icons.star, color: Colors.amber, size: 12),
                const SizedBox(width: 4),
                Text('$val',
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ],
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(4),
          child: LinearProgressIndicator(
            value: pct,
            backgroundColor: _border,
            color: _green,
            minHeight: 5,
          ),
        ),
      ],
    );
  }

  // ─────── Tab 3: Training view ───────
  Widget _buildTrainingTab(double availableWidth) {
    final filtered = _filteredTrainings;
    final totalCount = filtered.length;
    final startIndex = (_trainCurrentPage - 1) * _trainPageSize;
    final paginated = filtered.skip(startIndex).take(_trainPageSize).toList();

    // Stats
    final totalTrain = _driverTrainings.length;
    final completedTrain =
        _driverTrainings.where((t) => t['status'] == 'Completed').length;
    final inProgressTrain =
        _driverTrainings.where((t) => t['status'] == 'In Progress').length;
    final upcomingTrain =
        _driverTrainings.where((t) => t['status'] == 'Upcoming').length;
    final overdueTrain =
        _driverTrainings.where((t) => t['status'] == 'Overdue').length;

    final double completedPct =
        totalTrain > 0 ? (completedTrain / totalTrain * 100) : 0.0;
    final double progressPct =
        totalTrain > 0 ? (inProgressTrain / totalTrain * 100) : 0.0;
    final double upcomingPct =
        totalTrain > 0 ? (upcomingTrain / totalTrain * 100) : 0.0;
    final double overduePct =
        totalTrain > 0 ? (overdueTrain / totalTrain * 100) : 0.0;

    final bool isDesktop = availableWidth > 1100;

    final double hPad = availableWidth < 700 ? 12 : 24;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildKpiSection([
            _buildKpiCard('Total Programs', '$totalTrain', 'All time',
                const Color(0xFF8B5CF6), Icons.school_outlined),
            _buildKpiCard(
                'Completed',
                '$completedTrain',
                '${completedPct.toStringAsFixed(2)}%',
                const Color(0xFF10B981),
                Icons.check_circle_outline,
                _green),
            _buildKpiCard(
                'In Progress',
                '$inProgressTrain',
                '${progressPct.toStringAsFixed(2)}%',
                const Color(0xFFF59E0B),
                Icons.pending_outlined,
                _orange),
            _buildKpiCard(
                'Upcoming Programs',
                '$upcomingTrain',
                '${upcomingPct.toStringAsFixed(2)}%',
                const Color(0xFF3B82F6),
                Icons.next_plan_outlined,
                _blue),
            _buildKpiCard(
                'Overdue / Warning',
                '$overdueTrain',
                '${overduePct.toStringAsFixed(2)}%',
                const Color(0xFFEF4444),
                Icons.warning_amber_rounded,
                _red),
          ]),
          const SizedBox(height: 20),
          if (isDesktop) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: _selectedTraining != null ? 65 : 100,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildTrainFiltersSection(availableWidth),
                        _buildTrainTableSection(
                            paginated, totalCount, startIndex, availableWidth),
                      ],
                    ),
                  ),
                ),
                if (_selectedTraining != null) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 35,
                    child: _buildTrainDetailsPanelSection(_selectedTraining),
                  ),
                ],
              ],
            ),
          ] else ...[
            Container(
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildTrainFiltersSection(availableWidth),
                  _buildTrainTableSection(
                      paginated, totalCount, startIndex, availableWidth),
                ],
              ),
            ),
            if (_selectedTraining != null) ...[
              const SizedBox(height: 16),
              _buildTrainDetailsPanelSection(_selectedTraining),
            ],
          ],
          const SizedBox(height: 30),
          Text('Upcoming Training Programs',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 16,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          SizedBox(
            height: 215,
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                _buildUpcomingProgramCard(
                  'Defensive Driving Techniques',
                  'Safety',
                  'Road Safety Academy',
                  DateFormatter.formatDate(
                      DateTime.now().add(const Duration(days: 7))),
                  '09:00 AM - 05:00 PM',
                  12,
                ),
                const SizedBox(width: 12),
                _buildUpcomingProgramCard(
                  'Advanced First Aid',
                  'Medical',
                  'Red Cross Society',
                  DateFormatter.formatDate(
                      DateTime.now().add(const Duration(days: 14))),
                  '10:00 AM - 04:00 PM',
                  8,
                ),
                const SizedBox(width: 12),
                _buildUpcomingProgramCard(
                  'Eco-Driving Seminar',
                  'Awareness',
                  'Green Earth Foundation',
                  DateFormatter.formatDate(
                      DateTime.now().add(const Duration(days: 21))),
                  '11:00 AM - 01:00 PM',
                  15,
                ),
              ],
            ),
          ),
          const SizedBox(height: 20),
        ],
      ),
    );
  }

  Widget _buildUpcomingProgramCard(
    String program,
    String type,
    String provider,
    String date,
    String timeSlot,
    int registeredCount,
  ) {
    Color typeColor = const Color(0xFF4F46E5);
    Color typeBg = const Color(0xFFEEF2FF);
    if (type.toLowerCase() == 'medical') {
      typeColor = const Color(0xFF0284C7);
      typeBg = const Color(0xFFF0F9FF);
    } else if (type.toLowerCase() == 'awareness') {
      typeColor = const Color(0xFF0F766E);
      typeBg = const Color(0xFFF0FDFA);
    }

    return Container(
      width: 280,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                      color: typeBg, borderRadius: BorderRadius.circular(6)),
                  child: Text(type,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          color: typeColor,
                          fontSize: 10,
                          fontWeight: FontWeight.bold)),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.people_outline, size: 14, color: _textSecondary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text('$registeredCount Registered',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 11, color: _textSecondary)),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(program,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: _textPrimary)),
          const SizedBox(height: 4),
          Text(provider,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
          const Spacer(),
          const Divider(height: 16),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              alignment: WrapAlignment.spaceBetween,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.calendar_today_outlined,
                        size: 12, color: _textSecondary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(date,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 11, color: _textPrimary)),
                    ),
                  ],
                ),
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.access_time_outlined,
                        size: 12, color: _textSecondary),
                    const SizedBox(width: 4),
                    Flexible(
                      child: Text(timeSlot,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 11, color: _textPrimary)),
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

  Widget _buildTrainFiltersSection(double availableWidth) {
    final searchField = _uSearch(
        controller: _trainSearchController, hint: 'Search driver, program...');
    final statusFilter = _uDropdown(
      value: _trainStatusFilter,
      items: SystemLookupService.instance.cachedLabels('TRAINING_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Completed', 'In Progress', 'Upcoming', 'Overdue'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Status' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _trainStatusFilter = val!;
        _trainCurrentPage = 1;
      }),
    );
    final typeFilter = _uDropdown(
      value: _trainTypeFilter,
      items: SystemLookupService.instance.cachedLabels('TRAINING_CATEGORY', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Safety', 'Medical', 'Technical', 'Operational'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Types' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _trainTypeFilter = val!;
        _trainCurrentPage = 1;
      }),
    );
    final resetButton = _uResetBtn(() {
      setState(() {
        _trainSearchController.clear();
        _trainSearchQuery = '';
        _trainStatusFilter = 'All';
        _trainTypeFilter = 'All';
        _trainCurrentPage = 1;
      });
    });
    final refreshButton = _uRefreshBtn(_loadData, 'Refresh Training');
    final addBtn = _uBtn(
        label: 'Add Record',
        icon: Icons.add_rounded,
        onPressed: () => _showTrainingFormDialog(null));

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          if (w >= 1060) {
            return Row(
              children: [
                Expanded(child: searchField),
                const SizedBox(width: 8),
                SizedBox(width: 140, child: statusFilter),
                const SizedBox(width: 8),
                SizedBox(width: 135, child: typeFilter),
                const SizedBox(width: 8),
                resetButton,
                const SizedBox(width: 6),
                refreshButton,
                const SizedBox(width: 8),
                addBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: 140, child: statusFilter),
                  SizedBox(width: 135, child: typeFilter),
                  resetButton,
                  refreshButton,
                  addBtn
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildTrainTableSection(List<dynamic> paginated, int totalCount,
      int startIndex, double availableWidth) {
    if (paginated.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.school_outlined, color: _textSecondary, size: 36),
              const SizedBox(height: 12),
              Text('No training records found',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 14)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minWidth: math.max(availableWidth, 1000)),
            child: ResizableDataTable(
              showCheckboxColumn: false,
              sortColumnIndex: _trainSortColIdx,
              sortAscending: _trainSortDir == 'ASC',
              headingRowColor: WidgetStateProperty.all(
                  _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
              headingRowHeight: 44,
              horizontalMargin: 16,
              columnSpacing: 18,
              dataRowMinHeight: 52,
              dataRowMaxHeight: 56,
              columns: [
                _dataCol('Driver',
                    onSort: (i, a) => _onSortDrivers(3, i, 'driver_name', a)),
                _dataCol('Program',
                    onSort: (i, a) =>
                        _onSortDrivers(3, i, 'training_program', a)),
                _dataCol('Type',
                    onSort: (i, a) => _onSortDrivers(3, i, 'training_type', a)),
                _dataCol('Provider',
                    onSort: (i, a) => _onSortDrivers(3, i, 'provider', a)),
                _dataCol('Start',
                    onSort: (i, a) => _onSortDrivers(3, i, 'start_date', a)),
                _dataCol('End',
                    onSort: (i, a) => _onSortDrivers(3, i, 'end_date', a)),
                _dataCol('Status',
                    onSort: (i, a) => _onSortDrivers(3, i, 'status', a)),
                _dataCol('Cert.',
                    onSort: (i, a) =>
                        _onSortDrivers(3, i, 'certificate_url', a)),
                _dataCol('Next Due',
                    onSort: (i, a) => _onSortDrivers(3, i, 'next_due_date', a)),
                _dataCol('Actions'),
              ],
              rows: paginated.map((train) {
                final isSelected = _selectedTraining != null &&
                    _selectedTraining['id'] == train['id'];
                final drv = train['drivers'] ?? {};
                final status = train['status'] ?? 'Completed';
                final hasCert = train['certificate_url'] != null &&
                    train['certificate_url'].toString().isNotEmpty;

                Color statusColor;
                Color statusBg;
                switch (status.toLowerCase()) {
                  case 'completed':
                    statusColor = _green;
                    statusBg = _green.withValues(alpha: 0.12);
                    break;
                  case 'in progress':
                    statusColor = _orange;
                    statusBg = _orange.withValues(alpha: 0.12);
                    break;
                  case 'upcoming':
                    statusColor = _blue;
                    statusBg = _blue.withValues(alpha: 0.12);
                    break;
                  case 'overdue':
                    statusColor = _red;
                    statusBg = _red.withValues(alpha: 0.12);
                    break;
                  default:
                    statusColor = _gray;
                    statusBg = _gray.withValues(alpha: 0.12);
                }

                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (val) {
                    setState(() {
                      _selectedTraining = train;
                    });
                  },
                  cells: [
                    // Driver
                    DataCell(
                      Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: _accent.withValues(alpha: 0.1),
                            backgroundImage: _resolvedPhotoUrl(drv) != null
                                ? NetworkImage(_resolvedPhotoUrl(drv)!)
                                : null,
                            child: _resolvedPhotoUrl(drv) == null
                                ? Text(
                                    drv['name']?.toString().isNotEmpty == true
                                        ? drv['name']
                                            .toString()
                                            .substring(0, 1)
                                            .toUpperCase()
                                        : 'D',
                                    style: GoogleFonts.inter(
                                        color: _accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold))
                                : null,
                          ),
                          const SizedBox(width: 8),
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(drv['name'] ?? '—',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12)),
                              Text(drv['driver_code'] ?? '—',
                                  style: GoogleFonts.inter(
                                      color: _textSecondary, fontSize: 10)),
                            ],
                          ),
                        ],
                      ),
                    ),
                    DataCell(Text(train['training_program'] ?? '—',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.w600, fontSize: 12))),
                    DataCell(Text(train['training_type'] ?? '—')),
                    DataCell(Text(train['provider'] ?? '—')),
                    DataCell(Text(_formatDate(train['start_date']))),
                    DataCell(Text(_formatDate(train['end_date']))),
                    // Status
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(8)),
                        child: Text(status,
                            style: GoogleFonts.inter(
                                color: statusColor,
                                fontSize: 11,
                                fontWeight: FontWeight.bold)),
                      ),
                    ),
                    // Certificate PDF button
                    DataCell(
                      hasCert
                          ? IconButton(
                              icon: const Icon(Icons.picture_as_pdf_outlined,
                                  color: _red, size: 18),
                              tooltip: 'View Certificate',
                              onPressed: () {
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(
                                      content: Text(
                                          'Opening certificate: ${train['certificate_url']}'),
                                      backgroundColor: _blue),
                                );
                              },
                            )
                          : Text('—', style: TextStyle(color: _textSecondary)),
                    ),
                    DataCell(Text(_formatDate(train['next_due_date']))),
                    // Actions
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            tooltip: 'Edit',
                            onPressed: () => _showTrainingFormDialog(train),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline,
                                size: 16, color: _red),
                            tooltip: 'Delete',
                            onPressed: () => _deleteTraining(train),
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
        _buildPaginationRow(
          totalCount,
          startIndex,
          paginated.length,
          _trainPageSize,
          _trainCurrentPage,
          (newPage) => setState(() => _trainCurrentPage = newPage),
          (newSize) => setState(() {
            _trainPageSize = newSize;
            _trainCurrentPage = 1;
          }),
        ),
      ],
    );
  }

  Widget _buildTrainDetailsPanelSection(dynamic train) {
    if (train == null) return Container();
    final drv = train['drivers'] ?? {};
    final String status = train['status'] ?? 'Completed';
    final startTime = train['start_time'] ?? '09:00 AM';
    final endTime = train['end_time'] ?? '05:00 PM';

    Color statusColor;
    Color statusBg;
    switch (status.toLowerCase()) {
      case 'completed':
        statusColor = _green;
        statusBg = _green.withValues(alpha: 0.12);
        break;
      case 'in progress':
        statusColor = _orange;
        statusBg = _orange.withValues(alpha: 0.12);
        break;
      case 'upcoming':
        statusColor = _blue;
        statusBg = _blue.withValues(alpha: 0.12);
        break;
      case 'overdue':
        statusColor = _red;
        statusBg = _red.withValues(alpha: 0.12);
        break;
      default:
        statusColor = _gray;
        statusBg = _gray.withValues(alpha: 0.12);
    }

    // Mandatory Compliance logic
    final String driverId = train['driver_id'] ?? '';
    final driverTrainings =
        _driverTrainings.where((t) => t['driver_id'] == driverId).toList();

    final bool hasDefensive = driverTrainings.any((t) =>
        t['training_program'].toString().toLowerCase().contains('defensive') &&
        t['status'].toString().toLowerCase() == 'completed');
    final bool hasFirstAid = driverTrainings.any((t) =>
        t['training_program'].toString().toLowerCase().contains('first aid') &&
        t['status'].toString().toLowerCase() == 'completed');
    final bool hasPassenger = driverTrainings.any((t) =>
        t['training_program'].toString().toLowerCase().contains('passenger') &&
        t['status'].toString().toLowerCase() == 'completed');
    final bool hasFireSafety = driverTrainings.any((t) =>
        (t['training_program'].toString().toLowerCase().contains('fire') ||
            t['training_program']
                .toString()
                .toLowerCase()
                .contains('maintenance')) &&
        t['status'].toString().toLowerCase() == 'completed');

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Driver Summary',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: _textPrimary)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    color: statusBg, borderRadius: BorderRadius.circular(8)),
                child: Text(status,
                    style: GoogleFonts.inter(
                        color: statusColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          // Driver details block
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: _accent.withValues(alpha: 0.1),
                backgroundImage: _resolvedPhotoUrl(drv) != null
                    ? NetworkImage(_resolvedPhotoUrl(drv)!)
                    : null,
                child: _resolvedPhotoUrl(drv) == null
                    ? Text(
                        drv['name']?.toString().isNotEmpty == true
                            ? drv['name']
                                .toString()
                                .substring(0, 1)
                                .toUpperCase()
                            : 'D',
                        style: GoogleFonts.inter(
                            color: _accent, fontWeight: FontWeight.bold))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(drv['name'] ?? 'Driver',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    Text(drv['driver_code'] ?? '—',
                        style: GoogleFonts.inter(
                            color: _textSecondary, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          // Phone & Email & joined date
          _buildDetailRow('Phone', drv['phone'] ?? '—'),
          _buildDetailRow('Email', drv['email'] ?? '—'),
          _buildDetailRow('Joined Date', _formatDate(drv['joined_date'])),
          _buildDetailRow(
              'License Expiry', _formatDate(drv['license_expiry_date'])),

          const Divider(height: 24),
          _buildTrainingStatusDonutChart(train),

          const Divider(height: 24),
          Text('Mandatory Compliance',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildComplianceCheckbox(
              'Defensive Driving Techniques', hasDefensive),
          _buildComplianceCheckbox('First Aid Training', hasFirstAid),
          _buildComplianceCheckbox('Passenger Safety Awareness', hasPassenger),
          _buildComplianceCheckbox(
              'Fire Safety & Emergency / Technical', hasFireSafety),

          const Divider(height: 24),
          Text('Training Program Details',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildDetailRow('Program Title', train['training_program'] ?? '—'),
          _buildDetailRow('Training Type', train['training_type'] ?? '—'),
          _buildDetailRow('Provider', train['provider'] ?? '—'),
          _buildDetailRow('Duration / Timing', '$startTime - $endTime'),
          _buildDetailRow('Start Date', _formatDate(train['start_date'])),
          _buildDetailRow('End Date', _formatDate(train['end_date'])),
          _buildDetailRow(
              'Recertification Due', _formatDate(train['next_due_date'])),

          if (train['certificate_url'] != null) ...[
            const SizedBox(height: 12),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: _bg,
                  border: Border.all(color: _border),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  const Icon(Icons.picture_as_pdf_outlined,
                      color: _red, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Certificate.pdf',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: _textPrimary)),
                        Text('PDF Document',
                            style: GoogleFonts.inter(
                                fontSize: 10, color: _textSecondary)),
                      ],
                    ),
                  ),
                  const Icon(Icons.download, color: _accent, size: 20),
                ],
              ),
            ),
          ],

          const Divider(height: 24),
          Text('Quick Actions',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showTrainingFormDialog(train),
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label:
                      const Text('Edit Record', style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _border),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _deleteTraining(train),
                  icon: const Icon(Icons.delete_outline, size: 14, color: _red),
                  label: const Text('Delete Record',
                      style: TextStyle(color: _red, fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _red),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildComplianceCheckbox(String title, bool checked) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Icon(
            checked ? Icons.check_box_outlined : Icons.check_box_outline_blank,
            color: checked ? _green : _textSecondary,
            size: 18,
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              title,
              style: GoogleFonts.inter(
                fontSize: 12,
                color: checked ? _textPrimary : _textSecondary,
                fontWeight: checked ? FontWeight.w600 : FontWeight.normal,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTrainingStatusDonutChart(dynamic train) {
    final driverId = train['driver_id'];
    final driverTrainings =
        _driverTrainings.where((t) => t['driver_id'] == driverId).toList();
    final total = driverTrainings.length;
    if (total == 0) return const SizedBox();

    final completed = driverTrainings
        .where((t) => t['status']?.toString().toLowerCase() == 'completed')
        .length;
    final inProgress = driverTrainings
        .where((t) => t['status']?.toString().toLowerCase() == 'in progress')
        .length;
    final upcoming = driverTrainings
        .where((t) => t['status']?.toString().toLowerCase() == 'upcoming')
        .length;
    final overdue = driverTrainings
        .where((t) => t['status']?.toString().toLowerCase() == 'overdue')
        .length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Training Status',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: _textPrimary)),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 90,
              height: 90,
              child: PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 26,
                  sections: [
                    if (completed > 0)
                      PieChartSectionData(
                          color: _green,
                          value: completed.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (inProgress > 0)
                      PieChartSectionData(
                          color: _orange,
                          value: inProgress.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (upcoming > 0)
                      PieChartSectionData(
                          color: _blue,
                          value: upcoming.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (overdue > 0)
                      PieChartSectionData(
                          color: _red,
                          value: overdue.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (completed == 0 &&
                        inProgress == 0 &&
                        upcoming == 0 &&
                        overdue == 0)
                      PieChartSectionData(
                          color: _gray,
                          value: 1.0,
                          radius: 8,
                          showTitle: false),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildChartLegendItem('Completed', '$completed', _green),
                  const SizedBox(height: 4),
                  _buildChartLegendItem('In Progress', '$inProgress', _orange),
                  const SizedBox(height: 4),
                  _buildChartLegendItem('Upcoming', '$upcoming', _blue),
                  const SizedBox(height: 4),
                  _buildChartLegendItem('Overdue', '$overdue', _red),
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildChartLegendItem(String title, String count, Color color) {
    return Row(
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: Text(title,
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
        ),
        Text(count,
            style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  Future<void> _showTrainingFormDialog(dynamic existing) async {
    await _ensureLookupsLoaded();
    if (!mounted) return;

    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final Map<String, dynamic> uniqueDrivers = {};
    for (final d in _drivers) {
      final id = d['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueDrivers[id] = d;
    }

    String? selectedDriverId = existing?['driver_id']?.toString();
    if (selectedDriverId != null &&
        !uniqueDrivers.containsKey(selectedDriverId)) {
      selectedDriverId = null;
    }

    final programController =
        TextEditingController(text: existing?['training_program']);
    String type = existing?['training_type'] ?? 'Safety';
    final providerController = TextEditingController(
        text: existing?['provider'] ?? 'Road Safety Academy');
    final startController = TextEditingController(
        text: existing?['start_date'] ??
            DateFormat('yyyy-MM-dd').format(DateTime.now()));
    final endController = TextEditingController(
        text: existing?['end_date'] ??
            DateFormat('yyyy-MM-dd')
                .format(DateTime.now().add(const Duration(days: 5))));
    final certController =
        TextEditingController(text: existing?['certificate_url']);
    final dueController = TextEditingController(
        text: existing?['next_due_date'] ??
            DateFormat('yyyy-MM-dd')
                .format(DateTime.now().add(const Duration(days: 365))));
    String status = existing?['status'] ?? 'In Progress';

    // New fields
    final startTimeController =
        TextEditingController(text: existing?['start_time'] ?? '09:00 AM');
    final endTimeController =
        TextEditingController(text: existing?['end_time'] ?? '05:00 PM');

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
              title: Text(
                  isEdit ? 'Edit Training Record' : 'Add Training Record',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: math.min(500.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    clipBehavior: Clip.hardEdge,
                    shrinkWrap: true,
                    children: [
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedDriverId,
                        decoration: const InputDecoration(
                            labelText: 'Driver *',
                            border: OutlineInputBorder()),
                        items: uniqueDrivers.values
                            .map((d) => DropdownMenuItem<String>(
                                value: d['id'].toString(),
                                child: Text(
                                    '${d['name'] ?? 'Driver'} (${d['driver_code'] ?? 'DRV'})')))
                            .toList(),
                        validator: (val) => val == null ? 'Required' : null,
                        onChanged: isEdit
                            ? null
                            : (val) =>
                                setDialogState(() => selectedDriverId = val),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: programController,
                        decoration: const InputDecoration(
                            labelText: 'Program Title *',
                            border: OutlineInputBorder()),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: type,
                              decoration: const InputDecoration(
                                  labelText: 'Type',
                                  border: OutlineInputBorder()),
                              items: SystemLookupService.instance.cachedLabels('TRAINING_CATEGORY', platformMode: false, fallback: const ['Safety', 'Medical', 'Technical', 'Operational', 'Awareness'])
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => type = val!),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: status,
                              decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder()),
                              items: SystemLookupService.instance.cachedLabels('TRAINING_STATUS', platformMode: false, fallback: const ['Completed', 'In Progress', 'Upcoming', 'Overdue'])
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => status = val!),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: providerController,
                        decoration: const InputDecoration(
                            labelText: 'Training Provider *',
                            border: OutlineInputBorder()),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: startController,
                              decoration: InputDecoration(
                                labelText: 'Start Date *',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                    icon: const Icon(Icons.calendar_today,
                                        size: 16),
                                    onPressed: () =>
                                        _selectDate(context, startController)),
                              ),
                              validator: (val) => val == null || val.isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: endController,
                              decoration: InputDecoration(
                                labelText: 'End Date',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                    icon: const Icon(Icons.calendar_today,
                                        size: 16),
                                    onPressed: () =>
                                        _selectDate(context, endController)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: startTimeController,
                              decoration: const InputDecoration(
                                  labelText: 'Start Time *',
                                  border: OutlineInputBorder()),
                              validator: (val) => val == null || val.isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: endTimeController,
                              decoration: const InputDecoration(
                                  labelText: 'End Time *',
                                  border: OutlineInputBorder()),
                              validator: (val) => val == null || val.isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: dueController,
                        decoration: InputDecoration(
                          labelText: 'Recertification Due Date',
                          border: const OutlineInputBorder(),
                          suffixIcon: IconButton(
                              icon: const Icon(Icons.calendar_today, size: 16),
                              onPressed: () =>
                                  _selectDate(context, dueController)),
                        ),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: certController,
                        decoration: const InputDecoration(
                            labelText: 'Certificate URL',
                            border: OutlineInputBorder()),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final data = {
                        "institute_id": widget.instituteId ?? '',
                        "driver_id": selectedDriverId,
                        "training_program": programController.text,
                        "training_type": type,
                        "provider": providerController.text,
                        "start_date": startController.text,
                        "end_date": endController.text.isNotEmpty
                            ? endController.text
                            : null,
                        "next_due_date": dueController.text.isNotEmpty
                            ? dueController.text
                            : null,
                        "certificate_url": certController.text.isNotEmpty
                            ? certController.text
                            : null,
                        "status": status,
                        "start_time": startTimeController.text,
                        "end_time": endTimeController.text,
                      };

                      try {
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/drivers/training/${existing['id']}',
                              data);
                        } else {
                          await ApiService()
                              .post('/transport/drivers/training', data);
                        }
                        Navigator.pop(ctx);
                        _loadData();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Training record updated'
                                  : 'Training record logged successfully'),
                              backgroundColor: _green),
                        );
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text('Failed to save training: $e'),
                              backgroundColor: _red),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: Text(isEdit ? 'Save' : 'Log Record'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteTraining(dynamic train) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Remove Training Record',
              style: TextStyle(fontWeight: FontWeight.bold)),
          content: const Text(
              'Are you sure you want to remove/delete this training record? This action cannot be undone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService()
                      .delete('/transport/drivers/training/${train['id']}');
                  Navigator.pop(ctx);
                  setState(() {
                    _selectedTraining = null;
                  });
                  _loadData();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Training record removed'),
                        backgroundColor: _green),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text('Failed to delete training record: $e'),
                        backgroundColor: _red),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  // ─────── Tab 5: Violations view ───────
  Widget _buildViolationsTab(double availableWidth) {
    final filtered = _filteredViolations;
    final totalCount = filtered.length;
    final startIndex = (_violCurrentPage - 1) * _violPageSize;
    final paginated = filtered.skip(startIndex).take(_violPageSize).toList();

    // Stats
    final totalViol = _driverViolations.length;
    final pendingViol =
        _driverViolations.where((v) => v['status'] == 'Pending').length;
    final resolvedViol =
        _driverViolations.where((v) => v['status'] == 'Resolved').length;

    double totalFineAmount = 0.0;
    double paidFineAmount = 0.0;
    for (final v in _driverViolations) {
      final amt = _toDouble(v['fine_amount'], 0.0);
      totalFineAmount += amt;
      if (v['status'] == 'Resolved') {
        paidFineAmount += amt;
      }
    }

    final double pendingPct =
        totalViol > 0 ? (pendingViol / totalViol * 100) : 0.0;
    final double resolvedPct =
        totalViol > 0 ? (resolvedViol / totalViol * 100) : 0.0;
    final double paidPct =
        totalFineAmount > 0 ? (paidFineAmount / totalFineAmount * 100) : 0.0;

    final bool isDesktop = availableWidth > 1100;

    final double hPad = availableWidth < 700 ? 12 : 24;
    return SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildKpiSection([
            _buildKpiCard('Total Violations', '$totalViol', 'All time',
                const Color(0xFF8B5CF6), Icons.warning_amber_rounded),
            _buildKpiCard(
                'Pending Violations',
                '$pendingViol',
                '${pendingPct.toStringAsFixed(2)}%',
                const Color(0xFFEF4444),
                Icons.hourglass_empty_rounded,
                _red),
            _buildKpiCard(
                'Resolved Violations',
                '$resolvedViol',
                '${resolvedPct.toStringAsFixed(2)}%',
                const Color(0xFF10B981),
                Icons.check_circle_outline,
                _green),
            _buildKpiCard(
                'Total Fines',
                '\u{20B9} ${totalFineAmount.toStringAsFixed(0)}',
                'Charged',
                const Color(0xFFF59E0B),
                Icons.monetization_on_outlined,
                _orange),
            _buildKpiCard(
                'Fines Paid',
                '\u{20B9} ${paidFineAmount.toStringAsFixed(0)}',
                '${paidPct.toStringAsFixed(2)}% paid',
                const Color(0xFF3B82F6),
                Icons.payment_outlined,
                _blue),
          ]),
          const SizedBox(height: 20),
          if (isDesktop) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  flex: _selectedViolation != null ? 65 : 100,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardBg,
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: _border),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        _buildViolFiltersSection(availableWidth),
                        _buildViolTableSection(
                            paginated, totalCount, startIndex, availableWidth),
                      ],
                    ),
                  ),
                ),
                if (_selectedViolation != null) ...[
                  const SizedBox(width: 16),
                  Expanded(
                    flex: 35,
                    child: _buildViolDetailsPanelSection(_selectedViolation),
                  ),
                ],
              ],
            ),
          ] else ...[
            Container(
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: _border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildViolFiltersSection(availableWidth),
                  _buildViolTableSection(
                      paginated, totalCount, startIndex, availableWidth),
                ],
              ),
            ),
            if (_selectedViolation != null) ...[
              const SizedBox(height: 16),
              _buildViolDetailsPanelSection(_selectedViolation),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildViolFiltersSection(double availableWidth) {
    final searchField = _uSearch(
        controller: _violSearchController, hint: 'Search driver, violation...');
    final statusFilter = _uDropdown(
      value: _violStatusFilter,
      items: SystemLookupService.instance.cachedLabels('PENALTY_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Pending', 'Resolved', 'Cancelled', 'Waived'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Status' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _violStatusFilter = val!;
        _violCurrentPage = 1;
      }),
    );
    final severityFilter = _uDropdown(
      value: _violSeverityFilter,
      items: SystemLookupService.instance.cachedLabels('SEVERITY_LEVEL', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['High', 'Medium', 'Low'])
          .map((s) => DropdownMenuItem(
              value: s,
              child: Text(s == 'All' ? 'All Severity' : s,
                  overflow: TextOverflow.ellipsis)))
          .toList(),
      onChanged: (val) => setState(() {
        _violSeverityFilter = val!;
        _violCurrentPage = 1;
      }),
    );
    final resetButton = _uResetBtn(() {
      setState(() {
        _violSearchController.clear();
        _violSearchQuery = '';
        _violStatusFilter = 'All';
        _violSeverityFilter = 'All';
        _violCurrentPage = 1;
      });
    });
    final refreshButton = _uRefreshBtn(_loadData, 'Refresh Violations');
    final addBtn = _uBtn(
        label: 'Log Violation',
        icon: Icons.add_rounded,
        onPressed: () => _showViolationFormDialog(null));

    return Padding(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final w = constraints.maxWidth;
          if (w >= 1060) {
            return Row(
              children: [
                Expanded(child: searchField),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: statusFilter),
                const SizedBox(width: 8),
                SizedBox(width: 130, child: severityFilter),
                const SizedBox(width: 8),
                resetButton,
                const SizedBox(width: 6),
                refreshButton,
                const SizedBox(width: 8),
                addBtn,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              searchField,
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(width: 130, child: statusFilter),
                  SizedBox(width: 130, child: severityFilter),
                  resetButton,
                  refreshButton,
                  addBtn
                ],
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildViolTableSection(List<dynamic> paginated, int totalCount,
      int startIndex, double availableWidth) {
    if (paginated.isEmpty) {
      return SizedBox(
        height: 200,
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.warning_amber_rounded,
                  color: _textSecondary, size: 36),
              const SizedBox(height: 12),
              Text('No violations found',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 14)),
            ],
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: ConstrainedBox(
            constraints:
                BoxConstraints(minWidth: math.max(availableWidth, 1000)),
            child: ResizableDataTable(
              showCheckboxColumn: false,
              sortColumnIndex: _violSortColIdx,
              sortAscending: _violSortDir == 'ASC',
              headingRowColor: WidgetStateProperty.all(
                  _isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC)),
              headingRowHeight: 44,
              horizontalMargin: 16,
              columnSpacing: 20,
              dataRowMinHeight: 52,
              dataRowMaxHeight: 56,
              columns: [
                _dataCol('Driver',
                    onSort: (i, a) => _onSortDrivers(4, i, 'driver_name', a)),
                _dataCol('Violation',
                    onSort: (i, a) =>
                        _onSortDrivers(4, i, 'violation_type', a)),
                _dataCol('Date',
                    onSort: (i, a) => _onSortDrivers(4, i, 'date_time', a)),
                _dataCol('Location',
                    onSort: (i, a) => _onSortDrivers(4, i, 'location', a)),
                _dataCol('Vehicle',
                    onSort: (i, a) => _onSortDrivers(4, i, 'vehicle_no', a)),
                _dataCol('Severity',
                    onSort: (i, a) => _onSortDrivers(4, i, 'severity', a)),
                _dataCol('Status',
                    onSort: (i, a) => _onSortDrivers(4, i, 'status', a)),
                _dataCol('Fine',
                    onSort: (i, a) => _onSortDrivers(4, i, 'fine_amount', a)),
                _dataCol('Actions'),
              ],
              rows: paginated.map((viol) {
                final isSelected = _selectedViolation != null &&
                    _selectedViolation['id'] == viol['id'];
                final drv = viol['drivers'] ?? {};
                final veh = viol['vehicles'] ??
                    viol['bus_routes'] ??
                    viol['transport_routes'] ??
                    drv['transport_routes'] ??
                    drv['bus_routes'] ??
                    drv['vehicle'] ??
                    {};
                final vehicleText = veh['vehicle_no'] ??
                    veh['registration_no'] ??
                    veh['bus_number'] ??
                    '—';
                final vehicleType = veh['vehicle_type'] ?? 'Bus';
                final status = viol['status'] ?? 'Pending';
                final severity = viol['severity'] ?? 'Medium';
                final double fine = _toDouble(viol['fine_amount'], 0.0);

                Color statusColor;
                Color statusBg;
                switch (status.toLowerCase()) {
                  case 'resolved':
                    statusColor = _green;
                    statusBg = _green.withValues(alpha: 0.12);
                    break;
                  case 'pending':
                    statusColor = _red;
                    statusBg = _red.withValues(alpha: 0.12);
                    break;
                  case 'cancelled':
                    statusColor = _gray;
                    statusBg = _gray.withValues(alpha: 0.12);
                    break;
                  case 'waived':
                    statusColor = _blue;
                    statusBg = _blue.withValues(alpha: 0.12);
                    break;
                  default:
                    statusColor = _orange;
                    statusBg = _orange.withValues(alpha: 0.12);
                }

                Color sevColor;
                Color sevBg;
                switch (severity.toLowerCase()) {
                  case 'high':
                    sevColor = _red;
                    sevBg = _red.withValues(alpha: 0.12);
                    break;
                  case 'medium':
                    sevColor = _orange;
                    sevBg = _orange.withValues(alpha: 0.12);
                    break;
                  default:
                    sevColor = _blue;
                    sevBg = _blue.withValues(alpha: 0.12);
                }

                final String formattedDt = viol['date_time'] != null
                    ? DateFormatter.formatDateTime(viol['date_time'],
                        fallback: viol['date_time'].toString())
                    : '—';

                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (val) {
                    setState(() {
                      _selectedViolation = viol;
                    });
                  },
                  cells: [
                    // Driver
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundColor: _accent.withValues(alpha: 0.1),
                            backgroundImage: _resolvedPhotoUrl(drv) != null
                                ? NetworkImage(_resolvedPhotoUrl(drv)!)
                                : null,
                            child: _resolvedPhotoUrl(drv) == null
                                ? Text(
                                    drv['name']?.toString().isNotEmpty == true
                                        ? drv['name']
                                            .toString()
                                            .substring(0, 1)
                                            .toUpperCase()
                                        : 'D',
                                    style: GoogleFonts.inter(
                                        color: _accent,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold))
                                : null,
                          ),
                          const SizedBox(width: 8),
                          Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              Text(drv['name'] ?? '—',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w600,
                                      fontSize: 12),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                              Text(drv['driver_code'] ?? '—',
                                  style: GoogleFonts.inter(
                                      color: _textSecondary, fontSize: 10),
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis),
                            ],
                          ),
                        ],
                      ),
                    ),
                    // Violation Type (Type + Description details below it)
                    DataCell(
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(viol['violation_type'] ?? '—',
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600, fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          Text(viol['description'] ?? '—',
                              style: GoogleFonts.inter(
                                  color: _textSecondary, fontSize: 10),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    DataCell(Text(formattedDt,
                        style: GoogleFonts.inter(fontSize: 12))),
                    DataCell(Text(viol['location'] ?? '—',
                        style: GoogleFonts.inter(fontSize: 12))),
                    // Vehicle (number + type below it)
                    DataCell(
                      Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(vehicleText,
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600, fontSize: 12),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                          Text(vehicleType,
                              style: GoogleFonts.inter(
                                  color: _textSecondary, fontSize: 10),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis),
                        ],
                      ),
                    ),
                    // Severity badge
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                            color: sevBg,
                            borderRadius: BorderRadius.circular(8)),
                        child: Text(severity,
                            style: GoogleFonts.inter(
                                color: sevColor,
                                fontSize: 10,
                                fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    // Status chip
                    DataCell(
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                            color: statusBg,
                            borderRadius: BorderRadius.circular(8)),
                        child: Text(status,
                            style: GoogleFonts.inter(
                                color: statusColor,
                                fontSize: 10,
                                fontWeight: FontWeight.bold),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis),
                      ),
                    ),
                    // Fine Amount
                    DataCell(Text('\u{20B9} ${fine.toStringAsFixed(0)}',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 12))),
                    // Actions
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 16),
                            tooltip: 'Edit',
                            constraints: const BoxConstraints(
                                minWidth: 32, minHeight: 32),
                            padding: EdgeInsets.zero,
                            onPressed: () => _showViolationFormDialog(viol),
                          ),
                          IconButton(
                            icon: const Icon(Icons.delete_outline,
                                size: 16, color: _red),
                            tooltip: 'Delete',
                            constraints: const BoxConstraints(
                                minWidth: 32, minHeight: 32),
                            padding: EdgeInsets.zero,
                            onPressed: () => _deleteViolation(viol),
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
        _buildPaginationRow(
          totalCount,
          startIndex,
          paginated.length,
          _violPageSize,
          _violCurrentPage,
          (newPage) => setState(() => _violCurrentPage = newPage),
          (newSize) => setState(() {
            _violPageSize = newSize;
            _violCurrentPage = 1;
          }),
        ),
      ],
    );
  }

  Widget _buildViolDetailsPanelSection(dynamic viol) {
    if (viol == null) return Container();
    final drv = viol['drivers'] ?? {};
    final veh = viol['vehicles'] ??
        viol['bus_routes'] ??
        viol['transport_routes'] ??
        drv['transport_routes'] ??
        drv['bus_routes'] ??
        drv['vehicle'] ??
        {};
    final String status = viol['status'] ?? 'Pending';
    final String severity = viol['severity'] ?? 'Medium';
    final double fine = _toDouble(viol['fine_amount'], 0.0);

    Color statusColor;
    Color statusBg;
    switch (status.toLowerCase()) {
      case 'resolved':
        statusColor = _green;
        statusBg = _green.withValues(alpha: 0.12);
        break;
      case 'pending':
        statusColor = _red;
        statusBg = _red.withValues(alpha: 0.12);
        break;
      case 'cancelled':
        statusColor = _gray;
        statusBg = _gray.withValues(alpha: 0.12);
        break;
      case 'waived':
        statusColor = _blue;
        statusBg = _blue.withValues(alpha: 0.12);
        break;
      default:
        statusColor = _orange;
        statusBg = _orange.withValues(alpha: 0.12);
    }

    Color sevColor;
    switch (severity.toLowerCase()) {
      case 'high':
        sevColor = _red;
        break;
      case 'medium':
        sevColor = _orange;
        break;
      default:
        sevColor = _blue;
    }

    final String formattedDt = viol['date_time'] != null
        ? DateFormatter.formatDateTime(viol['date_time'],
            fallback: viol['date_time'].toString())
        : '—';

    // Dynamic stats computations for top violation types
    final String driverId = viol['driver_id'] ?? '';
    final driverViolations =
        _driverViolations.where((v) => v['driver_id'] == driverId).toList();
    final totalViols = driverViolations.length;

    final speedCount = driverViolations
        .where((v) =>
            v['violation_type'].toString().toLowerCase().contains('speed'))
        .length;
    final signalCount = driverViolations
        .where((v) =>
            v['violation_type'].toString().toLowerCase().contains('signal'))
        .length;
    final beltCount = driverViolations
        .where((v) =>
            v['violation_type'].toString().toLowerCase().contains('seat') ||
            v['violation_type'].toString().toLowerCase().contains('belt'))
        .length;
    final mobileCount = driverViolations
        .where((v) =>
            v['violation_type'].toString().toLowerCase().contains('mobile'))
        .length;
    final otherCount =
        totalViols - (speedCount + signalCount + beltCount + mobileCount);

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Driver Summary',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold,
                      fontSize: 14,
                      color: _textPrimary)),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    color: statusBg, borderRadius: BorderRadius.circular(8)),
                child: Text(status,
                    style: GoogleFonts.inter(
                        color: statusColor,
                        fontSize: 11,
                        fontWeight: FontWeight.bold)),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              CircleAvatar(
                radius: 20,
                backgroundColor: _accent.withValues(alpha: 0.1),
                backgroundImage: _resolvedPhotoUrl(drv) != null
                    ? NetworkImage(_resolvedPhotoUrl(drv)!)
                    : null,
                child: _resolvedPhotoUrl(drv) == null
                    ? Text(
                        drv['name']?.toString().isNotEmpty == true
                            ? drv['name']
                                .toString()
                                .substring(0, 1)
                                .toUpperCase()
                            : 'D',
                        style: GoogleFonts.inter(
                            color: _accent, fontWeight: FontWeight.bold))
                    : null,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(drv['name'] ?? 'Driver',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 13)),
                    Text(drv['driver_code'] ?? '—',
                        style: GoogleFonts.inter(
                            color: _textSecondary, fontSize: 11)),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _buildDetailRow('Phone', drv['phone'] ?? '—'),
          _buildDetailRow('Email', drv['email'] ?? '—'),
          _buildDetailRow('Joined Date', _formatDate(drv['joined_date'])),
          const Divider(height: 24),
          _buildViolationStatusDonutChart(driverViolations),
          const Divider(height: 24),
          Text('Top Violation Types',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildViolationOccurrenceRow(
              'Overspeeding', speedCount, totalViols, _red),
          _buildViolationOccurrenceRow(
              'Signal Jump', signalCount, totalViols, _orange),
          _buildViolationOccurrenceRow(
              'Seat Belt Not Worn', beltCount, totalViols, _blue),
          _buildViolationOccurrenceRow(
              'Mobile Usage', mobileCount, totalViols, _green),
          if (otherCount > 0)
            _buildViolationOccurrenceRow(
                'Other Deviations', otherCount, totalViols, _gray),
          const Divider(height: 24),
          Text('Infraction Details',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildDetailRow('Violation Type', viol['violation_type'] ?? '—'),
          _buildDetailRow('Severity Level', severity, valueColor: sevColor),
          _buildDetailRow('Timestamp', formattedDt),
          _buildDetailRow('Location', viol['location'] ?? '—'),
          _buildDetailRow('Vehicle Involved',
              '${veh['registration_no'] ?? veh['bus_number'] ?? '—'} (${veh['vehicle_type'] ?? '—'})'),
          _buildDetailRow('Fine Amount', '\u{20B9} ${fine.toStringAsFixed(2)}'),
          _buildDetailRow('Description', viol['description'] ?? '—'),
          const Divider(height: 24),
          Text('Quick Actions',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _showViolationFormDialog(viol),
                  icon: const Icon(Icons.edit_outlined, size: 14),
                  label: const Text('Edit Infraction',
                      style: TextStyle(fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    side: BorderSide(color: _border),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: () => _deleteViolation(viol),
                  icon: const Icon(Icons.delete_outline, size: 14, color: _red),
                  label: const Text('Delete Record',
                      style: TextStyle(color: _red, fontSize: 11)),
                  style: OutlinedButton.styleFrom(
                    side: const BorderSide(color: _red),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                  ),
                ),
              ),
            ],
          ),
          if (status.toLowerCase() == 'pending') ...[
            const SizedBox(height: 8),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () async {
                  try {
                    await ApiService().put(
                        '/transport/drivers/violations/${viol['id']}',
                        {"status": "Resolved"});
                    _loadData();
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content: Text('Violation marked as Resolved / Paid'),
                          backgroundColor: _green),
                    );
                  } catch (e) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          content: Text('Failed to resolve violation: $e'),
                          backgroundColor: _red),
                    );
                  }
                },
                icon: const Icon(Icons.check, size: 16),
                label: const Text('Mark as Resolved (Fine Paid)'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _green,
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildViolationOccurrenceRow(
      String title, int count, int total, Color color) {
    final double pct = total > 0 ? (count / total) : 0.0;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(title,
                  style: GoogleFonts.inter(fontSize: 11, color: _textPrimary)),
              Text('$count occurrences',
                  style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary)),
            ],
          ),
          const SizedBox(height: 4),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: pct,
              backgroundColor:
                  _isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9),
              valueColor: AlwaysStoppedAnimation<Color>(color),
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildViolationStatusDonutChart(List<dynamic> driverViolations) {
    final total = driverViolations.length;
    if (total == 0) return const SizedBox();

    final pending = driverViolations
        .where((v) => v['status']?.toString().toLowerCase() == 'pending')
        .length;
    final resolved = driverViolations
        .where((v) => v['status']?.toString().toLowerCase() == 'resolved')
        .length;
    final other = total - (pending + resolved);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('Violation Status',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.bold,
                fontSize: 12,
                color: _textPrimary)),
        const SizedBox(height: 12),
        Row(
          children: [
            SizedBox(
              width: 90,
              height: 90,
              child: PieChart(
                PieChartData(
                  sectionsSpace: 2,
                  centerSpaceRadius: 26,
                  sections: [
                    if (pending > 0)
                      PieChartSectionData(
                          color: _red,
                          value: pending.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (resolved > 0)
                      PieChartSectionData(
                          color: _green,
                          value: resolved.toDouble(),
                          radius: 8,
                          showTitle: false),
                    if (other > 0)
                      PieChartSectionData(
                          color: _gray,
                          value: other.toDouble(),
                          radius: 8,
                          showTitle: false),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 16),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildChartLegendItem('Pending', '$pending', _red),
                  const SizedBox(height: 4),
                  _buildChartLegendItem('Resolved / Paid', '$resolved', _green),
                  if (other > 0) ...[
                    const SizedBox(height: 4),
                    _buildChartLegendItem('Other', '$other', _gray),
                  ],
                ],
              ),
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _showViolationFormDialog(dynamic existing) async {
    await _ensureLookupsLoaded();
    if (!mounted) return;

    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final Map<String, dynamic> uniqueDrivers = {};
    for (final d in _drivers) {
      final id = d['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueDrivers[id] = d;
    }

    final Map<String, dynamic> uniqueVehicles = {};
    for (final v in _vehicles) {
      final id = v['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueVehicles[id] = v;
    }

    String? selectedDriverId = existing?['driver_id']?.toString();
    if (selectedDriverId != null &&
        !uniqueDrivers.containsKey(selectedDriverId)) {
      selectedDriverId = null;
    }

    String? selectedVehicleId = existing?['vehicle_id']?.toString() ??
        existing?['drivers']?['assigned_vehicle_id']?.toString() ??
        existing?['drivers']?['vehicle_id']?.toString();
    if (selectedVehicleId != null &&
        !uniqueVehicles.containsKey(selectedVehicleId)) {
      selectedVehicleId = null;
    }

    String type = existing?['violation_type'] ?? 'Overspeeding';
    String severity = existing?['severity'] ?? 'Medium';
    String status = existing?['status'] ?? 'Pending';
    final dateController = TextEditingController(
        text: existing?['date_time'] ??
            DateFormat('yyyy-MM-dd HH:mm').format(DateTime.now()));
    final locationController =
        TextEditingController(text: existing?['location']);
    final fineController = TextEditingController(
        text: existing?['fine_amount']?.toString() ?? '1000');
    final descController =
        TextEditingController(text: existing?['description']);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
              title: Text(
                  isEdit ? 'Edit Violation Record' : 'Log New Violation',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: math.min(500.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    clipBehavior: Clip.hardEdge,
                    shrinkWrap: true,
                    children: [
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedDriverId,
                        decoration: const InputDecoration(
                            labelText: 'Driver *',
                            border: OutlineInputBorder()),
                        items: uniqueDrivers.values
                            .map((d) => DropdownMenuItem<String>(
                                value: d['id'].toString(),
                                child: Text(
                                    '${d['name'] ?? 'Driver'} (${d['driver_code'] ?? 'DRV'})')))
                            .toList(),
                        validator: (val) => val == null ? 'Required' : null,
                        onChanged: isEdit
                            ? null
                            : (val) =>
                                setDialogState(() => selectedDriverId = val),
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedVehicleId,
                        decoration: const InputDecoration(
                            labelText: 'Vehicle Involved *',
                            border: OutlineInputBorder()),
                        items: uniqueVehicles.values.map((v) {
                          final label =
                              '${v['registration_no'] ?? v['bus_number'] ?? 'Bus'} (${v['route_name'] ?? 'Route'})';
                          return DropdownMenuItem<String>(
                              value: v['id'].toString(), child: Text(label));
                        }).toList(),
                        validator: (val) => val == null ? 'Required' : null,
                        onChanged: (val) =>
                            setDialogState(() => selectedVehicleId = val),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: type,
                              decoration: const InputDecoration(
                                  labelText: 'Violation Type',
                                  border: OutlineInputBorder()),
                              items: [
                                'Overspeeding',
                                'Signal Jump',
                                'Seat Belt Not Worn',
                                'Mobile Usage',
                                'Harsh Braking',
                                'Wrong Route',
                                'Overtime Driving',
                                'Parking Violation'
                              ]
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => type = val!),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: severity,
                              decoration: const InputDecoration(
                                  labelText: 'Severity',
                                  border: OutlineInputBorder()),
                              items: SystemLookupService.instance.cachedLabels('SEVERITY_LEVEL', platformMode: false, fallback: const ['High', 'Medium', 'Low'])
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => severity = val!),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: dateController,
                              decoration: InputDecoration(
                                labelText: 'Date & Time *',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                    icon: const Icon(Icons.calendar_today,
                                        size: 16),
                                    onPressed: () =>
                                        _selectDate(context, dateController)),
                              ),
                              validator: (val) => val == null || val.isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: fineController,
                              decoration: const InputDecoration(
                                  labelText: 'Fine Amount (\u{20B9}) *',
                                  border: OutlineInputBorder()),
                              keyboardType: TextInputType.number,
                              validator: (val) => val == null || val.isEmpty
                                  ? 'Required'
                                  : null,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: status,
                        decoration: const InputDecoration(
                            labelText: 'Status', border: OutlineInputBorder()),
                        items: SystemLookupService.instance.cachedLabels('PENALTY_STATUS', platformMode: false, fallback: const ['Pending', 'Resolved', 'Cancelled', 'Waived'])
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (val) => setDialogState(() => status = val!),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: locationController,
                        decoration: const InputDecoration(
                            labelText: 'Location / Highway *',
                            border: OutlineInputBorder()),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: descController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Description / Details',
                            border: OutlineInputBorder()),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      // Parse date time
                      String dtValue = dateController.text;
                      if (!dtValue.contains('T') && dtValue.length == 10) {
                        dtValue = '${dtValue}T12:00:00Z';
                      } else if (dtValue.length == 16) {
                        dtValue = '${dtValue.replaceFirst(' ', 'T')}:00Z';
                      }

                      final data = {
                        "institute_id": widget.instituteId ?? '',
                        "driver_id": selectedDriverId,
                        "vehicle_id": selectedVehicleId,
                        "violation_type": type,
                        "severity": severity,
                        "date_time": dtValue,
                        "fine_amount":
                            double.tryParse(fineController.text) ?? 1000.0,
                        "status": status,
                        "location": locationController.text,
                        "description": descController.text.isNotEmpty
                            ? descController.text
                            : null,
                      };

                      try {
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/drivers/violations/${existing['id']}',
                              data);
                        } else {
                          await ApiService()
                              .post('/transport/drivers/violations', data);
                        }
                        Navigator.pop(ctx);
                        _loadData();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Violation updated successfully'
                                  : 'Violation logged successfully'),
                              backgroundColor: _green),
                        );
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text('Failed to save violation: $e'),
                              backgroundColor: _red),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: Text(isEdit ? 'Save' : 'Log Violation'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteViolation(dynamic viol) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Remove Violation Record',
              style: TextStyle(fontWeight: FontWeight.bold)),
          content: const Text(
              'Are you sure you want to remove/delete this violation record? This action cannot be undone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService()
                      .delete('/transport/drivers/violations/${viol['id']}');
                  Navigator.pop(ctx);
                  setState(() {
                    _selectedViolation = null;
                  });
                  _loadData();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Violation record deleted'),
                        backgroundColor: _green),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text('Failed to delete violation: $e'),
                        backgroundColor: _red),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDriverLeavesTab(double availableWidth) {
    final q = _leaveSearchQuery.trim().toLowerCase();
    final filtered = _driverLeaves.where((row) {
      final st = '${row['status'] ?? 'pending'}'.toLowerCase();
      if (_leaveStatusFilter != 'All' &&
          st != _leaveStatusFilter.toLowerCase()) {
        return false;
      }
      if (q.isEmpty) return true;
      final name = '${row['driver_name'] ?? ''}'.toLowerCase();
      final code = '${row['driver_code'] ?? ''}'.toLowerCase();
      final reason = '${row['reason'] ?? ''}'.toLowerCase();
      final type = '${row['leave_type'] ?? ''}'.toLowerCase();
      return name.contains(q) ||
          code.contains(q) ||
          reason.contains(q) ||
          type.contains(q);
    }).toList();

    final pendingCount = _driverLeaves
        .where((e) => '${e['status'] ?? ''}'.toLowerCase() == 'pending')
        .length;
    final approvedCount = _driverLeaves
        .where((e) => '${e['status'] ?? ''}'.toLowerCase() == 'approved')
        .length;
    final rejectedCount = _driverLeaves
        .where((e) => '${e['status'] ?? ''}'.toLowerCase() == 'rejected')
        .length;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            spacing: 12,
            runSpacing: 12,
            children: [
              _buildLeaveSummaryChip(
                  'Total Requests', '${_driverLeaves.length}', _blue),
              _buildLeaveSummaryChip('Pending Approval', '$pendingCount', _orange),
              _buildLeaveSummaryChip('Approved', '$approvedCount', _green),
              _buildLeaveSummaryChip('Rejected', '$rejectedCount', _red),
            ],
          ),
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: _cardBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 10,
                  alignment: WrapAlignment.spaceBetween,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: availableWidth > 720 ? 320 : availableWidth - 64,
                      child: TextField(
                        controller: _leaveSearchController,
                        decoration: InputDecoration(
                          prefixIcon: const Icon(Icons.search_rounded, size: 18),
                          hintText: 'Search driver, code, leave type or reason...',
                          isDense: true,
                          filled: true,
                          fillColor: _inputBg,
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _border),
                          ),
                        ),
                      ),
                    ),
                    Wrap(
                      spacing: 8,
                      children: [
                        for (final st in ['All', 'pending', 'approved', 'rejected'])
                          ChoiceChip(
                            label: Text(st == 'All'
                                ? 'All'
                                : '${st[0].toUpperCase()}${st.substring(1)}'),
                            selected: _leaveStatusFilter == st,
                            onSelected: (_) =>
                                setState(() => _leaveStatusFilter = st),
                          ),
                        IconButton(
                          tooltip: 'Refresh Driver Leaves',
                          onPressed: _leaveDeciding
                              ? null
                              : () => _loadTabIfNeeded(5, forceReload: true),
                          icon: const Icon(Icons.refresh_rounded, size: 20),
                        ),
                      ],
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                if (filtered.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 36),
                    child: Center(
                      child: Text(
                        'No driver leave requests match the current filter.',
                        style: GoogleFonts.inter(
                            fontSize: 13, color: _textSecondary),
                      ),
                    ),
                  )
                else
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                          minWidth: math.max(availableWidth - 72, 720)),
                      child: DataTable(
                        headingRowColor: WidgetStateProperty.all(_inputBg),
                        columns: const [
                          DataColumn(label: Text('Driver')),
                          DataColumn(label: Text('Leave Type')),
                          DataColumn(label: Text('Dates')),
                          DataColumn(label: Text('Reason')),
                          DataColumn(label: Text('Status')),
                          DataColumn(label: Text('Actions')),
                        ],
                        rows: filtered.map((row) {
                          final leaveId = '${row['id'] ?? ''}';
                          final st = '${row['status'] ?? 'pending'}'.toLowerCase();
                          final isPending = st == 'pending';
                          final isFocus = (widget.initialLeaveId ?? '').isNotEmpty &&
                              leaveId == widget.initialLeaveId;
                          final badgeColor = st == 'approved'
                              ? _green
                              : (st == 'rejected' ? _red : _orange);
                          return DataRow(
                            color: isFocus
                                ? WidgetStateProperty.all(
                                    _accent.withValues(alpha: 0.08))
                                : null,
                            cells: [
                              DataCell(Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text('${row['driver_name'] ?? 'Driver'}',
                                      style: GoogleFonts.inter(
                                          fontWeight: FontWeight.w600,
                                          fontSize: 13,
                                          color: _textPrimary)),
                                  if ('${row['driver_code'] ?? ''}'.isNotEmpty)
                                    Text('${row['driver_code']}',
                                        style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: _textSecondary)),
                                ],
                              )),
                              DataCell(Text('${row['leave_type'] ?? 'Leave'}',
                                  style: GoogleFonts.inter(
                                      fontSize: 12.5, color: _textPrimary))),
                              DataCell(Text(
                                  '${_formatDate(row['start_date']?.toString())} → ${_formatDate(row['end_date']?.toString())}',
                                  style: GoogleFonts.inter(
                                      fontSize: 12.5, color: _textPrimary))),
                              DataCell(ConstrainedBox(
                                constraints: const BoxConstraints(maxWidth: 260),
                                child: Text('${row['reason'] ?? '—'}',
                                    overflow: TextOverflow.ellipsis,
                                    maxLines: 2,
                                    style: GoogleFonts.inter(
                                        fontSize: 12.5, color: _textSecondary)),
                              )),
                              DataCell(Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 10, vertical: 4),
                                decoration: BoxDecoration(
                                  color: badgeColor.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(12),
                                ),
                                child: Text(
                                  st.toUpperCase(),
                                  style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: badgeColor),
                                ),
                              )),
                              DataCell(isPending
                                  ? Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        TextButton.icon(
                                          onPressed: _leaveDeciding
                                              ? null
                                              : () => _decideDriverLeave(
                                                  leaveId, true),
                                          icon: const Icon(
                                              Icons.check_circle_outline_rounded,
                                              size: 16,
                                              color: _green),
                                          label: Text('Approve',
                                              style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: _green)),
                                        ),
                                        TextButton.icon(
                                          onPressed: _leaveDeciding
                                              ? null
                                              : () => _decideDriverLeave(
                                                  leaveId, false),
                                          icon: const Icon(
                                              Icons.cancel_outlined,
                                              size: 16,
                                              color: _red),
                                          label: Text('Reject',
                                              style: GoogleFonts.inter(
                                                  fontSize: 12,
                                                  fontWeight: FontWeight.w600,
                                                  color: _red)),
                                        ),
                                      ],
                                    )
                                  : Text('Processed',
                                      style: GoogleFonts.inter(
                                          fontSize: 12, color: _textSecondary))),
                            ],
                          );
                        }).toList(),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildLeaveSummaryChip(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          ),
          const SizedBox(width: 8),
          Text('$label: ',
              style: GoogleFonts.inter(fontSize: 12.5, color: _textSecondary)),
          Text(value,
              style: GoogleFonts.inter(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
        ],
      ),
    );
  }

  Future<void> _decideDriverLeave(String leaveId, bool approve) async {
    String remarks = 'Approved via Driver Management';
    if (!approve) {
      final ctrl = TextEditingController();
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Reject Driver Leave'),
          content: TextField(
            controller: ctrl,
            maxLines: 3,
            decoration: const InputDecoration(
              labelText: 'Rejection Reason *',
              hintText: 'Provide mandatory reason...',
              border: OutlineInputBorder(),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              onPressed: () {
                if (ctrl.text.trim().isEmpty) return;
                Navigator.pop(ctx, true);
              },
              child: const Text('Reject Leave'),
            ),
          ],
        ),
      );
      remarks = ctrl.text.trim();
      ctrl.dispose();
      if (ok != true || remarks.isEmpty) return;
    }

    setState(() => _leaveDeciding = true);
    try {
      await ApiService().put('/transport/drivers/leaves/$leaveId/decide', {
        'status': approve ? 'Approved' : 'Rejected',
        'remarks': remarks,
      });
      await _loadTabIfNeeded(5, forceReload: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(approve
                ? 'Driver leave approved successfully'
                : 'Driver leave rejected'),
            backgroundColor: approve ? _green : _red,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to update driver leave: $e'),
              backgroundColor: _red),
        );
      }
    } finally {
      if (mounted) setState(() => _leaveDeciding = false);
    }
  }

  Widget _buildPaginationRow(
    int totalCount,
    int startIndex,
    int paginatedLength,
    int pageSize,
    int currentPage,
    Function(int) onPageChanged,
    Function(int) onPageSizeChanged,
  ) {
    return AppPaginationBar(
      currentPage: currentPage,
      totalItems: totalCount,
      pageSize: pageSize,
      currentItemCount: paginatedLength,
      pageSizes: const [5, 10, 20, 50],
      itemLabel: 'records',
      showContainer: false,
      surfaceColor: _cardBg,
      padding: const EdgeInsets.all(14),
      onPageChanged: onPageChanged,
      onPageSizeChanged: onPageSizeChanged,
    );
  }

  void _showAllDocumentsModal({String? filterDriverId}) {
    showDialog(
      context: context,
      builder: (ctx) {
        final docs = filterDriverId == null
            ? _driverDocuments
            : _driverDocuments
                .where((doc) => doc['driver_id']?.toString() == filterDriverId)
                .toList();

        final driverName = filterDriverId == null
            ? "All Drivers"
            : (_drivers.firstWhere((d) => d['id'].toString() == filterDriverId,
                    orElse: () => {})['name'] ??
                'Selected Driver');

        return Dialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 880),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Container(
            width: math.min(850.0, MediaQuery.sizeOf(ctx).width - 32),
            height: (MediaQuery.sizeOf(ctx).height -
                    MediaQuery.viewInsetsOf(ctx).bottom -
                    24)
                .clamp(260.0, 600.0),
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text('Document Registry - $driverName',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 18,
                              fontWeight: FontWeight.bold,
                              color: _textPrimary)),
                    ),
                    IconButton(
                        icon: const Icon(Icons.close),
                        onPressed: () => Navigator.pop(ctx)),
                  ],
                ),
                const SizedBox(height: 16),
                Expanded(
                  child: docs.isEmpty
                      ? const Center(
                          child: Text('No documents found for this driver.'))
                      : LayoutBuilder(
                          builder: (context, constraints) => SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: SingleChildScrollView(
                              child: ConstrainedBox(
                                constraints: BoxConstraints(
                                    minWidth: math.max(constraints.maxWidth, 820)),
                                child: ResizableDataTable(
                                  headingRowColor: WidgetStateProperty.all(_isDark
                                      ? const Color(0xFF0F172A)
                                      : const Color(0xFFF8FAFC)),
                                  headingRowHeight: 44,
                                  horizontalMargin: 16,
                                  columnSpacing: 20,
                                  sortColumnIndex: _docSortColIdx,
                                  sortAscending: _docSortDir == 'ASC',
                                  columns: [
                                    _dataCol('Driver',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'driver_name', a)),
                                    _dataCol('Document Type',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'document_type', a)),
                                    _dataCol('Document Number',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'document_no', a)),
                                    _dataCol('Issuing Authority',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'issuing_authority', a)),
                                    _dataCol('Issue Date',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'issued_date', a)),
                                    _dataCol('Expiry Date',
                                        onSort: (i, a) => _onSortDrivers(
                                            1, i, 'expiry_date', a)),
                                    _dataCol('Status',
                                        onSort: (i, a) =>
                                            _onSortDrivers(1, i, 'status', a)),
                                  ],
                              rows: docs.map<DataRow>((d) {
                                final drv = _drivers.firstWhere(
                                    (drv) =>
                                        drv['id'].toString() ==
                                        d['driver_id']?.toString(),
                                    orElse: () => {});
                                final status = d['status'] ?? 'Valid';
                                final statusColor =
                                    status == 'Valid' ? _green : _red;
                                return DataRow(
                                  cells: [
                                    DataCell(Text(drv['name'] ?? '—')),
                                    DataCell(Text(d['document_type'] ?? '—')),
                                    DataCell(Text(d['document_no'] ?? '—')),
                                    DataCell(
                                        Text(d['issuing_authority'] ?? '—')),
                                    DataCell(
                                        Text(_formatDate(d['issued_date']))),
                                    DataCell(
                                        Text(_formatDate(d['expiry_date']))),
                                    DataCell(
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 4),
                                        decoration: BoxDecoration(
                                            color: statusColor.withValues(
                                                alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(8)),
                                        child: Text(status,
                                            style: TextStyle(
                                                color: statusColor,
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold)),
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
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  // ──────── Direct File Upload (no popup) ────────
  Future<void> _directUploadDocument(dynamic doc) async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
        withData: true,
      );
      if (result == null || result.files.isEmpty) return; // user cancelled
      final file = result.files.first;
      final bytes = file.bytes;
      if (bytes == null) return;

      // Show uploading snackbar
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Colors.white)),
                const SizedBox(width: 12),
                Text('Uploading ${file.name}...',
                    style: const TextStyle(color: Colors.white)),
              ],
            ),
            backgroundColor: _accent,
            duration: const Duration(seconds: 10),
          ),
        );
      }

      final response = await ApiService().multipartPostBytes(
        '/transport/documents/upload',
        bytes,
        file.name,
        'file',
      );

      // Dismiss the uploading snackbar
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();

      final uploadedUrl = response['data']?['url'] ?? response['url'] ?? '';

      // Patch the existing document record with the new attachment
      final updateData = {
        ...Map<String, dynamic>.from(doc as Map),
        'file_url': uploadedUrl.isNotEmpty ? uploadedUrl : doc['file_url'],
        'file_name': file.name,
        'file_size': bytes.length,
      };
      updateData.remove('id');
      updateData.remove('created_at');
      updateData.remove('updated_at');
      updateData.remove('drivers');

      await ApiService()
          .put('/transport/drivers/documents/${doc['id']}', updateData);

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('✓ Attachment updated: ${file.name}'),
            backgroundColor: _green,
          ),
        );
        _loadData(); // refresh grid and details
      }
    } catch (e) {
      if (mounted) ScaffoldMessenger.of(context).hideCurrentSnackBar();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Upload failed: $e'), backgroundColor: _red),
        );
      }
    }
  }

  // ──────── Document CRUD Dialogs ────────
  Future<void> _showDocumentFormDialog(dynamic existing) async {
    await _ensureLookupsLoaded();
    if (!mounted) return;

    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final Map<String, dynamic> uniqueDrivers = {};
    for (final d in _drivers) {
      final id = d['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueDrivers[id] = d;
    }

    String? selectedDriverId = existing?['driver_id']?.toString();
    if (selectedDriverId != null &&
        !uniqueDrivers.containsKey(selectedDriverId)) {
      selectedDriverId = null;
    }

    String docType = existing?['document_type'] ?? 'Driving License';
    final allowedTypes = [
      'Driving License',
      'Badge',
      'Police Verification',
      'Aadhaar Card',
      'Medical Certificate',
      'PAN Card'
    ];
    if (!allowedTypes.contains(docType)) docType = 'Driving License';

    String status = existing?['status'] ?? 'Valid';
    final allowedStatuses = ['Valid', 'Expiring Soon', 'Expired', 'Permanent'];
    if (!allowedStatuses.contains(status)) status = 'Valid';

    final docNoController =
        TextEditingController(text: existing?['document_no']);
    final authorityController =
        TextEditingController(text: existing?['issuing_authority'] ?? 'RTO');
    final issueDateController = TextEditingController(
        text: existing?['issued_date'] ??
            DateFormat('yyyy-MM-dd').format(DateTime.now()));
    final expiryDateController = TextEditingController(
        text: existing?['expiry_date'] ??
            DateFormat('yyyy-MM-dd')
                .format(DateTime.now().add(const Duration(days: 365))));
    final fileUrlController =
        TextEditingController(text: existing?['file_url'] ?? '');

    String fileName = existing?['file_name'] ?? '';
    int? fileSize = existing?['file_size'];
    bool isUploading = false;
    String? uploadError;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 560),
              title: Text(
                  isEdit ? 'Edit Document' : 'Upload / Add Driver Document',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: math.min(520.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    clipBehavior: Clip.hardEdge,
                    shrinkWrap: true,
                    children: [
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedDriverId,
                        decoration: const InputDecoration(
                            labelText: 'Select Driver *',
                            border: OutlineInputBorder()),
                        items: uniqueDrivers.values
                            .map((d) => DropdownMenuItem<String>(
                                value: d['id'].toString(),
                                child: Text(
                                    '${d['name'] ?? 'Driver'} (${d['driver_code'] ?? 'DRV'})')))
                            .toList(),
                        validator: (val) => val == null ? 'Required' : null,
                        onChanged: (val) =>
                            setDialogState(() => selectedDriverId = val),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: Builder(
                              builder: (_) {
                                final docTypes = SystemLookupService.instance.cachedLabels(
                                  'DRIVER_DOCUMENT_TYPE',
                                  platformMode: false,
                                  fallback: const [
                                    'Driving License',
                                    'Badge',
                                    'Police Verification',
                                    'Aadhaar Card',
                                    'PAN Card',
                                    'Medical Certificate',
                                    'Other',
                                  ],
                                );
                                final curDoc = docTypes.contains(docType) ? docType : docTypes.first;
                                return AppSearchableDropdownFormField<
                                    String>.fromMenuItems(
                                  initialValue: curDoc,
                                  decoration: const InputDecoration(
                                      labelText: 'Document Type *',
                                      border: OutlineInputBorder()),
                                  items: docTypes
                                      .map((s) => DropdownMenuItem(
                                          value: s, child: Text(s)))
                                      .toList(),
                                  onChanged: (val) =>
                                      setDialogState(() => docType = val ?? curDoc),
                                );
                              },
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: status,
                              decoration: const InputDecoration(
                                  labelText: 'Status *',
                                  border: OutlineInputBorder()),
                              items: SystemLookupService.instance.cachedLabels('DOCUMENT_EXPIRY_STATUS', platformMode: false, fallback: const ['Valid', 'Expiring Soon', 'Expired', 'Permanent'])
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => status = val!),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: docNoController,
                        decoration: const InputDecoration(
                            labelText: 'Document Number *',
                            border: OutlineInputBorder()),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: issueDateController,
                              decoration: InputDecoration(
                                labelText: 'Issue Date (YYYY-MM-DD)',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                    icon: const Icon(Icons.calendar_today,
                                        size: 16),
                                    onPressed: () => _selectDate(
                                        context, issueDateController)),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: expiryDateController,
                              decoration: InputDecoration(
                                labelText: 'Expiry Date (YYYY-MM-DD)',
                                border: const OutlineInputBorder(),
                                suffixIcon: IconButton(
                                    icon: const Icon(Icons.calendar_today,
                                        size: 16),
                                    onPressed: () => _selectDate(
                                        context, expiryDateController)),
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: authorityController,
                        decoration: const InputDecoration(
                            labelText: 'Issuing Authority',
                            border: OutlineInputBorder()),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: fileUrlController,
                        decoration: const InputDecoration(
                            labelText: 'File URL / Attachment Path',
                            border: OutlineInputBorder()),
                      ),
                      const SizedBox(height: 12),
                      Text('Document File Attachment',
                          style: GoogleFonts.inter(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: _textSecondary)),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          ElevatedButton.icon(
                            onPressed: isUploading
                                ? null
                                : () async {
                                    try {
                                      final result =
                                          await FilePicker.platform.pickFiles(
                                        type: FileType.custom,
                                        allowedExtensions: [
                                          'pdf',
                                          'png',
                                          'jpg',
                                          'jpeg',
                                          'webp'
                                        ],
                                        withData: true,
                                      );
                                      final file = (result != null &&
                                              result.files.isNotEmpty)
                                          ? result.files.first
                                          : null;
                                      if (file != null && file.bytes != null) {
                                        setDialogState(() {
                                          isUploading = true;
                                          uploadError = null;
                                        });
                                        final bytes = file.bytes!;
                                        final response = await ApiService()
                                            .multipartPostBytes(
                                          '/transport/documents/upload',
                                          bytes,
                                          file.name,
                                          'file',
                                        );
                                        if (response['success'] == true) {
                                          setDialogState(() {
                                            final url =
                                                response['data']?['url'] ?? '';
                                            fileUrlController.text = url;
                                            fileName = file.name;
                                            fileSize = bytes.length;
                                            isUploading = false;
                                          });
                                        } else {
                                          setDialogState(() {
                                            uploadError = 'Upload failed';
                                            isUploading = false;
                                          });
                                        }
                                      }
                                    } catch (e) {
                                      setDialogState(() {
                                        uploadError = e.toString();
                                        isUploading = false;
                                      });
                                    }
                                  },
                            icon: isUploading
                                ? const SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2, color: _accent))
                                : const Icon(Icons.attach_file, size: 16),
                            label: Text(
                                isUploading ? 'Uploading...' : 'Attach File'),
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _accent.withValues(alpha: 0.1),
                              foregroundColor: _accent,
                              elevation: 0,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Text(
                              fileName.isNotEmpty ? fileName : 'No file chosen',
                              style: GoogleFonts.inter(
                                  fontSize: 12, color: _textSecondary),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      ),
                      if (uploadError != null) ...[
                        const SizedBox(height: 4),
                        Text(uploadError!,
                            style:
                                GoogleFonts.inter(color: _red, fontSize: 11)),
                      ],
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final data = {
                        "institute_id": widget.instituteId ?? '',
                        "driver_id": selectedDriverId,
                        "document_type": docType,
                        "document_no": docNoController.text,
                        "issued_date": issueDateController.text.isNotEmpty
                            ? issueDateController.text
                            : null,
                        "expiry_date": status == 'Permanent'
                            ? null
                            : (expiryDateController.text.isNotEmpty
                                ? expiryDateController.text
                                : null),
                        "issuing_authority": authorityController.text.isNotEmpty
                            ? authorityController.text
                            : 'RTO',
                        "status": status,
                        "file_url": fileUrlController.text.isNotEmpty
                            ? fileUrlController.text
                            : null,
                        "file_name": fileName.isNotEmpty
                            ? fileName
                            : '${docType.replaceAll(' ', '_')}.pdf',
                        "file_size": fileSize,
                      };
                      try {
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/drivers/documents/${existing['id']}',
                              data);
                        } else {
                          await ApiService()
                              .post('/transport/drivers/documents', data);
                        }
                        Navigator.pop(ctx);
                        _loadData();
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Document updated successfully'
                                  : 'Document uploaded successfully'),
                              backgroundColor: _green),
                        );
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content: Text('Failed to save document: $e'),
                              backgroundColor: _red),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: Text(isEdit ? 'Save Changes' : 'Upload Document'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteDocument(dynamic doc) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Delete Document',
              style: TextStyle(fontWeight: FontWeight.bold)),
          content: Text(
              'Are you sure you want to delete ${doc['document_type']} (${doc['document_no']})? This action cannot be undone.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService()
                      .delete('/transport/drivers/documents/${doc['id']}');
                  Navigator.pop(ctx);
                  setState(() => _selectedDocument = null);
                  _loadData();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Document deleted successfully'),
                        backgroundColor: _green),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text('Failed to delete document: $e'),
                        backgroundColor: _red),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  // ──────── Performance CRUD & Export Dialogs ────────
  Future<void> _showPerformanceFormDialog(dynamic existing) async {
    await _ensureLookupsLoaded();
    if (!mounted) return;

    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final Map<String, dynamic> uniqueDrivers = {};
    for (final d in _drivers) {
      final id = d['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueDrivers[id] = d;
    }

    final Map<String, dynamic> uniqueVehicles = {};
    for (final v in _vehicles) {
      final id = v['id']?.toString();
      if (id != null && id.isNotEmpty) uniqueVehicles[id] = v;
    }

    String? selectedDriverId = existing?['driver_id']?.toString();
    if (selectedDriverId != null &&
        !uniqueDrivers.containsKey(selectedDriverId)) {
      selectedDriverId = null;
    }

    String? selectedVehicleId = existing?['vehicle_id']?.toString() ??
        existing?['drivers']?['assigned_vehicle_id']?.toString() ??
        existing?['drivers']?['vehicle_id']?.toString();
    if (selectedVehicleId != null &&
        !uniqueVehicles.containsKey(selectedVehicleId)) {
      selectedVehicleId = null;
    }

    final attController = TextEditingController(
        text: existing?['attendance_score']?.toString() ?? '4.8');
    final safController = TextEditingController(
        text: existing?['safety_score']?.toString() ?? '4.5');
    final rtController = TextEditingController(
        text: existing?['route_adherence_score']?.toString() ?? '4.7');
    final vcController = TextEditingController(
        text: existing?['vehicle_care_score']?.toString() ?? '4.6');
    final fbController = TextEditingController(
        text: existing?['feedback_score']?.toString() ?? '4.8');
    final tripsController = TextEditingController(
        text: existing?['trips_completed']?.toString() ?? '120');
    final remarksController = TextEditingController(text: existing?['remarks']);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 560),
              title: Text(
                  isEdit
                      ? 'Edit Performance Score'
                      : 'Add Driver Performance Record',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: math.min(520.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 10, bottom: 6),
                    clipBehavior: Clip.hardEdge,
                    shrinkWrap: true,
                    children: [
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedDriverId,
                        decoration: const InputDecoration(
                            labelText: 'Select Driver *',
                            border: OutlineInputBorder()),
                        items: uniqueDrivers.values
                            .map((d) => DropdownMenuItem<String>(
                                value: d['id'].toString(),
                                child: Text(
                                    '${d['name'] ?? 'Driver'} (${d['driver_code'] ?? 'DRV'})')))
                            .toList(),
                        validator: (val) => val == null ? 'Required' : null,
                        onChanged: (val) =>
                            setDialogState(() => selectedDriverId = val),
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: selectedVehicleId,
                        decoration: const InputDecoration(
                            labelText: 'Vehicle Assigned',
                            border: OutlineInputBorder()),
                        items: uniqueVehicles.values
                            .map((v) => DropdownMenuItem<String>(
                                value: v['id'].toString(),
                                child: Text(
                                    '${v['registration_no'] ?? v['bus_number'] ?? 'Bus'} (${v['vehicle_type'] ?? 'Bus'})')))
                            .toList(),
                        onChanged: (val) =>
                            setDialogState(() => selectedVehicleId = val),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: attController,
                              decoration: const InputDecoration(
                                  labelText: 'Attendance Score (0-5)',
                                  border: OutlineInputBorder()),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: safController,
                              decoration: const InputDecoration(
                                  labelText: 'Safety Score (0-5)',
                                  border: OutlineInputBorder()),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: rtController,
                              decoration: const InputDecoration(
                                  labelText: 'Route Adherence (0-5)',
                                  border: OutlineInputBorder()),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: vcController,
                              decoration: const InputDecoration(
                                  labelText: 'Vehicle Care (0-5)',
                                  border: OutlineInputBorder()),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: fbController,
                              decoration: const InputDecoration(
                                  labelText: 'Parent Feedback (0-5)',
                                  border: OutlineInputBorder()),
                              keyboardType:
                                  const TextInputType.numberWithOptions(
                                      decimal: true),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: tripsController,
                              decoration: const InputDecoration(
                                  labelText: 'Trips Completed',
                                  border: OutlineInputBorder()),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: remarksController,
                        maxLines: 2,
                        decoration: const InputDecoration(
                            labelText: 'Performance Remarks',
                            border: OutlineInputBorder()),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text('Cancel')),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final data = {
                        "institute_id": widget.instituteId ?? '',
                        "driver_id": selectedDriverId,
                        "vehicle_id": selectedVehicleId,
                        "attendance_score":
                            double.tryParse(attController.text) ?? 4.5,
                        "safety_score":
                            double.tryParse(safController.text) ?? 4.5,
                        "route_adherence_score":
                            double.tryParse(rtController.text) ?? 4.5,
                        "vehicle_care_score":
                            double.tryParse(vcController.text) ?? 4.5,
                        "feedback_score":
                            double.tryParse(fbController.text) ?? 4.5,
                        "trips_completed":
                            int.tryParse(tripsController.text) ?? 100,
                        "remarks": remarksController.text.isNotEmpty
                            ? remarksController.text
                            : null,
                      };
                      try {
                        final messenger = ScaffoldMessenger.of(context);
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/drivers/performance/${existing['id']}',
                              data);
                        } else {
                          await ApiService()
                              .post('/transport/drivers/performance', data);
                        }
                        Navigator.pop(ctx);
                        _loadData();
                        messenger.showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Performance score updated successfully'
                                  : 'Performance record added successfully'),
                              backgroundColor: _green),
                        );
                      } catch (e) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                              content:
                                  Text('Failed to save performance score: $e'),
                              backgroundColor: _red),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: Text(isEdit ? 'Save Changes' : 'Add Record'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deletePerformance(dynamic perf) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: const Text('Delete Performance Record',
              style: TextStyle(fontWeight: FontWeight.bold)),
          content: const Text(
              'Are you sure you want to delete this performance record? This action cannot be undone.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService()
                      .delete('/transport/drivers/performance/${perf['id']}');
                  Navigator.pop(ctx);
                  _loadData();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content:
                            Text('Performance record deleted successfully'),
                        backgroundColor: _green),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content:
                            Text('Failed to delete performance record: $e'),
                        backgroundColor: _red),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  String _csvEsc(dynamic val) {
    final s = '${val ?? ''}'.replaceAll('"', '""');
    return '"$s"';
  }

  void _exportPerformanceReport() {
    if (_driverPerformance.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('No driver performance records to export.'),
            backgroundColor: _orange),
      );
      return;
    }
    final buf = StringBuffer();
    buf.writeln(
        'Driver,Driver Code,Attendance,Safety,Route Adherence,Vehicle Care,Feedback,Overall Score,Trips Completed,Remarks');
    for (final p in _driverPerformance) {
      final drv = p['drivers'] ?? {};
      final att = _toDouble(p['attendance_score']);
      final saf = _toDouble(p['safety_score']);
      final rt = _toDouble(p['route_adherence_score']);
      final vc = _toDouble(p['vehicle_care_score']);
      final fb = _toDouble(p['feedback_score']);
      final overall =
          att * 0.20 + saf * 0.30 + rt * 0.20 + vc * 0.15 + fb * 0.15;
      buf.writeln([
        _csvEsc(drv['name'] ?? 'Driver'),
        _csvEsc(drv['driver_code'] ?? ''),
        att.toStringAsFixed(1),
        saf.toStringAsFixed(1),
        rt.toStringAsFixed(1),
        vc.toStringAsFixed(1),
        fb.toStringAsFixed(1),
        overall.toStringAsFixed(2),
        _toInt(p['trips_completed']),
        _csvEsc(p['recent_feedback'] ?? p['remarks'] ?? ''),
      ].join(','));
    }
    final dateTag = DateFormat('yyyyMMdd').format(DateTime.now());
    downloadFile(buf.toString(), 'driver_performance_$dateTag.csv');
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
          content: Text('Driver Performance Report (CSV) downloaded.'),
          backgroundColor: _green),
    );
  }

  // ═══════════════════ Dialogs & Actions ═══════════════════
  void _showDriverDetailsDialog(dynamic dev) {
    showDialog(
      context: context,
      builder: (ctx) {
        return Dialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 440),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          child: Container(
            width: math.min(400.0, MediaQuery.sizeOf(ctx).width - 32),
            padding: const EdgeInsets.all(16),
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  AppBar(
                    title: Text(dev['name'] ?? 'Driver Details',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 16)),
                    automaticallyImplyLeading: false,
                    actions: [
                      IconButton(
                          icon: const Icon(Icons.close),
                          onPressed: () => Navigator.pop(ctx))
                    ],
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                  ),
                  _buildDetailsPanelSection(),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  void showAddDriverDialog() {
    _showDriverFormDialog(null);
  }

  void showEditDriverDialog(dynamic dev) {
    _showDriverFormDialog(dev);
  }

  String _nextAvailableDriverCode() {
    final existingCodes = _drivers
        .map((d) => (d['driver_code'] ?? '').toString().trim().toUpperCase())
        .toSet();
    int seq = _drivers.length + 1001;
    while (existingCodes.contains('DRV-$seq')) {
      seq++;
    }
    return 'DRV-$seq';
  }

  void _showDriverFormDialog(dynamic existing) {
    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final codeController = TextEditingController(
      text: (existing?['driver_code'] ?? _nextAvailableDriverCode())
          .toString()
          .toUpperCase(),
    );
    final nameController =
        TextEditingController(text: existing?['name']?.toString() ?? '');
    final emailController =
        TextEditingController(text: existing?['email']?.toString() ?? '');
    final phoneController = TextEditingController(
      text: (existing?['phone']?.toString() ?? '')
          .replaceAll(RegExp(r'[\s\-()]'), ''),
    );
    final licController = TextEditingController(
      text: (existing?['license_no']?.toString() ?? '').toUpperCase(),
    );
    final authorityController = TextEditingController(
        text: existing?['issuing_authority']?.toString() ?? '');
    final expController = TextEditingController(
        text: existing?['experience_years']?.toString() ?? '');

    // Dates
    final dobController = TextEditingController(
        text: existing?['date_of_birth']?.toString() ?? '');
    final joinedController = TextEditingController(
        text: existing?['joined_date']?.toString() ??
            DateFormat('yyyy-MM-dd').format(DateTime.now()));
    final licIssueController = TextEditingController(
        text: existing?['license_issue_date']?.toString() ?? '');
    final licExpiryController = TextEditingController(
        text: existing?['license_expiry_date']?.toString() ?? '');

    final aadharController =
        TextEditingController(text: existing?['aadhar_no']?.toString() ?? '');
    final addressController =
        TextEditingController(text: existing?['address']?.toString() ?? '');

    const licenseTypes = [
      'LMV',
      'HMV',
      'HPMV',
      'HTV',
      'MCWG',
      'Transport',
    ];
    final rawLicType = existing?['license_type']?.toString() ?? 'LMV';
    String licenseType =
        licenseTypes.contains(rawLicType) ? rawLicType : 'LMV';

    const statusOptions = ['Active', 'On Duty', 'On Leave', 'Inactive'];
    final rawStatus = existing?['status']?.toString() ?? 'Active';
    String status = statusOptions.contains(rawStatus) ? rawStatus : 'Active';

    const bloodGroups = ['', 'A+', 'A-', 'B+', 'B-', 'AB+', 'AB-', 'O+', 'O-'];
    final rawBlood =
        (existing?['blood_group']?.toString() ?? '').trim().toUpperCase();
    String bloodGroup = bloodGroups.contains(rawBlood) ? rawBlood : '';

    final rawVehId = existing?['assigned_vehicle_id']?.toString();
    String? assignedVehicleId = (rawVehId != null &&
            _vehicles.any((v) => v['id']?.toString() == rawVehId))
        ? rawVehId
        : null;

    bool isSubmitting = false;
    String? dialogError;

    String? validateDriverCode(String? val) {
      final v = (val ?? '').trim().toUpperCase();
      if (v.isEmpty) return 'Driver code is required';
      if (!RegExp(r'^[A-Z0-9][A-Z0-9_-]{2,23}$').hasMatch(v)) {
        return '3-24 chars: letters, digits, - or _';
      }
      return null;
    }

    String? validateFullName(String? val) {
      final v = (val ?? '').trim().replaceAll(RegExp(r'\s+'), ' ');
      if (v.isEmpty) return 'Full name is required';
      if (v.length < 2 || v.length > 80) return 'Must be 2-80 characters';
      if (!RegExp(r"^[A-Za-z][A-Za-z\s.''-]{1,79}$").hasMatch(v)) {
        return 'Use letters and spaces only';
      }
      return null;
    }

    String? validatePhone(String? val) {
      final v = (val ?? '').trim().replaceAll(RegExp(r'[\s\-()]'), '');
      if (v.isEmpty) return 'Phone number is required';
      if (!RegExp(r'^[0-9]{10}$').hasMatch(v)) {
        return 'Enter a valid 10-digit phone number';
      }
      if (RegExp(r'^(\d)\1{9}$').hasMatch(v)) {
        return 'Enter a real phone number';
      }
      return null;
    }

    String? validateEmail(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      if (!RegExp(r'^[A-Za-z0-9._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$')
          .hasMatch(v)) {
        return 'Enter a valid email address';
      }
      return null;
    }

    String? validateLicenseNo(String? val) {
      final v =
          (val ?? '').trim().toUpperCase().replaceAll(RegExp(r'\s+'), ' ');
      if (v.isEmpty) return 'License number is required';
      if (v.length < 6 || v.length > 25) {
        return 'Must be 6-25 characters';
      }
      if (!RegExp(r'^[A-Z0-9][A-Z0-9\s\-]{4,24}$').hasMatch(v) ||
          !RegExp(r'[A-Z]').hasMatch(v) ||
          !RegExp(r'[0-9]').hasMatch(v)) {
        return 'Must include letters & digits (e.g. UP16-20200012345)';
      }
      return null;
    }

    String? validateExperience(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      final n = int.tryParse(v);
      if (n == null || n < 0 || n > 60) {
        return 'Enter 0 to 60 years';
      }
      return null;
    }

    String? validateDob(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      final dt = DateTime.tryParse(v);
      if (dt == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
        return 'Use YYYY-MM-DD';
      }
      final now = DateTime.now();
      final minAdultDob = DateTime(now.year - 18, now.month, now.day);
      final maxAgeDob = DateTime(now.year - 85, now.month, now.day);
      if (dt.isAfter(minAdultDob)) return 'Driver must be at least 18 years old';
      if (dt.isBefore(maxAgeDob)) return 'Age cannot exceed 85 years';
      return null;
    }

    String? validateLicIssue(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      final dt = DateTime.tryParse(v);
      if (dt == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
        return 'Use YYYY-MM-DD';
      }
      final todayEnd = DateTime.now().add(const Duration(days: 1));
      if (dt.isAfter(todayEnd)) return 'Cannot be in the future';
      final expDt = DateTime.tryParse(licExpiryController.text.trim());
      if (expDt != null && !expDt.isAfter(dt)) {
        return 'Must be before expiry date';
      }
      return null;
    }

    String? validateLicExpiry(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      final dt = DateTime.tryParse(v);
      if (dt == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
        return 'Use YYYY-MM-DD';
      }
      final issueDt = DateTime.tryParse(licIssueController.text.trim());
      if (issueDt != null && !dt.isAfter(issueDt)) {
        return 'Must be after issue date';
      }
      return null;
    }

    String? validateJoinedDate(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      final dt = DateTime.tryParse(v);
      if (dt == null || !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(v)) {
        return 'Use YYYY-MM-DD';
      }
      final dob = DateTime.tryParse(dobController.text.trim());
      if (dob != null) {
        final adultDate = DateTime(dob.year + 18, dob.month, dob.day);
        if (dt.isBefore(adultDate)) {
          return 'Cannot be before turning 18';
        }
      }
      return null;
    }

    String? validateAadhar(String? val) {
      final v = (val ?? '').trim().replaceAll(RegExp(r'[\s\-]'), '');
      if (v.isEmpty) return null;
      if (!RegExp(r'^[0-9]{12}$').hasMatch(v) ||
          RegExp(r'^(\d)\1{11}$').hasMatch(v)) {
        return 'Aadhar number must be exactly 12 valid digits';
      }
      return null;
    }

    String? validateAddress(String? val) {
      final v = (val ?? '').trim();
      if (v.isEmpty) return null;
      if (v.length < 5) return 'Enter at least 5 characters';
      if (v.length > 300) return 'Maximum 300 characters';
      return null;
    }

    showDialog(
      context: context,
      barrierDismissible: false,
      builder: (ctx) {
        final now = DateTime.now();
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Widget dateField({
              required TextEditingController controller,
              required String label,
              required String? Function(String?) validator,
              DateTime? firstDate,
              DateTime? lastDate,
              DateTime? initialDate,
            }) {
              return TextFormField(
                controller: controller,
                readOnly: true,
                onTap: () => _selectDate(
                  context,
                  controller,
                  firstDate: firstDate,
                  lastDate: lastDate,
                  initialDate: initialDate,
                  onPicked: () {
                    setDialogState(() => dialogError = null);
                    formKey.currentState?.validate();
                  },
                ),
                decoration: InputDecoration(
                  labelText: label,
                  hintText: 'YYYY-MM-DD',
                  border: const OutlineInputBorder(),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (controller.text.isNotEmpty)
                        IconButton(
                          tooltip: 'Clear date',
                          icon: const Icon(Icons.close, size: 16),
                          onPressed: () {
                            setDialogState(() {
                              controller.clear();
                              dialogError = null;
                            });
                            formKey.currentState?.validate();
                          },
                        ),
                      IconButton(
                        tooltip: 'Pick date',
                        icon: const Icon(Icons.calendar_today, size: 16),
                        onPressed: () => _selectDate(
                          context,
                          controller,
                          firstDate: firstDate,
                          lastDate: lastDate,
                          initialDate: initialDate,
                          onPicked: () {
                            setDialogState(() => dialogError = null);
                            formKey.currentState?.validate();
                          },
                        ),
                      ),
                    ],
                  ),
                ),
                validator: validator,
              );
            }

            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 660),
              title: Text(
                isEdit ? 'Edit Driver Details' : 'Add New Driver',
                style: GoogleFonts.inter(fontWeight: FontWeight.bold),
              ),
              content: SizedBox(
                width: math.min(620.0, MediaQuery.sizeOf(context).width - 80),
                height: (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom -
                        160)
                    .clamp(220.0, 560.0),
                child: Form(
                  key: formKey,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  child: ListView(
                    padding: const EdgeInsets.only(top: 16, bottom: 8),
                    children: [
                      if (dialogError != null) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 14),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 12, vertical: 10),
                          decoration: BoxDecoration(
                            color: _red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8),
                            border:
                                Border.all(color: _red.withValues(alpha: 0.45)),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.error_outline,
                                  color: _red, size: 18),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  dialogError!,
                                  style: GoogleFonts.inter(
                                    color: _red,
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: codeController,
                              inputFormatters: [
                                _DriverUpperCaseFormatter(),
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'[A-Za-z0-9_-]')),
                                LengthLimitingTextInputFormatter(24),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Driver Code *',
                                hintText: 'DRV-1001',
                                border: OutlineInputBorder(),
                              ),
                              validator: validateDriverCode,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: nameController,
                              textCapitalization: TextCapitalization.words,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r"[A-Za-z\s.''-]")),
                                LengthLimitingTextInputFormatter(80),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Full Name *',
                                hintText: 'e.g. Mohan Kumar',
                                border: OutlineInputBorder(),
                              ),
                              validator: validateFullName,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: phoneController,
                              keyboardType: TextInputType.phone,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(10),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Phone Number *',
                                hintText: '10-digit mobile number',
                                border: OutlineInputBorder(),
                              ),
                              validator: validatePhone,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: emailController,
                              keyboardType: TextInputType.emailAddress,
                              inputFormatters: [
                                FilteringTextInputFormatter.deny(RegExp(r'\s')),
                                LengthLimitingTextInputFormatter(100),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Email Address',
                                hintText: 'driver@institute.org',
                                border: OutlineInputBorder(),
                              ),
                              validator: validateEmail,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: licController,
                              inputFormatters: [
                                _DriverUpperCaseFormatter(),
                                FilteringTextInputFormatter.allow(
                                    RegExp(r'[A-Za-z0-9\-\s]')),
                                LengthLimitingTextInputFormatter(25),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'License Number *',
                                hintText: 'e.g. UP16-20200012345',
                                border: OutlineInputBorder(),
                              ),
                              validator: validateLicenseNo,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: licenseType,
                              decoration: const InputDecoration(
                                  labelText: 'License Type',
                                  border: OutlineInputBorder()),
                              items: licenseTypes
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => licenseType = val!),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: expController,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                                LengthLimitingTextInputFormatter(2),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Experience (Years)',
                                hintText: '0 - 60',
                                border: OutlineInputBorder(),
                              ),
                              validator: validateExperience,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: status,
                              decoration: const InputDecoration(
                                  labelText: 'Status',
                                  border: OutlineInputBorder()),
                              items: statusOptions
                                  .map((s) => DropdownMenuItem(
                                      value: s, child: Text(s)))
                                  .toList(),
                              onChanged: (val) =>
                                  setDialogState(() => status = val!),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: dateField(
                              controller: dobController,
                              label: 'Date of Birth (YYYY-MM-DD)',
                              firstDate: DateTime(now.year - 85),
                              lastDate:
                                  DateTime(now.year - 18, now.month, now.day),
                              initialDate: DateTime(now.year - 30),
                              validator: validateDob,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: AppSearchableDropdownFormField<
                                String>.fromMenuItems(
                              initialValue: bloodGroup,
                              decoration: const InputDecoration(
                                labelText: 'Blood Group',
                                border: OutlineInputBorder(),
                              ),
                              items: bloodGroups
                                  .map((bg) => DropdownMenuItem(
                                        value: bg,
                                        child: Text(
                                            bg.isEmpty ? 'Not Specified' : bg),
                                      ))
                                  .toList(),
                              onChanged: (val) => setDialogState(
                                  () => bloodGroup = val ?? ''),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: dateField(
                              controller: licIssueController,
                              label: 'License Issue Date',
                              firstDate: DateTime(1960),
                              lastDate: now,
                              initialDate: now,
                              validator: validateLicIssue,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: dateField(
                              controller: licExpiryController,
                              label: 'License Expiry Date',
                              firstDate: DateTime(1980),
                              lastDate: DateTime(now.year + 40),
                              initialDate: DateTime(now.year + 5),
                              validator: validateLicExpiry,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: authorityController,
                              inputFormatters: [
                                FilteringTextInputFormatter.allow(
                                    RegExp(r"[A-Za-z0-9\s,.\-/()]")),
                                LengthLimitingTextInputFormatter(80),
                              ],
                              decoration: const InputDecoration(
                                labelText: 'Issuing Authority',
                                hintText: 'e.g. RTO Noida, UP',
                                border: OutlineInputBorder(),
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: dateField(
                              controller: joinedController,
                              label: 'Joined Date',
                              firstDate: DateTime(1970),
                              lastDate: DateTime(now.year + 1),
                              initialDate: now,
                              validator: validateJoinedDate,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: assignedVehicleId,
                        decoration: const InputDecoration(
                            labelText: 'Assign Vehicle',
                            border: OutlineInputBorder()),
                        items: [
                          const DropdownMenuItem<String>(
                              value: null, child: Text('Unassigned / None')),
                          ..._vehicles.map((v) {
                            final label =
                                '${v['registration_no'] ?? v['bus_number'] ?? v['vehicle_no'] ?? 'Bus'} (${v['vehicle_type'] ?? 'Bus'})';
                            return DropdownMenuItem<String>(
                                value: v['id'].toString(), child: Text(label));
                          }),
                        ],
                        onChanged: (val) =>
                            setDialogState(() => assignedVehicleId = val),
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: aadharController,
                        keyboardType: TextInputType.number,
                        inputFormatters: [
                          FilteringTextInputFormatter.digitsOnly,
                          LengthLimitingTextInputFormatter(12),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Aadhar Card Number',
                          hintText: '12-digit Aadhar number',
                          border: OutlineInputBorder(),
                        ),
                        validator: validateAadhar,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: addressController,
                        maxLines: 2,
                        inputFormatters: [
                          LengthLimitingTextInputFormatter(300),
                        ],
                        decoration: const InputDecoration(
                          labelText: 'Address',
                          hintText: 'Residential street, city, state',
                          border: OutlineInputBorder(),
                        ),
                        validator: validateAddress,
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: isSubmitting ? null : () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                ElevatedButton(
                  onPressed: isSubmitting
                      ? null
                      : () async {
                          setDialogState(() => dialogError = null);
                          if (!(formKey.currentState?.validate() ?? false)) {
                            return;
                          }
                          setDialogState(() => isSubmitting = true);

                          final cleanPhone = phoneController.text
                              .trim()
                              .replaceAll(RegExp(r'[\s\-()]'), '');
                          final cleanEmail = emailController.text.trim();
                          final cleanAuth = authorityController.text.trim();
                          final cleanAadhar = aadharController.text.trim();
                          final cleanAddr = addressController.text.trim();

                          final data = {
                            if (widget.instituteId != null &&
                                widget.instituteId!.isNotEmpty)
                              "institute_id": widget.instituteId,
                            "driver_code":
                                codeController.text.trim().toUpperCase(),
                            "name": nameController.text
                                .trim()
                                .replaceAll(RegExp(r'\s+'), ' '),
                            "phone": cleanPhone,
                            "email": cleanEmail.isNotEmpty ? cleanEmail : null,
                            "license_no": licController.text
                                .trim()
                                .toUpperCase()
                                .replaceAll(RegExp(r'\s+'), ' '),
                            "license_type": licenseType,
                            "experience_years":
                                int.tryParse(expController.text.trim()) ?? 0,
                            "status": status,
                            "assigned_vehicle_id": assignedVehicleId,
                            "issuing_authority":
                                cleanAuth.isNotEmpty ? cleanAuth : null,
                            "date_of_birth":
                                dobController.text.trim().isNotEmpty
                                    ? dobController.text.trim()
                                    : null,
                            "blood_group":
                                bloodGroup.isNotEmpty ? bloodGroup : null,
                            "aadhar_no":
                                cleanAadhar.isNotEmpty ? cleanAadhar : null,
                            "address": cleanAddr.isNotEmpty ? cleanAddr : null,
                            "joined_date":
                                joinedController.text.trim().isNotEmpty
                                    ? joinedController.text.trim()
                                    : null,
                            "license_issue_date":
                                licIssueController.text.trim().isNotEmpty
                                    ? licIssueController.text.trim()
                                    : null,
                            "license_expiry_date":
                                licExpiryController.text.trim().isNotEmpty
                                    ? licExpiryController.text.trim()
                                    : null,
                          };

                          try {
                            if (isEdit) {
                              await ApiService().put(
                                  '/transport/drivers/${existing['id']}', data);
                            } else {
                              await ApiService()
                                  .post('/transport/drivers', data);
                            }
                            if (!ctx.mounted) return;
                            Navigator.pop(ctx);
                            _loadData();
                            ScaffoldMessenger.of(context).showSnackBar(
                              SnackBar(
                                content: Text(isEdit
                                    ? 'Driver updated successfully'
                                    : 'Driver added successfully'),
                                backgroundColor: _green,
                              ),
                            );
                          } catch (e) {
                            final errMsg = e
                                .toString()
                                .replaceAll(
                                    RegExp(r'^(ApiException:|Exception:)\s*'),
                                    '')
                                .trim();
                            setDialogState(() {
                              isSubmitting = false;
                              dialogError = errMsg.isNotEmpty
                                  ? errMsg
                                  : 'Failed to save driver details';
                            });
                          }
                        },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: isSubmitting
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white),
                        )
                      : Text(isEdit ? 'Save Changes' : 'Add Driver'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteDriver(dynamic dev) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text('Delete Driver',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: Text(
              'Are you sure you want to delete driver ${dev['name']} (${dev['driver_code']})? This action cannot be undone.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService().delete('/transport/drivers/${dev['id']}');
                  Navigator.pop(ctx);
                  if (_selectedDriver != null &&
                      _selectedDriver['id'] == dev['id']) {
                    setState(() {
                      _selectedDriver = null;
                    });
                  }
                  _loadData();
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                        content: Text('Driver deleted successfully'),
                        backgroundColor: _green),
                  );
                } catch (e) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                        content: Text('Failed to delete driver: $e'),
                        backgroundColor: _red),
                  );
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _red, foregroundColor: Colors.white),
              child: const Text('Delete'),
            ),
          ],
        );
      },
    );
  }

  String _formatDate(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return '—';
    return DateFormatter.formatDate(dateStr, fallback: dateStr);
  }
}

class _DriverUpperCaseFormatter extends TextInputFormatter {
  @override
  TextEditingValue formatEditUpdate(
    TextEditingValue oldValue,
    TextEditingValue newValue,
  ) {
    return newValue.copyWith(
      text: newValue.text.toUpperCase(),
      selection: newValue.selection,
    );
  }
}
