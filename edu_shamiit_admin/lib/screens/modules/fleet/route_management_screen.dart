import 'package:flutter/material.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/utils/tab_url_sync.dart';
import 'package:url_launcher/url_launcher.dart';
import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'dart:math' as math;
import 'package:edu_shamiit_admin/core/file_download_helper.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class RouteManagementScreen extends ConsumerStatefulWidget {
  final int initialIndex;
  const RouteManagementScreen({super.key, this.initialIndex = 1});

  @override
  ConsumerState<RouteManagementScreen> createState() =>
      _RouteManagementScreenState();
}

class _RouteManagementScreenState extends ConsumerState<RouteManagementScreen>
    with TickerProviderStateMixin {
  late TabController _tabController;
  StreamSubscription<TabSyncEvent>? _tabSyncSub;
  bool _showStopNumbers = true;

  // Theme styling constants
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

  // State lists
  List<dynamic> _routes = [];
  List<dynamic> _vehicles = [];
  List<dynamic> _drivers = [];
  bool _isLoading = true;

  // Selected route and stops
  dynamic _selectedRoute;
  List<dynamic> _selectedRouteStops = [];
  bool _isLoadingStops = false;

  // Filters
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'All';
  String _typeFilter = 'All';
  String _areaFilter = 'All';

  // Overview Filters
  String _overviewAreaFilter = 'All';
  String _overviewTypeFilter = 'All';
  String _overviewStatusFilter = 'All';
  DateTimeRange _overviewDateRange = DateTimeRange(
    start: DateTime.now().subtract(const Duration(days: 30)),
    end: DateTime.now(),
  );

  // Pagination & DB sorting
  int _currentPage = 1;
  int _pageSize = 8;
  String _routeSortBy = 'route_code';
  String _routeSortDir = 'ASC';
  int? _overviewRouteSortColIdx = 0;
  int? _routeSortColIdx = 0;

  String _trackingSortBy = 'bus_number';
  String _trackingSortDir = 'ASC';
  int? _trackingSortColIdx = 0;

  // Map Controller
  final MapController _mapController = MapController();

  // --- STOPS TAB STATE VARIABLES ---
  List<dynamic> _stops = [];
  bool _isLoadingStopsTab = false;
  dynamic _selectedStop;
  List<dynamic> _stopsPreviewRouteStops = [];
  dynamic _selectedPreviewRoute;
  int _stopsCurrentPage = 1;
  int _stopsPageSize = 10;
  String _stopsSortBy = 'stop_order';
  String _stopsSortDir = 'ASC';
  int? _stopsSortColIdx = 3;

  final TextEditingController _stopsSearchController = TextEditingController();
  String _stopsSearchQuery = '';
  String _stopsStatusFilter = 'All';
  String _stopsTypeFilter = 'All';
  String _stopsRouteFilter = 'All';

  final MapController _stopsMapController = MapController();

  final ScrollController _routeTableScrollController = ScrollController();
  final ScrollController _stopsTableScrollController = ScrollController();
  final ScrollController _overviewTableScrollController = ScrollController();
  int _pendingChangeRequestsCount = 0;

  // --- PASSENGER ASSIGNMENT TAB STATE VARIABLES ---
  Map<String, dynamic>? _saSelectedRoute;
  Map<String, dynamic>? _saSelectedStop;
  List<dynamic> _saStops = [];
  Map<String, dynamic> _saStopStudentCounts = {};
  List<dynamic> _saAllStudents = [];
  List<dynamic> _saAssignedStudents = [];
  final Set<String> _saSelectedStudentIds = {};
  bool _saIsLoadingStops = false;
  bool _saIsLoadingStudents = false;
  bool _saIsSaving = false;
  int _saCurrentPage = 1;
  int _saPageSize = 10;
  String _saSortBy = 'full_name';
  String _saSortDir = 'ASC';
  int? _saSortColIdx = 1;

  String _reportsSortBy = 'route_code';
  String _reportsSortDir = 'ASC';
  int? _reportsSortColIdx = 0;

  final TextEditingController _saSearchController = TextEditingController();
  String _saSearchQuery = '';
  String _saRoleFilter = 'All';
  String _saClassFilter = 'All';
  String _saSectionFilter = 'All';
  String _saStatusFilter = 'All';

  List<String> get _saAvailableRoles {
    final set = <String>{};
    for (var s in _saAllStudents) {
      final r = (s['role'] ?? s['user_role'] ?? '').toString().trim();
      if (r.isNotEmpty && r != 'null') {
        set.add(r);
      }
    }
    final sorted = set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...sorted];
  }

  List<String> get _saAvailableClasses {
    final set = <String>{};
    for (var s in _saAllStudents) {
      final c =
          (s['class_name'] ?? s['class'] ?? s['grade'] ?? '').toString().trim();
      if (c.isNotEmpty && c != 'null' && c != '—') {
        set.add(c);
      }
    }
    final sorted = set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...sorted];
  }

  List<String> get _saAvailableSections {
    final set = <String>{};
    for (var s in _saAllStudents) {
      final sec = (s['section'] ?? s['sec'] ?? '').toString().trim();
      if (sec.isNotEmpty && sec != 'null' && sec != '—') {
        set.add(sec);
      }
    }
    final sorted = set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...sorted];
  }

  List<String> get _saAvailableStatuses {
    final set = <String>{};
    for (var s in _saAllStudents) {
      final st = (s['status'] ?? s['user_status'] ?? '').toString().trim();
      if (st.isNotEmpty && st != 'null') {
        set.add(st);
      }
    }
    final sorted = set.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return ['All', ...sorted];
  }

  final MapController _saMapController = MapController();

  void _focusSaMapOnStop(dynamic stop) {
    if (stop == null || !mounted) return;
    final lat = double.tryParse(stop['latitude']?.toString() ?? '') ?? 28.6139;
    final lon = double.tryParse(stop['longitude']?.toString() ?? '') ?? 77.3139;
    if (lat != 0.0 && lon != 0.0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        try {
          _saMapController.move(LatLng(lat, lon), 15.5);
        } catch (_) {
          // Ignore if FlutterMap state is not yet initialized or disposing
        }
      });
    }
  }

  final List<dynamic> _saRecentAssignmentsLog = [];

  // --- LIVE TRACKING TAB STATE VARIABLES ---
  Map<String, dynamic> _trackingSummary = {};
  List<dynamic> _trackingAlerts = [];
  List<dynamic> _trackingVehicles = [];
  dynamic _selectedTrackingVehicle;
  List<dynamic> _trackingSelectedRouteStops = [];
  List<LatLng> _trackingRoutePoints = [];
  bool _isLoadingLiveTracking = false;
  final MapController _trackingMapController = MapController();
  final TextEditingController _trackingSearchController =
      TextEditingController();
  String _trackingSearchQuery = '';
  String _trackingRouteFilter = 'All';
  String _trackingBusFilter = 'All';
  String _trackingStatusFilter = 'All';
  List<LatLng> _routeMapPolylinePoints = [];
  List<LatLng> _stopsTabPolylinePoints = [];
  List<LatLng> _saRoutePolylinePoints = [];
  int _autoRefreshSeconds = 15;
  Timer? _autoRefreshTimer;
  final bool _isMapMaximized = false;
  int _trackingCurrentPage = 1;
  int _trackingPageSize = 4;

  // --- ROUTE REPORTS TAB STATE VARIABLES ---
  Map<String, dynamic> _reportsSummary = {};
  Map<String, dynamic> _reportsStatusDonut = {};
  List<dynamic> _reportsTrends = [];
  List<dynamic> _reportsRoutesPerformance = [];
  Map<String, dynamic> _reportsPerformanceSummary = {};
  bool _isLoadingReports = false;
  bool _isSortingReportsTable = false;

  DateTimeRange _reportsDateRange = DateTimeRange(
    start: DateTime.now().subtract(const Duration(days: 30)),
    end: DateTime.now(),
  );
  String _reportsRouteFilter = 'All';
  String _reportsBusFilter = 'All';
  String _reportsStatusFilter = 'All';

  int _reportsTableCurrentPage = 1;
  int _reportsTablePageSize = 8;
  final ScrollController _reportsTableScrollController = ScrollController();

  final Set<int> _loadedTabs = {};
  final Set<int> _visitedTabs = {};

  @override
  void initState() {
    super.initState();
    final initIdx = widget.initialIndex.clamp(0, 5);
    _visitedTabs.add(initIdx);
    // 6 tabs: Overview, Live Tracking, Routes, Stops, Passenger Assignment, Reports
    _tabController =
        TabController(length: 6, vsync: this, initialIndex: initIdx);
    _tabController.addListener(() {
      if (mounted && !_tabController.indexIsChanging) {
        _loadTabIfNeeded(_tabController.index);
        if (kIsWeb) {
          Future.microtask(() {
            try {
              final idx = _tabController.index;
              updateTabUrl('/admin/route-management', idx);
              dispatchTabChanged();
            } catch (_) {}
          });
        }
        setState(() {});
      }
    });
    _searchController.addListener(() {
      setState(() {
        _searchQuery = _searchController.text;
        _currentPage = 1;
      });
    });
    _stopsSearchController.addListener(() {
      setState(() {
        _stopsSearchQuery = _stopsSearchController.text;
        _stopsCurrentPage = 1;
      });
      _loadStops();
    });
    _trackingSearchController.addListener(() {
      setState(() {
        _trackingSearchQuery = _trackingSearchController.text;
        _trackingCurrentPage = 1;
      });
    });
    _saSearchController.addListener(() {
      setState(() {
        _saSearchQuery = _saSearchController.text;
      });
    });
    _loadTabIfNeeded(widget.initialIndex.clamp(0, 5), forceReload: true);
    _startAutoRefreshTimer();
    _tabSyncSub = listenTabSyncForPath('/admin/route-management', (tab) {
      if (!mounted) return;
      final idx = tab.clamp(0, 5);
      _visitedTabs.add(idx);
      if (_tabController.index != idx) {
        _tabController.animateTo(idx);
      }
      _loadTabIfNeeded(idx);
    });
  }

  void _startAutoRefreshTimer() {
    _autoRefreshTimer?.cancel();
    _autoRefreshTimer = Timer.periodic(const Duration(seconds: 15), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_tabController.index == 1 &&
          PageVisibilityService.instance.isVisible) {
        _loadLiveTrackingData(isSilent: true);
      }
    });
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _autoRefreshTimer?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    _stopsSearchController.dispose();
    _trackingSearchController.dispose();
    _saSearchController.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(RouteManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialIndex != oldWidget.initialIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final idx = widget.initialIndex.clamp(0, 5);
          _visitedTabs.add(idx);
          _tabController.animateTo(idx);
          _loadTabIfNeeded(idx);
        }
      });
    }
  }

  Future<void> _loadData() async {
    await _loadTabIfNeeded(_tabController.index, forceReload: true);
  }

  Future<void> _loadTabIfNeeded(int tabIndex,
      {bool forceReload = false}) async {
    if (!mounted) return;
    if (!forceReload && _loadedTabs.contains(tabIndex)) return;

    if (_loadedTabs.isEmpty) {
      setState(() => _isLoading = true);
    }

    try {
      await _ensureLookupsLoaded(forceReload: forceReload);

      switch (tabIndex) {
        case 0: // Overview
        case 2: // Routes
          if (_routes.isNotEmpty) {
            final match = _routes.firstWhere(
                (r) => r['id'] == _selectedRoute?['id'],
                orElse: () => null);
            _selectedRoute = match ?? _routes.first;
            _selectedPreviewRoute = _selectedRoute;
            _loadStopsForRoute(_selectedRoute['id']);
            _loadStopsPreviewRoute(_selectedPreviewRoute['id']);
          }
          break;

        case 1: // Live Tracking
          await _loadLiveTrackingData();
          break;

        case 3: // Stops
          await _loadStops();
          break;

        case 4: // Passenger Assignment
          await _loadStudentAssignmentTab();
          break;

        case 5: // Reports
          await _loadRouteReports();
          break;
      }
      _loadedTabs.add(tabIndex);
      _refreshPendingChangeRequestsCount();
    } catch (e) {
      debugPrint('Error loading tab $tabIndex: $e');
    } finally {
      if (mounted && _isLoading) {
        setState(() => _isLoading = false);
      }
    }
  }

  Future<void> _refreshPendingChangeRequestsCount() async {
    try {
      final res = await ApiService().get('/transport/change-requests',
          query: {'status': 'submitted'}, useCache: false);
      if (res['success'] == true && res['data'] is List && mounted) {
        setState(
            () => _pendingChangeRequestsCount = (res['data'] as List).length);
      }
    } catch (_) {}
  }

  Future<void> _openChangeRequestsDialog() async {
    List<Map<String, dynamic>> requests = [];
    bool loading = true;
    String? error;

    await showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          if (loading && requests.isEmpty && error == null) {
            ApiService()
                .get('/transport/change-requests', useCache: false)
                .then((res) {
              if (res['success'] == true && res['data'] is List) {
                setDialogState(() {
                  requests = (res['data'] as List)
                      .whereType<Map<String, dynamic>>()
                      .toList();
                  loading = false;
                });
              } else {
                setDialogState(() {
                  loading = false;
                  error = 'Unable to load change requests.';
                });
              }
            }).catchError((e) {
              setDialogState(() {
                loading = false;
                error = e.toString();
              });
            });
          }

          Future<void> reviewReq(String reqId, String newStatus) async {
            final remarksCtrl = TextEditingController();
            final ok = await showDialog<bool>(
              context: ctx,
              builder: (rCtx) => AlertDialog(
                insetPadding: const ResponsiveInsetPadding(),
                title: Text(
                    'Mark Request as ${newStatus.replaceAll('_', ' ').toUpperCase()}'),
                content: TextField(
                  controller: remarksCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Remarks (optional)',
                    border: OutlineInputBorder(),
                  ),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(rCtx, false),
                      child: const Text('Cancel')),
                  ElevatedButton(
                    onPressed: () => Navigator.pop(rCtx, true),
                    child: const Text('Confirm'),
                  ),
                ],
              ),
            );
            if (ok != true) {
              remarksCtrl.dispose();
              return;
            }
            try {
              await ApiService()
                  .post('/transport/change-requests/$reqId/review', {
                'status': newStatus,
                if (remarksCtrl.text.trim().isNotEmpty)
                  'remarks': remarksCtrl.text.trim(),
              });
              remarksCtrl.dispose();
              setDialogState(() {
                loading = true;
                requests = [];
              });
              _refreshPendingChangeRequestsCount();
              _loadTabIfNeeded(_tabController.index, forceReload: true);
            } catch (e) {
              remarksCtrl.dispose();
              if (mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                      content: Text('Review failed: $e'),
                      backgroundColor: _red),
                );
              }
            }
          }

          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(maxWidth: 600),
            title: Row(
              children: [
                const Icon(Icons.swap_horiz_rounded, color: _accent),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    'Route Change Requests',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 16, fontWeight: FontWeight.w700),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: math.min(560.0, MediaQuery.sizeOf(ctx).width - 80),
              height: math.min(420.0, MediaQuery.sizeOf(ctx).height * 0.65),
              child: loading
                  ? const Center(
                      child: CircularProgressIndicator(color: _accent))
                  : error != null
                      ? Center(child: Text(error!))
                      : requests.isEmpty
                          ? const Center(
                              child:
                                  Text('No student route change requests yet.'))
                          : ListView.separated(
                              itemCount: requests.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(height: 10),
                              itemBuilder: (_, i) {
                                final r = requests[i];
                                final reqId = (r['id'] ?? '').toString();
                                final status =
                                    (r['status'] ?? 'submitted').toString();
                                final isDone = status == 'approved' ||
                                    status == 'rejected' ||
                                    status == 'completed';
                                Color stColor = _blue;
                                if (status == 'approved' ||
                                    status == 'completed') stColor = _green;
                                if (status == 'rejected') stColor = _red;
                                if (status == 'under_review') stColor = _orange;

                                return Container(
                                  padding: const EdgeInsets.all(12),
                                  decoration: BoxDecoration(
                                    color: _bg,
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: _border),
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Expanded(
                                            child: Text(
                                              '${r['student_name'] ?? 'Student'} (${r['class_name'] ?? ''})',
                                              style: GoogleFonts.inter(
                                                  fontWeight: FontWeight.w700,
                                                  fontSize: 13),
                                            ),
                                          ),
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                                horizontal: 8, vertical: 3),
                                            decoration: BoxDecoration(
                                              color: stColor.withValues(
                                                  alpha: 0.14),
                                              borderRadius:
                                                  BorderRadius.circular(12),
                                            ),
                                            child: Text(
                                              status.toUpperCase(),
                                              style: GoogleFonts.inter(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w700,
                                                  color: stColor),
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        'From: ${r['current_route_name'] ?? '--'} (${r['current_stop_name'] ?? '--'})',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: _textSecondary),
                                      ),
                                      Text(
                                        'Requested: ${r['requested_route_name'] ?? '--'} (${r['requested_stop_name'] ?? '--'}) • Effective: ${r['effective_from'] ?? ''}',
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: _textPrimary),
                                      ),
                                      if ((r['reason'] ?? '')
                                          .toString()
                                          .isNotEmpty)
                                        Padding(
                                          padding:
                                              const EdgeInsets.only(top: 4),
                                          child: Text('Reason: ${r['reason']}',
                                              style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  color: _textSecondary)),
                                        ),
                                      if (!isDone) ...[
                                        const SizedBox(height: 8),
                                        Wrap(
                                          spacing: 8,
                                          children: [
                                            OutlinedButton(
                                              onPressed: () => reviewReq(
                                                  reqId, 'under_review'),
                                              child: const Text('Under Review',
                                                  style:
                                                      TextStyle(fontSize: 11)),
                                            ),
                                            ElevatedButton(
                                              style: ElevatedButton.styleFrom(
                                                  backgroundColor: _green,
                                                  foregroundColor:
                                                      Colors.white),
                                              onPressed: () =>
                                                  reviewReq(reqId, 'approved'),
                                              child: const Text('Approve',
                                                  style:
                                                      TextStyle(fontSize: 11)),
                                            ),
                                            OutlinedButton(
                                              style: OutlinedButton.styleFrom(
                                                  foregroundColor: _red),
                                              onPressed: () =>
                                                  reviewReq(reqId, 'rejected'),
                                              child: const Text('Reject',
                                                  style:
                                                      TextStyle(fontSize: 11)),
                                            ),
                                          ],
                                        ),
                                      ],
                                    ],
                                  ),
                                );
                              },
                            ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close')),
            ],
          );
        },
      ),
    );
  }

  Future<void> _loadStudentAssignmentTab() async {
    setState(() => _saIsLoadingStops = true);
    try {
      if (_routes.isEmpty) {
        await _ensureLookupsLoaded(forceReload: true);
      }
      if (_routes.isNotEmpty) {
        _saSelectedRoute ??= _routes[0];
        await _loadStudentAssignmentRouteStops(_saSelectedRoute!['id']);
      }
    } catch (e) {
      debugPrint('Error loading passenger assignment tab: $e');
    } finally {
      if (mounted) setState(() => _saIsLoadingStops = false);
    }
  }

  Future<void> _loadStudentAssignmentRouteStops(dynamic routeId) async {
    try {
      final rIdStr = routeId.toString();
      final stopsRes = await ApiService().get('/transport/stops',
          query: {'route_id': rIdStr}, useCache: false);
      final summaryRes = await ApiService().get(
          '/transport/passenger-assignment/routes/$rIdStr/summary',
          useCache: false);

      final rawStops = (stopsRes['data'] is Map
              ? stopsRes['data']['stops']
              : stopsRes['data']) as List<dynamic>? ??
          [];
      final stopCounts =
          (summaryRes['data']?['stop_counts'] as Map<String, dynamic>?) ?? {};

      if (mounted) {
        setState(() {
          _saStops = rawStops;
          _saStopStudentCounts = stopCounts;
          _saRoutePolylinePoints = [];
          if (_saStops.isNotEmpty) {
            final currentStopId = _saSelectedStop?['id']?.toString();
            final match = (currentStopId != null)
                ? _saStops.firstWhere(
                    (s) => s['id']?.toString() == currentStopId,
                    orElse: () => _saStops[0],
                  )
                : _saStops[0];

            _saSelectedStop = match;
            _loadStudentsForSelectedStop(_saSelectedStop!['id']);
            _focusSaMapOnStop(_saSelectedStop);
          } else {
            _saSelectedStop = null;
            _saAssignedStudents = [];
          }
        });
      }
      if (rawStops.length >= 2) {
        final poly = await _fetchOsrmRoadPolyline(rawStops);
        if (mounted) {
          setState(() => _saRoutePolylinePoints = poly);
        }
      }
      await _loadAllStudentsList();
    } catch (e) {
      debugPrint('Error loading route stops for passenger assignment: $e');
    }
  }

  Future<void> _loadStudentsForSelectedStop(dynamic stopId) async {
    setState(() => _saIsLoadingStudents = true);
    try {
      final sIdStr = stopId.toString();
      final res = await ApiService().get(
          '/transport/passenger-assignment/stops/$sIdStr/passengers',
          useCache: false);
      final assigned = (res['data'] as List<dynamic>?) ?? [];
      if (mounted) {
        setState(() {
          _saAssignedStudents = assigned;
          _saIsLoadingStudents = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() => _saIsLoadingStudents = false);
    }
  }

  Future<void> _onSortPassengers(int colIdx, String field, bool asc) async {
    setState(() {
      _saSortColIdx = colIdx;
      _saSortBy = field;
      _saSortDir = asc ? 'ASC' : 'DESC';
      _saCurrentPage = 1;
    });
    await _loadAllStudentsList();
  }

  Future<void> _loadAllStudentsList() async {
    try {
      final res = await ApiService().get(
          '/transport/passenger-assignment/passengers?sort_by=$_saSortBy&sort_dir=$_saSortDir',
          useCache: false);
      final passengers = (res['data'] as List<dynamic>?) ?? [];
      if (mounted) {
        setState(() {
          _saAllStudents = passengers;
        });
      }
    } catch (e) {
      debugPrint('Error loading all passengers list: $e');
    }
  }

  Future<void> _assignSelectedStudentsToStop() async {
    if (_saSelectedStop == null ||
        _saSelectedRoute == null ||
        _saSelectedStudentIds.isEmpty) return;

    // 1. Enforce Bus Capacity Check
    final capacity = int.tryParse((_saSelectedRoute?['vehicle_capacity'] ??
                _saSelectedRoute?['capacity'] ??
                28)
            .toString()) ??
        28;
    final currentAssignedInRoute = _saStops.fold<int>(0, (sum, s) {
      final c = _saStopStudentCounts[s['id']?.toString()] ?? 0;
      return sum + (c is int ? c : (int.tryParse(c.toString()) ?? 0));
    });
    final newlySelecting = _saSelectedStudentIds.length;
    final totalAfterAssignment = currentAssignedInRoute + newlySelecting;

    if (totalAfterAssignment > capacity) {
      final remaining = capacity - currentAssignedInRoute;
      final remainingStr = remaining > 0
          ? '$remaining seat(s) remaining'
          : '0 seats remaining (Route is FULL)';

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Cannot assign passengers: Exceeds vehicle capacity! '
              'Bus capacity is $capacity seats ($currentAssignedInRoute assigned, $remainingStr). '
              'You selected $newlySelecting passenger(s).'),
          backgroundColor: _red,
          duration: const Duration(seconds: 4),
        ),
      );
      return;
    }

    setState(() => _saIsSaving = true);
    try {
      final routeId = _saSelectedRoute!['id'].toString();
      final stopId = _saSelectedStop!['id'].toString();
      final passengerIds = _saSelectedStudentIds.toList();

      final res =
          await ApiService().post('/transport/passenger-assignment/assign', {
        'route_id': routeId,
        'stop_id': stopId,
        'passenger_ids': passengerIds,
        'student_ids': passengerIds,
      });

      if (res['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
                'Successfully assigned ${passengerIds.length} passenger(s) to ${_saSelectedStop!['stop_name']}'),
            backgroundColor: _green,
          ),
        );

        _saRecentAssignmentsLog.insert(0, {
          'stop_name': _saSelectedStop!['stop_name'] ?? 'Stop',
          'count': passengerIds.length,
          'time': 'Just now',
        });

        setState(() {
          _saSelectedStudentIds.clear();
        });

        await _loadStudentAssignmentRouteStops(routeId);
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to assign passengers: $e'),
            backgroundColor: _red),
      );
    } finally {
      if (mounted) setState(() => _saIsSaving = false);
    }
  }

  Future<void> _unassignStudentsFromStop(List<String> passengerIds) async {
    if (passengerIds.isEmpty) return;
    setState(() => _saIsSaving = true);
    try {
      final res =
          await ApiService().post('/transport/passenger-assignment/unassign', {
        'passenger_ids': passengerIds,
        'student_ids': passengerIds,
      });

      if (res['success'] == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Unassigned ${passengerIds.length} passenger(s)'),
            backgroundColor: const Color(0xFF64748B),
          ),
        );
        if (_saSelectedRoute != null) {
          await _loadStudentAssignmentRouteStops(_saSelectedRoute!['id']);
        }
      }
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to unassign passengers: $e'),
            backgroundColor: _red),
      );
    } finally {
      if (mounted) setState(() => _saIsSaving = false);
    }
  }

  Future<void> _ensureLookupsLoaded({bool forceReload = false}) async {
    if (!forceReload &&
        _routes.isNotEmpty &&
        _vehicles.isNotEmpty &&
        _drivers.isNotEmpty) {
      return;
    }
    final instituteId = ref.read(authProvider).userData?['institute_id']?.toString();
    final hasInstitute = instituteId != null && instituteId.isNotEmpty;
    try {
      try {
        final bRes = await ApiService().get(
          '/transport/routes/bootstrap',
          query: {
            if (hasInstitute) 'institute_id': instituteId,
            'sort_by': _routeSortBy,
            'sort_dir': _routeSortDir,
          },
          useCache: !forceReload,
        );
        if (bRes['success'] == true && bRes['data'] is Map) {
          final bData = Map<String, dynamic>.from(bRes['data'] as Map);
          _routes = (bData['routes'] as List?) ?? [];
          final vehData = bData['vehicles'];
          if (vehData is Map && vehData['vehicles'] is List) {
            _vehicles = vehData['vehicles'];
          } else if (vehData is List) {
            _vehicles = vehData;
          }
          final rawDrivers = bData['drivers'];
          if (rawDrivers is List) {
            _drivers = rawDrivers;
          } else if (rawDrivers is Map && rawDrivers['drivers'] is List) {
            _drivers = rawDrivers['drivers'];
          }
          return;
        }
      } catch (_) {}

      final routesPath = hasInstitute
          ? '/transport/routes?institute_id=$instituteId&sort_by=$_routeSortBy&sort_dir=$_routeSortDir'
          : '/transport/routes?sort_by=$_routeSortBy&sort_dir=$_routeSortDir';
      final vehiclesPath = hasInstitute
          ? '/transport/vehicles?page_size=100&institute_id=$instituteId'
          : '/transport/vehicles?page_size=100';
      final driversPath = hasInstitute
          ? '/transport/drivers?page_size=100&institute_id=$instituteId'
          : '/transport/drivers?page_size=100';

      final results = await Future.wait([
        (_routes.isEmpty || forceReload)
            ? ApiService().get(routesPath, useCache: !forceReload)
            : Future.value(null),
        (_vehicles.isEmpty || forceReload)
            ? ApiService().get(vehiclesPath, useCache: !forceReload)
            : Future.value(null),
        (_drivers.isEmpty || forceReload)
            ? ApiService().get(driversPath, useCache: !forceReload)
            : Future.value(null),
      ]);

      final rRes = results[0];
      if (rRes != null) {
        _routes = rRes['data'] ?? [];
      }

      final vRes = results[1];
      if (vRes != null) {
        final vehData = vRes['data'];
        if (vehData is Map && vehData['vehicles'] is List) {
          _vehicles = vehData['vehicles'];
        } else if (vehData is List) {
          _vehicles = vehData;
        }
      }

      final dRes = results[2];
      if (dRes != null) {
        final rawDrivers = dRes['data'];
        if (rawDrivers is List) {
          _drivers = rawDrivers;
        } else if (rawDrivers is Map && rawDrivers['drivers'] is List) {
          _drivers = rawDrivers['drivers'] as List;
        }
      }
    } catch (e) {
      debugPrint('Route lookup load error: $e');
    }
  }

  Future<void> _onSortRoutes(
      int colIdx, String field, bool asc, bool isOverview) async {
    setState(() {
      if (isOverview) {
        _overviewRouteSortColIdx = colIdx;
        _routeSortColIdx = null;
      } else {
        _routeSortColIdx = colIdx;
        _overviewRouteSortColIdx = null;
      }
      _routeSortBy = field;
      _routeSortDir = asc ? 'ASC' : 'DESC';
      _currentPage = 1;
    });
    final instituteId = ref.read(authProvider).userData?['institute_id']?.toString();
    final hasInstitute = instituteId != null && instituteId.isNotEmpty;
    final path = hasInstitute
        ? '/transport/routes?institute_id=$instituteId&sort_by=$_routeSortBy&sort_dir=$_routeSortDir'
        : '/transport/routes?sort_by=$_routeSortBy&sort_dir=$_routeSortDir';
    try {
      final res = await ApiService().get(path, useCache: false);
      if (mounted) {
        setState(() {
          _routes = (res['data'] as List<dynamic>?) ?? _routes;
        });
      }
    } catch (_) {}
  }

  Future<void> _onSortStops(int colIdx, String field, bool asc) async {
    setState(() {
      _stopsSortColIdx = colIdx;
      _stopsSortBy = field;
      _stopsSortDir = asc ? 'ASC' : 'DESC';
      _stopsCurrentPage = 1;
    });
    await _loadStops();
  }

  Future<void> _onSortTracking(int colIdx, String field, bool asc) async {
    setState(() {
      _trackingSortColIdx = colIdx;
      _trackingSortBy = field;
      _trackingSortDir = asc ? 'ASC' : 'DESC';
    });
    await _loadLiveTrackingData(isSilent: true);
  }

  Future<void> _loadStops() async {
    setState(() => _isLoadingStopsTab = true);
    try {
      final instituteId =
          ref.read(authProvider).userData?['institute_id']?.toString();
      String path =
          '/transport/stops?page_size=200&include_deleted=true&sort_by=$_stopsSortBy&sort_dir=$_stopsSortDir';
      if (instituteId != null && instituteId.isNotEmpty) path += '&institute_id=$instituteId';
      if (_stopsRouteFilter != 'All') path += '&route_id=$_stopsRouteFilter';
      if (_stopsTypeFilter != 'All')
        path += '&stop_type=${Uri.encodeQueryComponent(_stopsTypeFilter)}';
      if (_stopsSearchQuery.isNotEmpty)
        path += '&search=${Uri.encodeComponent(_stopsSearchQuery)}';

      final res = await ApiService().get(path, useCache: false);
      if (mounted) {
        setState(() {
          _stops = res['data']?['stops'] ?? [];
          // Pre-select first non-deleted stop if none currently selected
          if (_stops.isNotEmpty &&
              (_selectedStop == null ||
                  !_stops.any((s) => s['id'] == _selectedStop['id']))) {
            _selectedStop = _stops.firstWhere((s) => s['status'] != 'Deleted',
                orElse: () => _stops[0]);
          }
          _isLoadingStopsTab = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingStopsTab = false);
      }
    }
  }

  Future<List<LatLng>> _fetchOsrmRoadPolyline(List<dynamic> stops) async {
    final coords = <OsmCoord>[];
    for (final s in stops) {
      final lat = double.tryParse(s['latitude']?.toString() ?? '');
      final lon = double.tryParse(s['longitude']?.toString() ?? '');
      if (lat != null && lon != null && lat != 0.0 && lon != 0.0) {
        coords.add(OsmCoord(lat, lon));
      }
    }
    if (coords.length < 2) return [];
    final osmPts = await OsmRoutingHelper.fetchRoadPolyline(
      coords,
      userAgent: 'EduSHAMIIT-Admin/1.0 (com.edushamiit.admin)',
    );
    return osmPts.map((c) => LatLng(c.lat, c.lng)).toList();
  }

  void _recalculateLocalTelemetry(
    List<Map<String, dynamic>> formStops,
    String startTimeStr,
    String avgSpeedStr,
    TextEditingController distCtrl,
    TextEditingController endCtrl,
  ) {
    if (formStops.isEmpty) return;

    double parseTimeMins(String tStr) {
      try {
        final parts = tStr.trim().split(':');
        final h = int.parse(parts[0]);
        final m = int.parse(parts[1]);
        return (h * 60 + m).toDouble();
      } catch (_) {
        return 6.0 * 60 + 30;
      }
    }

    String formatMinsToTime(double totalMins) {
      final int mInt = totalMins.round();
      final h = (mInt ~/ 60) % 24;
      final m = mInt % 60;
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:00';
    }

    double haversineKm(double lat1, double lon1, double lat2, double lon2) {
      const R = 6371.0;
      final dLat = (lat2 - lat1) * (math.pi / 180.0);
      final dLon = (lon2 - lon1) * (math.pi / 180.0);
      final a = (math.sin(dLat / 2) * math.sin(dLat / 2)) +
          math.cos(lat1 * (math.pi / 180.0)) *
              math.cos(lat2 * (math.pi / 180.0)) *
              (math.sin(dLon / 2) * math.sin(dLon / 2));
      final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
      return R * c * 1.3;
    }

    final double speed = double.tryParse(avgSpeedStr) ?? 30.0;
    double currMins = parseTimeMins(startTimeStr);
    double totalDist = 0.0;

    for (int i = 0; i < formStops.length; i++) {
      if (i == 0) {
        formStops[i]['estimated_arrival'] = formatMinsToTime(currMins);
      } else {
        final prev = formStops[i - 1];
        final curr = formStops[i];
        final lat1 =
            double.tryParse(prev['latitude']?.toString() ?? '') ?? 28.62;
        final lon1 =
            double.tryParse(prev['longitude']?.toString() ?? '') ?? 77.36;
        final lat2 =
            double.tryParse(curr['latitude']?.toString() ?? '') ?? 28.62;
        final lon2 =
            double.tryParse(curr['longitude']?.toString() ?? '') ?? 77.36;

        final legDist = haversineKm(lat1, lon1, lat2, lon2);
        totalDist += legDist;
        final legTravelMin = (legDist / (speed < 5 ? 5 : speed)) * 60.0;
        currMins += (legTravelMin + 2.0); // 2 min dwell per stop
        curr['estimated_arrival'] = formatMinsToTime(currMins);
      }
    }

    distCtrl.text = totalDist.toStringAsFixed(1);
    endCtrl.text = formatMinsToTime(currMins);
  }

  Future<void> _selectStartTime(
      BuildContext context,
      TextEditingController startTimeController,
      VoidCallback onSelected) async {
    TimeOfDay initial = const TimeOfDay(hour: 6, minute: 30);
    try {
      final parts = startTimeController.text.trim().split(':');
      if (parts.length >= 2) {
        initial =
            TimeOfDay(hour: int.parse(parts[0]), minute: int.parse(parts[1]));
      }
    } catch (_) {}

    final TimeOfDay? picked = await showTimePicker(
      context: context,
      initialTime: initial,
      builder: (context, child) {
        return Theme(
          data: Theme.of(context).copyWith(
            colorScheme: ColorScheme.light(
              primary: _accent,
              onPrimary: Colors.white,
              onSurface: _textPrimary,
            ),
          ),
          child: child!,
        );
      },
    );

    if (picked != null) {
      final String formatted =
          '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}:00';
      startTimeController.text = formatted;
      onSelected();
    }
  }

  Future<void> _loadStopsPreviewRoute(String routeId) async {
    try {
      final res =
          await ApiService().get('/transport/routes/$routeId', useCache: false);
      if (mounted) {
        final fetchedStops = (res['data']?['stops'] as List? ?? []);
        setState(() {
          _stopsPreviewRouteStops = fetchedStops;
        });
        if (fetchedStops.length >= 2) {
          final polyPoints = await _fetchOsrmRoadPolyline(fetchedStops);
          if (mounted) {
            setState(() {
              _stopsTabPolylinePoints = polyPoints;
            });
          }
        } else {
          if (mounted) setState(() => _stopsTabPolylinePoints = []);
        }
      }
    } catch (_) {}
  }

  Future<void> _loadStopsForRoute(String routeId) async {
    setState(() => _isLoadingStops = true);
    try {
      final res =
          await ApiService().get('/transport/routes/$routeId', useCache: false);
      if (mounted) {
        final fetchedStops = (res['data']?['stops'] as List? ?? []);
        setState(() {
          _selectedRouteStops = fetchedStops;
          _isLoadingStops = false;
        });
        if (fetchedStops.length >= 2) {
          final polyPoints = await _fetchOsrmRoadPolyline(fetchedStops);
          if (mounted) {
            setState(() {
              _routeMapPolylinePoints = polyPoints;
            });
          }
        } else {
          if (mounted) setState(() => _routeMapPolylinePoints = []);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingStops = false);
      }
    }
  }

  List<dynamic> get _filteredRoutes {
    return _routes.where((r) {
      // Search
      if (_searchQuery.isNotEmpty) {
        final q = _searchQuery.toLowerCase();
        final code = (r['route_code'] ?? '').toString().toLowerCase();
        final name = (r['route_name'] ?? '').toString().toLowerCase();
        final area = (r['area_zone'] ?? '').toString().toLowerCase();
        if (!code.contains(q) && !name.contains(q) && !area.contains(q)) {
          return false;
        }
      }
      // Status
      if (_statusFilter != 'All') {
        if (r['status'] != _statusFilter) return false;
      }
      // Type (Pickup/Drop/Both)
      if (_typeFilter != 'All') {
        final name = (r['route_name'] ?? '').toString().toLowerCase();
        if (_typeFilter == 'Pickup' &&
            !name.contains('morning') &&
            !name.contains('pickup')) return false;
        if (_typeFilter == 'Drop' &&
            !name.contains('afternoon') &&
            !name.contains('evening') &&
            !name.contains('drop')) return false;
      }
      // Area / Zone
      if (_areaFilter != 'All') {
        final area = (r['area_zone'] ?? '').toString().toLowerCase();
        if (!area.contains(_areaFilter.toLowerCase())) return false;
      }
      return true;
    }).toList();
  }

  // --- CRUD API Calls ---
  Future<void> _deleteRoute(dynamic route) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Delete Route',
            style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
        content: Text(
            'Are you sure you want to delete ${route['route_code']} - ${route['route_name']}? This will also delete all associated stops.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: _red, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await ApiService().delete('/transport/routes/${route['id']}');
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Route deleted successfully'),
              backgroundColor: _green),
        );
        _loadData();
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to delete route: $e'),
              backgroundColor: _red),
        );
      }
    }
  }

  Future<void> _duplicateRoute(dynamic route) async {
    try {
      final instituteId =
          ref.read(authProvider).userData?['institute_id']?.toString();
      // Fetch current stops
      final res = await ApiService()
          .get('/transport/routes/${route['id']}', useCache: false);
      final stops = res['data']?['stops'] as List? ?? [];

      final cleanStops = stops
          .map((s) => {
                "stop_name": s["stop_name"],
                "latitude": s["latitude"],
                "longitude": s["longitude"],
                "stop_order": s["stop_order"],
                "estimated_arrival": s["estimated_arrival"],
              })
          .toList();

      final payload = {
        "institute_id": instituteId,
        "route_code": '${route['route_code']}-DUP',
        "route_name": '${route['route_name']} (Copy)',
        "area_zone": route['area_zone'],
        "distance_km": route['distance_km'],
        "start_time": route['start_time'],
        "end_time": route['end_time'],
        "vehicle_id": route['vehicle_id'],
        "driver_id": route['driver_id'],
        "status": 'Draft',
        "stops": cleanStops
      };

      await ApiService().post('/transport/routes', payload);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Route duplicated successfully as Draft'),
            backgroundColor: _green),
      );
      _loadData();
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
            content: Text('Failed to duplicate route: $e'),
            backgroundColor: _red),
      );
    }
  }

  Future<void> _deleteStop(dynamic stop) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: Text('Delete Stop',
            style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
        content: Text(
            'Are you sure you want to delete ${stop['stop_code'] ?? 'this stop'} - ${stop['stop_name']}?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: _red, foregroundColor: Colors.white),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      try {
        final stopId = stop['id'];
        await ApiService().delete('/transport/stops/$stopId');
        if (!mounted) return;

        setState(() {
          _stops.removeWhere((s) => s['id'] == stopId);
          if (_selectedStop?['id'] == stopId) {
            _selectedStop = _stops.isNotEmpty ? _stops[0] : null;
          }
        });

        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Stop deleted successfully'),
              backgroundColor: _green),
        );

        _loadData();
        _loadStops();
        if (_selectedPreviewRoute != null) {
          _loadStopsPreviewRoute(_selectedPreviewRoute['id'].toString());
        }
      } catch (e) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to delete stop: $e'),
              backgroundColor: _red),
        );
      }
    }
  }

  void _showStopFormDialog(dynamic existing) {
    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    String? selectedRouteId;
    if (_routes.isNotEmpty) {
      if (existing != null) {
        final rawRouteId = existing['route_id']?.toString();
        final routeName = (existing['route_name'] ??
                existing['transport_routes']?['route_name'] ??
                '')
            .toString()
            .trim();

        if (rawRouteId != null &&
            _routes.any((r) => r['id']?.toString() == rawRouteId)) {
          selectedRouteId = rawRouteId;
        } else if (routeName.isNotEmpty) {
          final matchByName = _routes.firstWhere(
            (r) =>
                (r['route_name'] ?? '').toString().trim().toLowerCase() ==
                routeName.toLowerCase(),
            orElse: () => null,
          );
          if (matchByName != null) {
            selectedRouteId = matchByName['id']?.toString();
          }
        }
      }
      selectedRouteId ??= _routes[0]['id']?.toString();
    }

    double currentLat =
        double.tryParse(existing?['latitude']?.toString() ?? '') ?? 28.6139;
    double currentLng =
        double.tryParse(existing?['longitude']?.toString() ?? '') ?? 77.3590;

    final nameController =
        TextEditingController(text: existing?['stop_name'] ?? '');
    final codeController =
        TextEditingController(text: existing?['stop_code'] ?? '');
    final latController =
        TextEditingController(text: currentLat.toStringAsFixed(6));
    final lngController =
        TextEditingController(text: currentLng.toStringAsFixed(6));
    final orderController =
        TextEditingController(text: (existing?['stop_order'] ?? 1).toString());
    final timeController = TextEditingController(
        text: existing?['estimated_arrival'] ?? '06:30:00');
    final landmarkController =
        TextEditingController(text: existing?['landmark'] ?? '');
    final radiusController = TextEditingController(
        text: (existing?['radius_meters'] ?? 200).toString());
    final mapSearchController = TextEditingController();

    String stopType = existing?['stop_type'] ?? 'Pickup';
    String status = existing?['status'] ?? 'Active';

    String selectedAddress = existing?['landmark'] != null &&
            existing['landmark'].toString().isNotEmpty
        ? existing['landmark']
        : '';

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        final MapController dialogMapController = MapController();
        bool isSearching = false;
        List<Map<String, dynamic>> searchResults = [];

        return StatefulBuilder(
          builder: (context, setDialogState) {
            Timer? searchDebounceTimer;

            void updateLocation(double lat, double lng,
                {String? address,
                String? placeName,
                bool shouldMoveCamera = true}) {
              setDialogState(() {
                currentLat = lat;
                currentLng = lng;
                latController.text = lat.toStringAsFixed(6);
                lngController.text = lng.toStringAsFixed(6);
                if (address != null && address.isNotEmpty) {
                  selectedAddress = address;
                  landmarkController.text = address;
                  if (nameController.text.isEmpty &&
                      placeName != null &&
                      placeName.isNotEmpty) {
                    nameController.text = placeName;
                  }
                }
              });
              if (shouldMoveCamera) {
                try {
                  dialogMapController.move(LatLng(lat, lng), 15.5);
                } catch (_) {}
              }
            }

            Future<void> performReverseGeocode(double lat, double lng) async {
              try {
                final url = Uri.parse(
                  'https://nominatim.openstreetmap.org/reverse?format=json&lat=$lat&lon=$lng&addressdetails=1',
                );
                final res = await http.get(url, headers: {
                  'User-Agent': 'EduSHAMIIT-Admin/1.0 (com.edushamiit.admin)',
                }).timeout(const Duration(seconds: 4));
                if (res.statusCode == 200) {
                  final data = jsonDecode(res.body);
                  final addr = data['display_name'] ?? '$lat, $lng';
                  final name = data['name'] ??
                      data['address']?['suburb'] ??
                      data['address']?['neighbourhood'] ??
                      data['address']?['road'];
                  updateLocation(lat, lng,
                      address: addr, placeName: name, shouldMoveCamera: false);
                }
              } catch (_) {}
            }

            Future<void> performSearch(String query,
                {bool autoSelectTop = false}) async {
              final trimmedQuery = query.trim();
              if (trimmedQuery.isEmpty) return;
              setDialogState(() {
                isSearching = true;
              });

              final encodedQuery = Uri.encodeComponent(trimmedQuery);
              final List<Map<String, dynamic>> combinedResults = [];

              try {
                // Fire parallel multi-engine geocoding requests to Photon (Elasticsearch Geocoder) & Nominatim (OSM)
                final photonUrl = Uri.parse(
                    'https://photon.komoot.io/api/?q=$encodedQuery&limit=10');
                final nominatimUrl = Uri.parse(
                    'https://nominatim.openstreetmap.org/search?format=json&q=$encodedQuery&limit=10&addressdetails=1');

                final responses = await Future.wait([
                  http
                      .get(photonUrl,
                          headers: {'User-Agent': 'EduSHAMIIT-Admin/1.0'})
                      .timeout(const Duration(seconds: 4))
                      .catchError((_) => http.Response('', 500)),
                  http
                      .get(nominatimUrl, headers: {
                        'User-Agent':
                            'EduSHAMIIT-Admin/1.0 (com.edushamiit.admin)'
                      })
                      .timeout(const Duration(seconds: 4))
                      .catchError((_) => http.Response('', 500)),
                ]);

                final photonRes = responses[0];
                final nominatimRes = responses[1];

                // 1. Process Photon Elasticsearch Results (Fuzzy & Multi-word tolerant)
                if (photonRes.statusCode == 200 && photonRes.body.isNotEmpty) {
                  try {
                    final data = jsonDecode(photonRes.body);
                    final features = data['features'] as List? ?? [];
                    for (final feat in features) {
                      final props =
                          feat['properties'] as Map<String, dynamic>? ?? {};
                      final coords =
                          feat['geometry']?['coordinates'] as List? ?? [];
                      if (coords.length >= 2) {
                        final lon =
                            double.tryParse(coords[0].toString()) ?? 0.0;
                        final lat =
                            double.tryParse(coords[1].toString()) ?? 0.0;
                        final name = (props['name'] ?? '').toString();
                        final street = (props['street'] ?? '').toString();
                        final district =
                            (props['district'] ?? props['suburb'] ?? '')
                                .toString();
                        final city = (props['city'] ??
                                props['town'] ??
                                props['village'] ??
                                props['county'] ??
                                '')
                            .toString();
                        final state = (props['state'] ?? '').toString();
                        final country = (props['country'] ?? '').toString();

                        final parts = <String>[];
                        if (name.isNotEmpty) parts.add(name);
                        if (street.isNotEmpty) parts.add(street);
                        if (district.isNotEmpty && district != name)
                          parts.add(district);
                        if (city.isNotEmpty && city != name) parts.add(city);
                        if (state.isNotEmpty) parts.add(state);
                        if (country.isNotEmpty) parts.add(country);

                        final fullAddress = parts.join(', ');
                        final primaryTitle = name.isNotEmpty
                            ? name
                            : (city.isNotEmpty
                                ? city
                                : (parts.isNotEmpty
                                    ? parts.first
                                    : trimmedQuery));

                        if (lat != 0.0 && lon != 0.0) {
                          combinedResults.add({
                            'display_name': fullAddress,
                            'primary_title': primaryTitle,
                            'name': name,
                            'lat': lat,
                            'lon': lon,
                          });
                        }
                      }
                    }
                  } catch (_) {}
                }

                // 2. Process Nominatim OSM Results
                if (nominatimRes.statusCode == 200 &&
                    nominatimRes.body.isNotEmpty) {
                  try {
                    final List data = jsonDecode(nominatimRes.body);
                    for (final e in data) {
                      final String rawName = (e['name'] ?? '').toString();
                      final String display =
                          (e['display_name'] ?? '').toString();
                      final String primaryTitle = rawName.isNotEmpty
                          ? rawName
                          : display.split(',').first;
                      final lat = double.tryParse(e['lat'].toString()) ?? 0.0;
                      final lon = double.tryParse(e['lon'].toString()) ?? 0.0;

                      if (lat != 0.0 && lon != 0.0) {
                        combinedResults.add({
                          'display_name': display,
                          'primary_title': primaryTitle,
                          'name': rawName,
                          'lat': lat,
                          'lon': lon,
                        });
                      }
                    }
                  } catch (_) {}
                }

                // 3. Deduplicate by Lat/Lon distance (< 0.001 deg ~100m)
                final List<Map<String, dynamic>> deduped = [];
                for (final item in combinedResults) {
                  final double lat = item['lat'];
                  final double lon = item['lon'];
                  final bool isDuplicate = deduped.any((existing) {
                    final double dLat = (existing['lat'] - lat).abs();
                    final double dLon = (existing['lon'] - lon).abs();
                    return dLat < 0.001 && dLon < 0.001;
                  });
                  if (!isDuplicate) {
                    deduped.add(item);
                  }
                }

                final finalItems = deduped.take(8).toList();

                setDialogState(() {
                  searchResults = finalItems;
                  isSearching = false;
                });

                if (autoSelectTop && finalItems.isNotEmpty) {
                  final top = finalItems.first;
                  updateLocation(top['lat'], top['lon'],
                      address: top['display_name'],
                      placeName: top['primary_title'],
                      shouldMoveCamera: true);
                  performReverseGeocode(top['lat'], top['lon']);
                  setDialogState(() => searchResults = []);
                }
              } catch (_) {
                setDialogState(() => isSearching = false);
              }
            }

            final mediaSize = MediaQuery.sizeOf(context);
            final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
            final isMobileDlg = mediaSize.width < 800;
            final dialogWidth = isMobileDlg
                ? mediaSize.width
                : (mediaSize.width > 1200 ? 1100.0 : (mediaSize.width * 0.92));
            final availH = (mediaSize.height - kbBottom - 24).clamp(260.0, 900.0);
            final dialogHeight = isMobileDlg
                ? (kbBottom > 0 ? availH : mediaSize.height * 0.92)
                : availH.clamp(280.0, 720.0);

            return Dialog(
              insetPadding: isMobileDlg
                  ? EdgeInsets.symmetric(
                      horizontal: 8, vertical: kbBottom > 0 ? 8 : 16)
                  : const ResponsiveInsetPadding(maxWidth: 1120),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              clipBehavior: Clip.antiAlias,
              child: Container(
                width: dialogWidth,
                height: dialogHeight,
                color: _cardBg,
                child: Column(
                  children: [
                    // Header
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobileDlg ? 16 : 24,
                        vertical: isMobileDlg ? 12 : 16,
                      ),
                      decoration: BoxDecoration(
                        color: _cardBg,
                        border: Border(bottom: BorderSide(color: _border)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isEdit
                                      ? 'Edit Stop Details'
                                      : 'Add / Edit Stop Location',
                                  style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: isMobileDlg ? 16 : 18,
                                    color: _textPrimary,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  'Tap map or drag pin to select stop location, or search below.',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                      fontSize: 11.5, color: _textSecondary),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            onPressed: () => Navigator.pop(ctx),
                            icon: Icon(Icons.close, color: _textSecondary),
                          ),
                        ],
                      ),
                    ),

                    // Body: Responsive Split (Map Picker + Form)
                    Expanded(
                      child: Builder(
                        builder: (context) {
                          final mapPicker = Container(
                            color: _bg,
                            child: Column(
                              children: [
                                // Map Search Bar with Smart Google-style Typeahead
                                Padding(
                                  padding: EdgeInsets.all(isMobileDlg ? 8 : 12),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Container(
                                          decoration: BoxDecoration(
                                            color: _cardBg,
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(color: _border),
                                            boxShadow: [
                                              BoxShadow(
                                                  color: Colors.black
                                                      .withValues(alpha: 0.05),
                                                  blurRadius: 4,
                                                  offset: const Offset(0, 2)),
                                            ],
                                          ),
                                          child: TextField(
                                            controller: mapSearchController,
                                            style: GoogleFonts.inter(
                                                fontSize: 13,
                                                color: _textPrimary),
                                            onChanged: (val) {
                                              searchDebounceTimer?.cancel();
                                              if (val.trim().length >= 2) {
                                                setDialogState(
                                                    () => isSearching = true);
                                                searchDebounceTimer = Timer(
                                                    const Duration(
                                                        milliseconds: 300), () {
                                                  performSearch(val,
                                                      autoSelectTop: false);
                                                });
                                              } else {
                                                setDialogState(() {
                                                  searchResults = [];
                                                  isSearching = false;
                                                });
                                              }
                                            },
                                            onSubmitted: (q) => performSearch(q,
                                                autoSelectTop: true),
                                            decoration: InputDecoration(
                                              hintText:
                                                  'Search location (e.g. Sector 62)...',
                                              hintStyle: GoogleFonts.inter(
                                                  fontSize: 12.5, color: _gray),
                                              prefixIcon: const Icon(
                                                  Icons.search,
                                                  size: 18,
                                                  color: _accent),
                                              suffixIcon: isSearching
                                                  ? const Padding(
                                                      padding:
                                                          EdgeInsets.all(10),
                                                      child: SizedBox(
                                                          width: 14,
                                                          height: 14,
                                                          child:
                                                              CircularProgressIndicator(
                                                                  strokeWidth:
                                                                      2)))
                                                  : (mapSearchController
                                                          .text.isNotEmpty
                                                      ? IconButton(
                                                          icon: const Icon(
                                                              Icons.clear,
                                                              size: 16),
                                                          onPressed: () =>
                                                              setDialogState(
                                                                  () {
                                                                mapSearchController
                                                                    .clear();
                                                                searchResults =
                                                                    [];
                                                              }))
                                                      : null),
                                              border: InputBorder.none,
                                              contentPadding:
                                                  const EdgeInsets.symmetric(
                                                      vertical: 10,
                                                      horizontal: 10),
                                            ),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      ElevatedButton(
                                        onPressed: () => performSearch(
                                            mapSearchController.text,
                                            autoSelectTop: true),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: _accent,
                                          foregroundColor: Colors.white,
                                          padding: EdgeInsets.symmetric(
                                              horizontal: isMobileDlg ? 12 : 16,
                                              vertical: 12),
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8)),
                                        ),
                                        child: isMobileDlg
                                            ? const Icon(Icons.search, size: 18)
                                            : const Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(Icons.search, size: 16),
                                                  SizedBox(width: 6),
                                                  Text('Search'),
                                                ],
                                              ),
                                      ),
                                    ],
                                  ),
                                ),

                                if (searchResults.isNotEmpty)
                                  Container(
                                    constraints:
                                        const BoxConstraints(maxHeight: 150),
                                    margin: const EdgeInsets.symmetric(
                                        horizontal: 10),
                                    decoration: BoxDecoration(
                                      color: _cardBg,
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(color: _border),
                                      boxShadow: [
                                        BoxShadow(
                                            color: Colors.black
                                                .withValues(alpha: 0.12),
                                            blurRadius: 10,
                                            offset: const Offset(0, 4))
                                      ],
                                    ),
                                    child: Material(
                                      color: Colors.transparent,
                                      borderRadius: BorderRadius.circular(10),
                                      clipBehavior: Clip.antiAlias,
                                      child: ListView.separated(
                                        shrinkWrap: true,
                                        itemCount: searchResults.length,
                                        separatorBuilder: (ctx, i) =>
                                            Divider(height: 1, color: _border),
                                        itemBuilder: (context, idx) {
                                          final item = searchResults[idx];
                                          return ListTile(
                                            dense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                                    horizontal: 12,
                                                    vertical: 2),
                                            leading: Container(
                                              padding: const EdgeInsets.all(6),
                                              decoration: BoxDecoration(
                                                  color: _accent.withValues(
                                                      alpha: 0.08),
                                                  shape: BoxShape.circle),
                                              child: const Icon(
                                                  Icons.location_on,
                                                  size: 16,
                                                  color: _accent),
                                            ),
                                            title: Text(item['primary_title'],
                                                style: GoogleFonts.inter(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.bold,
                                                    color: _textPrimary),
                                                overflow:
                                                    TextOverflow.ellipsis),
                                            subtitle: Text(item['display_name'],
                                                style: GoogleFonts.inter(
                                                    fontSize: 10,
                                                    color: _textSecondary),
                                                maxLines: 1,
                                                overflow:
                                                    TextOverflow.ellipsis),
                                            onTap: () {
                                              mapSearchController.text =
                                                  item['display_name'];
                                              updateLocation(
                                                  item['lat'], item['lon'],
                                                  address: item['display_name'],
                                                  placeName:
                                                      item['primary_title'],
                                                  shouldMoveCamera: true);
                                              performReverseGeocode(
                                                  item['lat'], item['lon']);
                                              setDialogState(() {
                                                searchResults = [];
                                              });
                                            },
                                          );
                                        },
                                      ),
                                    ),
                                  ),

                                Expanded(
                                  child: Stack(
                                    children: [
                                      FlutterMap(
                                        mapController: dialogMapController,
                                        options: MapOptions(
                                          initialCenter:
                                              LatLng(currentLat, currentLng),
                                          initialZoom: 15.0,
                                          interactionOptions:
                                              const InteractionOptions(
                                            flags: InteractiveFlag.all,
                                          ),
                                          onPositionChanged:
                                              (position, hasGesture) {
                                            if (hasGesture) {
                                              setDialogState(() {
                                                currentLat =
                                                    position.center.latitude;
                                                currentLng =
                                                    position.center.longitude;
                                                latController.text = currentLat
                                                    .toStringAsFixed(6);
                                                lngController.text = currentLng
                                                    .toStringAsFixed(6);
                                              });
                                            }
                                          },
                                          onMapEvent: (event) {
                                            if (event is MapEventMoveEnd) {
                                              performReverseGeocode(
                                                  currentLat, currentLng);
                                            }
                                          },
                                          onTap: (tapPosition, point) {
                                            updateLocation(
                                                point.latitude, point.longitude,
                                                shouldMoveCamera: true);
                                            performReverseGeocode(
                                                point.latitude,
                                                point.longitude);
                                          },
                                        ),
                                        children: [
                                          TileLayer(
                                            urlTemplate: kOsmTileUrlTemplate,
                                            userAgentPackageName:
                                                'com.edushamiit.admin',
                                            maxZoom: 19,
                                            tileProvider:
                                                CancellableNetworkTileProvider(),
                                          ),
                                        ],
                                      ),
                                      Center(
                                        child: IgnorePointer(
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 10,
                                                        vertical: 6),
                                                decoration: BoxDecoration(
                                                  color: _cardBg,
                                                  borderRadius:
                                                      BorderRadius.circular(8),
                                                  boxShadow: [
                                                    BoxShadow(
                                                        color: Colors.black
                                                            .withValues(
                                                                alpha: 0.18),
                                                        blurRadius: 8,
                                                        offset:
                                                            const Offset(0, 3)),
                                                  ],
                                                  border: Border.all(
                                                      color: _accent.withValues(
                                                          alpha: 0.3)),
                                                ),
                                                child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        const Icon(
                                                            Icons.stars_rounded,
                                                            size: 12,
                                                            color: _accent),
                                                        const SizedBox(
                                                            width: 4),
                                                        Text(
                                                            'Selected Location',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _accent)),
                                                      ],
                                                    ),
                                                    const SizedBox(height: 2),
                                                    SizedBox(
                                                      width: 170,
                                                      child: Text(
                                                          selectedAddress,
                                                          style: GoogleFonts.inter(
                                                              fontSize: 9,
                                                              color:
                                                                  _textPrimary),
                                                          maxLines: 2,
                                                          overflow: TextOverflow
                                                              .ellipsis),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              const SizedBox(height: 4),
                                              const Icon(Icons.location_on,
                                                  size: 40, color: _accent),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Positioned(
                                        right: 10,
                                        bottom: 10,
                                        child: Column(
                                          children: [
                                            FloatingActionButton.small(
                                              heroTag: 'dialogRecenter',
                                              onPressed: () {
                                                try {
                                                  dialogMapController.move(
                                                      LatLng(currentLat,
                                                          currentLng),
                                                      16.0);
                                                  performReverseGeocode(
                                                      currentLat, currentLng);
                                                } catch (_) {}
                                              },
                                              backgroundColor: _cardBg,
                                              foregroundColor: _accent,
                                              child: const Icon(
                                                  Icons.my_location,
                                                  size: 18),
                                            ),
                                            const SizedBox(height: 6),
                                            FloatingActionButton.small(
                                              heroTag: 'dialogZoomIn',
                                              onPressed: () {
                                                try {
                                                  final zoom =
                                                      dialogMapController
                                                              .camera.zoom +
                                                          1;
                                                  dialogMapController.move(
                                                      LatLng(currentLat,
                                                          currentLng),
                                                      zoom);
                                                } catch (_) {}
                                              },
                                              backgroundColor: _cardBg,
                                              foregroundColor: _textPrimary,
                                              child: const Icon(Icons.add,
                                                  size: 18),
                                            ),
                                            const SizedBox(height: 6),
                                            FloatingActionButton.small(
                                              heroTag: 'dialogZoomOut',
                                              onPressed: () {
                                                try {
                                                  final zoom =
                                                      dialogMapController
                                                              .camera.zoom -
                                                          1;
                                                  dialogMapController.move(
                                                      LatLng(currentLat,
                                                          currentLng),
                                                      zoom);
                                                } catch (_) {}
                                              },
                                              backgroundColor: _cardBg,
                                              foregroundColor: _textPrimary,
                                              child: const Icon(Icons.remove,
                                                  size: 18),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: _cardBg,
                                    border:
                                        Border(top: BorderSide(color: _border)),
                                  ),
                                  child: Wrap(
                                    alignment: WrapAlignment.spaceBetween,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    spacing: 10,
                                    runSpacing: 6,
                                    children: [
                                      ConstrainedBox(
                                        constraints: BoxConstraints(
                                            maxWidth: isMobileDlg ? 210 : 280),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              selectedAddress,
                                              style: GoogleFonts.inter(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w600,
                                                  color: _textPrimary),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            Text(
                                              '${currentLat.toStringAsFixed(4)}° N, ${currentLng.toStringAsFixed(4)}° E',
                                              style: GoogleFonts.inter(
                                                  fontSize: 10.5,
                                                  fontWeight: FontWeight.bold,
                                                  color: _accent),
                                            ),
                                          ],
                                        ),
                                      ),
                                      ElevatedButton.icon(
                                        onPressed: () {
                                          performReverseGeocode(
                                              currentLat, currentLng);
                                          ScaffoldMessenger.of(context)
                                              .showSnackBar(
                                            SnackBar(
                                                content: Text(
                                                    'Stop location updated: $selectedAddress'),
                                                backgroundColor: _accent,
                                                duration:
                                                    const Duration(seconds: 2)),
                                          );
                                        },
                                        icon: const Icon(
                                            Icons.check_circle_outline,
                                            size: 15),
                                        label: const Text('Use Pin'),
                                        style: ElevatedButton.styleFrom(
                                          backgroundColor: _accent,
                                          foregroundColor: Colors.white,
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 12, vertical: 8),
                                          shape: RoundedRectangleBorder(
                                              borderRadius:
                                                  BorderRadius.circular(8)),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );

                          final formPanel = SingleChildScrollView(
                            padding: EdgeInsets.all(isMobileDlg ? 14 : 20),
                            child: Form(
                              key: formKey,
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text('Stop Details & Configuration',
                                      style: GoogleFonts.inter(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 14,
                                          color: _textPrimary)),
                                  const SizedBox(height: 16),
                                  AppSearchableDropdownFormField<
                                      String>.fromMenuItems(
                                    initialValue: (selectedRouteId != null &&
                                            _routes.any((r) =>
                                                r['id'].toString() ==
                                                selectedRouteId))
                                        ? selectedRouteId
                                        : null,
                                    decoration: const InputDecoration(
                                        labelText: 'Select Route *',
                                        border: OutlineInputBorder()),
                                    items: _routes
                                        .map((r) => DropdownMenuItem<String>(
                                            value: r['id'].toString(),
                                            child: Text(r['route_name'])))
                                        .toList(),
                                    onChanged: (val) => setDialogState(
                                        () => selectedRouteId = val),
                                    validator: (val) =>
                                        val == null ? 'Required' : null,
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: nameController,
                                    decoration: const InputDecoration(
                                        labelText: 'Stop Name *',
                                        border: OutlineInputBorder(),
                                        hintText: 'e.g. Sector 62 Main Gate'),
                                    validator: (val) =>
                                        val == null || val.isEmpty
                                            ? 'Required'
                                            : null,
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: codeController,
                                    decoration: const InputDecoration(
                                        labelText: 'Stop Code (optional)',
                                        border: OutlineInputBorder(),
                                        hintText: 'e.g. ST-001'),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextFormField(
                                          controller: latController,
                                          readOnly: true,
                                          decoration: const InputDecoration(
                                              labelText: 'Latitude *',
                                              border: OutlineInputBorder(),
                                              suffixIcon: Icon(
                                                  Icons.lock_outline,
                                                  size: 16)),
                                          validator: (val) =>
                                              val == null || val.isEmpty
                                                  ? 'Required'
                                                  : null,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: TextFormField(
                                          controller: lngController,
                                          readOnly: true,
                                          decoration: const InputDecoration(
                                              labelText: 'Longitude *',
                                              border: OutlineInputBorder(),
                                              suffixIcon: Icon(
                                                  Icons.lock_outline,
                                                  size: 16)),
                                          validator: (val) =>
                                              val == null || val.isEmpty
                                                  ? 'Required'
                                                  : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: TextFormField(
                                          controller: orderController,
                                          decoration: const InputDecoration(
                                              labelText:
                                                  'Stop Order / Sequence *',
                                              border: OutlineInputBorder()),
                                          keyboardType: TextInputType.number,
                                          validator: (val) =>
                                              val == null || val.isEmpty
                                                  ? 'Required'
                                                  : null,
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: TextFormField(
                                          controller: timeController,
                                          decoration: const InputDecoration(
                                              labelText: 'Estimated Time *',
                                              border: OutlineInputBorder(),
                                              hintText: 'HH:MM:SS'),
                                          validator: (val) =>
                                              val == null || val.isEmpty
                                                  ? 'Required'
                                                  : null,
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  AppSearchableDropdownFormField<
                                      String>.fromMenuItems(
                                    initialValue: [
                                      'Pickup',
                                      'Drop',
                                      'Pickup & Drop'
                                    ].contains(stopType)
                                        ? stopType
                                        : 'Pickup',
                                    decoration: const InputDecoration(
                                        labelText: 'Stop Type *',
                                        border: OutlineInputBorder()),
                                    items: SystemLookupService.instance.cachedLabels('ROUTE_TRIP_TYPE', platformMode: false, fallback: const ['Pickup', 'Drop', 'Pickup & Drop'])
                                        .map((t) => DropdownMenuItem(
                                            value: t, child: Text(t)))
                                        .toList(),
                                    onChanged: (val) =>
                                        setDialogState(() => stopType = val!),
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: landmarkController,
                                    decoration: const InputDecoration(
                                        labelText: 'Landmark / Area',
                                        border: OutlineInputBorder()),
                                  ),
                                  const SizedBox(height: 12),
                                  TextFormField(
                                    controller: radiusController,
                                    decoration: const InputDecoration(
                                        labelText: 'Geofence Radius (meters) *',
                                        border: OutlineInputBorder()),
                                    keyboardType: TextInputType.number,
                                    validator: (val) =>
                                        val == null || val.isEmpty
                                            ? 'Required'
                                            : null,
                                  ),
                                  const SizedBox(height: 12),
                                  AppSearchableDropdownFormField<
                                      String>.fromMenuItems(
                                    initialValue: [
                                      'Active',
                                      'Inactive',
                                      'Deleted'
                                    ].contains(status)
                                        ? status
                                        : 'Active',
                                    decoration: const InputDecoration(
                                        labelText: 'Status *',
                                        border: OutlineInputBorder()),
                                    items: SystemLookupService.instance.cachedLabels('ROUTE_STATUS', platformMode: false, fallback: const ['Active', 'Inactive', 'Deleted'])
                                        .map((s) => DropdownMenuItem(
                                            value: s, child: Text(s)))
                                        .toList(),
                                    onChanged: (val) =>
                                        setDialogState(() => status = val!),
                                  ),
                                ],
                              ),
                            ),
                          );

                          if (isMobileDlg) {
                            return Column(
                              children: [
                                SizedBox(height: 280, child: mapPicker),
                                Divider(height: 1, color: _border),
                                Expanded(child: formPanel),
                              ],
                            );
                          }
                          return Row(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Expanded(flex: 6, child: mapPicker),
                              VerticalDivider(width: 1, color: _border),
                              Expanded(flex: 5, child: formPanel),
                            ],
                          );
                        },
                      ),
                    ),

                    // Dialog Footer Actions
                    Container(
                      padding: EdgeInsets.symmetric(
                        horizontal: isMobileDlg ? 14 : 24,
                        vertical: isMobileDlg ? 10 : 14,
                      ),
                      decoration: BoxDecoration(
                        color: _cardBg,
                        border: Border(top: BorderSide(color: _border)),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          OutlinedButton(
                            onPressed: () => Navigator.pop(ctx),
                            style: OutlinedButton.styleFrom(
                              padding: EdgeInsets.symmetric(
                                horizontal: isMobileDlg ? 16 : 24,
                                vertical: isMobileDlg ? 10 : 14,
                              ),
                            ),
                            child: const Text('Cancel'),
                          ),
                          const SizedBox(width: 10),
                          ElevatedButton(
                            onPressed: () async {
                              if (formKey.currentState!.validate()) {
                                final instituteId = ref
                                    .read(authProvider)
                                    .userData?['institute_id']
                                    ?.toString();
                                final payload = {
                                  "institute_id": instituteId,
                                  "route_id": selectedRouteId,
                                  "stop_name": nameController.text,
                                  "stop_code": codeController.text.isEmpty
                                      ? null
                                      : codeController.text,
                                  "latitude":
                                      double.tryParse(latController.text) ??
                                          currentLat,
                                  "longitude":
                                      double.tryParse(lngController.text) ??
                                          currentLng,
                                  "stop_order":
                                      int.tryParse(orderController.text) ?? 1,
                                  "estimated_arrival": timeController.text,
                                  "stop_type": stopType,
                                  "landmark": landmarkController.text.isEmpty
                                      ? null
                                      : landmarkController.text,
                                  "radius_meters":
                                      int.tryParse(radiusController.text) ??
                                          200,
                                  "status": status
                                };

                                try {
                                  if (isEdit) {
                                    await ApiService().put(
                                        '/transport/stops/${existing['id']}',
                                        payload);
                                  } else {
                                    await ApiService()
                                        .post('/transport/stops', payload);
                                  }
                                  if (ctx.mounted) Navigator.pop(ctx);
                                  if (!mounted) return;
                                  _loadData();
                                  _loadStops();
                                  if (_selectedPreviewRoute != null) {
                                    _loadStopsPreviewRoute(
                                        _selectedPreviewRoute['id']);
                                  }
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content: Text(isEdit
                                            ? 'Stop updated successfully'
                                            : 'Stop created successfully'),
                                        backgroundColor: _green),
                                  );
                                } catch (e) {
                                  if (mounted) {
                                    ScaffoldMessenger.of(context).showSnackBar(
                                      SnackBar(
                                          content:
                                              Text('Failed to save stop: $e'),
                                          backgroundColor: _red),
                                    );
                                  }
                                }
                              }
                            },
                            style: ElevatedButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 28, vertical: 14),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                            child:
                                Text(isEdit ? 'Save Changes' : 'Create Stop'),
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

  static const List<String> _routeTabPermKeys = [
    'bus_tracking.screen.routes.tab.overview.view',
    'bus_tracking.screen.routes.tab.live_tracking.view',
    'bus_tracking.screen.routes.tab.routes.view',
    'bus_tracking.screen.routes.tab.stops.view',
    'bus_tracking.screen.routes.tab.passenger_assignment.view',
    'bus_tracking.screen.routes.tab.reports.view',
  ];

  Widget _buildTabBar() {
    final perm = ref.watch(permissionProvider);
    final visible = [
      for (int i = 0; i < _routeTabPermKeys.length; i++)
        if (perm.isSystemRoot || perm.canViewTab(_routeTabPermKeys[i])) i,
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
      _buildTabItem(Icons.grid_view_outlined, 'Overview'),
      _buildTabItem(Icons.my_location_rounded, 'Live Tracking'),
      _buildTabItem(Icons.alt_route_rounded, 'Routes'),
      _buildTabItem(Icons.place_rounded, 'Stops'),
      _buildTabItem(Icons.badge_outlined, 'Passenger Assignment'),
      _buildTabItem(Icons.assessment_outlined, 'Reports'),
    ];
    final currentPos = safeVisible.indexOf(_tabController.index);
    final activePos = currentPos >= 0 ? currentPos : 0;

    return DefaultTabController(
      key: ValueKey('route_tabs_${safeVisible.join("_")}_$activePos'),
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
                updateTabUrl('/admin/route-management', index);
                dispatchTabChanged();
              }
            },
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: EdgeInsets.zero,
            labelColor: Theme.of(context).colorScheme.primary,
            unselectedLabelColor: _textSecondary,
            indicatorColor: Theme.of(context).colorScheme.primary,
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

  Widget _buildTabContent() {
    final activeIdx = _tabController.index.clamp(0, 5);
    _visitedTabs.add(activeIdx);

    return IndexedStack(
      index: activeIdx,
      children: [
        _visitedTabs.contains(0)
            ? _buildOverviewTab()
            : const SizedBox.shrink(),
        _visitedTabs.contains(1)
            ? _buildLiveTrackingTab()
            : const SizedBox.shrink(),
        _visitedTabs.contains(2)
            ? _buildRouteManagementTab()
            : const SizedBox.shrink(),
        _visitedTabs.contains(3) ? _buildStopsTab() : const SizedBox.shrink(),
        _visitedTabs.contains(4)
            ? _buildStudentAssignmentTab()
            : const SizedBox.shrink(),
        _visitedTabs.contains(5)
            ? _buildRouteReportsTab()
            : const SizedBox.shrink(),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_isLoading) {
      return Scaffold(
        backgroundColor: _bg,
        body: const Center(child: CircularProgressIndicator(color: _accent)),
      );
    }

    final isMobile = MediaQuery.of(context).size.width < 768;
    final horizontalPad = isMobile ? 12.0 : 24.0;

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header Row
            Padding(
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                isMobile ? 44 : 24,
                horizontalPad,
                0,
              ),
              child: _buildHeader(isMobile: isMobile),
            ),
            SizedBox(height: isMobile ? 10 : 20),

            // Navigation TabBar Card
            Padding(
              padding: EdgeInsets.symmetric(horizontal: horizontalPad),
              child: _buildTabBar(),
            ),
            SizedBox(height: isMobile ? 10 : 16),

            // Active Tab view
            Expanded(
              child: _buildTabContent(),
            ),
          ],
        ),
      ),
    );
  }

  void _openBulkTransferDialog() {
    final initialKey = _tabController.index == 3 ? 'stops' : 'routes';
    showDialog(
      context: context,
      builder: (_) => BulkDataTransferDialog(
        title: 'Routes & Stops — Bulk Upload & Export',
        subtitle:
            'Download templates, import bus routes or stops, and export transport schedules tagged to your institute.',
        icon: Icons.alt_route_rounded,
        accentColor: _accent,
        initialEntityKey: initialKey,
        entities: const [
          BulkTransferEntityConfig(
            key: 'routes',
            label: 'Bus Routes',
            templateEndpoint: '/transport/bulk/template',
            uploadEndpoint: '/transport/bulk-import/upload',
            exportEndpoint: '/transport/bulk/export',
            templateBaseFileName: 'transport_routes_template',
            exportBaseFileName: 'transport_routes_export',
            extraFormFields: {'entity': 'routes'},
            extraExportQuery: {'entity': 'routes'},
            sampleCsvText:
                'Route Code,Route Name,Area Zone,Distance KM,Start Time,End Time,Vehicle No,Status\nRT-NORTH-01,North Campus Express,North Zone,18.5,07:15,08:25,KA01-EDU-1001,Active',
          ),
          BulkTransferEntityConfig(
            key: 'stops',
            label: 'Route Stops',
            templateEndpoint: '/transport/bulk/template',
            uploadEndpoint: '/transport/bulk-import/upload',
            exportEndpoint: '/transport/bulk/export',
            templateBaseFileName: 'transport_stops_template',
            exportBaseFileName: 'transport_stops_export',
            extraFormFields: {'entity': 'stops'},
            extraExportQuery: {'entity': 'stops'},
            sampleCsvText:
                'Route Code,Stop Code,Stop Name,Stop Order,Stop Type,Landmark,Latitude,Longitude,Estimated Arrival,Radius Meters,Status\nRT-NORTH-01,STP-01,City Center Gate,1,Pickup,Near Metro Exit 2,12.9716,77.5946,07:25,200,Active',
          ),
        ],
        onImportSuccess: () {
          _loadTabIfNeeded(1, forceReload: true);
          _loadStops();
        },
      ),
    );
  }

  void _openFullscreenOsmMap({
    required String title,
    String? subtitle,
    required LatLng initialCenter,
    required List<LatLng> polylinePoints,
    required List<Marker> markers,
    List<LatLng> fitPoints = const [],
    Widget? bottomCard,
  }) {
    final fsController = MapController();
    showDialog(
      context: context,
      useSafeArea: false,
      builder: (ctx) => Dialog(
        insetPadding: EdgeInsets.zero,
        backgroundColor: _bg,
        child: Stack(
          children: [
            FlutterMap(
              mapController: fsController,
              options: MapOptions(
                initialCenter: initialCenter,
                initialZoom: 13.8,
                interactionOptions:
                    const InteractionOptions(flags: InteractiveFlag.all),
                onMapReady: () {
                  if (fitPoints.length >= 2) {
                    try {
                      fsController.fitCamera(
                        CameraFit.bounds(
                          bounds: LatLngBounds.fromPoints(fitPoints),
                          padding: const EdgeInsets.fromLTRB(40, 100, 40, 120),
                        ),
                      );
                    } catch (_) {}
                  }
                },
              ),
              children: [
                TileLayer(
                  urlTemplate: kOsmTileUrlTemplate,
                  userAgentPackageName: 'com.edushamiit.admin',
                  maxZoom: 19,
                  tileProvider: CancellableNetworkTileProvider(),
                ),
                if (polylinePoints.length >= 2)
                  PolylineLayer(
                    polylines: [
                      Polyline(
                        points: polylinePoints,
                        strokeWidth: 4.5,
                        color: _accent,
                      ),
                    ],
                  ),
                MarkerLayer(markers: markers),
              ],
            ),

            // Top Floating Bar
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    decoration: BoxDecoration(
                      color: _cardBg.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _border),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.14),
                          blurRadius: 12,
                          offset: const Offset(0, 4),
                        ),
                      ],
                    ),
                    child: Row(
                      children: [
                        IconButton(
                          onPressed: () => Navigator.pop(ctx),
                          icon: Icon(Icons.arrow_back_rounded,
                              color: _textPrimary, size: 20),
                          padding: EdgeInsets.zero,
                          constraints:
                              const BoxConstraints(minWidth: 34, minHeight: 34),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: _textPrimary,
                                ),
                              ),
                              if (subtitle != null && subtitle.isNotEmpty)
                                Text(
                                  subtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),

            // Bottom-Right Map Controls
            Positioned(
              right: 12,
              bottom: bottomCard != null ? 130 : 24,
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (fitPoints.length >= 2) ...[
                      FloatingActionButton.small(
                        heroTag: 'rmFsFit',
                        onPressed: () {
                          try {
                            fsController.fitCamera(
                              CameraFit.bounds(
                                bounds: LatLngBounds.fromPoints(fitPoints),
                                padding:
                                    const EdgeInsets.fromLTRB(40, 100, 40, 120),
                              ),
                            );
                          } catch (_) {}
                        },
                        backgroundColor: _cardBg,
                        foregroundColor: _accent,
                        child: const Icon(Icons.zoom_out_map_rounded, size: 18),
                      ),
                      const SizedBox(height: 8),
                    ],
                    FloatingActionButton.small(
                      heroTag: 'rmFsRecenter',
                      onPressed: () {
                        try {
                          fsController.move(initialCenter, 14.5);
                        } catch (_) {}
                      },
                      backgroundColor: _cardBg,
                      foregroundColor: _accent,
                      child: const Icon(Icons.my_location_rounded, size: 18),
                    ),
                    const SizedBox(height: 8),
                    FloatingActionButton.small(
                      heroTag: 'rmFsZoomIn',
                      onPressed: () {
                        fsController.move(
                          fsController.camera.center,
                          (fsController.camera.zoom + 1.0).clamp(3.0, 18.5),
                        );
                      },
                      backgroundColor: _cardBg,
                      foregroundColor: _textPrimary,
                      child: const Icon(Icons.add_rounded, size: 18),
                    ),
                    const SizedBox(height: 6),
                    FloatingActionButton.small(
                      heroTag: 'rmFsZoomOut',
                      onPressed: () {
                        fsController.move(
                          fsController.camera.center,
                          (fsController.camera.zoom - 1.0).clamp(3.0, 18.5),
                        );
                      },
                      backgroundColor: _cardBg,
                      foregroundColor: _textPrimary,
                      child: const Icon(Icons.remove_rounded, size: 18),
                    ),
                  ],
                ),
              ),
            ),

            if (bottomCard != null)
              Positioned(
                left: 12,
                right: 12,
                bottom: 12,
                child: SafeArea(top: false, child: bottomCard),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildHeader({bool isMobile = false}) {
    String title = 'Overview';
    String desc =
        'Get a real-time overview of your entire route operations and performance.';

    switch (_tabController.index) {
      case 0:
        title = 'Overview';
        desc =
            'Get a real-time overview of your entire route operations and performance.';
        break;
      case 1:
        title = 'Live Tracking';
        desc = 'Real-time GPS vehicle location tracking and route telemetry.';
        break;
      case 2:
        title = 'Routes';
        desc = 'Create, manage and monitor all routes, stops and schedules.';
        break;
      case 3:
        title = 'Stops';
        desc = 'Manage bus stop locations, pickup points, and sequence orders.';
        break;
      case 4:
        title = 'Passenger Assignment';
        desc =
            'Assign passengers to stops for route: ${_saSelectedRoute?['route_name'] ?? 'Select Route'}';
        break;
      case 5:
        title = 'Reports';
        desc =
            'Comprehensive route analytics, delay metrics, and distance logs.';
        break;
    }

    final now = DateTime.now();
    final dateStr = 'Today, ${now.day} ${_getMonthName(now.month)} ${now.year}';
    final isBulkAdmin = ref.watch(isBulkAdminProvider);

    if (isMobile) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 18,
                    fontWeight: FontWeight.w700,
                    color: _textPrimary,
                  ),
                ),
                Text(
                  desc,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 11,
                    color: _textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (isBulkAdmin)
            IconButton(
              tooltip: 'Bulk Upload / Export',
              onPressed: _openBulkTransferDialog,
              icon: const Icon(Icons.cloud_upload_outlined,
                  size: 19, color: _accent),
              style: IconButton.styleFrom(
                backgroundColor: _cardBg,
                side: BorderSide(color: _border),
                padding: const EdgeInsets.all(8),
                minimumSize: const Size(36, 36),
              ),
            ),
          const SizedBox(width: 6),
          InkWell(
            onTap: _openChangeRequestsDialog,
            borderRadius: BorderRadius.circular(8),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: _accent.withValues(alpha: 0.4)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Badge(
                    isLabelVisible: _pendingChangeRequestsCount > 0,
                    label: Text('$_pendingChangeRequestsCount'),
                    child: const Icon(Icons.swap_horiz_rounded,
                        size: 16, color: _accent),
                  ),
                  const SizedBox(width: 4),
                  Text(
                    'Requests',
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: _accent),
                  ),
                ],
              ),
            ),
          ),
        ],
      );
    }

    final titleColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: GoogleFonts.inter(
            fontSize: 22,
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
    );

    final bulkButton = isBulkAdmin
        ? OutlinedButton.icon(
            onPressed: _openBulkTransferDialog,
            icon: const Icon(Icons.cloud_upload_outlined,
                size: 15, color: _accent),
            label: Text(
              'Bulk Upload / Templates',
              style: GoogleFonts.inter(
                  fontSize: 12, fontWeight: FontWeight.w600, color: _accent),
            ),
            style: OutlinedButton.styleFrom(
              side: const BorderSide(color: _accent),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            ),
          )
        : null;

    final changeRequestsButton = OutlinedButton.icon(
      onPressed: _openChangeRequestsDialog,
      icon: Badge(
        isLabelVisible: _pendingChangeRequestsCount > 0,
        label: Text('$_pendingChangeRequestsCount'),
        child: const Icon(Icons.swap_horiz_rounded, size: 15, color: _accent),
      ),
      label: Text(
        'Change Requests',
        style: GoogleFonts.inter(
            fontSize: 12, fontWeight: FontWeight.w600, color: _accent),
      ),
      style: OutlinedButton.styleFrom(
        side: const BorderSide(color: _accent),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      ),
    );

    final dateBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.calendar_today_rounded, size: 14, color: _textSecondary),
          const SizedBox(width: 8),
          Text(
            dateStr,
            style: GoogleFonts.inter(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: _textPrimary,
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.keyboard_arrow_down_rounded,
              size: 16, color: _textSecondary),
        ],
      ),
    );

    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: titleColumn),
        const SizedBox(width: 12),
        Flexible(
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              if (bulkButton != null) bulkButton,
              changeRequestsButton,
              dateBadge,
            ],
          ),
        ),
      ],
    );
  }

  // --- 1. OVERVIEW TAB ---
  // --- 1. OVERVIEW TAB HELPERS & COMPONENT IMPLEMENTATION ---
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

  String _extractArea(Map<String, dynamic> r) {
    if (r['area_zone'] != null && r['area_zone'].toString().isNotEmpty) {
      return r['area_zone'].toString();
    }
    if (r['area'] != null && r['area'].toString().isNotEmpty) {
      return r['area'].toString();
    }
    if (r['start_location'] != null &&
        r['start_location'].toString().isNotEmpty) {
      return r['start_location'].toString();
    }
    final name = (r['route_name'] ?? '').toString();
    if (name.contains('(')) {
      return name.split('(').first.trim();
    }
    return name.isNotEmpty ? name : 'General Zone';
  }

  String _extractStatus(Map<String, dynamic> r) {
    final status = (r['status'] ?? '').toString().toLowerCase();
    if (status == 'active') return 'Active';
    if (status == 'inactive') return 'Inactive';
    if (status == 'draft') return 'Draft';
    return 'Active';
  }

  String _extractType(Map<String, dynamic> r) {
    final type = (r['type'] ?? r['route_type'] ?? '').toString().toLowerCase();
    if (type.contains('pickup') && type.contains('drop'))
      return 'Pickup & Drop';
    if (type.contains('pickup')) return 'Pickup';
    if (type.contains('drop')) return 'Drop';
    return 'Pickup & Drop';
  }

  Widget _buildOverviewTab() {
    // Robust filtering logic matching any route schema
    final filtered = _routes.where((r) {
      final area = _extractArea(r).toLowerCase();
      final type = _extractType(r).toLowerCase();
      final status = _extractStatus(r).toLowerCase();

      if (_overviewAreaFilter != 'All' &&
          !area.contains(_overviewAreaFilter.toLowerCase())) {
        return false;
      }
      if (_overviewTypeFilter != 'All' &&
          !type.contains(_overviewTypeFilter.toLowerCase())) {
        return false;
      }
      if (_overviewStatusFilter != 'All' &&
          status != _overviewStatusFilter.toLowerCase()) {
        return false;
      }
      return true;
    }).toList();

    return SingleChildScrollView(
      physics: const AlwaysScrollableScrollPhysics(),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. KPI Metrics
          _buildOverviewMetrics(filtered),
          const SizedBox(height: 12),

          // 2. Filters
          _buildOverviewFilters(),
          const SizedBox(height: 12),

          // 3. Charts
          _buildOverviewCharts(filtered),
          const SizedBox(height: 12),

          // 4. Split Pane Details (Recent Routes & Sidebar Summary)
          _buildOverviewSplitLayout(filtered),
        ],
      ),
    );
  }

  Widget _buildOverviewMetrics(List<dynamic> filteredRoutes) {
    final totalRoutes = filteredRoutes.length;
    final activeRoutes =
        filteredRoutes.where((r) => _extractStatus(r) == 'Active').length;
    final double totalDistance = filteredRoutes.fold(
        0.0,
        (sum, r) =>
            sum +
            (double.tryParse(
                    (r['distance_km'] ?? r['distance'] ?? 0).toString()) ??
                0.0));
    final int totalStops = filteredRoutes.fold(
        0,
        (sum, r) =>
            sum +
            (int.tryParse((r['stops_count'] ??
                        r['total_stops'] ??
                        (r['stops'] as List?)?.length ??
                        0)
                    .toString()) ??
                0));
    final assignedBuses = filteredRoutes
        .where((r) =>
            r['bus_number'] != null ||
            r['vehicle_id'] != null ||
            r['bus_routes'] != null ||
            r['bus_id'] != null)
        .length;
    final assignedDrivers = filteredRoutes
        .where((r) =>
            r['driver_name'] != null ||
            r['driver_id'] != null ||
            r['drivers'] != null)
        .length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        final cards = [
          _buildKPICard(
              'Total Routes',
              '$totalRoutes',
              'All Routes',
              Icons.directions_bus_rounded,
              Theme.of(context).colorScheme.primary),
          _buildKPICard(
              'Active Routes',
              '$activeRoutes',
              '${totalRoutes > 0 ? (activeRoutes / totalRoutes * 100).toStringAsFixed(1) : 0}%',
              Icons.check_circle_rounded,
              const Color(0xFF10B981)),
          _buildKPICard(
              'Total Distance',
              '${totalDistance.toStringAsFixed(1)} km',
              'All Routes',
              Icons.straighten_rounded,
              const Color(0xFFF59E0B)),
          _buildKPICard('Total Stops', '$totalStops', 'All Routes',
              Icons.location_on_rounded, const Color(0xFF8B5CF6)),
          _buildKPICard(
              'Assigned Buses',
              '$assignedBuses',
              '${totalRoutes > 0 ? (assignedBuses / totalRoutes * 100).toStringAsFixed(1) : 0}%',
              Icons.directions_bus_filled_rounded,
              const Color(0xFF3B82F6)),
          _buildKPICard(
              'Assigned Drivers',
              '$assignedDrivers',
              '${totalRoutes > 0 ? (assignedDrivers / totalRoutes * 100).toStringAsFixed(1) : 0}%',
              Icons.person_rounded,
              const Color(0xFF10B981)),
        ];

        final int cols;
        const double spacing = 12.0;
        if (width >= 1440) {
          cols = 6;
        } else if (width >= 780) {
          cols = 3;
        } else if (width >= 480) {
          cols = 2;
        } else {
          cols = 1;
        }

        final double totalSpacing = (cols - 1) * spacing;
        final double cardWidth =
            ((width - totalSpacing) / cols).floorToDouble();

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children:
              cards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
        );
      },
    );
  }

  Widget _buildOverviewFilters() {
    final startStr =
        "${_overviewDateRange.start.day.toString().padLeft(2, '0')} ${_getMonthName(_overviewDateRange.start.month)} ${_overviewDateRange.start.year}";
    final endStr =
        "${_overviewDateRange.end.day.toString().padLeft(2, '0')} ${_getMonthName(_overviewDateRange.end.month)} ${_overviewDateRange.end.year}";

    final extractedAreas = _routes
        .map((r) => _extractArea(r))
        .where((a) => a.isNotEmpty)
        .toSet()
        .toList();
    final dynamicAreas = ['All', ...extractedAreas];

    if (_overviewAreaFilter != 'All' &&
        !dynamicAreas.contains(_overviewAreaFilter)) {
      _overviewAreaFilter = 'All';
    }

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final areaDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _overviewAreaFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: dynamicAreas.map((area) {
                  return DropdownMenuItem<String>(
                    value: area,
                    child: Text(area == 'All' ? 'All Areas / Zones' : area),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _overviewAreaFilter = val);
                  }
                },
              ),
            ),
          );

          final typeDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _overviewTypeFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: SystemLookupService.instance.cachedLabels('ROUTE_TRIP_TYPE', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Pickup', 'Drop', 'Pickup & Drop']).map((t) {
                  return DropdownMenuItem<String>(
                    value: t,
                    child: Text(t == 'All' ? 'All Route Types' : t),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _overviewTypeFilter = val);
                  }
                },
              ),
            ),
          );

          final statusDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _overviewStatusFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: SystemLookupService.instance.cachedLabels('ROUTE_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Active', 'Inactive', 'Draft']).map((s) {
                  return DropdownMenuItem<String>(
                    value: s,
                    child: Text(s == 'All' ? 'All Status' : s),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    setState(() => _overviewStatusFilter = val);
                  }
                },
              ),
            ),
          );

          final datePickerWidget = InkWell(
            onTap: () async {
              final range = await PremiumDateRangeDialog.showRange(
                context,
                firstDate: DateTime.now().subtract(const Duration(days: 365)),
                lastDate: DateTime.now(),
                initialDateRange: _overviewDateRange,
                title: 'Select Overview Date Range',
              );
              if (range != null) {
                setState(() => _overviewDateRange = range);
              }
            },
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: _inputBg,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.calendar_today_rounded,
                      size: 14, color: Color(0xFF64748B)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '$startStr - $endStr',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: _textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          );

          final resetButton = SizedBox(
            height: 38,
            child: ElevatedButton.icon(
              onPressed: () {
                setState(() {
                  _overviewAreaFilter = 'All';
                  _overviewTypeFilter = 'All';
                  _overviewStatusFilter = 'All';
                });
              },
              icon: const Icon(Icons.filter_list_rounded, size: 15),
              label: const Text('Reset'),
              style: ElevatedButton.styleFrom(
                backgroundColor:
                    _isDark ? const Color(0xFF312E81) : const Color(0xFFEEF2FF),
                foregroundColor: _isDark
                    ? const Color(0xFF818CF8)
                    : Theme.of(context).colorScheme.primary,
                elevation: 0,
                shadowColor: Colors.transparent,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                textStyle: GoogleFonts.inter(
                    fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          );

          final refreshButton = IconButton(
            onPressed: _loadData,
            icon: const Icon(Icons.refresh_rounded,
                size: 18, color: Color(0xFF64748B)),
            tooltip: 'Refresh Overview Data',
          );

          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              areaDropdown,
              typeDropdown,
              statusDropdown,
              datePickerWidget,
              resetButton,
              refreshButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildOverviewCharts(List<dynamic> filteredRoutes) {
    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 1100;

      final children = [
        Expanded(
          flex: isNarrow ? 0 : 1,
          child: _buildRouteStatusDonutCard(filteredRoutes),
        ),
        if (!isNarrow) const SizedBox(width: 12),
        Expanded(
          flex: isNarrow ? 0 : 1,
          child: _buildRoutesByAreaBarCard(filteredRoutes),
        ),
        if (!isNarrow) const SizedBox(width: 12),
        Expanded(
          flex: isNarrow ? 0 : 1,
          child: _buildRouteTypeDonutCard(filteredRoutes),
        ),
      ];

      if (isNarrow) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: children
              .map((c) => Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: c is Expanded ? c.child : c,
                  ))
              .toList(),
        );
      }

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    });
  }

  Widget _buildRouteStatusDonutCard(List<dynamic> filteredRoutes) {
    final total = filteredRoutes.length;
    final active =
        filteredRoutes.where((r) => _extractStatus(r) == 'Active').length;
    final inactive =
        filteredRoutes.where((r) => _extractStatus(r) == 'Inactive').length;
    final draft =
        filteredRoutes.where((r) => _extractStatus(r) == 'Draft').length;

    return Container(
      constraints: const BoxConstraints(minHeight: 240),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Route Status Distribution',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final donut = SizedBox(
                width: 112,
                height: 112,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: CustomRouteDonutPainter(
                          val1: active.toDouble(),
                          val2: inactive.toDouble(),
                          val3: draft.toDouble(),
                          col1: _green,
                          col2: _orange,
                          col3: _blue,
                          total: total.toDouble(),
                        ),
                      ),
                    ),
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('$total',
                              style: GoogleFonts.inter(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: _textPrimary,
                                  height: 1.1)),
                          Text('Total Routes',
                              style: GoogleFonts.inter(
                                  fontSize: 8,
                                  color: _textSecondary,
                                  fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                  ],
                ),
              );
              final legend = Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildOverviewLegendRow('Active', active, total, _green),
                  const SizedBox(height: 10),
                  _buildOverviewLegendRow('Inactive', inactive, total, _orange),
                  const SizedBox(height: 10),
                  _buildOverviewLegendRow('Draft', draft, total, _blue),
                ],
              );
              if (constraints.maxWidth < 280) {
                return Column(
                  children: [
                    donut,
                    const SizedBox(height: 14),
                    legend,
                  ],
                );
              }
              return Row(
                children: [
                  donut,
                  const SizedBox(width: 16),
                  Expanded(child: legend),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildRouteTypeDonutCard(List<dynamic> filteredRoutes) {
    final total = filteredRoutes.length;
    final pickup =
        filteredRoutes.where((r) => _extractType(r) == 'Pickup').length;
    final drop = filteredRoutes.where((r) => _extractType(r) == 'Drop').length;
    final both =
        filteredRoutes.where((r) => _extractType(r) == 'Pickup & Drop').length;

    return Container(
      constraints: const BoxConstraints(minHeight: 240),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Route Type Distribution',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 16),
          LayoutBuilder(
            builder: (context, constraints) {
              final donut = SizedBox(
                width: 112,
                height: 112,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: CustomPaint(
                        painter: CustomRouteDonutPainter(
                          val1: pickup.toDouble(),
                          val2: drop.toDouble(),
                          val3: both.toDouble(),
                          col1: _blue,
                          col2: _green,
                          col3: _orange,
                          total: total.toDouble(),
                        ),
                      ),
                    ),
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text('$total',
                              style: GoogleFonts.inter(
                                  fontSize: 20,
                                  fontWeight: FontWeight.bold,
                                  color: _textPrimary,
                                  height: 1.1)),
                          Text('Total Routes',
                              style: GoogleFonts.inter(
                                  fontSize: 8,
                                  color: _textSecondary,
                                  fontWeight: FontWeight.w500)),
                        ],
                      ),
                    ),
                  ],
                ),
              );
              final legend = Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _buildOverviewLegendRow('Pickup', pickup, total, _blue),
                  const SizedBox(height: 10),
                  _buildOverviewLegendRow('Drop', drop, total, _green),
                  const SizedBox(height: 10),
                  _buildOverviewLegendRow(
                      'Pickup & Drop', both, total, _orange),
                ],
              );
              if (constraints.maxWidth < 280) {
                return Column(
                  children: [
                    donut,
                    const SizedBox(height: 14),
                    legend,
                  ],
                );
              }
              return Row(
                children: [
                  donut,
                  const SizedBox(width: 16),
                  Expanded(child: legend),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewLegendRow(
      String label, int val, int total, Color color) {
    final pct = total > 0 ? (val / total * 100).toStringAsFixed(1) : '0.0';
    return Row(
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
                fontSize: 10, fontWeight: FontWeight.w500, color: _textPrimary),
          ),
        ),
        const SizedBox(width: 6),
        Text('$val ',
            style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
        Text('($pct%)',
            style: GoogleFonts.inter(fontSize: 9, color: _textSecondary)),
      ],
    );
  }

  Widget _buildRoutesByAreaBarCard(List<dynamic> filteredRoutes) {
    final Map<String, int> areaCounts = {};
    for (var r in filteredRoutes) {
      final area = _extractArea(r);
      areaCounts[area] = (areaCounts[area] ?? 0) + 1;
    }

    final sortedAreas = areaCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final topAreas = sortedAreas.take(6).toList();

    return Container(
      height: 280,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Routes by Area / Zone',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 16),
          Expanded(
            child: topAreas.isEmpty
                ? Center(
                    child: Text('No routes for selected criteria',
                        style: GoogleFonts.inter(
                            fontSize: 11, color: const Color(0xFF94A3B8))))
                : Column(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: topAreas.map((entry) {
                      final maxVal =
                          topAreas.first.value > 0 ? topAreas.first.value : 1;
                      final ratio = (entry.value / maxVal).clamp(0.05, 1.0);
                      return Row(
                        children: [
                          SizedBox(
                            width: 120,
                            child: Text(
                              entry.key,
                              style: GoogleFonts.inter(
                                  fontSize: 10,
                                  color: _textSecondary,
                                  fontWeight: FontWeight.w500),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Stack(
                              children: [
                                Container(
                                  height: 8,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFF1F5F9),
                                    borderRadius: BorderRadius.circular(4),
                                  ),
                                ),
                                FractionallySizedBox(
                                  widthFactor: ratio,
                                  child: Container(
                                    height: 8,
                                    decoration: BoxDecoration(
                                      color:
                                          Theme.of(context).colorScheme.primary,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text('${entry.value}',
                              style: GoogleFonts.inter(
                                  fontSize: 10,
                                  fontWeight: FontWeight.bold,
                                  color: _textPrimary)),
                        ],
                      );
                    }).toList(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildOverviewSplitLayout(List<dynamic> filteredRoutes) {
    return LayoutBuilder(builder: (context, constraints) {
      final isNarrow = constraints.maxWidth < 1000;

      final children = [
        Expanded(
          flex: isNarrow ? 0 : 2,
          child: _buildRecentRoutesTableCard(filteredRoutes),
        ),
        if (!isNarrow) const SizedBox(width: 12),
        Expanded(
          flex: isNarrow ? 0 : 1,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _buildRouteSummaryCard(filteredRoutes),
              const SizedBox(height: 12),
              _buildTopPerformingCard(),
            ],
          ),
        ),
      ];

      if (isNarrow) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildRecentRoutesTableCard(filteredRoutes),
            const SizedBox(height: 12),
            _buildRouteSummaryCard(filteredRoutes),
            const SizedBox(height: 12),
            _buildTopPerformingCard(),
          ],
        );
      }

      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      );
    });
  }

  Widget _buildRecentRoutesTableCard(List<dynamic> filteredRoutes) {
    final recent = filteredRoutes.take(5).toList();
    final total = filteredRoutes.length;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Recent Routes',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, tableConstraints) => DesktopHorizontalScrollbar(
              controller: _overviewTableScrollController,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                controller: _overviewTableScrollController,
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                      minWidth: math.max(tableConstraints.maxWidth, 1050)),
                  child: ResizableDataTable(
                    horizontalMargin: 16,
                    columnSpacing: 16,
                    headingRowHeight: 44,
                    sortColumnIndex: _overviewRouteSortColIdx,
                    sortAscending: _routeSortDir == 'ASC',
                    headingRowColor: WidgetStateProperty.all(_isDark
                        ? const Color(0xFF0F172A)
                        : const Color(0xFFF8FAFC)),
                    dataRowMinHeight: 48,
                    dataRowMaxHeight: 54,
                  columns: [
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'route_code', a, true),
                        label: Text('Route Code',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'route_name', a, true),
                        label: Text('Route Name',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'area_zone', a, true),
                        label: Text('Area / Zone',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'route_type', a, true),
                        label: Text('Type',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'distance_km', a, true),
                        label: Text('Distance',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'stops_count', a, true),
                        label: Text('Stops',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'bus_number', a, true),
                        label: Text('Assigned Bus',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) =>
                            _onSortRoutes(i, 'driver_name', a, true),
                        label: Text('Driver',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        onSort: (i, a) => _onSortRoutes(i, 'status', a, true),
                        label: Text('Status',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                    DataColumn(
                        label: Text('Actions',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 10,
                                color: _textPrimary))),
                  ],
                  rows: recent.map((r) {
                    final code = r['route_code'] ?? 'RT-001';
                    final name = r['route_name'] ?? 'Route';
                    final area = _extractArea(r);
                    final type = _extractType(r);
                    final distance = r['distance_km'] ?? r['distance'] ?? 0.0;
                    final stops = r['stops_count'] ??
                        r['total_stops'] ??
                        ((r['stops'] is List) ? r['stops'].length : 0);
                    final busNum = r['bus_number'] ??
                        r['registration_no'] ??
                        ((r['bus_routes'] is Map)
                            ? r['bus_routes']['bus_number']
                            : null) ??
                        'Unassigned';
                    final driver = r['driver_name'] ??
                        ((r['drivers'] is Map) ? r['drivers']['name'] : null) ??
                        'Unassigned';
                    final status = _extractStatus(r);

                    Color codeCol = _accent;
                    if (code.endsWith('2')) codeCol = _blue;
                    if (code.endsWith('3')) codeCol = _green;
                    if (code.endsWith('4')) codeCol = _orange;

                    return DataRow(
                      cells: [
                        DataCell(Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                              color: codeCol.withValues(alpha: 0.1),
                              borderRadius: BorderRadius.circular(4)),
                          child: Text(code,
                              style: GoogleFonts.inter(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color: codeCol)),
                        )),
                        DataCell(Text(name,
                            style: GoogleFonts.inter(
                                fontSize: 10, fontWeight: FontWeight.w500))),
                        DataCell(
                            Text(area, style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(
                            Text(type, style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(Text('$distance km',
                            style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(Text('$stops',
                            style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(Text(busNum,
                            style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(Text(driver,
                            style: GoogleFonts.inter(fontSize: 10))),
                        DataCell(Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: status == 'Active'
                                ? _green.withValues(alpha: 0.1)
                                : _orange.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(status,
                              style: GoogleFonts.inter(
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                  color:
                                      status == 'Active' ? _green : _orange)),
                        )),
                        DataCell(Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(Icons.remove_red_eye_outlined,
                                  size: 14, color: Color(0xFF64748B)),
                              onPressed: () {
                                setState(() {
                                  _selectedRoute = r;
                                });
                                _loadStopsForRoute(r['id']);
                                _tabController.animateTo(2);
                              },
                            ),
                            const SizedBox(width: 8),
                            IconButton(
                              padding: EdgeInsets.zero,
                              constraints: const BoxConstraints(),
                              icon: const Icon(Icons.edit_outlined,
                                  size: 14, color: Color(0xFF64748B)),
                              onPressed: () {
                                _showRouteFormDialog(r);
                              },
                            ),
                          ],
                        )),
                      ],
                    );
                  }).toList(),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF1F5F9)),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 4,
              children: [
                Text('Showing 1 to ${recent.length} of $total routes',
                    style:
                        GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
                TextButton.icon(
                  icon: const Icon(Icons.arrow_forward_rounded, size: 14),
                  label: Text('View All Routes',
                      style: GoogleFonts.inter(
                          fontSize: 11, fontWeight: FontWeight.bold)),
                  onPressed: () => _tabController.animateTo(2),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRouteSummaryCard(List<dynamic> filteredRoutes) {
    final total = filteredRoutes.length;
    final avgDist = total > 0
        ? filteredRoutes.fold(
                0.0,
                (sum, r) =>
                    sum +
                    (double.tryParse(r['distance_km']?.toString() ?? '0') ??
                        0.0)) /
            total
        : 0.0;
    final avgStops = total > 0
        ? filteredRoutes.fold(
                0.0,
                (sum, r) =>
                    sum +
                    (int.tryParse(r['stops_count']?.toString() ?? '0') ?? 0)) /
            total
        : 0.0;

    dynamic longest = filteredRoutes.isNotEmpty ? filteredRoutes.first : null;
    dynamic shortest = filteredRoutes.isNotEmpty ? filteredRoutes.first : null;
    for (var r in filteredRoutes) {
      final dist = double.tryParse(r['distance_km']?.toString() ?? '0') ?? 0.0;
      if (longest != null &&
          dist >
              (double.tryParse(longest['distance_km']?.toString() ?? '0') ??
                  0.0)) {
        longest = r;
      }
      if (shortest != null &&
          dist <
              (double.tryParse(shortest['distance_km']?.toString() ?? '0') ??
                  0.0) &&
          dist > 0) {
        shortest = r;
      }
    }

    final uniqueAreas = filteredRoutes
        .map((r) => _extractArea(r))
        .where((a) => a.isNotEmpty)
        .toSet()
        .length;

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Route Summary',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildSummaryRow(
              'Route Code Range',
              filteredRoutes.isEmpty
                  ? '—'
                  : 'RT-001 to RT-${filteredRoutes.length.toString().padLeft(3, '0')}'),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryRow(
              'Average Distance', '${avgDist.toStringAsFixed(2)} km'),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryRow('Average Stops', avgStops.toStringAsFixed(2)),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryRow(
              'Longest Route',
              longest != null
                  ? '${longest['route_code'] ?? 'RT'} (${longest['distance_km'] ?? 0} km)'
                  : '—'),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryRow(
              'Shortest Route',
              shortest != null
                  ? '${shortest['route_code'] ?? 'RT'} (${shortest['distance_km'] ?? 0} km)'
                  : '—'),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryRow(
              'Active Coverage Area', '$uniqueAreas Areas / Zones'),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(String label, String value) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(fontSize: 11, color: _textSecondary),
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.end,
            style: GoogleFonts.inter(
                fontSize: 11, fontWeight: FontWeight.bold, color: _textPrimary),
          ),
        ),
      ],
    );
  }

  Widget _buildTopPerformingCard() {
    final list = List<dynamic>.from(_routes);
    list.sort((a, b) => (int.tryParse((b['stops_count'] ?? 0).toString()) ?? 0)
        .compareTo(int.tryParse((a['stops_count'] ?? 0).toString()) ?? 0));
    final top = list.take(5).toList();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Top Performing Routes',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          ...top.map((r) {
            final name = r['route_name'] ?? 'Route';
            final dist = '${r['distance_km'] ?? 0} km';
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                      child: Text(name,
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.w500,
                              color: _textPrimary),
                          overflow: TextOverflow.ellipsis)),
                  Row(
                    children: [
                      Text(dist,
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _green)),
                      const SizedBox(width: 4),
                      const Icon(Icons.route_rounded, size: 12, color: _green),
                    ],
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  // --- 2. ROUTE MANAGEMENT TAB ---
  Widget _buildRouteManagementTab() {
    final filtered = _filteredRoutes;
    final total = filtered.length;
    final totalPages = math.max(1, (total / _pageSize).ceil());
    final safePage = _currentPage.clamp(1, totalPages);
    final startIdx = (safePage - 1) * _pageSize;
    final endIdx = math.min(startIdx + _pageSize, total);
    final paginatedRoutes =
        startIdx < total ? filtered.sublist(startIdx, endIdx) : <dynamic>[];

    // Compute metrics
    final totalRoutes = filtered.length;
    final activeRoutes = filtered.where((r) => r['status'] == 'Active').length;
    final inactiveRoutes =
        filtered.where((r) => r['status'] == 'Inactive').length;
    final draftRoutes = filtered.where((r) => r['status'] == 'Draft').length;
    final double totalDistance = filtered.fold(
        0.0,
        (sum, r) =>
            sum + (double.tryParse((r['distance_km'] ?? 0).toString()) ?? 0.0));
    final int totalStops = filtered.fold(
        0,
        (sum, r) =>
            sum + (int.tryParse((r['stops_count'] ?? 0).toString()) ?? 0));

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. KPI Cards row
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double width = constraints.maxWidth;
                final cards = [
                  _buildKPICard(
                      'Total Routes',
                      '$totalRoutes',
                      'All Routes',
                      Icons.directions_bus_rounded,
                      Theme.of(context).colorScheme.primary),
                  _buildKPICard(
                      'Active Routes',
                      '$activeRoutes',
                      '${totalRoutes > 0 ? (activeRoutes / totalRoutes * 100).toStringAsFixed(1) : 0}%',
                      Icons.check_circle_rounded,
                      const Color(0xFF10B981)),
                  _buildKPICard(
                      'Inactive Routes',
                      '$inactiveRoutes',
                      '${totalRoutes > 0 ? (inactiveRoutes / totalRoutes * 100).toStringAsFixed(1) : 0}%',
                      Icons.pause_circle_rounded,
                      const Color(0xFFF59E0B)),
                  _buildKPICard(
                      'Draft Routes',
                      '$draftRoutes',
                      '${totalRoutes > 0 ? (draftRoutes / totalRoutes * 100).toStringAsFixed(1) : 0}%',
                      Icons.edit_note_rounded,
                      const Color(0xFF3B82F6)),
                  _buildKPICard(
                      'Total Distance',
                      '${totalDistance.toStringAsFixed(1)} km',
                      'All Routes',
                      Icons.straighten_rounded,
                      const Color(0xFFF59E0B)),
                  _buildKPICard('Total Stops', '$totalStops', 'All Routes',
                      Icons.location_on_rounded, const Color(0xFF8B5CF6)),
                ];
                if (width >= 950) {
                  return Row(
                    children: [
                      Expanded(child: cards[0]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[1]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[2]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[3]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[4]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[5]),
                    ],
                  );
                } else if (width < 680) {
                  return SizedBox(
                    height: 108,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: cards.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (_, idx) =>
                          SizedBox(width: 158, child: cards[idx]),
                    ),
                  );
                } else {
                  final double cardW = (width - 24) / 3;
                  final double finalW = cardW > 160 ? cardW : 160;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: cards
                        .map((c) => SizedBox(width: finalW, child: c))
                        .toList(),
                  );
                }
              },
            ),
          ),

          // 2. Filters Row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final searchWidget = SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _searchController,
                      decoration: InputDecoration(
                        hintText: 'Search routes by name or code...',
                        hintStyle: GoogleFonts.inter(
                            fontSize: 12, color: const Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded,
                            size: 18, color: Color(0xFF94A3B8)),
                        filled: true,
                        fillColor: _inputBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.5),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                      ),
                    ),
                  );

                  final statusDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _statusFilter,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: SystemLookupService.instance.cachedLabels('ROUTE_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Active', 'Inactive', 'Draft'])
                            .map((s) => DropdownMenuItem(
                                value: s, child: Text('$s Status')))
                            .toList(),
                        onChanged: (val) => setState(() {
                          _statusFilter = val!;
                          _currentPage = 1;
                        }),
                      ),
                    ),
                  );

                  final typeDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _typeFilter,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: SystemLookupService.instance.cachedLabels('ROUTE_TRIP_TYPE', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Pickup', 'Drop'])
                            .map((s) => DropdownMenuItem(
                                value: s, child: Text('$s Types')))
                            .toList(),
                        onChanged: (val) => setState(() {
                          _typeFilter = val!;
                          _currentPage = 1;
                        }),
                      ),
                    ),
                  );

                  final areaDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _areaFilter,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: () {
                          final zones = <String>{'All'};
                          for (final r in _routes) {
                            final z = (r['area_zone'] ?? '').toString().trim();
                            if (z.isNotEmpty) zones.add(z);
                          }
                          if (_areaFilter != 'All') zones.add(_areaFilter);
                          return zones
                              .map((s) => DropdownMenuItem(
                                  value: s,
                                  child: Text(s == 'All' ? 'All Areas' : s)))
                              .toList();
                        }(),
                        onChanged: (val) => setState(() {
                          _areaFilter = val!;
                          _currentPage = 1;
                        }),
                      ),
                    ),
                  );

                  final resetButton = SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: () => setState(() {
                        _searchController.clear();
                        _statusFilter = 'All';
                        _typeFilter = 'All';
                        _areaFilter = 'All';
                        _currentPage = 1;
                      }),
                      icon: const Icon(Icons.filter_list_rounded, size: 15),
                      label: const Text('Reset'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isDark
                            ? const Color(0xFF312E81)
                            : const Color(0xFFEEF2FF),
                        foregroundColor: _isDark
                            ? const Color(0xFF818CF8)
                            : Theme.of(context).colorScheme.primary,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        textStyle: GoogleFonts.inter(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  );

                  final refreshButton = IconButton(
                    onPressed: _loadData,
                    icon: const Icon(Icons.refresh_rounded,
                        size: 18, color: Color(0xFF64748B)),
                    tooltip: 'Refresh Routes Data',
                  );

                  final createButton = SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: () => _showRouteFormDialog(null),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: Text('Create New Route',
                          style: GoogleFonts.inter(
                              fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  );

                  final bool fillSearch = constraints.maxWidth < 520;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      fillSearch
                          ? SizedBox(
                              width: constraints.maxWidth, child: searchWidget)
                          : ConstrainedBox(
                              constraints: const BoxConstraints(
                                  minWidth: 220, maxWidth: 320),
                              child: searchWidget,
                            ),
                      statusDropdown,
                      typeDropdown,
                      areaDropdown,
                      resetButton,
                      refreshButton,
                      createButton,
                    ],
                  );
                },
              ),
            ),
          ),

          // 3. Main Split View Content (Responsive: stacked on mobile/tablet, 3-col on desktop)
          LayoutBuilder(
            builder: (context, constraints) {
              final bool isDesktopSplit = constraints.maxWidth >= 1050;
              final bool isCompactList = constraints.maxWidth < 768;
              final double hPad = isCompactList ? 12.0 : 24.0;

              String resolveDriverName(dynamic r) {
                final drvObj = r['drivers'];
                if (drvObj is Map &&
                    drvObj['name'] != null &&
                    drvObj['name'].toString().trim().isNotEmpty) {
                  return drvObj['name'].toString();
                } else if (r['driver_name'] != null &&
                    r['driver_name'].toString().trim().isNotEmpty) {
                  return r['driver_name'].toString();
                } else if (r['driver_id'] != null) {
                  final match = _drivers.firstWhere(
                    (d) => d['id']?.toString() == r['driver_id']?.toString(),
                    orElse: () => null,
                  );
                  if (match != null && match['name'] != null) {
                    return match['name'].toString();
                  }
                }
                return 'Unassigned';
              }

              String resolveBusName(dynamic r) {
                final vehObj =
                    r['bus_routes'] ?? r['transport_routes'] ?? r['vehicles'];
                if (vehObj is Map &&
                    (vehObj['registration_no'] != null ||
                        vehObj['bus_number'] != null)) {
                  return (vehObj['registration_no'] ?? vehObj['bus_number'])
                      .toString();
                } else if (r['registration_no'] != null &&
                    r['registration_no'].toString().trim().isNotEmpty) {
                  return r['registration_no'].toString();
                } else if (r['bus_number'] != null &&
                    r['bus_number'].toString().trim().isNotEmpty) {
                  return r['bus_number'].toString();
                } else if (r['vehicle_id'] != null) {
                  final match = _vehicles.firstWhere(
                    (v) => v['id']?.toString() == r['vehicle_id']?.toString(),
                    orElse: () => null,
                  );
                  if (match != null) {
                    return (match['registration_no'] ??
                            match['bus_number'] ??
                            'Assigned Bus')
                        .toString();
                  }
                }
                return 'Unassigned';
              }

              final paginationFooter = AppPaginationBar(
                currentPage: _currentPage,
                totalItems: total,
                pageSize: _pageSize,
                pageSizes: const [5, 8, 10, 15, 20, 50],
                itemLabel: 'routes',
                showContainer: false,
                surfaceColor: _cardBg,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                onPageChanged: (page) => setState(() => _currentPage = page),
                onPageSizeChanged: (val) => setState(() {
                  _pageSize = val;
                  _currentPage = 1;
                }),
              );

              final routesListCard = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (isCompactList) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                        child: Text('Routes ($total)',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 13,
                                color: _textPrimary)),
                      ),
                      const Divider(height: 1),
                      if (_isLoading && _routes.isEmpty)
                        const Padding(
                            padding: EdgeInsets.all(24),
                            child: Center(child: CircularProgressIndicator()))
                      else if (paginatedRoutes.isEmpty)
                        Padding(
                          padding: const EdgeInsets.all(24),
                          child: Center(
                              child: Text('No routes found.',
                                  style: GoogleFonts.inter(
                                      fontSize: 12, color: _textSecondary))),
                        )
                      else
                        ListView.separated(
                          shrinkWrap: true,
                          physics: const NeverScrollableScrollPhysics(),
                          itemCount: paginatedRoutes.length,
                          separatorBuilder: (_, __) =>
                              Divider(height: 1, color: _border),
                          itemBuilder: (_, idx) {
                            final r = paginatedRoutes[idx];
                            final isSelected = _selectedRoute?['id'] == r['id'];
                            final statusColor = r['status'] == 'Active'
                                ? _green
                                : (r['status'] == 'Inactive' ? _red : _blue);
                            final busName = resolveBusName(r);
                            final driverName = resolveDriverName(r);

                            return InkWell(
                              onTap: () {
                                setState(() => _selectedRoute = r);
                                _loadStopsForRoute(r['id']);
                              },
                              child: Container(
                                color: isSelected
                                    ? _accent.withValues(alpha: 0.06)
                                    : Colors.transparent,
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 14, vertical: 10),
                                child: Row(
                                  children: [
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            children: [
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                    color: _accent.withValues(
                                                        alpha: 0.1),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6)),
                                                child: Text(
                                                    r['route_code'] ?? '—',
                                                    style: GoogleFonts.inter(
                                                        fontWeight:
                                                            FontWeight.w700,
                                                        color: _accent,
                                                        fontSize: 10)),
                                              ),
                                              const SizedBox(width: 8),
                                              Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 7,
                                                        vertical: 2),
                                                decoration: BoxDecoration(
                                                    color:
                                                        statusColor.withValues(
                                                            alpha: 0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6)),
                                                child: Text(
                                                    r['status'] ?? 'Active',
                                                    style: TextStyle(
                                                        color: statusColor,
                                                        fontSize: 10,
                                                        fontWeight:
                                                            FontWeight.bold)),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 5),
                                          Text(r['route_name'] ?? '—',
                                              style: GoogleFonts.inter(
                                                  fontWeight: FontWeight.bold,
                                                  fontSize: 13,
                                                  color: _textPrimary)),
                                          const SizedBox(height: 2),
                                          Text(
                                            '${r['stops_count'] ?? 0} stops • ${r['distance_km'] ?? 0} km • $busName • $driverName',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: GoogleFonts.inter(
                                                fontSize: 11,
                                                color: _textSecondary),
                                          ),
                                        ],
                                      ),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.edit_outlined,
                                          size: 17),
                                      onPressed: () => Future.microtask(
                                          () => _showRouteFormDialog(r)),
                                    ),
                                    IconButton(
                                      icon: const Icon(Icons.delete_outline,
                                          size: 17, color: _red),
                                      onPressed: () => Future.microtask(
                                          () => _deleteRoute(r)),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                    ] else
                      Expanded(
                        child: (_isLoading && _routes.isEmpty)
                            ? const Center(child: CircularProgressIndicator())
                            : LayoutBuilder(
                                builder: (context, tableConstraints) =>
                                    DesktopHorizontalScrollbar(
                                  controller: _routeTableScrollController,
                                  child: SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    controller: _routeTableScrollController,
                                    child: SingleChildScrollView(
                                      child: ConstrainedBox(
                                        constraints: BoxConstraints(
                                            minWidth: math.max(
                                                tableConstraints.maxWidth, 980)),
                                        child: ResizableDataTable(
                                          showCheckboxColumn: false,
                                          sortColumnIndex: _routeSortColIdx,
                                          sortAscending: _routeSortDir == 'ASC',
                                          headingRowColor:
                                              WidgetStateProperty.all(_isDark
                                                  ? const Color(0xFF0F172A)
                                                  : const Color(0xFFF8FAFC)),
                                          headingRowHeight: 44,
                                          headingTextStyle: GoogleFonts.inter(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 11,
                                              color: _textPrimary),
                                          columnSpacing: 16,
                                          horizontalMargin: 16,
                                        columns: [
                                          DataColumn(
                                              label: const Text('Route Code'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'route_code', a, false)),
                                          DataColumn(
                                              label: const Text('Route Name'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'route_name', a, false)),
                                          DataColumn(
                                              label: const Text('Area / Zone'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'area_zone', a, false)),
                                          DataColumn(
                                              label: const Text('Distance'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'distance_km', a, false)),
                                          DataColumn(
                                              label: const Text('Stops'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'stops_count', a, false)),
                                          DataColumn(
                                              label: const Text('Assigned Bus'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'bus_number', a, false)),
                                          DataColumn(
                                              label:
                                                  const Text('Assigned Driver'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'driver_name', a, false)),
                                          DataColumn(
                                              label: const Text('Status'),
                                              onSort: (i, a) => _onSortRoutes(
                                                  i, 'status', a, false)),
                                          const DataColumn(
                                              label: Text('Actions')),
                                        ],
                                        rows: paginatedRoutes.map((r) {
                                          final isSelected =
                                              _selectedRoute?['id'] == r['id'];
                                          final statusColor =
                                              r['status'] == 'Active'
                                                  ? _green
                                                  : (r['status'] == 'Inactive'
                                                      ? _red
                                                      : _blue);
                                          final driverName =
                                              resolveDriverName(r);
                                          final busName = resolveBusName(r);

                                          return DataRow(
                                            selected: isSelected,
                                            onSelectChanged: (_) {
                                              setState(
                                                  () => _selectedRoute = r);
                                              _loadStopsForRoute(r['id']);
                                            },
                                            cells: [
                                              DataCell(Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                    color: _accent.withValues(
                                                        alpha: 0.08),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            6)),
                                                child: Text(
                                                    r['route_code'] ?? '—',
                                                    style: GoogleFonts.inter(
                                                        fontWeight:
                                                            FontWeight.w600,
                                                        color: _accent,
                                                        fontSize: 11)),
                                              )),
                                              DataCell(Text(
                                                  r['route_name'] ?? '—',
                                                  style: GoogleFonts.inter(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      fontSize: 12))),
                                              DataCell(Text(
                                                  r['area_zone'] ?? '—',
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12))),
                                              DataCell(Text(
                                                  '${r['distance_km'] ?? 0.0} km',
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12))),
                                              DataCell(Text(
                                                  '${r['stops_count'] ?? 0}',
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12))),
                                              DataCell(Text(busName,
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w500))),
                                              DataCell(Text(driverName,
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.w500))),
                                              DataCell(Container(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4),
                                                decoration: BoxDecoration(
                                                    color:
                                                        statusColor.withValues(
                                                            alpha: 0.12),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8)),
                                                child: Text(
                                                    r['status'] ?? 'Active',
                                                    style: TextStyle(
                                                        color: statusColor,
                                                        fontSize: 11,
                                                        fontWeight:
                                                            FontWeight.bold)),
                                              )),
                                              DataCell(Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  IconButton(
                                                    icon: const Icon(Icons.edit,
                                                        size: 16),
                                                    tooltip: 'Edit Route',
                                                    onPressed: () =>
                                                        Future.microtask(() =>
                                                            _showRouteFormDialog(
                                                                r)),
                                                  ),
                                                  IconButton(
                                                    icon: const Icon(
                                                        Icons.delete,
                                                        size: 16,
                                                        color: _red),
                                                    tooltip: 'Delete Route',
                                                    onPressed: () =>
                                                        Future.microtask(() =>
                                                            _deleteRoute(r)),
                                                  ),
                                                ],
                                              )),
                                            ],
                                          );
                                        }).toList(),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                      ),
                    const Divider(height: 1),
                    paginationFooter,
                  ],
                ),
              );

              final routeStopPoints = _selectedRouteStops
                  .map((s) {
                    final lat =
                        double.tryParse(s['latitude']?.toString() ?? '');
                    final lng =
                        double.tryParse(s['longitude']?.toString() ?? '');
                    if (lat == null || lng == null || lat == 0 || lng == 0)
                      return null;
                    return LatLng(lat, lng);
                  })
                  .whereType<LatLng>()
                  .toList();

              final routePolylinePts = _routeMapPolylinePoints.isNotEmpty
                  ? _routeMapPolylinePoints
                  : routeStopPoints;
              final routeStopMarkers =
                  _selectedRouteStops.asMap().entries.map((entry) {
                final idx = entry.key;
                final stop = entry.value;
                return Marker(
                  point: LatLng(
                    double.tryParse(stop['latitude'].toString()) ?? 28.62,
                    double.tryParse(stop['longitude'].toString()) ?? 77.36,
                  ),
                  width: _showStopNumbers ? 28 : 16,
                  height: _showStopNumbers ? 28 : 16,
                  child: Container(
                    decoration: BoxDecoration(
                      color: _accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: _showStopNumbers
                        ? Center(
                            child: Text('${idx + 1}',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11)),
                          )
                        : null,
                  ),
                );
              }).toList();

              final mapPreviewHeight = isDesktopSplit
                  ? 240.0
                  : (MediaQuery.sizeOf(context).height * 0.42)
                      .clamp(300.0, 400.0);

              final routePreviewCard = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                child: _selectedRoute == null
                    ? const Padding(
                        padding: EdgeInsets.all(32),
                        child: Center(
                            child: Text('Select a route to view map preview')))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Padding(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 10),
                            child: Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              spacing: 8,
                              runSpacing: 6,
                              children: [
                                Text('Route Map Preview',
                                    style: GoogleFonts.inter(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 14)),
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text('Numbers',
                                        style: GoogleFonts.inter(
                                            fontSize: 11,
                                            color: _textSecondary)),
                                    const SizedBox(width: 4),
                                    AppGradientSwitch(
                                      value: _showStopNumbers,
                                      onChanged: (val) => setState(
                                          () => _showStopNumbers = val),
                                      activeThumbColor: Colors.white,
                                      materialTapTargetSize:
                                          MaterialTapTargetSize.shrinkWrap,
                                      activeTrackColor: _accent,
                                    ),
                                    if (_selectedRouteStops.isNotEmpty) ...[
                                      const SizedBox(width: 4),
                                      IconButton(
                                        tooltip: 'Fullscreen Map',
                                        icon: const Icon(
                                            Icons.fullscreen_rounded,
                                            size: 20,
                                            color: _accent),
                                        onPressed: () {
                                          final center =
                                              routeStopPoints.isNotEmpty
                                                  ? routeStopPoints.first
                                                  : const LatLng(28.62, 77.36);
                                          _openFullscreenOsmMap(
                                            title:
                                                _selectedRoute['route_name'] ??
                                                    'Route Map',
                                            subtitle:
                                                '${_selectedRouteStops.length} Stops • ${_selectedRoute['distance_km'] ?? 0} km',
                                            initialCenter: center,
                                            polylinePoints: routePolylinePts,
                                            markers: routeStopMarkers,
                                            fitPoints: [
                                              ...routePolylinePts,
                                              ...routeStopPoints
                                            ],
                                          );
                                        },
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(
                                            minWidth: 32, minHeight: 32),
                                      ),
                                    ],
                                  ],
                                ),
                              ],
                            ),
                          ),
                          const Divider(height: 1),
                          SizedBox(
                            height: mapPreviewHeight,
                            child: _isLoadingStops
                                ? const Center(
                                    child: CircularProgressIndicator())
                                : _selectedRouteStops.isEmpty
                                    ? const Center(
                                        child: Text(
                                            'No stop coordinates available for this route.'))
                                    : Stack(
                                        children: [
                                          FlutterMap(
                                            mapController: _mapController,
                                            options: MapOptions(
                                              initialCenter: LatLng(
                                                double.tryParse(
                                                        _selectedRouteStops[0]
                                                                ['latitude']
                                                            .toString()) ??
                                                    28.62,
                                                double.tryParse(
                                                        _selectedRouteStops[0]
                                                                ['longitude']
                                                            .toString()) ??
                                                    77.36,
                                              ),
                                              initialZoom: 13.5,
                                              interactionOptions:
                                                  const InteractionOptions(
                                                      flags:
                                                          InteractiveFlag.all),
                                            ),
                                            children: [
                                              TileLayer(
                                                urlTemplate:
                                                    kOsmTileUrlTemplate,
                                                userAgentPackageName:
                                                    'com.edushamiit.admin',
                                                maxZoom: 19,
                                                tileProvider:
                                                    CancellableNetworkTileProvider(),
                                              ),
                                              PolylineLayer(
                                                polylines: [
                                                  Polyline(
                                                    points: routePolylinePts,
                                                    color: _accent,
                                                    strokeWidth: 4.0,
                                                  ),
                                                ],
                                              ),
                                              MarkerLayer(
                                                  markers: routeStopMarkers),
                                            ],
                                          ),
                                          Positioned(
                                            right: 10,
                                            bottom: 10,
                                            child: Material(
                                              color: _cardBg.withValues(
                                                  alpha: 0.94),
                                              shape: const CircleBorder(),
                                              elevation: 3,
                                              child: IconButton(
                                                tooltip: 'Fullscreen Map',
                                                icon: const Icon(
                                                    Icons.fullscreen_rounded,
                                                    color: _accent,
                                                    size: 20),
                                                onPressed: () {
                                                  final center = routeStopPoints
                                                          .isNotEmpty
                                                      ? routeStopPoints.first
                                                      : const LatLng(
                                                          28.62, 77.36);
                                                  _openFullscreenOsmMap(
                                                    title: _selectedRoute[
                                                            'route_name'] ??
                                                        'Route Map',
                                                    subtitle:
                                                        '${_selectedRouteStops.length} Stops • ${_selectedRoute['distance_km'] ?? 0} km',
                                                    initialCenter: center,
                                                    polylinePoints:
                                                        routePolylinePts,
                                                    markers: routeStopMarkers,
                                                    fitPoints: [
                                                      ...routePolylinePts,
                                                      ...routeStopPoints
                                                    ],
                                                  );
                                                },
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                          ),
                          const Divider(height: 1),
                          Padding(
                            padding: const EdgeInsets.all(14),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                        child: Text(
                                            _selectedRoute['route_name'] ?? '',
                                            style: GoogleFonts.inter(
                                                fontWeight: FontWeight.bold,
                                                fontSize: 15),
                                            overflow: TextOverflow.ellipsis)),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 8, vertical: 2),
                                      decoration: BoxDecoration(
                                          color: _green.withValues(alpha: 0.12),
                                          borderRadius:
                                              BorderRadius.circular(6)),
                                      child: Text(
                                          _selectedRoute['status'] ?? 'Active',
                                          style: const TextStyle(
                                              color: _green,
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold)),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 10),
                                Wrap(
                                  spacing: 16,
                                  runSpacing: 8,
                                  children: [
                                    _buildRouteInfoItem('Total Distance',
                                        '${_selectedRoute['distance_km'] ?? 0.0} km'),
                                    _buildRouteInfoItem('Total Stops',
                                        '${_selectedRoute['stops_count'] ?? _selectedRouteStops.length}'),
                                    _buildRouteInfoItem('Estimated Time',
                                        _computeRouteDuration(_selectedRoute)),
                                    _buildRouteInfoItem(
                                        'Start Time',
                                        _formatTime(
                                            _selectedRoute['start_time'])),
                                    _buildRouteInfoItem(
                                        'End Time',
                                        _formatTime(
                                            _selectedRoute['end_time'])),
                                  ],
                                ),
                                const Divider(height: 18),
                                Row(
                                  children: [
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Icon(
                                              Icons
                                                  .directions_bus_filled_outlined,
                                              size: 16,
                                              color: _textSecondary),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text('Assigned Bus',
                                                    style: GoogleFonts.inter(
                                                        fontSize: 10,
                                                        color: _textSecondary)),
                                                Text(
                                                  resolveBusName(
                                                      _selectedRoute),
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Expanded(
                                      child: Row(
                                        children: [
                                          Icon(Icons.person_pin_circle_outlined,
                                              size: 16, color: _textSecondary),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Text('Driver',
                                                    style: GoogleFonts.inter(
                                                        fontSize: 10,
                                                        color: _textSecondary)),
                                                Text(
                                                  resolveDriverName(
                                                      _selectedRoute),
                                                  style: GoogleFonts.inter(
                                                      fontSize: 12,
                                                      fontWeight:
                                                          FontWeight.bold),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                              ],
                                            ),
                                          ),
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

              final stopsTimelineCard = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Stops (${_selectedRouteStops.length})',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 12),
                    if (_isLoadingStops)
                      const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: CircularProgressIndicator()))
                    else if (_selectedRouteStops.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(16),
                          child: Center(child: Text('No stops defined.')))
                    else
                      ListView.builder(
                        shrinkWrap: true,
                        physics: isDesktopSplit
                            ? null
                            : const NeverScrollableScrollPhysics(),
                        itemCount: _selectedRouteStops.length,
                        itemBuilder: (context, idx) {
                          final stop = _selectedRouteStops[idx];
                          return _buildStopTimelineItem(
                            idx + 1,
                            stop['stop_name'] ?? '',
                            _formatTime(stop['estimated_arrival']),
                            _selectedRoute?['area_zone'] ?? '',
                            isLast: idx == _selectedRouteStops.length - 1,
                          );
                        },
                      ),
                  ],
                ),
              );

              final quickActionsCard = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Quick Actions',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, fontSize: 14)),
                    const SizedBox(height: 10),
                    GridView.count(
                      shrinkWrap: true,
                      physics: const NeverScrollableScrollPhysics(),
                      crossAxisCount: 2,
                      mainAxisSpacing: 8,
                      crossAxisSpacing: 8,
                      childAspectRatio: isCompactList ? 3.2 : 3.8,
                      children: [
                        _buildQuickActionButton(
                            Icons.auto_fix_high_outlined, 'Optimize Route', () {
                          if (_selectedRoute != null)
                            _optimizeSelectedRoute(_selectedRoute);
                        }),
                        _buildQuickActionButton(
                            Icons.swap_horiz_rounded, 'Clone Reverse', () {
                          if (_selectedRoute != null)
                            _cloneReverseSelectedRoute(_selectedRoute);
                        }),
                        _buildQuickActionButton(
                            Icons.edit_road_outlined, 'Edit Route', () {
                          if (_selectedRoute != null)
                            _showRouteFormDialog(_selectedRoute);
                        }),
                        _buildQuickActionButton(
                            Icons.copy_all_outlined, 'Duplicate Route', () {
                          if (_selectedRoute != null)
                            _duplicateRoute(_selectedRoute);
                        }),
                        _buildQuickActionButton(
                            Icons.directions_bus_filled_outlined,
                            'Assign Bus / Driver', () {
                          if (_selectedRoute != null)
                            _showRouteFormDialog(_selectedRoute);
                        }),
                        _buildQuickActionButton(
                            Icons.delete_outline_rounded, 'Delete Route', () {
                          if (_selectedRoute != null)
                            _deleteRoute(_selectedRoute);
                        }, color: _red),
                      ],
                    ),
                  ],
                ),
              );

              if (!isDesktopSplit) {
                return Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      routePreviewCard,
                      const SizedBox(height: 14),
                      isCompactList
                          ? routesListCard
                          : SizedBox(height: 460, child: routesListCard),
                      const SizedBox(height: 14),
                      stopsTimelineCard,
                      const SizedBox(height: 14),
                      quickActionsCard,
                    ],
                  ),
                );
              }

              return Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 24),
                child: SizedBox(
                  height: 650,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(flex: 5, child: routesListCard),
                      const SizedBox(width: 24),
                      Expanded(
                        flex: 4,
                        child: SingleChildScrollView(child: routePreviewCard),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        flex: 3,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(
                              child: SingleChildScrollView(
                                  child: stopsTimelineCard),
                            ),
                            const SizedBox(height: 16),
                            quickActionsCard,
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }

  String _computeRouteDuration(dynamic route) {
    final s = route?['start_time']?.toString();
    final e = route?['end_time']?.toString();
    if (s != null && e != null) {
      try {
        final sp = s.split(':');
        final ep = e.split(':');
        if (sp.length >= 2 && ep.length >= 2) {
          final sm = int.parse(sp[0]) * 60 + int.parse(sp[1]);
          final em = int.parse(ep[0]) * 60 + int.parse(ep[1]);
          if (em > sm) return '${em - sm} mins';
        }
      } catch (_) {}
    }
    final km = double.tryParse('${route?['distance_km'] ?? 0}') ?? 0;
    if (km > 0) return '${(km * 2.5).round()} mins';
    return '—';
  }

  Future<void> _optimizeSelectedRoute(dynamic route) async {
    try {
      await ApiService().post('/transport/routes/${route['id']}/optimize', {});
      await _loadData();
      if (_selectedRoute != null) _loadStopsForRoute(_selectedRoute['id']);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Route stops re-ordered by nearest sequence.'),
              backgroundColor: _green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Optimization failed: $e'), backgroundColor: _red),
        );
      }
    }
  }

  Future<void> _cloneReverseSelectedRoute(dynamic route) async {
    try {
      await ApiService()
          .post('/transport/routes/${route['id']}/clone-reverse', {});
      await _loadData();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Reversed return route created successfully.'),
              backgroundColor: _green),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Clone reverse failed: $e'), backgroundColor: _red),
        );
      }
    }
  }

  // Helper widgets for Route Management
  Widget _buildKPICard(
      String title, String value, String sub, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 15),
              ),
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    sub,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: _textPrimary,
              height: 1.1,
              letterSpacing: -0.5,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: _textSecondary,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  Widget _buildRouteInfoItem(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label,
            style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
        const SizedBox(height: 2),
        Text(val,
            style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  Widget _buildStopTimelineItem(
      int order, String name, String time, String area,
      {bool isLast = false}) {
    return InkWell(
      onTap: () => _showStopDetailsDialog({
        'stop_name': name,
        'estimated_arrival': time,
        'area': area,
        'order': order
      }),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Order Timeline node
          Column(
            children: [
              Container(
                width: 22,
                height: 22,
                decoration: BoxDecoration(
                    color: _accent.withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                    border: Border.all(color: _accent, width: 1.5)),
                child: Center(
                  child: Text('$order',
                      style: GoogleFonts.inter(
                          color: _accent,
                          fontWeight: FontWeight.bold,
                          fontSize: 10)),
                ),
              ),
              if (!isLast)
                Container(
                  width: 2,
                  height: 40,
                  color: _border,
                ),
            ],
          ),
          const SizedBox(width: 12),
          // Content
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                        child: Text(name,
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary),
                            overflow: TextOverflow.ellipsis)),
                    Text(time,
                        style: GoogleFonts.inter(
                            fontSize: 11, color: _textSecondary)),
                  ],
                ),
                const SizedBox(height: 2),
                Text(area,
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
                const SizedBox(height: 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionButton(
      IconData icon, String label, VoidCallback onPressed,
      {Color color = _accent}) {
    return OutlinedButton(
      onPressed: onPressed,
      style: OutlinedButton.styleFrom(
        side: BorderSide(color: color.withValues(alpha: 0.5)),
        foregroundColor: color,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 4),
      ),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 14),
          const SizedBox(width: 4),
          Expanded(
            child: Text(
              label,
              style:
                  GoogleFonts.inter(fontSize: 10, fontWeight: FontWeight.w600),
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
            ),
          ),
        ],
      ),
    );
  }

  // --- CRUD Dialog Form (Add/Edit Route with Stops) ---
  void _showRouteFormDialog(dynamic existing) {
    final bool isEdit = existing != null;
    final formKey = GlobalKey<FormState>();

    final codeController =
        TextEditingController(text: existing?['route_code'] ?? '');
    final nameController =
        TextEditingController(text: existing?['route_name'] ?? '');
    final areaController =
        TextEditingController(text: existing?['area_zone'] ?? '');
    final distanceController = TextEditingController(
        text: (existing?['distance_km'] ?? 0.0).toString());
    final avgSpeedController = TextEditingController(
        text: (existing?['avg_speed_kmh'] ?? 30.0).toString());

    final startTimeController =
        TextEditingController(text: existing?['start_time'] ?? '06:30:00');
    final endTimeController =
        TextEditingController(text: existing?['end_time'] ?? '07:22:00');

    String? selectedVehicleId = existing?['vehicle_id']?.toString() ??
        existing?['bus_routes']?['id']?.toString() ??
        existing?['vehicles']?['id']?.toString();
    String? selectedDriverId = existing?['driver_id']?.toString() ??
        existing?['drivers']?['id']?.toString();
    String status = existing?['status'] ?? 'Active';

    // List of stops in form state (pre-populate safely if available)
    List<Map<String, dynamic>> formStops = [];
    if (isEdit && existing != null) {
      final initialStops =
          (existing['bus_stops'] ?? existing['stops']) as List? ?? [];
      formStops = initialStops.map<Map<String, dynamic>>((s) {
        return {
          "id": s["id"]?.toString(),
          "stop_name": s["stop_name"]?.toString() ?? 'Stop',
          "latitude": s["latitude"] != null
              ? (double.tryParse(s["latitude"].toString()) ?? 28.62)
              : 28.62,
          "longitude": s["longitude"] != null
              ? (double.tryParse(s["longitude"].toString()) ?? 77.36)
              : 77.36,
          "stop_order": s["stop_order"] != null
              ? (int.tryParse(s["stop_order"].toString()) ?? 1)
              : 1,
          "estimated_arrival": s["estimated_arrival"]?.toString() ?? '06:30:00',
        };
      }).toList();
    }

    showDialog(
      context: context,
      builder: (ctx) {
        bool hasAttemptedFetch = false;
        return StatefulBuilder(
          builder: (context, setDialogState) {
            // Load stops once asynchronously if edit and formStops is empty
            if (isEdit &&
                formStops.isEmpty &&
                existing?['id'] != null &&
                !hasAttemptedFetch) {
              hasAttemptedFetch = true;
              ApiService()
                  .get('/transport/routes/${existing['id']}', useCache: false)
                  .then((res) {
                final fetchedRoute = res['data']?['route'] ?? res['data'] ?? {};
                final stops = (res['data']?['stops'] ??
                        res['data']?['bus_stops']) as List? ??
                    [];
                if (mounted) {
                  setDialogState(() {
                    if (fetchedRoute['vehicle_id'] != null) {
                      selectedVehicleId = fetchedRoute['vehicle_id'].toString();
                    }
                    if (fetchedRoute['driver_id'] != null) {
                      selectedDriverId = fetchedRoute['driver_id'].toString();
                    }
                    if (stops.isNotEmpty) {
                      formStops = stops.map<Map<String, dynamic>>((s) {
                        return {
                          "id": s["id"]?.toString(),
                          "stop_name": s["stop_name"]?.toString() ?? 'Stop',
                          "latitude": s["latitude"] != null
                              ? (double.tryParse(s["latitude"].toString()) ??
                                  28.62)
                              : 28.62,
                          "longitude": s["longitude"] != null
                              ? (double.tryParse(s["longitude"].toString()) ??
                                  77.36)
                              : 77.36,
                          "stop_order": s["stop_order"] != null
                              ? (int.tryParse(s["stop_order"].toString()) ?? 1)
                              : 1,
                          "estimated_arrival":
                              s["estimated_arrival"]?.toString() ?? '06:30:00',
                        };
                      }).toList();
                    }
                  });
                }
              }).catchError((e) {
                debugPrint("Route details fetch error: $e");
              });
            }

            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 860),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16)),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _accent.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                        isEdit
                            ? Icons.edit_road_rounded
                            : Icons.add_road_rounded,
                        color: _accent,
                        size: 20),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      isEdit ? 'Edit Route Details' : 'Create New Route',
                      style: GoogleFonts.inter(
                          fontWeight: FontWeight.bold, fontSize: 18),
                    ),
                  ),
                ],
              ),
              content: Builder(
                builder: (context) {
                  final screenWidth = MediaQuery.sizeOf(context).width;
                  final screenHeight = MediaQuery.sizeOf(context).height;
                  final kbBottom = MediaQuery.viewInsetsOf(context).bottom;
                  final bool isMobile = screenWidth < 700;

                  return SizedBox(
                    width: isMobile ? screenWidth * 0.95 : 820,
                    height: (screenHeight - kbBottom - 150)
                        .clamp(220.0, screenHeight * 0.76),
                    child: Form(
                      key: formKey,
                      child: isMobile
                          ? SingleChildScrollView(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.stretch,
                                children: [
                                  _buildRouteFieldsColumn(
                                    context: context,
                                    codeController: codeController,
                                    nameController: nameController,
                                    areaController: areaController,
                                    distanceController: distanceController,
                                    avgSpeedController: avgSpeedController,
                                    startTimeController: startTimeController,
                                    endTimeController: endTimeController,
                                    selectedVehicleId: selectedVehicleId,
                                    selectedDriverId: selectedDriverId,
                                    status: status,
                                    onVehicleChanged: (val) => setDialogState(
                                        () => selectedVehicleId = val),
                                    onDriverChanged: (val) => setDialogState(
                                        () => selectedDriverId = val),
                                    onStatusChanged: (val) =>
                                        setDialogState(() => status = val),
                                    onCalculateImpact: () {
                                      _recalculateLocalTelemetry(
                                        formStops,
                                        startTimeController.text,
                                        avgSpeedController.text,
                                        distanceController,
                                        endTimeController,
                                      );
                                      setDialogState(() {});
                                    },
                                  ),
                                  const Divider(height: 32),
                                  _buildStopsReorderView(
                                    formStops: formStops,
                                    setDialogState: setDialogState,
                                    onReorderChanged: () {
                                      _recalculateLocalTelemetry(
                                        formStops,
                                        startTimeController.text,
                                        avgSpeedController.text,
                                        distanceController,
                                        endTimeController,
                                      );
                                    },
                                  ),
                                ],
                              ),
                            )
                          : Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                // Left Section: Route Fields
                                Expanded(
                                  flex: 5,
                                  child: SingleChildScrollView(
                                    padding: const EdgeInsets.only(right: 12),
                                    child: _buildRouteFieldsColumn(
                                      context: context,
                                      codeController: codeController,
                                      nameController: nameController,
                                      areaController: areaController,
                                      distanceController: distanceController,
                                      avgSpeedController: avgSpeedController,
                                      startTimeController: startTimeController,
                                      endTimeController: endTimeController,
                                      selectedVehicleId: selectedVehicleId,
                                      selectedDriverId: selectedDriverId,
                                      status: status,
                                      onVehicleChanged: (val) => setDialogState(
                                          () => selectedVehicleId = val),
                                      onDriverChanged: (val) => setDialogState(
                                          () => selectedDriverId = val),
                                      onStatusChanged: (val) =>
                                          setDialogState(() => status = val),
                                      onCalculateImpact: () {
                                        _recalculateLocalTelemetry(
                                          formStops,
                                          startTimeController.text,
                                          avgSpeedController.text,
                                          distanceController,
                                          endTimeController,
                                        );
                                        setDialogState(() {});
                                      },
                                    ),
                                  ),
                                ),

                                const VerticalDivider(width: 24, thickness: 1),

                                // Right Section: Stops Sequence & Drag Reordering
                                Expanded(
                                  flex: 5,
                                  child: _buildStopsReorderView(
                                    formStops: formStops,
                                    setDialogState: setDialogState,
                                    onReorderChanged: () {
                                      _recalculateLocalTelemetry(
                                        formStops,
                                        startTimeController.text,
                                        avgSpeedController.text,
                                        distanceController,
                                        endTimeController,
                                      );
                                    },
                                  ),
                                ),
                              ],
                            ),
                    ),
                  );
                },
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: Text('Cancel',
                      style: GoogleFonts.inter(color: Colors.grey[700])),
                ),
                ElevatedButton(
                  onPressed: () async {
                    if (formKey.currentState!.validate()) {
                      final instituteId = ref
                          .read(authProvider)
                          .userData?['institute_id']
                          ?.toString();
                      final payload = {
                        "institute_id": instituteId,
                        "route_code": codeController.text,
                        "route_name": nameController.text,
                        "area_zone": areaController.text,
                        "distance_km":
                            double.tryParse(distanceController.text) ?? 0.0,
                        "avg_speed_kmh":
                            double.tryParse(avgSpeedController.text) ?? 30.0,
                        "start_time": startTimeController.text,
                        "end_time": endTimeController.text,
                        "vehicle_id": selectedVehicleId,
                        "driver_id": selectedDriverId,
                        "status": status,
                        "stops": formStops
                      };

                      try {
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/routes/${existing['id']}', payload);
                        } else {
                          await ApiService().post('/transport/routes', payload);
                        }
                        if (ctx.mounted) Navigator.pop(ctx);
                        if (!mounted) return;
                        await _ensureLookupsLoaded(forceReload: true);
                        setState(() {});
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(isEdit
                                ? 'Route updated successfully'
                                : 'Route created successfully'),
                            backgroundColor: _green,
                          ),
                        );
                      } catch (e) {
                        if (!mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text('Failed to save route: $e'),
                            backgroundColor: _red,
                          ),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                        horizontal: 20, vertical: 12),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text(isEdit ? 'Save Changes' : 'Create Route',
                      style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildRouteFieldsColumn({
    required BuildContext context,
    required TextEditingController codeController,
    required TextEditingController nameController,
    required TextEditingController areaController,
    required TextEditingController distanceController,
    required TextEditingController avgSpeedController,
    required TextEditingController startTimeController,
    required TextEditingController endTimeController,
    required String? selectedVehicleId,
    required String? selectedDriverId,
    required String status,
    required ValueChanged<String?> onVehicleChanged,
    required ValueChanged<String?> onDriverChanged,
    required ValueChanged<String> onStatusChanged,
    required VoidCallback onCalculateImpact,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        TextFormField(
          controller: codeController,
          decoration: const InputDecoration(
              labelText: 'Route Code *',
              border: OutlineInputBorder(),
              isDense: true),
          validator: (val) => val == null || val.isEmpty ? 'Required' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: nameController,
          decoration: const InputDecoration(
              labelText: 'Route Name *',
              border: OutlineInputBorder(),
              isDense: true),
          validator: (val) => val == null || val.isEmpty ? 'Required' : null,
        ),
        const SizedBox(height: 12),
        TextFormField(
          controller: areaController,
          decoration: const InputDecoration(
              labelText: 'Area / Zone *',
              border: OutlineInputBorder(),
              isDense: true),
          validator: (val) => val == null || val.isEmpty ? 'Required' : null,
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: TextFormField(
                controller: avgSpeedController,
                decoration: const InputDecoration(
                  labelText: 'Avg Speed (km/h) *',
                  hintText: '30',
                  border: OutlineInputBorder(),
                  isDense: true,
                  suffixText: 'km/h',
                ),
                keyboardType: TextInputType.number,
                validator: (val) =>
                    val == null || val.isEmpty ? 'Required' : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                controller: distanceController,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'Distance (km) *',
                  hintText: 'Auto-calculated',
                  helperText: 'Auto via OSM Routing',
                  border: OutlineInputBorder(),
                  isDense: true,
                  suffixIcon:
                      Icon(Icons.lock_clock_outlined, size: 16, color: _gray),
                ),
                keyboardType: TextInputType.number,
                validator: (val) =>
                    val == null || val.isEmpty ? 'Required' : null,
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
                readOnly: true,
                onTap: () => _selectStartTime(
                    context, startTimeController, onCalculateImpact),
                decoration: InputDecoration(
                  labelText: 'Start Time *',
                  hintText: 'HH:MM:SS',
                  border: const OutlineInputBorder(),
                  isDense: true,
                  suffixIcon: IconButton(
                    icon: const Icon(Icons.access_time_rounded,
                        size: 18, color: _accent),
                    onPressed: () => _selectStartTime(
                        context, startTimeController, onCalculateImpact),
                  ),
                ),
                validator: (val) =>
                    val == null || val.isEmpty ? 'Required' : null,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextFormField(
                controller: endTimeController,
                readOnly: true,
                decoration: const InputDecoration(
                  labelText: 'End Time *',
                  hintText: 'Auto-calculated',
                  helperText: 'Auto via ETAs',
                  border: OutlineInputBorder(),
                  isDense: true,
                  suffixIcon:
                      Icon(Icons.lock_clock_outlined, size: 16, color: _gray),
                ),
                validator: (val) =>
                    val == null || val.isEmpty ? 'Required' : null,
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            onPressed: onCalculateImpact,
            icon:
                const Icon(Icons.calculate_outlined, size: 18, color: _accent),
            label: Text(
              'Recalculate ETAs & End Time',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold, fontSize: 12, color: _accent),
            ),
            style: OutlinedButton.styleFrom(
              padding: const EdgeInsets.symmetric(vertical: 10),
              side: const BorderSide(color: _accent),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8)),
            ),
          ),
        ),
        const SizedBox(height: 12),
        Builder(
          builder: (context) {
            final Map<String, String> vehicleOptions = {};
            for (var v in _vehicles) {
              if (v['id'] != null) {
                final idStr = v['id'].toString();
                final numStr = v['registration_no']?.toString() ??
                    v['bus_number']?.toString() ??
                    'Bus';
                final typeStr = v['vehicle_type']?.toString() ?? 'Vehicle';
                vehicleOptions[idStr] = '$numStr ($typeStr)';
              }
            }
            final String? validVehicleId = (selectedVehicleId != null &&
                    vehicleOptions.containsKey(selectedVehicleId))
                ? selectedVehicleId
                : null;

            return AppSearchableDropdownFormField<String?>.fromMenuItems(
              isExpanded: true,
              initialValue: validVehicleId,
              decoration: const InputDecoration(
                  labelText: 'Assign Bus / Vehicle',
                  border: OutlineInputBorder(),
                  isDense: true),
              items: [
                const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Unassigned', overflow: TextOverflow.ellipsis)),
                ...vehicleOptions.entries.map((e) => DropdownMenuItem<String?>(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis))),
              ],
              onChanged: (val) => onVehicleChanged(val),
            );
          },
        ),
        const SizedBox(height: 12),
        Builder(
          builder: (context) {
            final Map<String, String> driverOptions = {};
            for (var d in _drivers) {
              if (d['id'] != null) {
                final idStr = d['id'].toString();
                final nameStr = d['name']?.toString() ?? 'Driver';
                driverOptions[idStr] = nameStr;
              }
            }
            for (var r in _routes) {
              final drv = r['drivers'];
              if (drv is Map && drv['id'] != null) {
                final idStr = drv['id'].toString();
                if (!driverOptions.containsKey(idStr)) {
                  final nameStr = drv['name']?.toString() ?? 'Driver';
                  driverOptions[idStr] = nameStr;
                }
              } else if (r['driver_id'] != null) {
                final idStr = r['driver_id'].toString();
                if (!driverOptions.containsKey(idStr)) {
                  final nameStr = r['driver_name']?.toString() ?? 'Driver';
                  driverOptions[idStr] = nameStr;
                }
              }
            }
            final String? validDriverId = (selectedDriverId != null &&
                    driverOptions.containsKey(selectedDriverId))
                ? selectedDriverId
                : null;

            return AppSearchableDropdownFormField<String?>.fromMenuItems(
              isExpanded: true,
              initialValue: validDriverId,
              decoration: const InputDecoration(
                  labelText: 'Assign Driver',
                  border: OutlineInputBorder(),
                  isDense: true),
              items: [
                const DropdownMenuItem<String?>(
                    value: null,
                    child: Text('Unassigned', overflow: TextOverflow.ellipsis)),
                ...driverOptions.entries.map((e) => DropdownMenuItem<String?>(
                    value: e.key,
                    child: Text(e.value, overflow: TextOverflow.ellipsis))),
              ],
              onChanged: (val) => onDriverChanged(val),
            );
          },
        ),
        const SizedBox(height: 12),
        AppSearchableDropdownFormField<String>.fromMenuItems(
          isExpanded: true,
          initialValue: ['Active', 'Inactive', 'Draft'].contains(status)
              ? status
              : 'Active',
          decoration: const InputDecoration(
              labelText: 'Status *',
              border: OutlineInputBorder(),
              isDense: true),
          items: SystemLookupService.instance.cachedLabels('ROUTE_STATUS', platformMode: false, fallback: const ['Active', 'Inactive', 'Draft'])
              .map((s) => DropdownMenuItem(
                  value: s, child: Text(s, overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: (val) => onStatusChanged(val!),
        ),
      ],
    );
  }

  Widget _buildStopsReorderView({
    required List<Map<String, dynamic>> formStops,
    required StateSetter setDialogState,
    VoidCallback? onReorderChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'Stops Sequence (${formStops.length})',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  color: const Color(0xFF1E293B)),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: const Color(0xFFEFF6FF),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: const Color(0xFFBFDBFE)),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.drag_indicator_rounded,
                      size: 14, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 4),
                  Text(
                    'Drag handles to set order',
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (formStops.isEmpty)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: _inputBg,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: _border),
            ),
            child: Column(
              children: [
                const Icon(Icons.pin_drop_outlined,
                    size: 36, color: Color(0xFF94A3B8)),
                const SizedBox(height: 8),
                Text(
                  'No stops assigned to this route yet.',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: const Color(0xFF475569)),
                ),
                const SizedBox(height: 4),
                Text(
                  'Use the separate "Add / Edit Stop Location" section on the map to add stops to this route.',
                  textAlign: TextAlign.center,
                  style: GoogleFonts.inter(
                      fontSize: 11, color: const Color(0xFF94A3B8)),
                ),
              ],
            ),
          )
        else
          Expanded(
            child: ReorderableListView.builder(
              shrinkWrap: true,
              buildDefaultDragHandles: false,
              itemCount: formStops.length,
              onReorder: (int oldIndex, int newIndex) {
                setDialogState(() {
                  if (oldIndex < newIndex) {
                    newIndex -= 1;
                  }
                  final item = formStops.removeAt(oldIndex);
                  formStops.insert(newIndex, item);
                  for (int k = 0; k < formStops.length; k++) {
                    formStops[k]['stop_order'] = k + 1;
                  }
                  if (onReorderChanged != null) {
                    onReorderChanged();
                  }
                });
              },
              itemBuilder: (context, sIdx) {
                final stop = formStops[sIdx];
                final String stopKey = stop['id'] != null
                    ? stop['id'].toString()
                    : 'stop_${sIdx}_${stop['stop_name']}';

                return Container(
                  key: ValueKey(stopKey),
                  margin: const EdgeInsets.only(bottom: 10),
                  decoration: BoxDecoration(
                    color: _cardBg,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: _border),
                    boxShadow: const [
                      BoxShadow(
                          color: Color(0x0A0F172A),
                          blurRadius: 6,
                          offset: Offset(0, 2)),
                    ],
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 10),
                    child: Row(
                      children: [
                        // Sequence Badge
                        Container(
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            gradient: const LinearGradient(
                              colors: [Color(0xFF3B82F6), Color(0xFF1D4ED8)],
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                            ),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Center(
                            child: Text(
                              '${sIdx + 1}',
                              style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 12,
                                  fontWeight: FontWeight.bold),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        // Stop Title & Time
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stop['stop_name'] ?? 'Unnamed Stop',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 13,
                                    color: const Color(0xFF1E293B)),
                                overflow: TextOverflow.ellipsis,
                              ),
                              const SizedBox(height: 3),
                              Row(
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 6, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: const Color(0xFFF1F5F9),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.access_time_rounded,
                                            size: 10, color: Color(0xFF64748B)),
                                        const SizedBox(width: 3),
                                        Text(
                                          'Arrival: ${stop['estimated_arrival'] ?? 'N/A'}',
                                          style: GoogleFonts.inter(
                                              fontSize: 10,
                                              color: const Color(0xFF475569),
                                              fontWeight: FontWeight.w500),
                                        ),
                                      ],
                                    ),
                                  ),
                                  if (stop['latitude'] != null &&
                                      stop['longitude'] != null) ...[
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Lat: ${stop['latitude']}, Lng: ${stop['longitude']}',
                                        style: GoogleFonts.inter(
                                            fontSize: 10,
                                            color: const Color(0xFF94A3B8)),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ],
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 8),
                        // Delete Action
                        InkWell(
                          borderRadius: BorderRadius.circular(6),
                          onTap: () {
                            setDialogState(() {
                              formStops.removeAt(sIdx);
                              for (int k = 0; k < formStops.length; k++) {
                                formStops[k]['stop_order'] = k + 1;
                              }
                            });
                          },
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: const Color(0xFFFEF2F2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Icon(Icons.delete_outline_rounded,
                                color: Color(0xFFEF4444), size: 16),
                          ),
                        ),
                        const SizedBox(width: 6),
                        // Grip Handle Icon
                        ReorderableDragStartListener(
                          index: sIdx,
                          child: Container(
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: _inputBg,
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: _border),
                            ),
                            child: const Icon(Icons.drag_indicator_rounded,
                                color: Color(0xFF64748B), size: 16),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
      ],
    );
  }

  Widget _buildTripsFilterDropdown({
    required String value,
    required List<DropdownMenuItem<String>> items,
    required ValueChanged<String?> onChanged,
    required double width,
  }) {
    return Container(
      width: width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: value,
          items: items.map((item) {
            final childWidget = item.child;
            if (childWidget is Text) {
              return DropdownMenuItem<String>(
                value: item.value,
                child: Text(
                  childWidget.data ?? '',
                  style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                  overflow: TextOverflow.ellipsis,
                ),
              );
            }
            return item;
          }).toList(),
          onChanged: onChanged,
          icon: Icon(Icons.arrow_drop_down, color: _textSecondary),
          style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
          dropdownColor: _cardBg,
          isExpanded: true,
        ),
      ),
    );
  }

  // --- LIVE TRACKING VIEW IMPLEMENTATION ---
  Future<void> _loadLiveTrackingData({bool isSilent = false}) async {
    if (_isLoadingLiveTracking) return;
    if (_trackingVehicles.isEmpty && !isSilent) {
      setState(() => _isLoadingLiveTracking = true);
    }
    try {
      final instituteId =
          ref.read(authProvider).userData?['institute_id']?.toString();
      final hasInstitute = instituteId != null && instituteId.isNotEmpty;
      final summaryPath = hasInstitute
          ? '/transport/dashboard/summary?institute_id=$instituteId'
          : '/transport/dashboard/summary';
      final alertsPath = hasInstitute
          ? '/transport/alerts?page_size=10&institute_id=$instituteId'
          : '/transport/alerts?page_size=10';
      final vehiclesPath = hasInstitute
          ? '/transport/vehicles?page_size=100&institute_id=$instituteId&sort_by=$_trackingSortBy&sort_dir=$_trackingSortDir'
          : '/transport/vehicles?page_size=100&sort_by=$_trackingSortBy&sort_dir=$_trackingSortDir';

      final results = await Future.wait([
        ApiService().get(summaryPath, useCache: false),
        ApiService().get(alertsPath, useCache: false),
        ApiService().get(vehiclesPath, useCache: false),
      ]);

      if (mounted) {
        setState(() {
          _trackingSummary = results[0]['data'] != null
              ? Map<String, dynamic>.from(results[0]['data'])
              : {};
          _trackingAlerts = results[1]['data']?['alerts'] ?? [];

          final vehData = results[2]['data'];
          if (vehData is Map && vehData['vehicles'] is List) {
            _trackingVehicles = vehData['vehicles'];
          } else if (vehData is List) {
            _trackingVehicles = vehData;
          } else {
            _trackingVehicles = [];
          }

          // Pre-select first tracked vehicle if none is selected
          if (_selectedTrackingVehicle == null &&
              _trackingVehicles.isNotEmpty) {
            _selectedTrackingVehicle = _trackingVehicles.firstWhere(
              (v) => (v['latest_location'] ?? v['current_location']) != null,
              orElse: () => _trackingVehicles[0],
            );
            _updateTrackingMapForVehicle(_selectedTrackingVehicle);
          }

          _isLoadingLiveTracking = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isLoadingLiveTracking = false);
        if (!isSilent) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text('Error loading live tracking: $e'),
              backgroundColor: _red,
              duration: const Duration(seconds: 6),
            ),
          );
        }
      }
    }
  }

  Future<List<LatLng>> _fetchOSMRoutePoints(List<LatLng> stopCoords) async {
    if (stopCoords.length < 2) return stopCoords;
    final osmPts = await OsmRoutingHelper.fetchRoadPolyline(
      stopCoords.map((c) => OsmCoord(c.latitude, c.longitude)).toList(),
      userAgent: 'EduSHAMIIT-Admin/1.0 (com.edushamiit.admin)',
    );
    return osmPts.map((c) => LatLng(c.lat, c.lng)).toList();
  }

  Future<void> _updateTrackingMapForVehicle(dynamic vehicle) async {
    if (vehicle == null) return;

    final route = _routes.firstWhere(
      (r) => r['vehicle_id']?.toString() == vehicle['id']?.toString(),
      orElse: () => null,
    );

    if (route != null) {
      try {
        final res = await ApiService()
            .get('/transport/routes/${route['id']}', useCache: false);
        final stops = res['data']?['stops'] ?? [];
        final stopCoords = stops
            .map<LatLng>((s) {
              final lat =
                  double.tryParse(s['latitude']?.toString() ?? '0') ?? 0.0;
              final lng =
                  double.tryParse(s['longitude']?.toString() ?? '0') ?? 0.0;
              return LatLng(lat, lng);
            })
            .where((c) => c.latitude != 0.0 && c.longitude != 0.0)
            .toList();

        final osmPoints = await _fetchOSMRoutePoints(stopCoords);

        if (mounted) {
          setState(() {
            _trackingSelectedRouteStops = stops;
            _trackingRoutePoints = osmPoints;

            final vehLoc =
                vehicle['latest_location'] ?? vehicle['current_location'];
            if (vehLoc != null) {
              final lat =
                  double.tryParse(vehLoc['latitude']?.toString() ?? '0') ?? 0.0;
              final lng =
                  double.tryParse(vehLoc['longitude']?.toString() ?? '0') ??
                      0.0;
              if (lat != 0.0 && lng != 0.0) {
                try {
                  _trackingMapController.move(LatLng(lat, lng), 13.0);
                } catch (_) {}
              }
            } else if (stopCoords.isNotEmpty) {
              try {
                _trackingMapController.move(stopCoords[0], 13.0);
              } catch (_) {}
            }
          });
        }
      } catch (e) {
        debugPrint('Failed to load stops for tracking: $e');
      }
    } else {
      if (mounted) {
        setState(() {
          _trackingSelectedRouteStops = [];
          _trackingRoutePoints = [];
        });
      }
    }
  }

  Widget _buildTrackingSummaryCard(
      String title, String value, String subtitle, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.08), shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 10,
                        color: _textSecondary,
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                const SizedBox(height: 2),
                Text(subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 9,
                        color: _textSecondary,
                        fontWeight: FontWeight.w500)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Color _getVehicleStatusColor(String? status) {
    final s = (status ?? '').toLowerCase();
    if (s.contains('on_route') || s.contains('active')) return _green;
    if (s.contains('delayed')) return _red;
    if (s.contains('at_institute') || s.contains('at_stop') || s.contains('stop'))
      return _orange;
    return _gray;
  }

  String _getVehicleStatusText(String? status) {
    final s = (status ?? '').toLowerCase();
    if (s.contains('on_route') || s.contains('active')) return 'On Route';
    if (s.contains('delayed')) return 'Delayed';
    if (s.contains('at_institute') || s.contains('at_stop') || s.contains('stop'))
      return 'At Stop';
    if (s.contains('completed')) return 'Completed';
    return 'Offline';
  }

  Widget _buildLiveTrackingTab() {
    final filteredVehicles = _trackingVehicles.where((v) {
      if (_trackingSearchQuery.isNotEmpty) {
        final q = _trackingSearchQuery.toLowerCase();
        final busNum = (v['bus_number'] ?? '').toString().toLowerCase();
        final regNum = (v['registration_no'] ?? '').toString().toLowerCase();
        final type = (v['vehicle_type'] ?? '').toString().toLowerCase();
        if (!busNum.contains(q) && !regNum.contains(q) && !type.contains(q))
          return false;
      }
      if (_trackingStatusFilter != 'All') {
        final status = _getVehicleStatusText(v['live_status']);
        if (status != _trackingStatusFilter) return false;
      }
      if (_trackingBusFilter != 'All') {
        if (v['id']?.toString() != _trackingBusFilter) return false;
      }
      if (_trackingRouteFilter != 'All') {
        // Find if vehicle is assigned to the selected route
        final hasRoute = _routes.any((r) =>
            r['id']?.toString() == _trackingRouteFilter &&
            r['vehicle_id']?.toString() == v['id']?.toString());
        if (!hasRoute) return false;
      }
      return true;
    }).toList();

    final totalCount = _trackingSummary['total_vehicles'] ?? 0;
    final offlineCount = _trackingSummary['offline'] ?? 0;
    final activeCount = totalCount - offlineCount;
    final onRouteCount = _trackingSummary['on_route'] ?? 0;
    final atStopCount = _trackingSummary['at_institute'] ?? 0;
    final delayedCount = _trackingSummary['delayed'] ?? 0;
    final completedTrips = _trackingSummary['completed_trips_today'] ?? 0;
    final onTimePerfVal = totalCount > 0
        ? ((totalCount - delayedCount) / totalCount * 100)
        : 100.0;
    final onTimePerf = '${onTimePerfVal.toStringAsFixed(1)}%';

    // Bottom Table Pagination
    final total = filteredVehicles.length;
    final totalPages = (total / _trackingPageSize).ceil();
    if (_trackingCurrentPage > totalPages && totalPages > 0) {
      _trackingCurrentPage = totalPages;
    } else if (_trackingCurrentPage < 1) {
      _trackingCurrentPage = 1;
    }
    final startIdx =
        total == 0 ? 0 : (_trackingCurrentPage - 1) * _trackingPageSize;
    final endIdx = startIdx + _trackingPageSize > total
        ? total
        : startIdx + _trackingPageSize;
    final paginatedVehicles = filteredVehicles.isEmpty
        ? <dynamic>[]
        : filteredVehicles.sublist(startIdx, endIdx);

    // LatLng for Selected vehicle marker & route stops
    LatLng? busLatLng;
    final selLoc = _selectedTrackingVehicle?['latest_location'] ??
        _selectedTrackingVehicle?['current_location'];
    if (selLoc != null) {
      final lat = double.tryParse(selLoc['latitude']?.toString() ?? '0') ?? 0.0;
      final lng =
          double.tryParse(selLoc['longitude']?.toString() ?? '0') ?? 0.0;
      if (lat != 0.0 && lng != 0.0) {
        busLatLng = LatLng(lat, lng);
      }
    }

    final stopMarkers =
        _trackingSelectedRouteStops.asMap().entries.map<Marker>((entry) {
      final idx = entry.key + 1;
      final s = entry.value;
      final lat = double.tryParse(s['latitude']?.toString() ?? '0') ?? 0.0;
      final lng = double.tryParse(s['longitude']?.toString() ?? '0') ?? 0.0;
      return Marker(
        point: LatLng(lat, lng),
        width: 24,
        height: 24,
        child: Container(
          decoration:
              const BoxDecoration(color: _accent, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Text('$idx',
              style: GoogleFonts.inter(
                  fontSize: 10,
                  color: Colors.white,
                  fontWeight: FontWeight.bold)),
        ),
      );
    }).toList();

    return LayoutBuilder(
      builder: (context, constraints) {
        final bool isMobile = constraints.maxWidth < 900;
        final bool isPhone = constraints.maxWidth < 680;
        final double hPad = isPhone ? 12.0 : 24.0;
        final double mapHeight = isMobile
            ? (MediaQuery.sizeOf(context).height * 0.50).clamp(380.0, 500.0)
            : (_isMapMaximized ? 720.0 : 500.0);

        final kpiCards = [
          _buildTrackingSummaryCard(
              'Active Buses',
              '$activeCount',
              '$activeCount of $totalCount active',
              Icons.directions_bus,
              _accent),
          _buildTrackingSummaryCard(
              'On Route',
              '$onRouteCount',
              '${totalCount > 0 ? ((onRouteCount / totalCount) * 100).toStringAsFixed(1) : '0.0'}% of total',
              Icons.circle_notifications_outlined,
              _green),
          _buildTrackingSummaryCard(
              'At Stop',
              '$atStopCount',
              '${totalCount > 0 ? ((atStopCount / totalCount) * 100).toStringAsFixed(1) : '0.0'}% of total',
              Icons.pause_circle_filled_outlined,
              _orange),
          _buildTrackingSummaryCard(
              'Delayed',
              '$delayedCount',
              '${totalCount > 0 ? ((delayedCount / totalCount) * 100).toStringAsFixed(1) : '0.0'}% of total',
              Icons.error_outline_rounded,
              _red),
          _buildTrackingSummaryCard('Completed Trips', '$completedTrips',
              'Trips completed today', Icons.check_circle_outline, Colors.blue),
          _buildTrackingSummaryCard('On-Time Perf.', onTimePerf,
              'Average this month', Icons.trending_up, Colors.pink),
        ];

        final allMapPoints = <LatLng>[
          ..._trackingRoutePoints,
          ...stopMarkers.map((m) => m.point),
          if (busLatLng != null) busLatLng,
        ];

        final allTrackingMarkers = <Marker>[
          ...stopMarkers,
          if (busLatLng != null)
            Marker(
              point: busLatLng,
              width: 44,
              height: 44,
              child: Container(
                decoration: BoxDecoration(
                  color: _getVehicleStatusColor(
                      _selectedTrackingVehicle?['live_status']),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withValues(alpha: 0.28),
                        blurRadius: 8)
                  ],
                ),
                child: const Icon(Icons.directions_bus,
                    color: Colors.white, size: 22),
              ),
            ),
        ];

        void openTrackingFullscreen() {
          final busTitle = _selectedTrackingVehicle?['vehicle_no'] ??
              _selectedTrackingVehicle?['registration_no'] ??
              _selectedTrackingVehicle?['bus_number'] ??
              'Live Fleet Map';
          final loc = _selectedTrackingVehicle?['latest_location'] ??
              _selectedTrackingVehicle?['current_location'];
          final speedText = '${loc?['speed'] ?? 0} km/h';
          _openFullscreenOsmMap(
            title: '$busTitle • Live Tracking',
            subtitle:
                '${_selectedTrackingVehicle?['driver_name'] ?? 'Unassigned'} • ${_getVehicleStatusText(_selectedTrackingVehicle?['live_status'])} • $speedText',
            initialCenter: busLatLng ?? const LatLng(28.62, 77.36),
            polylinePoints: _trackingRoutePoints,
            markers: allTrackingMarkers,
            fitPoints: allMapPoints,
            bottomCard: _selectedTrackingVehicle == null
                ? null
                : Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: _cardBg.withValues(alpha: 0.96),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: _border),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withValues(alpha: 0.15),
                            blurRadius: 10,
                            offset: const Offset(0, 3)),
                      ],
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            color: _getVehicleStatusColor(
                                    _selectedTrackingVehicle['live_status'])
                                .withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(Icons.directions_bus_rounded,
                              color: _getVehicleStatusColor(
                                  _selectedTrackingVehicle['live_status']),
                              size: 20),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '$busTitle (${_getVehicleStatusText(_selectedTrackingVehicle['live_status'])})',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                    color: _textPrimary),
                              ),
                              Text(
                                'Speed: $speedText • Students: ${_selectedTrackingVehicle['students_on_board'] ?? 0}/${_selectedTrackingVehicle['total_capacity'] ?? _selectedTrackingVehicle['seating_capacity'] ?? 40}',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 11, color: _textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
          );
        }

        final mapContainer = Container(
          height: mapHeight,
          decoration: BoxDecoration(
            color: _cardBg,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(14),
          ),
          clipBehavior: Clip.antiAlias,
          child: Stack(
            children: [
              GestureDetector(
                onVerticalDragStart: (_) {},
                onHorizontalDragStart: (_) {},
                child: Listener(
                  onPointerSignal: (pointerSignal) {
                    if (pointerSignal is PointerScrollEvent) {
                      final double zoomDelta =
                          pointerSignal.scrollDelta.dy < 0 ? 0.2 : -0.2;
                      final double newZoom =
                          (_trackingMapController.camera.zoom + zoomDelta)
                              .clamp(1.0, 19.0);
                      _trackingMapController.move(
                          _trackingMapController.camera.center, newZoom);
                    }
                  },
                  child: FlutterMap(
                    mapController: _trackingMapController,
                    options: MapOptions(
                      initialCenter: busLatLng ?? const LatLng(28.62, 77.36),
                      initialZoom: 13.0,
                      interactionOptions: const InteractionOptions(
                        flags: InteractiveFlag.all,
                      ),
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: kOsmTileUrlTemplate,
                        userAgentPackageName: 'com.edushamiit.admin',
                        maxZoom: 19,
                        tileProvider: CancellableNetworkTileProvider(),
                      ),
                      if (_trackingRoutePoints.isNotEmpty)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: _trackingRoutePoints,
                              strokeWidth: 4.5,
                              color: _accent,
                            ),
                          ],
                        ),
                      MarkerLayer(markers: allTrackingMarkers),
                    ],
                  ),
                ),
              ),

              // Top-Left Zoom & Locate Controls
              Positioned(
                top: 12,
                left: 12,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      width: 28,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFFCBD5E1)),
                        boxShadow: const [
                          BoxShadow(
                              color: Colors.black12,
                              blurRadius: 4,
                              offset: Offset(0, 1))
                        ],
                      ),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          InkWell(
                            onTap: () => _trackingMapController.move(
                                _trackingMapController.camera.center,
                                (_trackingMapController.camera.zoom + 1)
                                    .clamp(3.0, 18.5)),
                            borderRadius: const BorderRadius.vertical(
                                top: Radius.circular(7)),
                            child: const SizedBox(
                                width: 28,
                                height: 24,
                                child: Icon(Icons.add,
                                    size: 14, color: Color(0xFF1E293B))),
                          ),
                          Container(
                              height: 1,
                              color: const Color(0xFFE2E8F0),
                              width: 16),
                          InkWell(
                            onTap: () => _trackingMapController.move(
                                _trackingMapController.camera.center,
                                (_trackingMapController.camera.zoom - 1)
                                    .clamp(3.0, 18.5)),
                            borderRadius: const BorderRadius.vertical(
                                bottom: Radius.circular(7)),
                            child: const SizedBox(
                                width: 28,
                                height: 24,
                                child: Icon(Icons.remove,
                                    size: 14, color: Color(0xFF1E293B))),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 6),
                    InkWell(
                      onTap: () {
                        if (busLatLng != null) {
                          _trackingMapController.move(busLatLng, 14.5);
                        } else if (allMapPoints.length >= 2) {
                          _trackingMapController.fitCamera(
                            CameraFit.bounds(
                                bounds: LatLngBounds.fromPoints(allMapPoints),
                                padding: const EdgeInsets.all(36)),
                          );
                        }
                      },
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 32,
                        height: 32,
                        decoration: BoxDecoration(
                          color: _cardBg.withValues(alpha: 0.95),
                          shape: BoxShape.circle,
                          boxShadow: const [
                            BoxShadow(
                                color: Colors.black26,
                                blurRadius: 5,
                                offset: Offset(0, 2))
                          ],
                        ),
                        child: const Icon(Icons.my_location_rounded,
                            size: 16, color: _accent),
                      ),
                    ),
                  ],
                ),
              ),

              // Top-Right Fullscreen Map Button
              Positioned(
                top: 12,
                right: 12,
                child: Material(
                  color: _cardBg.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(10),
                  elevation: 3,
                  child: InkWell(
                    onTap: openTrackingFullscreen,
                    borderRadius: BorderRadius.circular(10),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 10, vertical: 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.fullscreen_rounded,
                              size: 18, color: _accent),
                          const SizedBox(width: 4),
                          Text('Fullscreen',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: _textPrimary)),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // Bottom Legend Pill (Wrap so it never overflows on mobile)
              Positioned(
                bottom: 12,
                left: 12,
                right: 12,
                child: Align(
                  alignment: Alignment.bottomLeft,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: _cardBg.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: _border),
                      boxShadow: [
                        BoxShadow(
                            color: Colors.black.withValues(alpha: 0.12),
                            blurRadius: 6)
                      ],
                    ),
                    child: Wrap(
                      spacing: 10,
                      runSpacing: 4,
                      children: [
                        _buildLegendDot(_green, 'On Route'),
                        _buildLegendDot(_orange, 'At Stop'),
                        _buildLegendDot(_red, 'Delayed'),
                        _buildLegendDot(_gray, 'Completed'),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );

        final detailsPanel = Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cardBg,
            border: Border.all(color: _border),
            borderRadius: BorderRadius.circular(14),
          ),
          child: _selectedTrackingVehicle == null
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Text('Select a bus to view telemetry details',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                  ),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                _selectedTrackingVehicle['vehicle_no'] ??
                                    _selectedTrackingVehicle[
                                        'registration_no'] ??
                                    _selectedTrackingVehicle['bus_number'] ??
                                    'Bus',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 14,
                                    color: _textPrimary),
                              ),
                              Text(
                                  _selectedTrackingVehicle['vehicle_type'] ??
                                      'Institute Bus',
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 4),
                          decoration: BoxDecoration(
                            color: _getVehicleStatusColor(
                                    _selectedTrackingVehicle['live_status'])
                                .withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            _getVehicleStatusText(
                                _selectedTrackingVehicle['live_status']),
                            style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: _getVehicleStatusColor(
                                    _selectedTrackingVehicle['live_status'])),
                          ),
                        ),
                      ],
                    ),
                    const Divider(height: 20),

                    // Driver Info
                    Row(
                      children: [
                        CircleAvatar(
                            radius: 16,
                            backgroundColor: _border,
                            child: const Icon(Icons.person,
                                size: 18, color: _gray)),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                  _selectedTrackingVehicle['driver_name'] ??
                                      'Unassigned',
                                  style: GoogleFonts.inter(
                                      fontSize: 12,
                                      fontWeight: FontWeight.bold,
                                      color: _textPrimary)),
                              Text('Assigned Driver',
                                  style: GoogleFonts.inter(
                                      fontSize: 10, color: _textSecondary)),
                            ],
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.phone_outlined,
                              size: 18, color: _accent),
                          onPressed: () async {
                            final phone =
                                _selectedTrackingVehicle['driver_phone'] ??
                                    _selectedTrackingVehicle['phone'] ??
                                    '';
                            final cleaned = phone
                                .toString()
                                .replaceAll(RegExp(r'[^0-9+]'), '');
                            if (cleaned.isNotEmpty) {
                              final uri = Uri(scheme: 'tel', path: cleaned);
                              if (await canLaunchUrl(uri)) {
                                await launchUrl(uri);
                                return;
                              }
                            }
                            if (mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(cleaned.isEmpty
                                      ? 'Driver phone number not available'
                                      : 'Driver Phone: $phone'),
                                  backgroundColor:
                                      Theme.of(context).colorScheme.primary,
                                  duration: const Duration(seconds: 3),
                                ),
                              );
                            }
                          },
                          padding: EdgeInsets.zero,
                          constraints: const BoxConstraints(),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Telemetry fields
                    Builder(builder: (_) {
                      final loc = _selectedTrackingVehicle['latest_location'] ??
                          _selectedTrackingVehicle['current_location'];
                      final locText = (loc != null &&
                              loc['latitude'] != null &&
                              loc['longitude'] != null)
                          ? '${double.tryParse('${loc['latitude']}')?.toStringAsFixed(4) ?? loc['latitude']}, ${double.tryParse('${loc['longitude']}')?.toStringAsFixed(4) ?? loc['longitude']}'
                          : 'Depot (No GPS)';
                      final speedText = '${loc?['speed'] ?? 0} km/h';
                      final recRaw = loc?['recorded_at']?.toString();
                      String updText = '—';
                      if (recRaw != null && recRaw.isNotEmpty) {
                        final tPart = recRaw.contains('T')
                            ? recRaw.split('T')[1]
                            : recRaw;
                        updText =
                            tPart.length >= 8 ? tPart.substring(0, 8) : tPart;
                      }
                      return Column(
                        children: [
                          _buildDetailRow('Current Location', locText),
                          _buildDetailRow('Speed', speedText),
                          _buildDetailRow('Last Updated', updText),
                        ],
                      );
                    }),
                    _buildDetailRow('Students on Board',
                        '${_selectedTrackingVehicle['students_on_board'] ?? 0} / ${_selectedTrackingVehicle['total_capacity'] ?? _selectedTrackingVehicle['seating_capacity'] ?? 40}'),
                    const SizedBox(height: 12),

                    // Next stops vertical list
                    Text('Next Stops',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold,
                            fontSize: 12,
                            color: _textPrimary)),
                    const SizedBox(height: 6),
                    if (_trackingSelectedRouteStops.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('No stops for this route',
                            style: GoogleFonts.inter(
                                fontSize: 11, color: _textSecondary)),
                      )
                    else
                      ..._trackingSelectedRouteStops.take(3).map((s) {
                        final arrRaw = s['estimated_arrival']?.toString() ?? '';
                        final arrStr = arrRaw.length >= 5
                            ? arrRaw.substring(0, 5)
                            : (arrRaw.isNotEmpty ? arrRaw : '—');
                        return Container(
                          margin: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Icon(Icons.location_on,
                                  size: 14, color: _accent),
                              const SizedBox(width: 8),
                              Expanded(
                                  child: Text(s['stop_name'] ?? 'Stop',
                                      style: GoogleFonts.inter(
                                          fontSize: 11, color: _textPrimary))),
                              Text(arrStr,
                                  style: GoogleFonts.inter(
                                      fontSize: 10, color: _textSecondary)),
                            ],
                          ),
                        );
                      }),

                    const Divider(height: 20),

                    // Recent Alerts list
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text('Recent Alerts',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.bold,
                                fontSize: 12,
                                color: _textPrimary)),
                        InkWell(
                          onTap: () =>
                              context.go('/admin/alerts-notifications'),
                          child: Text('View All',
                              style: GoogleFonts.inter(
                                  fontSize: 10.5,
                                  color: _accent,
                                  fontWeight: FontWeight.bold)),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    if (_trackingAlerts.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text('No active alerts.',
                            style: GoogleFonts.inter(
                                fontSize: 11, color: _textSecondary)),
                      )
                    else
                      ..._trackingAlerts.take(2).map((a) => Container(
                            margin: const EdgeInsets.only(bottom: 6),
                            padding: const EdgeInsets.all(8),
                            decoration: BoxDecoration(
                                color: _inputBg,
                                borderRadius: BorderRadius.circular(8)),
                            child: Row(
                              children: [
                                Icon(Icons.warning,
                                    size: 14,
                                    color: a['severity'] == 'critical'
                                        ? _red
                                        : _orange),
                                const SizedBox(width: 8),
                                Expanded(
                                    child: Text(a['title'] ?? 'Alert',
                                        style: GoogleFonts.inter(
                                            fontSize: 10.5,
                                            fontWeight: FontWeight.bold,
                                            color: _textPrimary))),
                              ],
                            ),
                          )),
                  ],
                ),
        );

        return SingleChildScrollView(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // KPI metrics (horizontal compact strip on mobile, wrap on desktop)
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, isMobile ? 8 : 16, hPad, 0),
                child: isMobile
                    ? SizedBox(
                        height: 102,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          itemCount: kpiCards.length,
                          separatorBuilder: (_, __) =>
                              const SizedBox(width: 10),
                          itemBuilder: (_, idx) =>
                              SizedBox(width: 168, child: kpiCards[idx]),
                        ),
                      )
                    : Wrap(
                        spacing: 16,
                        runSpacing: 16,
                        children: kpiCards
                            .map((c) => SizedBox(width: 175, child: c))
                            .toList(),
                      ),
              ),

              // Filters row
              Padding(
                padding: EdgeInsets.symmetric(
                    horizontal: hPad, vertical: isMobile ? 10 : 14),
                child: isMobile
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            child: Row(
                              children: [
                                _buildTripsFilterDropdown(
                                  value: _trackingRouteFilter,
                                  width: 140,
                                  items: [
                                    const DropdownMenuItem(
                                        value: 'All',
                                        child: Text('All Routes')),
                                    ..._routes.map((r) => DropdownMenuItem(
                                        value: r['id']?.toString(),
                                        child:
                                            Text(r['route_name'] ?? 'Route'))),
                                  ],
                                  onChanged: (val) => setState(() {
                                    _trackingRouteFilter = val!;
                                    _trackingCurrentPage = 1;
                                  }),
                                ),
                                const SizedBox(width: 8),
                                _buildTripsFilterDropdown(
                                  value: _trackingBusFilter,
                                  width: 130,
                                  items: [
                                    const DropdownMenuItem(
                                        value: 'All', child: Text('All Buses')),
                                    ..._vehicles.map((v) => DropdownMenuItem(
                                        value: v['id']?.toString(),
                                        child: Text(v['bus_number'] ?? 'Bus'))),
                                  ],
                                  onChanged: (val) => setState(() {
                                    _trackingBusFilter = val!;
                                    _trackingCurrentPage = 1;
                                  }),
                                ),
                                const SizedBox(width: 8),
                                _buildTripsFilterDropdown(
                                  value: _trackingStatusFilter,
                                  width: 120,
                                  items: const [
                                    DropdownMenuItem(
                                        value: 'All',
                                        child: Text('All Status')),
                                    DropdownMenuItem(
                                        value: 'On Route',
                                        child: Text('On Route')),
                                    DropdownMenuItem(
                                        value: 'At Stop',
                                        child: Text('At Stop')),
                                    DropdownMenuItem(
                                        value: 'Delayed',
                                        child: Text('Delayed')),
                                    DropdownMenuItem(
                                        value: 'Offline',
                                        child: Text('Offline')),
                                  ],
                                  onChanged: (val) => setState(() {
                                    _trackingStatusFilter = val!;
                                    _trackingCurrentPage = 1;
                                  }),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: SizedBox(
                                  height: 38,
                                  child: TextField(
                                    controller: _trackingSearchController,
                                    decoration: InputDecoration(
                                      prefixIcon: const Icon(Icons.search,
                                          size: 17, color: Color(0xFF64748B)),
                                      hintText: 'Search bus or route...',
                                      hintStyle: GoogleFonts.inter(
                                          fontSize: 12,
                                          color: const Color(0xFF94A3B8)),
                                      fillColor: _inputBg,
                                      filled: true,
                                      contentPadding:
                                          const EdgeInsets.symmetric(
                                              vertical: 0, horizontal: 10),
                                      border: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: _border)),
                                      enabledBorder: OutlineInputBorder(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          borderSide:
                                              BorderSide(color: _border)),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              SizedBox(
                                height: 38,
                                child: ElevatedButton.icon(
                                  onPressed: () {
                                    setState(() => _autoRefreshSeconds = 15);
                                    _loadLiveTrackingData();
                                  },
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _accent,
                                    foregroundColor: Colors.white,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12),
                                    shape: RoundedRectangleBorder(
                                        borderRadius: BorderRadius.circular(8)),
                                  ),
                                  icon: _isLoadingLiveTracking
                                      ? const SizedBox(
                                          width: 13,
                                          height: 13,
                                          child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              color: Colors.white))
                                      : const Icon(Icons.refresh, size: 16),
                                  label: Text('Refresh',
                                      style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600)),
                                ),
                              ),
                            ],
                          ),
                        ],
                      )
                    : Wrap(
                        spacing: 12,
                        runSpacing: 12,
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Wrap(
                            spacing: 12,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              _buildTripsFilterDropdown(
                                value: _trackingRouteFilter,
                                width: 155,
                                items: [
                                  const DropdownMenuItem(
                                      value: 'All', child: Text('All Routes')),
                                  ..._routes.map((r) => DropdownMenuItem(
                                      value: r['id']?.toString(),
                                      child: Text(r['route_name'] ?? 'Route'))),
                                ],
                                onChanged: (val) => setState(() {
                                  _trackingRouteFilter = val!;
                                  _trackingCurrentPage = 1;
                                }),
                              ),
                              _buildTripsFilterDropdown(
                                value: _trackingBusFilter,
                                width: 155,
                                items: [
                                  const DropdownMenuItem(
                                      value: 'All', child: Text('All Buses')),
                                  ..._vehicles.map((v) => DropdownMenuItem(
                                      value: v['id']?.toString(),
                                      child: Text(v['bus_number'] ?? 'Bus'))),
                                ],
                                onChanged: (val) => setState(() {
                                  _trackingBusFilter = val!;
                                  _trackingCurrentPage = 1;
                                }),
                              ),
                              _buildTripsFilterDropdown(
                                value: _trackingStatusFilter,
                                width: 130,
                                items: const [
                                  DropdownMenuItem(
                                      value: 'All', child: Text('All Status')),
                                  DropdownMenuItem(
                                      value: 'On Route',
                                      child: Text('On Route')),
                                  DropdownMenuItem(
                                      value: 'At Stop', child: Text('At Stop')),
                                  DropdownMenuItem(
                                      value: 'Delayed', child: Text('Delayed')),
                                  DropdownMenuItem(
                                      value: 'Offline', child: Text('Offline')),
                                ],
                                onChanged: (val) => setState(() {
                                  _trackingStatusFilter = val!;
                                  _trackingCurrentPage = 1;
                                }),
                              ),
                              SizedBox(
                                width: 200,
                                height: 40,
                                child: TextField(
                                  controller: _trackingSearchController,
                                  decoration: InputDecoration(
                                    prefixIcon: const Icon(Icons.search,
                                        size: 18, color: Color(0xFF64748B)),
                                    hintText: 'Search bus or route...',
                                    hintStyle: GoogleFonts.inter(
                                        fontSize: 12,
                                        color: const Color(0xFF94A3B8)),
                                    fillColor: _inputBg,
                                    filled: true,
                                    contentPadding: const EdgeInsets.symmetric(
                                        vertical: 0, horizontal: 12),
                                    border: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(
                                            color: Color(0xFFE2E8F0))),
                                    enabledBorder: OutlineInputBorder(
                                        borderRadius: BorderRadius.circular(8),
                                        borderSide: const BorderSide(
                                            color: Color(0xFFE2E8F0))),
                                  ),
                                ),
                              ),
                              OutlinedButton.icon(
                                onPressed: () => setState(() {
                                  _trackingSearchController.clear();
                                  _trackingSearchQuery = '';
                                  _trackingRouteFilter = 'All';
                                  _trackingBusFilter = 'All';
                                  _trackingStatusFilter = 'All';
                                  _trackingCurrentPage = 1;
                                }),
                                icon: const Icon(Icons.filter_list, size: 14),
                                label: const Text('Reset'),
                                style: OutlinedButton.styleFrom(
                                  foregroundColor: const Color(0xFF64748B),
                                  side: const BorderSide(
                                      color: Color(0xFFE2E8F0)),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 12),
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              Text('Auto refresh in ${_autoRefreshSeconds}s',
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary)),
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                    value: _autoRefreshSeconds / 15,
                                    strokeWidth: 2,
                                    color: _accent,
                                    backgroundColor: _border),
                              ),
                              const SizedBox(width: 8),
                              ElevatedButton.icon(
                                onPressed: () {
                                  setState(() => _autoRefreshSeconds = 15);
                                  _loadLiveTrackingData();
                                },
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: _accent,
                                  foregroundColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 16),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8)),
                                ),
                                icon: _isLoadingLiveTracking
                                    ? const SizedBox(
                                        width: 14,
                                        height: 14,
                                        child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: Colors.white))
                                    : const Icon(Icons.refresh, size: 16),
                                label: Text(_isLoadingLiveTracking
                                    ? 'Refreshing...'
                                    : 'Live Refresh'),
                              ),
                              IconButton(
                                onPressed: openTrackingFullscreen,
                                tooltip: 'Fullscreen Map',
                                icon: const Icon(Icons.fullscreen_rounded,
                                    size: 20, color: _accent),
                                style: IconButton.styleFrom(
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(8),
                                      side: const BorderSide(
                                          color: Color(0xFFE2E8F0))),
                                  padding: const EdgeInsets.all(10),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              ),

              // Map & telemetry details (stacked on mobile, split Row on desktop)
              Padding(
                padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 16),
                child: isMobile
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          mapContainer,
                          const SizedBox(height: 14),
                          detailsPanel,
                        ],
                      )
                    : SizedBox(
                        height: mapHeight,
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(flex: 7, child: mapContainer),
                            const SizedBox(width: 24),
                            Expanded(
                              flex: 3,
                              child: SingleChildScrollView(child: detailsPanel),
                            ),
                          ],
                        ),
                      ),
              ),

              // Live Buses list (card list on mobile, DataTable on tablet/desktop)
              if (!_isMapMaximized)
                Padding(
                  padding: EdgeInsets.fromLTRB(hPad, 0, hPad, 24),
                  child: Container(
                    decoration: BoxDecoration(
                      color: _cardBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Padding(
                          padding: const EdgeInsets.all(14),
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Text('Live Buses ($total)',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: GoogleFonts.inter(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 13.5,
                                        color: _textPrimary)),
                              ),
                              if (isPhone) ...[
                                const SizedBox(width: 8),
                                Flexible(
                                  child: Text('Tap a bus to track',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: GoogleFonts.inter(
                                          fontSize: 11, color: _textSecondary)),
                                ),
                              ],
                            ],
                          ),
                        ),
                        const Divider(height: 1),
                        (_isLoadingLiveTracking && _trackingVehicles.isEmpty)
                            ? const Padding(
                                padding: EdgeInsets.all(32),
                                child:
                                    Center(child: CircularProgressIndicator()))
                            : filteredVehicles.isEmpty
                                ? Padding(
                                    padding: const EdgeInsets.all(32),
                                    child: Center(
                                        child: Text(
                                            'No buses found matching filters.',
                                            style: GoogleFonts.inter(
                                                fontSize: 12,
                                                color: _textSecondary))),
                                  )
                                : (isPhone
                                    ? ListView.separated(
                                        shrinkWrap: true,
                                        physics:
                                            const NeverScrollableScrollPhysics(),
                                        itemCount: paginatedVehicles.length,
                                        separatorBuilder: (_, __) =>
                                            Divider(height: 1, color: _border),
                                        itemBuilder: (_, idx) {
                                          final v = paginatedVehicles[idx];
                                          final isSelected =
                                              _selectedTrackingVehicle?['id'] ==
                                                  v['id'];
                                          final status = _getVehicleStatusText(
                                              v['live_status']);
                                          final statusCol =
                                              _getVehicleStatusColor(
                                                  v['live_status']);
                                          final r = _routes.firstWhere(
                                            (route) =>
                                                route['vehicle_id']
                                                    ?.toString() ==
                                                v['id']?.toString(),
                                            orElse: () => null,
                                          );
                                          final routeName = r != null
                                              ? (r['route_name'] ?? 'Route')
                                              : 'Unassigned Route';
                                          final loc = v['latest_location'] ??
                                              v['current_location'];
                                          final speed = loc != null
                                              ? '${loc['speed'] ?? 0} km/h'
                                              : '0 km/h';

                                          return InkWell(
                                            onTap: () {
                                              setState(() =>
                                                  _selectedTrackingVehicle = v);
                                              _updateTrackingMapForVehicle(v);
                                            },
                                            child: Container(
                                              color: isSelected
                                                  ? _accent.withValues(
                                                      alpha: 0.06)
                                                  : Colors.transparent,
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 14,
                                                      vertical: 12),
                                              child: Row(
                                                children: [
                                                  Container(
                                                    width: 38,
                                                    height: 38,
                                                    decoration: BoxDecoration(
                                                      color:
                                                          statusCol.withValues(
                                                              alpha: 0.12),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              10),
                                                    ),
                                                    child: Icon(
                                                        Icons
                                                            .directions_bus_rounded,
                                                        color: statusCol,
                                                        size: 20),
                                                  ),
                                                  const SizedBox(width: 12),
                                                  Expanded(
                                                    child: Column(
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Row(
                                                          children: [
                                                            Expanded(
                                                              child: Text(
                                                                v['vehicle_no'] ??
                                                                    v['registration_no'] ??
                                                                    v['bus_number'] ??
                                                                    '—',
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: GoogleFonts.inter(
                                                                    fontSize:
                                                                        13,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .w700,
                                                                    color:
                                                                        _textPrimary),
                                                              ),
                                                            ),
                                                            Container(
                                                              padding:
                                                                  const EdgeInsets
                                                                      .symmetric(
                                                                      horizontal:
                                                                          8,
                                                                      vertical:
                                                                          2),
                                                              decoration: BoxDecoration(
                                                                  color: statusCol
                                                                      .withValues(
                                                                          alpha:
                                                                              0.12),
                                                                  borderRadius:
                                                                      BorderRadius
                                                                          .circular(
                                                                              12)),
                                                              child: Text(
                                                                  status,
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          10,
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                      color:
                                                                          statusCol)),
                                                            ),
                                                          ],
                                                        ),
                                                        const SizedBox(
                                                            height: 3),
                                                        Text(
                                                          '$routeName • ${v['driver_name'] ?? 'Unassigned'} • $speed',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: GoogleFonts.inter(
                                                              fontSize: 11.5,
                                                              color:
                                                                  _textSecondary),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  const SizedBox(width: 6),
                                                  IconButton(
                                                    tooltip:
                                                        'Track on Fullscreen Map',
                                                    icon: const Icon(
                                                        Icons
                                                            .my_location_rounded,
                                                        size: 18,
                                                        color: _accent),
                                                    onPressed: () {
                                                      setState(() =>
                                                          _selectedTrackingVehicle =
                                                              v);
                                                      _updateTrackingMapForVehicle(
                                                          v);
                                                    },
                                                  ),
                                                ],
                                              ),
                                            ),
                                          );
                                        },
                                      )
                                    : LayoutBuilder(
                                        builder: (context, tableConstraints) {
                                          final double tableWidth =
                                              tableConstraints.maxWidth > 1050
                                                  ? tableConstraints.maxWidth
                                                  : 1050;
                                          return DesktopHorizontalScrollbar(
                                            child: SingleChildScrollView(
                                              scrollDirection: Axis.horizontal,
                                              child: ConstrainedBox(
                                                constraints: BoxConstraints(
                                                    minWidth: tableWidth),
                                                child: ResizableDataTable(
                                                  showCheckboxColumn: false,
                                                  sortColumnIndex:
                                                      _trackingSortColIdx,
                                                  sortAscending:
                                                      _trackingSortDir == 'ASC',
                                                  headingRowColor:
                                                      WidgetStateProperty.all(
                                                          _isDark
                                                              ? const Color(
                                                                  0xFF0F172A)
                                                              : const Color(
                                                                  0xFFF8FAFC)),
                                                  dataRowMinHeight: 56,
                                                  dataRowMaxHeight: 64,
                                                  columns: [
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(i,
                                                                'bus_number', a),
                                                        label: Text('Bus',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(i,
                                                                'route_name', a),
                                                        label: Text('Route',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(
                                                                i,
                                                                'driver_name',
                                                                a),
                                                        label: Text('Driver',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(
                                                                i,
                                                                'live_status',
                                                                a),
                                                        label: Text('Status',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(
                                                                i,
                                                                'current_location',
                                                                a),
                                                        label: Text(
                                                            'Current Location',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(i,
                                                                'speed', a),
                                                        label: Text('Speed',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        onSort: (i, a) =>
                                                            _onSortTracking(
                                                                i,
                                                                'recorded_at',
                                                                a),
                                                        label: Text(
                                                            'Last Updated',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                    DataColumn(
                                                        label: Text('Action',
                                                            style: GoogleFonts.inter(
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold,
                                                                fontSize: 11,
                                                                color:
                                                                    _textPrimary))),
                                                  ],
                                                  rows: paginatedVehicles
                                                      .map((v) {
                                                    final isSelected =
                                                        _selectedTrackingVehicle?[
                                                                'id'] ==
                                                            v['id'];
                                                    final status =
                                                        _getVehicleStatusText(
                                                            v['live_status']);
                                                    final statusCol =
                                                        _getVehicleStatusColor(
                                                            v['live_status']);
                                                    final r =
                                                        _routes.firstWhere(
                                                      (route) =>
                                                          route['vehicle_id']
                                                              ?.toString() ==
                                                          v['id']?.toString(),
                                                      orElse: () => null,
                                                    );
                                                    final routeName = r != null
                                                        ? r['route_name'] ??
                                                            'Route'
                                                        : '—';

                                                    return DataRow(
                                                      selected: isSelected,
                                                      onSelectChanged: (val) {
                                                        if (val == true) {
                                                          setState(() =>
                                                              _selectedTrackingVehicle =
                                                                  v);
                                                          _updateTrackingMapForVehicle(
                                                              v);
                                                        }
                                                      },
                                                      cells: [
                                                        DataCell(Text(
                                                            v['vehicle_no'] ??
                                                                v[
                                                                    'registration_no'] ??
                                                                v[
                                                                    'bus_number'] ??
                                                                '—',
                                                            style: GoogleFonts.inter(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .bold))),
                                                        DataCell(Text(routeName,
                                                            style: GoogleFonts
                                                                .inter(
                                                                    fontSize:
                                                                        11))),
                                                        DataCell(Text(
                                                            v['driver_name'] ??
                                                                'Unassigned',
                                                            style: GoogleFonts
                                                                .inter(
                                                                    fontSize:
                                                                        11))),
                                                        DataCell(Container(
                                                          padding:
                                                              const EdgeInsets
                                                                  .symmetric(
                                                                  horizontal: 6,
                                                                  vertical: 2),
                                                          decoration: BoxDecoration(
                                                              color: statusCol
                                                                  .withValues(
                                                                      alpha:
                                                                          0.1),
                                                              borderRadius:
                                                                  BorderRadius
                                                                      .circular(
                                                                          4)),
                                                          child: Text(status,
                                                              style: TextStyle(
                                                                  fontSize: 9,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                  color:
                                                                      statusCol)),
                                                        )),
                                                        DataCell(Builder(
                                                            builder: (_) {
                                                          final loc = v[
                                                                  'latest_location'] ??
                                                              v['current_location'];
                                                          final txt = (loc !=
                                                                      null &&
                                                                  loc['latitude'] !=
                                                                      null &&
                                                                  loc['longitude'] !=
                                                                      null)
                                                              ? '${double.tryParse('${loc['latitude']}')?.toStringAsFixed(3) ?? loc['latitude']}, ${double.tryParse('${loc['longitude']}')?.toStringAsFixed(3) ?? loc['longitude']}'
                                                              : 'Depot';
                                                          return Text(txt,
                                                              style: GoogleFonts
                                                                  .inter(
                                                                      fontSize:
                                                                          11));
                                                        })),
                                                        DataCell(Builder(
                                                            builder: (_) {
                                                          final loc = v[
                                                                  'latest_location'] ??
                                                              v['current_location'];
                                                          return Text(
                                                              loc != null
                                                                  ? '${loc['speed'] ?? 0} km/h'
                                                                  : '0 km/h',
                                                              style: GoogleFonts
                                                                  .inter(
                                                                      fontSize:
                                                                          11));
                                                        })),
                                                        DataCell(Builder(
                                                          builder: (context) {
                                                            final loc = v[
                                                                    'latest_location'] ??
                                                                v['current_location'];
                                                            if (loc == null ||
                                                                loc['recorded_at'] ==
                                                                    null)
                                                              return const Text(
                                                                  '—',
                                                                  style: TextStyle(
                                                                      fontSize:
                                                                          11));
                                                            final timeStr =
                                                                loc['recorded_at']
                                                                    .toString();
                                                            if (timeStr
                                                                .contains(
                                                                    'T')) {
                                                              final timePart =
                                                                  timeStr.split(
                                                                      'T')[1];
                                                              return Text(
                                                                  timePart.length >=
                                                                          8
                                                                      ? timePart
                                                                          .substring(
                                                                              0,
                                                                              8)
                                                                      : timePart,
                                                                  style: GoogleFonts
                                                                      .inter(
                                                                          fontSize:
                                                                              11));
                                                            }
                                                            return Text(
                                                                timeStr.length >=
                                                                        8
                                                                    ? timeStr
                                                                        .substring(
                                                                            0,
                                                                            8)
                                                                    : timeStr,
                                                                style: GoogleFonts
                                                                    .inter(
                                                                        fontSize:
                                                                            11));
                                                          },
                                                        )),
                                                        DataCell(
                                                          Row(
                                                            mainAxisSize:
                                                                MainAxisSize
                                                                    .min,
                                                            children: [
                                                              IconButton(
                                                                icon: const Icon(
                                                                    Icons
                                                                        .my_location,
                                                                    size: 16,
                                                                    color:
                                                                        _accent),
                                                                onPressed: () {
                                                                  setState(() =>
                                                                      _selectedTrackingVehicle =
                                                                          v);
                                                                  _updateTrackingMapForVehicle(
                                                                      v);
                                                                },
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
                                          );
                                        },
                                      )),
                        const Divider(height: 1),
                        AppPaginationBar(
                          currentPage: _trackingCurrentPage,
                          totalItems: total,
                          pageSize: _trackingPageSize,
                          pageSizes: const [4, 8, 10, 15, 20],
                          itemLabel: 'buses',
                          showContainer: false,
                          surfaceColor: _inputBg,
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 8),
                          onPageChanged: (page) =>
                              setState(() => _trackingCurrentPage = page),
                          onPageSizeChanged: (val) => setState(() {
                            _trackingPageSize = val;
                            _trackingCurrentPage = 1;
                          }),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLegendDot(Color color, String label) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(label,
            style: GoogleFonts.inter(
                fontSize: 10,
                color: _textPrimary,
                fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
          Text(value,
              style: GoogleFonts.inter(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
        ],
      ),
    );
  }

  Future<void> _onSortReports(int colIdx, String field, bool asc) async {
    setState(() {
      _reportsSortColIdx = colIdx;
      _reportsSortBy = field;
      _reportsSortDir = asc ? 'ASC' : 'DESC';
      _reportsTableCurrentPage = 1;
    });
    await _loadRouteReports(gridOnly: true);
  }

  // --- ROUTE REPORTS END-TO-END IMPLEMENTATION ---
  Future<void> _loadRouteReports({bool gridOnly = false}) async {
    if (_isLoadingReports || (gridOnly && _isSortingReportsTable)) return;
    setState(() {
      if (gridOnly && _reportsRoutesPerformance.isNotEmpty) {
        _isSortingReportsTable = true;
      } else {
        _isLoadingReports = true;
      }
    });
    try {
      final instituteId =
          ref.read(authProvider).userData?['institute_id']?.toString();
      final startStr =
          "${_reportsDateRange.start.year}-${_reportsDateRange.start.month.toString().padLeft(2, '0')}-${_reportsDateRange.start.day.toString().padLeft(2, '0')}";
      final endStr =
          "${_reportsDateRange.end.year}-${_reportsDateRange.end.month.toString().padLeft(2, '0')}-${_reportsDateRange.end.day.toString().padLeft(2, '0')}";

      String reportsPath =
          '/transport/reports?start_date=$startStr&end_date=$endStr&sort_by=$_reportsSortBy&sort_dir=$_reportsSortDir';
      if (instituteId != null && instituteId.isNotEmpty) {
        reportsPath += '&institute_id=$instituteId';
      }
      if (_reportsRouteFilter != 'All') {
        reportsPath += '&route_id=$_reportsRouteFilter';
      }
      if (_reportsBusFilter != 'All') {
        reportsPath += '&vehicle_id=$_reportsBusFilter';
      }
      if (_reportsStatusFilter != 'All') {
        reportsPath += '&status=$_reportsStatusFilter';
      }

      final res = await ApiService().get(reportsPath, useCache: false);
      if (mounted) {
        setState(() {
          final data = res['data'] ?? {};
          _reportsSummary = data['summary'] != null
              ? Map<String, dynamic>.from(data['summary'])
              : {};
          _reportsStatusDonut = data['status_donut'] != null
              ? Map<String, dynamic>.from(data['status_donut'])
              : {};
          _reportsTrends = data['trends'] ?? [];
          _reportsRoutesPerformance = data['routes_performance'] ?? [];
          _reportsPerformanceSummary = data['performance_summary'] != null
              ? Map<String, dynamic>.from(data['performance_summary'])
              : {};
          _isLoadingReports = false;
          _isSortingReportsTable = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoadingReports = false;
          _isSortingReportsTable = false;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('Failed to load reports: $e'),
              backgroundColor: _red),
        );
      }
    }
  }

  Widget _buildRouteReportsTab() {
    return _isLoadingReports
        ? const Center(
            child: Padding(
                padding: EdgeInsets.all(64),
                child: CircularProgressIndicator()))
        : LayoutBuilder(
            builder: (context, constraints) {
              final isNarrow = constraints.maxWidth < 950;
              final mainBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildReportsFiltersRow(),
                  const SizedBox(height: 12),
                  _buildReportsKpiGrid(),
                  const SizedBox(height: 12),
                  _buildReportsChartsRow(),
                  const SizedBox(height: 12),
                  _buildReportsDetailsTable(),
                ],
              );
              final sideBlock = Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _buildReportsPerformanceSummaryCard(),
                  const SizedBox(height: 12),
                  _buildReportsQuickAccessCard(),
                  const SizedBox(height: 12),
                  _buildReportsScheduledCard(),
                ],
              );

              return SingleChildScrollView(
                padding: EdgeInsets.all(constraints.maxWidth < 680 ? 12 : 16),
                child: isNarrow
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          mainBlock,
                          const SizedBox(height: 16),
                          sideBlock,
                        ],
                      )
                    : Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(flex: 3, child: mainBlock),
                          const SizedBox(width: 16),
                          Expanded(flex: 1, child: sideBlock),
                        ],
                      ),
              );
            },
          );
  }

  Widget _buildReportsFiltersRow() {
    final startStr = "${_reportsDateRange.start.day} ${[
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
    ][_reportsDateRange.start.month - 1]} ${_reportsDateRange.start.year}";
    final endStr = "${_reportsDateRange.end.day} ${[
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
    ][_reportsDateRange.end.month - 1]} ${_reportsDateRange.end.year}";

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final datePickerWidget = InkWell(
            onTap: () async {
              final picked = await PremiumDateRangeDialog.showRange(
                context,
                initialDateRange: _reportsDateRange,
                firstDate: DateTime(2020),
                lastDate: DateTime.now().add(const Duration(days: 365)),
                title: 'Select Reports Date Range',
              );
              if (picked != null) {
                setState(() {
                  _reportsDateRange = picked;
                });
                _loadRouteReports();
              }
            },
            child: Container(
              height: 38,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: _inputBg,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.calendar_today_rounded,
                      size: 14, color: Color(0xFF64748B)),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      '$startStr - $endStr',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 12,
                          fontWeight: FontWeight.w500,
                          color: _textPrimary),
                    ),
                  ),
                ],
              ),
            ),
          );

          final routeDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _reportsRouteFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: [
                  const DropdownMenuItem(
                      value: 'All', child: Text('All Routes')),
                  ..._routes.map((r) => DropdownMenuItem(
                      value: r['id'].toString(),
                      child: Text(r['route_name'] ?? 'Route'))),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _reportsRouteFilter = val;
                    });
                  }
                },
              ),
            ),
          );

          final busDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _reportsBusFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: [
                  const DropdownMenuItem(
                      value: 'All', child: Text('All Buses')),
                  ..._vehicles.map((v) => DropdownMenuItem(
                      value: v['id'].toString(),
                      child: Text(v['bus_number'] ?? 'Bus'))),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _reportsBusFilter = val;
                    });
                  }
                },
              ),
            ),
          );

          final statusDropdown = Container(
            height: 38,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            decoration: BoxDecoration(
              color: _inputBg,
              border: Border.all(color: _border),
              borderRadius: BorderRadius.circular(8),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                value: _reportsStatusFilter,
                style: GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                items: const [
                  DropdownMenuItem(value: 'All', child: Text('All Status')),
                  DropdownMenuItem(
                      value: 'Completed', child: Text('Completed')),
                  DropdownMenuItem(value: 'On Time', child: Text('On Time')),
                  DropdownMenuItem(value: 'Delayed', child: Text('Delayed')),
                  DropdownMenuItem(
                      value: 'Cancelled', child: Text('Cancelled')),
                ],
                onChanged: (val) {
                  if (val != null) {
                    setState(() {
                      _reportsStatusFilter = val;
                    });
                  }
                },
              ),
            ),
          );

          final generateButton = SizedBox(
            height: 38,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.primary,
                foregroundColor: Colors.white,
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                elevation: 0,
              ),
              icon: const Icon(Icons.analytics_rounded, size: 16),
              label: Text('Generate Report',
                  style: GoogleFonts.inter(
                      fontSize: 12, fontWeight: FontWeight.bold)),
              onPressed: _loadRouteReports,
            ),
          );

          return Wrap(
            spacing: 10,
            runSpacing: 10,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              datePickerWidget,
              routeDropdown,
              busDropdown,
              statusDropdown,
              IconButton(
                icon: const Icon(Icons.refresh_rounded,
                    size: 18, color: Color(0xFF64748B)),
                onPressed: _loadRouteReports,
                tooltip: 'Refresh Report Data',
              ),
              generateButton,
            ],
          );
        },
      ),
    );
  }

  Widget _buildReportsKpiGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;

        final cards = [
          _buildReportsKpiCard(
            'Total Routes',
            _reportsSummary['total_routes']?.toString() ?? '0',
            'All Routes',
            Icons.directions_bus_rounded,
            Theme.of(context).colorScheme.primary,
          ),
          _buildReportsKpiCard(
            'Total Trips',
            _reportsSummary['total_trips']?.toString() ?? '0',
            'This Range',
            Icons.alt_route_rounded,
            const Color(0xFF10B981),
          ),
          _buildReportsKpiCard(
            'Total Distance',
            '${_reportsSummary['total_distance'] ?? 0} km',
            'This Range',
            Icons.speed_rounded,
            const Color(0xFF3B82F6),
          ),
          _buildReportsKpiCard(
            'Total Students',
            _reportsSummary['total_students']?.toString() ?? '0',
            'This Range',
            Icons.people_alt_rounded,
            const Color(0xFFF59E0B),
          ),
          _buildReportsKpiCard(
            'Average On-Time',
            '${_reportsSummary['average_on_time'] ?? 0}%',
            'This Range',
            Icons.timer_rounded,
            const Color(0xFF10B981),
          ),
          _buildReportsKpiCard(
            'Cancellation Rate',
            '${_reportsSummary['cancellation_rate'] ?? 0}%',
            'This Range',
            Icons.cancel_rounded,
            const Color(0xFFEF4444),
          ),
        ];

        final int cols;
        const double spacing = 12.0;
        if (width >= 1440) {
          cols = 6;
        } else if (width >= 780) {
          cols = 3;
        } else if (width >= 480) {
          cols = 2;
        } else {
          cols = 1;
        }

        final double totalSpacing = (cols - 1) * spacing;
        final double cardWidth =
            ((width - totalSpacing) / cols).floorToDouble();

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children:
              cards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
        );
      },
    );
  }

  Widget _buildReportsKpiCard(
      String title, String value, String subtitle, IconData icon, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Container(
                width: 28,
                height: 28,
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 15),
              ),
              Flexible(
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    subtitle,
                    style: GoogleFonts.inter(
                      fontSize: 10,
                      color: color,
                      fontWeight: FontWeight.w700,
                    ),
                    overflow: TextOverflow.ellipsis,
                    maxLines: 1,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            value,
            style: GoogleFonts.inter(
              fontSize: 18,
              fontWeight: FontWeight.w800,
              color: _textPrimary,
              height: 1.1,
              letterSpacing: -0.5,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
          const SizedBox(height: 2),
          Text(
            title,
            style: GoogleFonts.inter(
              fontSize: 11,
              fontWeight: FontWeight.w500,
              color: _textSecondary,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ],
      ),
    );
  }

  Widget _buildReportsChartsRow() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        // Stack charts vertically on smaller screens
        if (width < 950) {
          return Column(
            children: [
              _buildChartBox(
                  'Trips by Status', _reportsBuildDonutChartWidget()),
              const SizedBox(height: 24),
              _buildChartBox('Distance Covered', _reportsBuildBarChartWidget()),
              const SizedBox(height: 24),
              _buildChartBox(
                  'On-Time Performance Trend', _reportsBuildLineChartWidget()),
            ],
          );
        }

        return Row(
          children: [
            Expanded(
                flex: 1,
                child: _buildChartBox(
                    'Trips by Status', _reportsBuildDonutChartWidget())),
            const SizedBox(width: 24),
            Expanded(
                flex: 1,
                child: _buildChartBox(
                    'Distance Covered', _reportsBuildBarChartWidget())),
            const SizedBox(width: 24),
            Expanded(
                flex: 1,
                child: _buildChartBox('On-Time Performance Trend',
                    _reportsBuildLineChartWidget())),
          ],
        );
      },
    );
  }

  Widget _buildChartBox(String title, Widget chartWidget) {
    return Container(
      constraints: const BoxConstraints(minHeight: 280),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(title,
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 13,
                  color: _textPrimary)),
          const SizedBox(height: 14),
          chartWidget,
        ],
      ),
    );
  }

  Widget _reportsBuildDonutChartWidget() {
    final completed =
        double.tryParse(_reportsStatusDonut['completed']?.toString() ?? '0') ??
            0.0;
    final onTime =
        double.tryParse(_reportsStatusDonut['on_time']?.toString() ?? '0') ??
            0.0;
    final delayed =
        double.tryParse(_reportsStatusDonut['delayed']?.toString() ?? '0') ??
            0.0;
    final cancelled =
        double.tryParse(_reportsStatusDonut['cancelled']?.toString() ?? '0') ??
            0.0;

    final total =
        completed + cancelled; // status_donut complete represents total
    final totalInt = total.toInt();

    final donutGraphic = SizedBox(
      width: 110,
      height: 110,
      child: CustomPaint(
        painter: CustomDonutPainter(
          completed: completed,
          onTime: onTime,
          delayed: delayed,
          cancelled: cancelled,
          total: total,
        ),
        child: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Text(totalInt > 0 ? '$totalInt' : '0',
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold,
                      fontSize: 16,
                      color: _textPrimary)),
              Text('Total Trips',
                  style: GoogleFonts.inter(fontSize: 8, color: _textSecondary)),
            ],
          ),
        ),
      ),
    );

    final legendColumn = Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildLegendRow('Completed', completed, total, _green),
        const SizedBox(height: 8),
        _buildLegendRow('On Time', onTime, completed, _blue),
        const SizedBox(height: 8),
        _buildLegendRow('Delayed', delayed, completed, _orange),
        const SizedBox(height: 8),
        _buildLegendRow('Cancelled', cancelled, total, _red),
      ],
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < 340) {
          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(child: donutGraphic),
              const SizedBox(height: 16),
              legendColumn,
            ],
          );
        }
        return SizedBox(
          height: 210,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              donutGraphic,
              const SizedBox(width: 16),
              Expanded(child: legendColumn),
            ],
          ),
        );
      },
    );
  }

  Widget _buildLegendRow(
      String title, double value, double baseVal, Color color) {
    final pct =
        baseVal > 0 ? (value / baseVal * 100).toStringAsFixed(1) : '0.0';
    return Row(
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w500,
                color: _textSecondary),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          '${value.toInt()} ($pct%)',
          maxLines: 1,
          textAlign: TextAlign.right,
          style: GoogleFonts.inter(
              fontSize: 11, fontWeight: FontWeight.bold, color: _textPrimary),
        ),
      ],
    );
  }

  Widget _reportsBuildBarChartWidget() {
    if (_reportsTrends.isEmpty) {
      return SizedBox(
        height: 210,
        child: Center(
          child: Text('No distance trend data recorded yet.',
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
        ),
      );
    }
    final List<Map<String, dynamic>> barData = [];
    final chunkSize = math.max(1, (_reportsTrends.length / 4).ceil());
    for (int i = 0; i < 4; i++) {
      final startIdx = i * chunkSize;
      if (startIdx >= _reportsTrends.length) break;
      final endIdx = math.min((i + 1) * chunkSize, _reportsTrends.length);
      final sub = _reportsTrends.sublist(startIdx, endIdx);
      double dist = 0.0;
      for (var day in sub) {
        dist +=
            double.tryParse(day['total_distance']?.toString() ?? '0') ?? 0.0;
      }
      final firstDate = sub.first['date']?.toString() ?? 'W${i + 1}';
      final label =
          firstDate.length >= 10 ? firstDate.substring(5, 10) : firstDate;
      barData.add({"label": label, "value": dist});
    }

    return SizedBox(
      height: 210,
      width: double.infinity,
      child: CustomPaint(
        painter: CustomBarPainter(
          data: barData,
          barColor: _blue,
        ),
        child: Container(),
      ),
    );
  }

  Widget _reportsBuildLineChartWidget() {
    if (_reportsTrends.isEmpty) {
      return SizedBox(
        height: 210,
        child: Center(
          child: Text('No on-time performance trend data yet.',
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
        ),
      );
    }
    final List<Map<String, dynamic>> lineData = [];
    final chunkSize = math.max(1, (_reportsTrends.length / 4).ceil());
    for (int i = 0; i < 4; i++) {
      final startIdx = i * chunkSize;
      if (startIdx >= _reportsTrends.length) break;
      final endIdx = math.min((i + 1) * chunkSize, _reportsTrends.length);
      final sub = _reportsTrends.sublist(startIdx, endIdx);
      double onTimeSum = 0.0;
      double completedSum = 0.0;
      for (var day in sub) {
        onTimeSum +=
            double.tryParse(day['on_time_trips']?.toString() ?? '0') ?? 0.0;
        completedSum +=
            double.tryParse(day['total_trips']?.toString() ?? '0') ?? 0.0;
      }
      final double pct =
          completedSum > 0 ? (onTimeSum / completedSum * 100) : 0.0;
      final firstDate = sub.first['date']?.toString() ?? 'W${i + 1}';
      final label =
          firstDate.length >= 10 ? firstDate.substring(5, 10) : firstDate;
      lineData.add({"label": label, "value": pct});
    }

    return SizedBox(
      height: 210,
      width: double.infinity,
      child: CustomPaint(
        painter: CustomLinePainter(
          data: lineData,
          lineColor: _accent,
          isDark: _isDark,
        ),
        child: Container(),
      ),
    );
  }

  void _downloadRouteReportCSV(Map<String, dynamic> r) {
    final code = r['route_code'] ?? 'RT-000';
    final name = r['route_name'] ?? 'Route';
    final trips = r['total_trips'] ?? 0;
    final completed = r['completed_trips'] ?? 0;
    final cancelled = r['cancelled_trips'] ?? 0;
    final onTimePct = r['on_time_pct'] ?? 0.0;
    final distance = r['total_distance'] ?? 0.0;
    final students = r['students_transported'] ?? 0;

    final avgDelay = r['avg_delay'] ?? 0.0;
    final csvContent =
        'Route Code,Route Name,Total Trips,Completed Trips,Cancelled Trips,On-Time %,Avg Delay (min),Total Distance (km),Students Transported\n'
        '$code,$name,$trips,$completed,$cancelled,$onTimePct%,$avgDelay,$distance,$students';

    downloadFile(csvContent, '${code}_performance_report.csv');

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content:
            Text('CSV Report for $code generated and downloaded successfully!'),
        backgroundColor: _green,
      ),
    );
  }

  void _showRouteDetailsReportDialog(Map<String, dynamic> r) {
    final code = r['route_code'] ?? 'RT-000';
    final name = r['route_name'] ?? 'Route';
    final trips = r['total_trips'] ?? 0;
    final completed = r['completed_trips'] ?? 0;
    final cancelled = r['cancelled_trips'] ?? 0;
    final onTimePct = r['on_time_pct'] ?? 0.0;
    final distance = r['total_distance'] ?? 0.0;
    final students = r['students_transported'] ?? 0;

    // Filter stops for this route
    final routeStops = _stops
        .where((s) => s['route_id']?.toString() == r['route_id']?.toString())
        .toList();
    routeStops
        .sort((a, b) => (a['stop_order'] ?? 0).compareTo(b['stop_order'] ?? 0));

    // Find driver and vehicle details from main route list
    final mainRoute = _routes.firstWhere(
      (route) => route['id']?.toString() == r['route_id']?.toString(),
      orElse: () => null,
    );
    final driverName = mainRoute != null && mainRoute['drivers'] != null
        ? mainRoute['drivers']['name'] ?? 'Ramesh Kumar'
        : 'Ramesh Kumar';
    final busNumber = mainRoute != null && mainRoute['bus_routes'] != null
        ? mainRoute['bus_routes']['bus_number'] ?? 'UP16 ET 1234'
        : 'UP16 ET 1234';

    showDialog(
      context: context,
      builder: (context) {
        return Dialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 740),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          backgroundColor: _cardBg,
          child: Container(
            width: math.min(700.0, MediaQuery.sizeOf(context).width - 32),
            constraints: BoxConstraints(
              maxHeight: (MediaQuery.sizeOf(context).height -
                      MediaQuery.viewInsetsOf(context).bottom -
                      24)
                  .clamp(260.0, MediaQuery.sizeOf(context).height * 0.85),
            ),
            padding: const EdgeInsets.all(20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Header
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 8, vertical: 4),
                            decoration: BoxDecoration(
                                color: _accent.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(4)),
                            child: Text(code,
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 12,
                                    color: _accent)),
                          ),
                          const SizedBox(width: 12),
                          Flexible(
                            child: Text('$name Analytics',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      icon: const Icon(Icons.close, size: 20),
                      onPressed: () => Navigator.pop(context),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                const Divider(height: 1),
                const SizedBox(height: 16),

                // Content layout
                Flexible(
                  child: SingleChildScrollView(
                    child: LayoutBuilder(
                      builder: (context, constraints) {
                        final leftCol = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Route Performance Metrics',
                                style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                    child: _buildDialogMetricBox(
                                        'Total Trips', '$trips', _accent)),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: _buildDialogMetricBox(
                                        'On-Time Rate', '$onTimePct%', _green)),
                              ],
                            ),
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                    child: _buildDialogMetricBox(
                                        'Completed', '$completed', _blue)),
                                const SizedBox(width: 12),
                                Expanded(
                                    child: _buildDialogMetricBox(
                                        'Cancelled', '$cancelled', _red)),
                              ],
                            ),
                            const SizedBox(height: 16),
                            Text('Assignments',
                                style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                            const SizedBox(height: 12),
                            Container(
                              padding: const EdgeInsets.all(12),
                              decoration: BoxDecoration(
                                color: _bg,
                                border: Border.all(color: _border),
                                borderRadius: BorderRadius.circular(8),
                              ),
                              child: Column(
                                children: [
                                  _buildDialogAssignmentRow('Assigned Driver',
                                      driverName, Icons.person),
                                  const Divider(height: 16),
                                  _buildDialogAssignmentRow('Assigned Bus',
                                      busNumber, Icons.directions_bus),
                                  const Divider(height: 16),
                                  _buildDialogAssignmentRow('Total Distance',
                                      '$distance km', Icons.map),
                                  const Divider(height: 16),
                                  _buildDialogAssignmentRow('Passengers',
                                      '$students students', Icons.people),
                                ],
                              ),
                            ),
                          ],
                        );

                        final rightCol = Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text('Stops Sequence (${routeStops.length})',
                                style: GoogleFonts.inter(
                                    fontSize: 12,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                            const SizedBox(height: 12),
                            routeStops.isEmpty
                                ? Center(
                                    child: Padding(
                                      padding: const EdgeInsets.all(32),
                                      child: Text(
                                          'No stops registered for this route.',
                                          style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: _textSecondary)),
                                    ),
                                  )
                                : Container(
                                    constraints:
                                        const BoxConstraints(maxHeight: 280),
                                    child: ListView.builder(
                                      shrinkWrap: true,
                                      itemCount: routeStops.length,
                                      itemBuilder: (context, index) {
                                        final stop = routeStops[index];
                                        final stopName =
                                            stop['stop_name'] ?? 'Stop';
                                        final arrRaw = stop['estimated_arrival']
                                                ?.toString() ??
                                            '';
                                        final arrival = arrRaw.length >= 5
                                            ? arrRaw.substring(0, 5)
                                            : (arrRaw.isNotEmpty ? arrRaw : '—');
                                        final isLast =
                                            index == routeStops.length - 1;

                                        return Row(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Column(
                                              children: [
                                                Container(
                                                  width: 16,
                                                  height: 16,
                                                  decoration:
                                                      const BoxDecoration(
                                                          color: _accent,
                                                          shape:
                                                              BoxShape.circle),
                                                  child: Center(
                                                    child: Text('${index + 1}',
                                                        style: const TextStyle(
                                                            fontSize: 9,
                                                            fontWeight:
                                                                FontWeight.bold,
                                                            color:
                                                                Colors.white)),
                                                  ),
                                                ),
                                                if (!isLast)
                                                  Container(
                                                    width: 2,
                                                    height: 32,
                                                    color: _border,
                                                  ),
                                              ],
                                            ),
                                            const SizedBox(width: 12),
                                            Expanded(
                                              child: Column(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Text(stopName,
                                                      style: GoogleFonts.inter(
                                                          fontSize: 11,
                                                          fontWeight:
                                                              FontWeight.bold,
                                                          color: _textPrimary)),
                                                  Text('Est: $arrival',
                                                      style: GoogleFonts.inter(
                                                          fontSize: 9,
                                                          color:
                                                              _textSecondary)),
                                                  const SizedBox(height: 8),
                                                ],
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
                                  ),
                          ],
                        );

                        if (constraints.maxWidth < 520) {
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              leftCol,
                              const SizedBox(height: 20),
                              rightCol,
                            ],
                          );
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(flex: 4, child: leftCol),
                            const SizedBox(width: 24),
                            Expanded(flex: 3, child: rightCol),
                          ],
                        );
                      },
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

  Widget _buildDialogMetricBox(String title, String val, Color col) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title,
              style: GoogleFonts.inter(
                  fontSize: 9,
                  color: _textSecondary,
                  fontWeight: FontWeight.w500)),
          const SizedBox(height: 4),
          Text(val,
              style: GoogleFonts.inter(
                  fontSize: 14, fontWeight: FontWeight.bold, color: col)),
        ],
      ),
    );
  }

  Widget _buildDialogAssignmentRow(String label, String value, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 14, color: _textSecondary),
        const SizedBox(width: 8),
        Text(label,
            style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
        const Spacer(),
        Text(value,
            style: GoogleFonts.inter(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                color: _textPrimary)),
      ],
    );
  }

  Widget _buildReportsDetailsTable() {
    final total = _reportsRoutesPerformance.length;
    final totalPages =
        (total == 0) ? 1 : (total / _reportsTablePageSize).ceil();
    final actualPage = _reportsTableCurrentPage.clamp(1, totalPages);
    final startIndex =
        (total == 0) ? 0 : (actualPage - 1) * _reportsTablePageSize;
    final endIndex = (startIndex + _reportsTablePageSize) > total
        ? total
        : (startIndex + _reportsTablePageSize);

    final paginated = (total == 0 || startIndex >= total)
        ? <Map<String, dynamic>>[]
        : _reportsRoutesPerformance.sublist(startIndex, endIndex);

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text('Route Performance Details',
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: _textPrimary)),
          ),
          const Divider(height: 1),
          if (_isSortingReportsTable)
            const LinearProgressIndicator(
              minHeight: 2.5,
              backgroundColor: Colors.transparent,
              valueColor: AlwaysStoppedAnimation<Color>(_accent),
            ),

          LayoutBuilder(
            builder: (context, constraints) {
              final double tableWidth =
                  constraints.maxWidth > 1250 ? constraints.maxWidth : 1250;
              return DesktopHorizontalScrollbar(
                controller: _reportsTableScrollController,
                child: SingleChildScrollView(
                  controller: _reportsTableScrollController,
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(minWidth: tableWidth),
                    child: ResizableDataTable(
                      columnSpacing: 18,
                      sortColumnIndex: _reportsSortColIdx,
                      sortAscending: _reportsSortDir == 'ASC',
                      headingRowColor: WidgetStateProperty.all(_isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC)),
                      dataRowMinHeight: 52,
                      dataRowMaxHeight: 58,
                      columns: [
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'route_code', a),
                            label: Text('Route Code',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'route_name', a),
                            label: Text('Route Name',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'total_trips', a),
                            label: Text('Total Trips',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'completed_trips', a),
                            label: Text('Completed Trips',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'cancelled_trips', a),
                            label: Text('Cancelled Trips',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'on_time_pct', a),
                            label: Text('On-Time %',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) => _onSortReports(i, 'avg_delay', a),
                            label: Text('Avg Delay',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'total_distance', a),
                            label: Text('Total Distance',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            onSort: (i, a) =>
                                _onSortReports(i, 'students_transported', a),
                            label: Text('Students Transported',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                        DataColumn(
                            label: Text('Actions',
                                style: GoogleFonts.inter(
                                    fontWeight: FontWeight.bold,
                                    fontSize: 11,
                                    color: _textPrimary))),
                      ],
                      rows: paginated.map((r) {
                        final code = r['route_code'] ?? 'RT-000';
                        final name = r['route_name'] ?? 'Route';
                        final trips = r['total_trips'] ?? 0;
                        final completed = r['completed_trips'] ?? 0;
                        final cancelled = r['cancelled_trips'] ?? 0;
                        final onTimePct = r['on_time_pct'] ?? 0.0;
                        final avgDelay = r['avg_delay'] ?? 0.0;
                        final distance = r['total_distance'] ?? 0.0;
                        final students = r['students_transported'] ?? 0;

                        // Pick color based on code digits
                        Color codeCol = _accent;
                        if (code.endsWith('2')) codeCol = _blue;
                        if (code.endsWith('3')) codeCol = _green;
                        if (code.endsWith('4')) codeCol = _orange;
                        if (code.endsWith('5')) codeCol = _red;

                        return DataRow(
                          cells: [
                            DataCell(Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 4),
                              decoration: BoxDecoration(
                                  color: codeCol.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4)),
                              child: Text(code,
                                  style: GoogleFonts.inter(
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                      color: codeCol)),
                            )),
                            DataCell(Text(name,
                                style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w500))),
                            DataCell(Text('$trips',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Text('$completed',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Text('$cancelled',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Text('$onTimePct%',
                                style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: onTimePct >= 90 ? _green : _red))),
                            DataCell(Text('$avgDelay min',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Text('$distance km',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Text('$students',
                                style: GoogleFonts.inter(fontSize: 11))),
                            DataCell(Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  icon: Icon(Icons.remove_red_eye_outlined,
                                      size: 14, color: _textSecondary),
                                  onPressed: () =>
                                      _showRouteDetailsReportDialog(r),
                                ),
                                const SizedBox(width: 8),
                                IconButton(
                                  padding: EdgeInsets.zero,
                                  constraints: const BoxConstraints(),
                                  icon: Icon(Icons.download_rounded,
                                      size: 14, color: _textSecondary),
                                  onPressed: () => _downloadRouteReportCSV(r),
                                ),
                              ],
                            )),
                          ],
                        );
                      }).toList(),
                    ),
                  ),
                ),
              );
            },
          ),

          const Divider(height: 1),
          // Pagination Row
          AppPaginationBar(
            currentPage: _reportsTableCurrentPage,
            totalItems: total,
            pageSize: _reportsTablePageSize,
            pageSizes: const [5, 8, 10, 20, 50],
            itemLabel: 'routes',
            showContainer: false,
            surfaceColor: _inputBg,
            accentColor: _accent,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            onPageChanged: (page) =>
                setState(() => _reportsTableCurrentPage = page),
            onPageSizeChanged: (val) => setState(() {
              _reportsTablePageSize = val;
              _reportsTableCurrentPage = 1;
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildReportsPerformanceSummaryCard() {
    final best = _reportsPerformanceSummary['best_performing_route'] ??
        {"name": "—", "value": "0.0%"};
    final worst = _reportsPerformanceSummary['worst_performing_route'] ??
        {"name": "—", "value": "0.0%"};
    final most = _reportsPerformanceSummary['most_trips_route'] ??
        {"name": "—", "value": "0"};
    final least = _reportsPerformanceSummary['least_trips_route'] ??
        {"name": "—", "value": "0"};
    final longest = _reportsPerformanceSummary['longest_route'] ??
        {"name": "—", "value": "0 km"};
    final shortest = _reportsPerformanceSummary['shortest_route'] ??
        {"name": "—", "value": "0 km"};

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Route Performance Summary',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 10),
          _buildSummaryItem('Best Performing Route', best['name'].toString(),
              best['value'].toString(), _green),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryItem('Lowest Performing Route', worst['name'].toString(),
              worst['value'].toString(), _red),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryItem('Most Trips', most['name'].toString(),
              most['value'].toString(), _accent),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryItem('Least Trips', least['name'].toString(),
              least['value'].toString(), _orange),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryItem('Longest Route', longest['name'].toString(),
              longest['value'].toString(), _blue),
          const Divider(height: 12, color: Color(0xFFF1F5F9)),
          _buildSummaryItem('Shortest Route', shortest['name'].toString(),
              shortest['value'].toString(), _gray),
        ],
      ),
    );
  }

  Widget _buildSummaryItem(
      String label, String subLabel, String val, Color tagCol) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: GoogleFonts.inter(
                      fontSize: 10,
                      color: _textSecondary,
                      fontWeight: FontWeight.w500)),
              const SizedBox(height: 1),
              Text(subLabel,
                  style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary),
                  overflow: TextOverflow.ellipsis),
            ],
          ),
        ),
        Text(val,
            style: GoogleFonts.inter(
                fontSize: 11, fontWeight: FontWeight.bold, color: tagCol)),
      ],
    );
  }

  Widget _buildReportsQuickAccessCard() {
    final reportsList = [
      'Route Performance Report',
      'Trip Summary Report',
      'On-Time Performance Report',
      'Distance & Fuel Report',
      'Cancellation Report',
      'Driver Performance Report',
    ];

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Report Quick Access',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: _textPrimary)),
          const SizedBox(height: 10),
          ...reportsList.map((rep) {
            return InkWell(
              onTap: () {
                showDialog(
                  context: context,
                  builder: (ctx) => AlertDialog(
                    backgroundColor: _cardBg,
                    title: Text(rep,
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    content: Text(
                      'Viewing quick preview for $rep across active routes. Use the Report Export controls or Route Performance table filters to scope this report.',
                      style: GoogleFonts.inter(
                          fontSize: 12, color: _textSecondary),
                    ),
                    actions: [
                      TextButton(
                        onPressed: () => Navigator.of(ctx).pop(),
                        child: const Text('Close'),
                      ),
                    ],
                  ),
                );
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(5),
                      decoration: BoxDecoration(
                          color: _accent.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(6)),
                      child: const Icon(Icons.insert_drive_file_outlined,
                          size: 13, color: _accent),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                        child: Text(rep,
                            style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w500,
                                color: _textPrimary))),
                    const Icon(Icons.arrow_forward_ios,
                        size: 10, color: Color(0xFF94A3B8)),
                  ],
                ),
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildReportsScheduledCard() {
    final list = [
      {"title": "Daily Routes Report", "desc": "Every day at 08:00 AM"},
      {
        "title": "Weekly Performance Report",
        "desc": "Every Monday at 09:00 AM"
      },
      {
        "title": "Monthly Summary Report",
        "desc": "1st day of every month at 10:00 AM"
      },
    ];

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  'Scheduled Reports',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontWeight: FontWeight.bold,
                      fontSize: 13,
                      color: _textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              Flexible(
                child: Text(
                  'View All',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: _accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          ...list.map((item) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Row(
                children: [
                  const Icon(Icons.check_circle_outline,
                      size: 14, color: _green),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(item['title']!,
                            style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: _textPrimary)),
                        Text(item['desc']!,
                            style: GoogleFonts.inter(
                                fontSize: 9, color: _textSecondary)),
                      ],
                    ),
                  ),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                        color: _green.withValues(alpha: 0.1),
                        borderRadius: BorderRadius.circular(4)),
                    child: Text('Active',
                        style: GoogleFonts.inter(
                            fontSize: 8,
                            fontWeight: FontWeight.bold,
                            color: _green)),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStopsTab() {
    // Filters and search logic
    final filtered = _stops.where((s) {
      if (_stopsStatusFilter == 'Deleted') {
        if (s['status'] != 'Deleted') return false;
      } else if (_stopsStatusFilter != 'All') {
        if (s['status'] != _stopsStatusFilter) return false;
      } else {
        if (s['status'] == 'Deleted') return false;
      }
      if (_stopsSearchQuery.isNotEmpty) {
        final q = _stopsSearchQuery.toLowerCase();
        final code = (s['stop_code'] ?? '').toString().toLowerCase();
        final name = (s['stop_name'] ?? '').toString().toLowerCase();
        final route = ((s['transport_routes'] ?? {})['route_name'] ?? '')
            .toString()
            .toLowerCase();
        if (!code.contains(q) && !name.contains(q) && !route.contains(q))
          return false;
      }
      if (_stopsTypeFilter != 'All') {
        if (s['stop_type'] != _stopsTypeFilter) return false;
      }
      if (_stopsRouteFilter != 'All') {
        if (s['route_id']?.toString() != _stopsRouteFilter) return false;
      }
      return true;
    }).toList();

    final total = filtered.length;
    final totalPages = math.max(1, (total / _stopsPageSize).ceil());
    final safePage = _stopsCurrentPage.clamp(1, totalPages);
    final startIdx = (safePage - 1) * _stopsPageSize;
    final endIdx = math.min(startIdx + _stopsPageSize, total);
    final paginatedStops =
        startIdx < total ? filtered.sublist(startIdx, endIdx) : <dynamic>[];

    // Stops stats computation (computed across all fetched stops)
    final activeStops = _stops.where((s) => s['status'] == 'Active').length;
    final inactiveStops = _stops.where((s) => s['status'] == 'Inactive').length;
    final deletedStops = _stops.where((s) => s['status'] == 'Deleted').length;
    final totalStops = activeStops + inactiveStops;
    final thisMonthStops = _stops.where((s) {
      final dateStr = s['created_at'];
      if (dateStr == null) return false;
      try {
        final created = DateTime.parse(dateStr.toString());
        final now = DateTime.now();
        return created.year == now.year && created.month == now.month;
      } catch (_) {}
      return false;
    }).length;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 1. KPI Stats Row
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: LayoutBuilder(
              builder: (context, constraints) {
                final double width = constraints.maxWidth;
                final cards = [
                  _buildKPICard(
                      'Total Stops',
                      '$totalStops',
                      'All Routes',
                      Icons.location_on_rounded,
                      Theme.of(context).colorScheme.primary),
                  _buildKPICard(
                      'Active Stops',
                      '$activeStops',
                      '${totalStops > 0 ? (activeStops / totalStops * 100).toStringAsFixed(1) : 0}%',
                      Icons.check_circle_rounded,
                      const Color(0xFF10B981)),
                  _buildKPICard(
                      'Inactive Stops',
                      '$inactiveStops',
                      '${totalStops > 0 ? (inactiveStops / totalStops * 100).toStringAsFixed(1) : 0}%',
                      Icons.pause_circle_rounded,
                      const Color(0xFFF59E0B)),
                  _buildKPICard(
                      'Deleted Stops',
                      '$deletedStops',
                      '${totalStops > 0 ? (deletedStops / totalStops * 100).toStringAsFixed(1) : 0}%',
                      Icons.delete_rounded,
                      const Color(0xFF3B82F6)),
                  _buildKPICard(
                      'Stops This Month',
                      '$thisMonthStops',
                      'Newly Added',
                      Icons.calendar_today_rounded,
                      const Color(0xFF8B5CF6)),
                ];
                if (width >= 950) {
                  return Row(
                    children: [
                      Expanded(child: cards[0]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[1]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[2]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[3]),
                      const SizedBox(width: 12),
                      Expanded(child: cards[4]),
                    ],
                  );
                } else if (width < 680) {
                  return SizedBox(
                    height: 108,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: cards.length,
                      separatorBuilder: (_, __) => const SizedBox(width: 10),
                      itemBuilder: (_, idx) =>
                          SizedBox(width: 158, child: cards[idx]),
                    ),
                  );
                } else {
                  final double cardW = (width - 24) / 3;
                  final double finalW = cardW > 160 ? cardW : 160;
                  return Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: cards
                        .map((c) => SizedBox(width: finalW, child: c))
                        .toList(),
                  );
                }
              },
            ),
          ),

          // 2. Filters Row
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _cardBg,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _border),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
                    blurRadius: 8,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final searchWidget = SizedBox(
                    height: 38,
                    child: TextField(
                      controller: _stopsSearchController,
                      decoration: InputDecoration(
                        hintText: 'Search stops by name or code...',
                        hintStyle: GoogleFonts.inter(
                            fontSize: 12, color: const Color(0xFF94A3B8)),
                        prefixIcon: const Icon(Icons.search_rounded,
                            size: 18, color: Color(0xFF94A3B8)),
                        filled: true,
                        fillColor: _inputBg,
                        border: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        enabledBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide:
                              const BorderSide(color: Color(0xFFE2E8F0)),
                        ),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(8),
                          borderSide: BorderSide(
                              color: Theme.of(context).colorScheme.primary,
                              width: 1.5),
                        ),
                        contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 8),
                      ),
                    ),
                  );

                  final routeDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: (_stopsRouteFilter == 'All' ||
                                _routes.any((r) =>
                                    r['id'].toString() == _stopsRouteFilter))
                            ? _stopsRouteFilter
                            : 'All',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: [
                          const DropdownMenuItem(
                              value: 'All', child: Text('All Routes')),
                          ..._routes.map((r) => DropdownMenuItem(
                              value: r['id'].toString(),
                              child: Text(r['route_name']))),
                        ],
                        onChanged: (val) => setState(() {
                          _stopsRouteFilter = val!;
                          _stopsCurrentPage = 1;
                          _loadStops();
                        }),
                      ),
                    ),
                  );

                  final statusDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _stopsStatusFilter,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: SystemLookupService.instance.cachedLabels('ROUTE_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Active', 'Inactive', 'Deleted'])
                            .map((s) => DropdownMenuItem(
                                value: s, child: Text('$s Status')))
                            .toList(),
                        onChanged: (val) => setState(() {
                          _stopsStatusFilter = val!;
                          _stopsCurrentPage = 1;
                          _loadStops();
                        }),
                      ),
                    ),
                  );

                  final typeDropdown = Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    decoration: BoxDecoration(
                      color: _inputBg,
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: DropdownButtonHideUnderline(
                      child: AppSearchableDropdown<String>.fromMenuItems(
                        value: _stopsTypeFilter,
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textPrimary),
                        items: SystemLookupService.instance.cachedLabels('ROUTE_TRIP_TYPE', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Pickup', 'Drop', 'Pickup & Drop'])
                            .map((s) => DropdownMenuItem(
                                value: s,
                                child: Text(s == 'All' ? 'All Stop Types' : s)))
                            .toList(),
                        onChanged: (val) => setState(() {
                          _stopsTypeFilter = val!;
                          _stopsCurrentPage = 1;
                          _loadStops();
                        }),
                      ),
                    ),
                  );

                  final resetButton = SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: () => setState(() {
                        _stopsSearchController.clear();
                        _stopsRouteFilter = 'All';
                        _stopsStatusFilter = 'All';
                        _stopsTypeFilter = 'All';
                        _stopsCurrentPage = 1;
                        _loadStops();
                      }),
                      icon: const Icon(Icons.filter_list_rounded, size: 15),
                      label: const Text('Reset'),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _isDark
                            ? const Color(0xFF312E81)
                            : const Color(0xFFEEF2FF),
                        foregroundColor: _isDark
                            ? const Color(0xFF818CF8)
                            : Theme.of(context).colorScheme.primary,
                        elevation: 0,
                        shadowColor: Colors.transparent,
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 14, vertical: 8),
                        textStyle: GoogleFonts.inter(
                            fontSize: 12, fontWeight: FontWeight.w600),
                      ),
                    ),
                  );

                  final refreshButton = IconButton(
                    onPressed: _loadStops,
                    icon: const Icon(Icons.refresh_rounded,
                        size: 18, color: Color(0xFF64748B)),
                    tooltip: 'Refresh Stops Data',
                  );

                  final addStopButton = SizedBox(
                    height: 38,
                    child: ElevatedButton.icon(
                      onPressed: () => _showStopFormDialog(null),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 8),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(8)),
                        elevation: 0,
                      ),
                      icon: const Icon(Icons.add_rounded, size: 16),
                      label: Text('Add New Stop',
                          style: GoogleFonts.inter(
                              fontSize: 12, fontWeight: FontWeight.bold)),
                    ),
                  );

                  final bool fillSearch = constraints.maxWidth < 520;
                  return Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      fillSearch
                          ? SizedBox(
                              width: constraints.maxWidth, child: searchWidget)
                          : ConstrainedBox(
                              constraints: const BoxConstraints(
                                  minWidth: 220, maxWidth: 320),
                              child: searchWidget,
                            ),
                      routeDropdown,
                      statusDropdown,
                      typeDropdown,
                      resetButton,
                      refreshButton,
                      addStopButton,
                    ],
                  );
                },
              ),
            ),
          ),

          // 3. Responsive Split View Content
          LayoutBuilder(
            builder: (context, constraints) {
              final isMobile = constraints.maxWidth < 768;
              final isNarrow = constraints.maxWidth < 1150;

              final stopsPaginationFooter = AppPaginationBar(
                currentPage: _stopsCurrentPage,
                totalItems: total,
                pageSize: _stopsPageSize,
                pageSizes: const [5, 10, 15, 20, 50],
                itemLabel: 'stops',
                showContainer: false,
                surfaceColor: _cardBg,
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                onPageChanged: (page) =>
                    setState(() => _stopsCurrentPage = page),
                onPageSizeChanged: (val) => setState(() {
                  _stopsPageSize = val;
                  _stopsCurrentPage = 1;
                }),
              );

              final mobileStopsList = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              'Stops ($total)',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: _textPrimary),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              'Tap to preview',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontSize: 11, color: _textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    if (_isLoadingStopsTab && _stops.isEmpty)
                      const Padding(
                          padding: EdgeInsets.all(32),
                          child: Center(child: CircularProgressIndicator()))
                    else if (paginatedStops.isEmpty)
                      Padding(
                        padding: const EdgeInsets.all(24),
                        child: Center(
                            child: Text('No stops match your filters.',
                                style: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary))),
                      )
                    else
                      ListView.separated(
                        shrinkWrap: true,
                        physics: const NeverScrollableScrollPhysics(),
                        itemCount: paginatedStops.length,
                        separatorBuilder: (_, __) =>
                            Divider(height: 1, color: _border),
                        itemBuilder: (ctx, i) {
                          final s = paginatedStops[i];
                          final isSelected = _selectedStop?['id'] == s['id'];
                          final statusColor = s['status'] == 'Active'
                              ? _green
                              : (s['status'] == 'Inactive' ? _orange : _red);
                          final rawCode =
                              (s['stop_code'] ?? '').toString().trim();
                          final displayStopCode = (rawCode.isNotEmpty &&
                                  rawCode != 'null')
                              ? rawCode
                              : 'ST-${(s['stop_order'] ?? (startIdx + i + 1)).toString().padLeft(3, '0')}';
                          final rName =
                              (s['transport_routes'] ?? {})['route_name'] ??
                                  '—';

                          return InkWell(
                            onTap: () => setState(() => _selectedStop = s),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 11),
                              color: isSelected
                                  ? _accent.withValues(alpha: 0.08)
                                  : Colors.transparent,
                              child: Row(
                                children: [
                                  Container(
                                    width: 28,
                                    height: 28,
                                    decoration: BoxDecoration(
                                      color: isSelected
                                          ? _accent
                                          : _accent.withValues(alpha: 0.1),
                                      shape: BoxShape.circle,
                                    ),
                                    child: Center(
                                      child: Text(
                                        '${s['stop_order'] ?? (startIdx + i + 1)}',
                                        style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.bold,
                                          color: isSelected
                                              ? Colors.white
                                              : _accent,
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Row(
                                          children: [
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: _accent.withValues(
                                                      alpha: 0.1),
                                                  borderRadius:
                                                      BorderRadius.circular(4)),
                                              child: Text(displayStopCode,
                                                  style: GoogleFonts.inter(
                                                      fontWeight:
                                                          FontWeight.bold,
                                                      color: _accent,
                                                      fontSize: 10)),
                                            ),
                                            const SizedBox(width: 6),
                                            Expanded(
                                              child: Text(
                                                s['stop_name'] ?? '—',
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.w700,
                                                    fontSize: 13,
                                                    color: _textPrimary),
                                              ),
                                            ),
                                          ],
                                        ),
                                        const SizedBox(height: 4),
                                        Text(
                                          '$rName • ${s['stop_type'] ?? 'Pickup'}',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: GoogleFonts.inter(
                                              fontSize: 11,
                                              color: _textSecondary),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Column(
                                    crossAxisAlignment: CrossAxisAlignment.end,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 7, vertical: 2),
                                        decoration: BoxDecoration(
                                            color: statusColor.withValues(
                                                alpha: 0.12),
                                            borderRadius:
                                                BorderRadius.circular(6)),
                                        child: Text(s['status'] ?? 'Active',
                                            style: TextStyle(
                                                color: statusColor,
                                                fontSize: 10,
                                                fontWeight: FontWeight.bold)),
                                      ),
                                      const SizedBox(height: 2),
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            icon: const Icon(
                                                Icons.edit_outlined,
                                                size: 16),
                                            onPressed: () =>
                                                _showStopFormDialog(s),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                          ),
                                          IconButton(
                                            icon: const Icon(
                                                Icons.delete_outline,
                                                size: 16,
                                                color: _red),
                                            onPressed: () => _deleteStop(s),
                                            padding: const EdgeInsets.all(4),
                                            constraints: const BoxConstraints(),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    const Divider(height: 1),
                    stopsPaginationFooter,
                  ],
                ),
              );

              final tableWidget = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (_isLoadingStopsTab && _stops.isNotEmpty)
                      const LinearProgressIndicator(
                        minHeight: 2.5,
                        backgroundColor: Colors.transparent,
                        valueColor: AlwaysStoppedAnimation<Color>(_accent),
                      ),
                    Expanded(
                      child: (_isLoadingStopsTab && _stops.isEmpty)
                          ? const Center(child: CircularProgressIndicator())
                          : LayoutBuilder(
                              builder: (context, tableConstraints) =>
                                  DesktopHorizontalScrollbar(
                                controller: _stopsTableScrollController,
                                child: SingleChildScrollView(
                                  scrollDirection: Axis.horizontal,
                                  controller: _stopsTableScrollController,
                                  child: SingleChildScrollView(
                                    child: ConstrainedBox(
                                      constraints: BoxConstraints(
                                          minWidth: math.max(
                                              tableConstraints.maxWidth, 980)),
                                      child: ResizableDataTable(
                                        showCheckboxColumn: false,
                                        sortColumnIndex: _stopsSortColIdx,
                                        sortAscending: _stopsSortDir == 'ASC',
                                        headingRowColor:
                                            WidgetStateProperty.all(_isDark
                                                ? const Color(0xFF0F172A)
                                                : const Color(0xFFF8FAFC)),
                                        headingRowHeight: 44,
                                        columnSpacing: 14,
                                        horizontalMargin: 16,
                                      columns: [
                                        DataColumn(
                                            onSort: (i, a) => _onSortStops(
                                                i, 'stop_code', a),
                                            label: Text('Stop Code',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            onSort: (i, a) => _onSortStops(
                                                i, 'stop_name', a),
                                            label: Text('Stop Name',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            onSort: (i, a) => _onSortStops(
                                                i, 'route_name', a),
                                            label: Text('Route Name',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            onSort: (i, a) => _onSortStops(
                                                i, 'stop_order', a),
                                            label: Text('Sequence',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            onSort: (i, a) => _onSortStops(
                                                i, 'stop_type', a),
                                            label: Text('Stop Type',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            onSort: (i, a) =>
                                                _onSortStops(i, 'status', a),
                                            label: Text('Status',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                        DataColumn(
                                            label: Text('Actions',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 11,
                                                    color: _textPrimary))),
                                      ],
                                      rows: paginatedStops.map((s) {
                                        final isSelected =
                                            _selectedStop?['id'] == s['id'];
                                        final statusColor =
                                            s['status'] == 'Active'
                                                ? _green
                                                : (s['status'] == 'Inactive'
                                                    ? _orange
                                                    : _red);

                                        final rawCode = (s['stop_code'] ?? '')
                                            .toString()
                                            .trim();
                                        final displayStopCode = (rawCode
                                                    .isNotEmpty &&
                                                rawCode != 'null')
                                            ? rawCode
                                            : 'ST-${(s['stop_order'] ?? (startIdx + paginatedStops.indexOf(s) + 1)).toString().padLeft(3, '0')}';

                                        return DataRow(
                                          selected: isSelected,
                                          onSelectChanged: (_) {
                                            setState(() {
                                              _selectedStop = s;
                                            });
                                          },
                                          cells: [
                                            DataCell(Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                  color: _accent.withValues(
                                                      alpha: 0.08),
                                                  borderRadius:
                                                      BorderRadius.circular(6)),
                                              child: Text(displayStopCode,
                                                  style: GoogleFonts.inter(
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color: _accent,
                                                      fontSize: 11)),
                                            )),
                                            DataCell(Text(s['stop_name'] ?? '—',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 12))),
                                            DataCell(Text(
                                                (s['transport_routes'] ??
                                                        {})['route_name'] ??
                                                    '—',
                                                style: GoogleFonts.inter(
                                                    fontSize: 12))),
                                            DataCell(Text(
                                                '${s['stop_order'] ?? 1}',
                                                style: GoogleFonts.inter(
                                                    fontSize: 12))),
                                            DataCell(Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 6,
                                                      vertical: 2),
                                              decoration: BoxDecoration(
                                                  color: _blue.withValues(
                                                      alpha: 0.08),
                                                  borderRadius:
                                                      BorderRadius.circular(6)),
                                              child: Text(
                                                  s['stop_type'] ?? 'Pickup',
                                                  style: GoogleFonts.inter(
                                                      fontSize: 11,
                                                      color: _blue,
                                                      fontWeight:
                                                          FontWeight.bold)),
                                            )),
                                            DataCell(Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                      horizontal: 8,
                                                      vertical: 4),
                                              decoration: BoxDecoration(
                                                  color: statusColor.withValues(
                                                      alpha: 0.12),
                                                  borderRadius:
                                                      BorderRadius.circular(8)),
                                              child: Text(
                                                  s['status'] ?? 'Active',
                                                  style: TextStyle(
                                                      color: statusColor,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.bold)),
                                            )),
                                            DataCell(Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                IconButton(
                                                    icon: const Icon(Icons.edit,
                                                        size: 16),
                                                    onPressed: () =>
                                                        _showStopFormDialog(s)),
                                                IconButton(
                                                    icon: const Icon(
                                                        Icons.delete,
                                                        size: 16,
                                                        color: _red),
                                                    onPressed: () =>
                                                        _deleteStop(s)),
                                              ],
                                            )),
                                          ],
                                        );
                                      }).toList(),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                    ),
                    const Divider(height: 1),
                    stopsPaginationFooter,
                  ],
                ),
              );

              final selectedRawCode = (_selectedStop != null
                      ? (_selectedStop['stop_code'] ?? '')
                      : '')
                  .toString()
                  .trim();
              final selectedStopCode = (selectedRawCode.isNotEmpty &&
                      selectedRawCode != 'null')
                  ? selectedRawCode
                  : (_selectedStop != null
                      ? 'ST-${(_selectedStop['stop_order'] ?? 1).toString().padLeft(3, '0')}'
                      : 'ST-000');

              final List<LatLng> stopsPreviewPolyline = _stopsTabPolylinePoints
                      .isNotEmpty
                  ? _stopsTabPolylinePoints
                  : _stopsPreviewRouteStops
                      .map((s) => LatLng(
                            double.tryParse(s['latitude'].toString()) ?? 28.62,
                            double.tryParse(s['longitude'].toString()) ?? 77.36,
                          ))
                      .toList();

              final List<Marker> stopsPreviewMarkers =
                  _stopsPreviewRouteStops.asMap().entries.map((entry) {
                final idx = entry.key;
                final stop = entry.value;
                return Marker(
                  point: LatLng(
                    double.tryParse(stop['latitude'].toString()) ?? 28.62,
                    double.tryParse(stop['longitude'].toString()) ?? 77.36,
                  ),
                  width: 28,
                  height: 28,
                  child: Container(
                    decoration: BoxDecoration(
                      color:
                          _selectedStop?['id'] == stop['id'] ? _green : _accent,
                      shape: BoxShape.circle,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: Center(
                      child: Text('${idx + 1}',
                          style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                              fontSize: 11)),
                    ),
                  ),
                );
              }).toList();

              final previewDetailsSection = Padding(
                padding: const EdgeInsets.all(14),
                child: _selectedStop == null
                    ? const Center(
                        child: Text(
                            'Select a stop from the list to view details.'))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                              horizontal: 8, vertical: 2),
                                          decoration: BoxDecoration(
                                              color: _accent.withValues(
                                                  alpha: 0.08),
                                              borderRadius:
                                                  BorderRadius.circular(6)),
                                          child: Text(selectedStopCode,
                                              style: GoogleFonts.inter(
                                                  fontWeight: FontWeight.bold,
                                                  color: _accent,
                                                  fontSize: 12)),
                                        ),
                                        const SizedBox(width: 8),
                                        Expanded(
                                            child: Text(
                                                _selectedStop['stop_name'] ??
                                                    '—',
                                                style: GoogleFonts.inter(
                                                    fontWeight: FontWeight.bold,
                                                    fontSize: 15),
                                                overflow:
                                                    TextOverflow.ellipsis)),
                                      ],
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      'Route: ${(_selectedStop['transport_routes'] ?? {})['route_name'] ?? 'Unassigned'}',
                                      style: GoogleFonts.inter(
                                          fontSize: 12, color: _textSecondary),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: (_selectedStop['status'] == 'Active'
                                          ? _green
                                          : _orange)
                                      .withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(_selectedStop['status'] ?? 'Active',
                                    style: TextStyle(
                                        color:
                                            _selectedStop['status'] == 'Active'
                                                ? _green
                                                : _orange,
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold)),
                              ),
                            ],
                          ),
                          const SizedBox(height: 14),
                          Wrap(
                            spacing: 14,
                            runSpacing: 10,
                            children: [
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem('Stop Type',
                                      _selectedStop['stop_type'] ?? 'Pickup')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem(
                                      'Area / Zone',
                                      (_selectedStop['transport_routes'] ??
                                              {})['area_zone'] ??
                                          '—')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem(
                                      'Landmark',
                                      _selectedStop['landmark'] ??
                                          '—')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem('Sequence',
                                      '${_selectedStop['stop_order'] ?? 1}')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem(
                                      'Geofence Radius',
                                      '${_selectedStop['radius_meters'] ?? 200} meters')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem(
                                      'Assigned Bus',
                                      _selectedStop['assigned_bus'] ??
                                          (_selectedStop['transport_routes'] ??
                                              {})['assigned_bus'] ??
                                          'Unassigned')),
                              SizedBox(
                                  width: 135,
                                  child: _buildStopInfoDetailItem(
                                      'Added On',
                                      _formatDateCreated(
                                          _selectedStop['created_at']))),
                            ],
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () =>
                                      _showStopFormDialog(_selectedStop),
                                  style: OutlinedButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                          vertical: 12)),
                                  child: const Text('Edit Stop'),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: OutlinedButton(
                                  onPressed: () async {
                                    try {
                                      final newStatus =
                                          _selectedStop['status'] == 'Active'
                                              ? 'Inactive'
                                              : 'Active';
                                      await ApiService().put(
                                          '/transport/stops/${_selectedStop['id']}',
                                          {"status": newStatus});
                                      _loadData();
                                      _loadStops();
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                            content: Text(
                                                'Stop status updated to $newStatus'),
                                            backgroundColor: _green),
                                      );
                                    } catch (e) {
                                      ScaffoldMessenger.of(context)
                                          .showSnackBar(
                                        SnackBar(
                                            content: Text(
                                                'Failed to update stop status: $e'),
                                            backgroundColor: _red),
                                      );
                                    }
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor:
                                        _selectedStop['status'] == 'Active'
                                            ? _red
                                            : _green,
                                    side: BorderSide(
                                        color:
                                            _selectedStop['status'] == 'Active'
                                                ? _red
                                                : _green),
                                    padding: const EdgeInsets.symmetric(
                                        vertical: 12),
                                  ),
                                  child: Text(
                                      _selectedStop['status'] == 'Active'
                                          ? 'Deactivate Stop'
                                          : 'Activate Stop'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
              );

              final previewWidget = Container(
                decoration: BoxDecoration(
                    color: _cardBg,
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(12)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  mainAxisSize: isMobile ? MainAxisSize.min : MainAxisSize.max,
                  children: [
                    Padding(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 14, vertical: 10),
                      child: Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          Text('Route & Stop Preview',
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 14,
                                  color: _textPrimary)),
                          Wrap(
                            spacing: 8,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              SizedBox(
                                width: 135,
                                child: DropdownButtonHideUnderline(
                                  child: AppSearchableDropdown<
                                      String>.fromMenuItems(
                                    value: (_selectedPreviewRoute != null &&
                                            _routes.any((r) =>
                                                r['id'].toString() ==
                                                _selectedPreviewRoute!['id']
                                                    .toString()))
                                        ? _selectedPreviewRoute!['id']
                                            .toString()
                                        : null,
                                    isExpanded: true,
                                    style: GoogleFonts.inter(
                                        fontSize: 11, color: _textPrimary),
                                    items: _routes
                                        .map((r) => DropdownMenuItem<String>(
                                              value: r['id'].toString(),
                                              child: Text(r['route_name'],
                                                  overflow:
                                                      TextOverflow.ellipsis),
                                            ))
                                        .toList(),
                                    onChanged: (val) {
                                      final route = _routes.firstWhere(
                                          (r) => r['id'].toString() == val);
                                      setState(() {
                                        _selectedPreviewRoute = route;
                                      });
                                      _loadStopsPreviewRoute(val!);
                                    },
                                  ),
                                ),
                              ),
                              OutlinedButton(
                                onPressed: () {
                                  if (_selectedPreviewRoute != null) {
                                    setState(() {
                                      _selectedRoute = _selectedPreviewRoute;
                                      _tabController.animateTo(2);
                                    });
                                    _loadStopsForRoute(
                                        _selectedPreviewRoute['id']);
                                  }
                                },
                                style: OutlinedButton.styleFrom(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 4),
                                  minimumSize: Size.zero,
                                  tapTargetSize:
                                      MaterialTapTargetSize.shrinkWrap,
                                ),
                                child: Text('View Route',
                                    style: GoogleFonts.inter(fontSize: 10)),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    SizedBox(
                      height: isMobile ? 300 : 250,
                      child: _stopsPreviewRouteStops.isEmpty
                          ? const Center(
                              child: Text(
                                  'Select a route to display stops on the map.'))
                          : Stack(
                              children: [
                                FlutterMap(
                                  mapController: _stopsMapController,
                                  options: MapOptions(
                                    initialCenter: LatLng(
                                      double.tryParse(_stopsPreviewRouteStops[0]
                                                  ['latitude']
                                              .toString()) ??
                                          28.62,
                                      double.tryParse(_stopsPreviewRouteStops[0]
                                                  ['longitude']
                                              .toString()) ??
                                          77.36,
                                    ),
                                    initialZoom: 13.5,
                                    interactionOptions:
                                        const InteractionOptions(
                                            flags: InteractiveFlag.all),
                                  ),
                                  children: [
                                    TileLayer(
                                      urlTemplate: kOsmTileUrlTemplate,
                                      userAgentPackageName:
                                          'com.edushamiit.admin',
                                      maxZoom: 19,
                                      tileProvider:
                                          CancellableNetworkTileProvider(),
                                    ),
                                    PolylineLayer(
                                      polylines: [
                                        Polyline(
                                          points: stopsPreviewPolyline,
                                          color: _accent,
                                          strokeWidth: 4.0,
                                        ),
                                      ],
                                    ),
                                    MarkerLayer(markers: stopsPreviewMarkers),
                                  ],
                                ),
                                Positioned(
                                  top: 10,
                                  right: 10,
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      onTap: () {
                                        final initLat = double.tryParse(
                                                _stopsPreviewRouteStops[0]
                                                        ['latitude']
                                                    .toString()) ??
                                            28.62;
                                        final initLng = double.tryParse(
                                                _stopsPreviewRouteStops[0]
                                                        ['longitude']
                                                    .toString()) ??
                                            77.36;
                                        _openFullscreenOsmMap(
                                          title: _selectedPreviewRoute?[
                                                      'route_name']
                                                  ?.toString() ??
                                              'Route Stops Map',
                                          subtitle:
                                              '${_stopsPreviewRouteStops.length} stops on route',
                                          initialCenter:
                                              LatLng(initLat, initLng),
                                          polylinePoints: stopsPreviewPolyline,
                                          markers: stopsPreviewMarkers,
                                          fitPoints: stopsPreviewPolyline,
                                        );
                                      },
                                      borderRadius: BorderRadius.circular(10),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 10, vertical: 6),
                                        decoration: BoxDecoration(
                                          color:
                                              _cardBg.withValues(alpha: 0.94),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(color: _border),
                                          boxShadow: [
                                            BoxShadow(
                                                color: Colors.black
                                                    .withValues(alpha: 0.14),
                                                blurRadius: 8)
                                          ],
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.fullscreen_rounded,
                                                size: 16, color: _accent),
                                            const SizedBox(width: 4),
                                            Text('Fullscreen',
                                                style: GoogleFonts.inter(
                                                    fontSize: 11,
                                                    fontWeight: FontWeight.w700,
                                                    color: _textPrimary)),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                    ),
                    const Divider(height: 1),
                    if (isMobile)
                      previewDetailsSection
                    else
                      Expanded(
                          child: SingleChildScrollView(
                              child: previewDetailsSection)),
                  ],
                ),
              );

              return Padding(
                padding: EdgeInsets.fromLTRB(
                    isMobile ? 12 : 24, 0, isMobile ? 12 : 24, 24),
                child: isMobile
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          previewWidget,
                          const SizedBox(height: 14),
                          mobileStopsList,
                        ],
                      )
                    : isNarrow
                        ? Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              SizedBox(height: 520, child: tableWidget),
                              const SizedBox(height: 24),
                              SizedBox(height: 650, child: previewWidget),
                            ],
                          )
                        : SizedBox(
                            height: 650,
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Expanded(flex: 6, child: tableWidget),
                                const SizedBox(width: 24),
                                Expanded(flex: 5, child: previewWidget),
                              ],
                            ),
                          ),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildStopInfoDetailItem(String label, String val) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(label,
            style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
        const SizedBox(height: 2),
        Text(val,
            style: GoogleFonts.inter(
                fontSize: 12, fontWeight: FontWeight.bold, color: _textPrimary),
            overflow: TextOverflow.ellipsis),
      ],
    );
  }

  // Helpers for time formatting
  String _formatTime(dynamic raw) {
    if (raw == null) return '—';
    final str = raw.toString();
    try {
      final parts = str.split(':');
      if (parts.length >= 2) {
        final hr = int.parse(parts[0]);
        final min = parts[1];
        final period = hr >= 12 ? 'PM' : 'AM';
        final displayHr = hr % 12 == 0 ? 12 : hr % 12;
        return '${displayHr.toString().padLeft(2, '0')}:$min $period';
      }
    } catch (_) {}
    return str;
  }

  String _formatDateCreated(dynamic dateStr) {
    if (dateStr == null || dateStr.toString().isEmpty) return '—';
    return DateFormatter.formatDateTime(dateStr, fallback: dateStr.toString());
  }

  // --- 7. PASSENGER ASSIGNMENT TAB ---
  Widget _buildStudentAssignmentTab() {
    if (_saIsLoadingStops) {
      return const Center(child: CircularProgressIndicator(color: _accent));
    }

    final isMobile = MediaQuery.sizeOf(context).width < 680;
    return SingleChildScrollView(
      padding: EdgeInsets.all(isMobile ? 12 : 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 1200;
              final isMedium = constraints.maxWidth >= 850;

              if (!isMedium) {
                return Column(
                  children: [
                    _buildSaLeftColumn(),
                    const SizedBox(height: 16),
                    _buildSaMiddleColumn(),
                    const SizedBox(height: 16),
                    _buildSaRightColumn(),
                  ],
                );
              }

              if (!isWide) {
                return Column(
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(width: 280, child: _buildSaLeftColumn()),
                        const SizedBox(width: 16),
                        Expanded(child: _buildSaRightColumn()),
                      ],
                    ),
                    const SizedBox(height: 16),
                    _buildSaMiddleColumn(),
                  ],
                );
              }

              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 280, child: _buildSaLeftColumn()),
                  const SizedBox(width: 16),
                  Expanded(child: _buildSaMiddleColumn()),
                  const SizedBox(width: 16),
                  SizedBox(width: 320, child: _buildSaRightColumn()),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildSaLeftColumn() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('Route & Stops',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
            decoration: BoxDecoration(
              color: _inputBg,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(color: _border),
            ),
            child: DropdownButtonHideUnderline(
              child: AppSearchableDropdown<String>.fromMenuItems(
                isExpanded: true,
                value: _saSelectedRoute?['id']?.toString(),
                hint: Text('Select Route',
                    style: GoogleFonts.inter(fontSize: 13)),
                items: _routes.map((r) {
                  final rId = r['id'].toString();
                  final rName = r['route_name'] ?? 'Route';
                  return DropdownMenuItem<String>(
                    value: rId,
                    child: Text(rName,
                        style: GoogleFonts.inter(
                            fontSize: 13, fontWeight: FontWeight.w600)),
                  );
                }).toList(),
                onChanged: (val) {
                  if (val != null) {
                    final match = _routes.firstWhere(
                        (r) => r['id'].toString() == val,
                        orElse: () => _routes[0]);
                    setState(() {
                      _saSelectedRoute = match;
                      _saSelectedStop = null;
                    });
                    _loadStudentAssignmentRouteStops(val);
                  }
                },
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_saStops.isEmpty)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Center(
                child: Text('No stops found for this route',
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
              ),
            )
          else
            ListView.separated(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemCount: _saStops.length,
              separatorBuilder: (context, index) => const SizedBox(height: 8),
              itemBuilder: (context, index) {
                final stop = _saStops[index];
                final isSelected = _saSelectedStop?['id']?.toString() ==
                    stop['id']?.toString();
                final stopId = stop['id']?.toString() ?? '';
                final assignedCount = _saStopStudentCounts[stopId] ?? 0;
                final isStart = index == 0;
                final isEnd = index == _saStops.length - 1;

                return InkWell(
                  onTap: () {
                    setState(() {
                      _saSelectedStop = stop;
                    });
                    _loadStudentsForSelectedStop(stop['id']);
                    _focusSaMapOnStop(stop);
                  },
                  borderRadius: BorderRadius.circular(10),
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: isSelected
                          ? (_isDark
                              ? Theme.of(context)
                                  .colorScheme
                                  .primary
                                  .withValues(alpha: 0.25)
                              : const Color(0xFFEEF2FF))
                          : (_isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC)),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: isSelected
                            ? Theme.of(context).colorScheme.primary
                            : const Color(0xFFE2E8F0),
                        width: isSelected ? 1.5 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 28,
                          height: 28,
                          decoration: BoxDecoration(
                            color: isSelected
                                ? Theme.of(context).colorScheme.primary
                                : const Color(0xFFE2E8F0),
                            shape: BoxShape.circle,
                          ),
                          child: Center(
                            child: Text(
                              '${index + 1}',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: isSelected ? Colors.white : _textPrimary,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stop['stop_name'] ?? 'Stop',
                                style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: isSelected
                                      ? FontWeight.bold
                                      : FontWeight.w600,
                                  color: isSelected
                                      ? Theme.of(context).colorScheme.primary
                                      : _textPrimary,
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              if (isStart)
                                Text('Start Point',
                                    style: GoogleFonts.inter(
                                        fontSize: 10,
                                        color: _green,
                                        fontWeight: FontWeight.bold))
                              else if (isEnd)
                                Text('Drop Point',
                                    style: GoogleFonts.inter(
                                        fontSize: 10,
                                        color: _orange,
                                        fontWeight: FontWeight.bold)),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: isSelected
                                ? Colors.white
                                : const Color(0xFFE2E8F0),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            '$assignedCount Passengers',
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.bold,
                              color: isSelected
                                  ? Theme.of(context).colorScheme.primary
                                  : _textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
        ],
      ),
    );
  }

  Widget _buildSaMiddleColumn() {
    final stop = _saSelectedStop;
    final stopName = stop?['stop_name'] ?? 'Select a Stop';
    final stopCode = stop?['stop_code'] ?? 'ST-001';
    final routeName = _saSelectedRoute?['route_name'] ?? 'Route';
    final eta = stop?['estimated_arrival'] ?? '07:00 AM';

    final lat = double.tryParse(stop?['latitude']?.toString() ?? '') ?? 28.6139;
    final lon =
        double.tryParse(stop?['longitude']?.toString() ?? '') ?? 77.3139;
    final stopPos = LatLng(lat, lon);

    final filteredPassengers = _saAllStudents.where((st) {
      if (_saRoleFilter != 'All') {
        final stRole = (st['role'] ?? st['user_role'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final fRole = _saRoleFilter.trim().toLowerCase();
        if (stRole != fRole &&
            !stRole.contains(fRole) &&
            !fRole.contains(stRole)) {
          return false;
        }
      }
      if (_saClassFilter != 'All') {
        final stClass = (st['class_name'] ?? st['class'] ?? st['grade'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final fClass = _saClassFilter.trim().toLowerCase();
        if (stClass != fClass &&
            !stClass.contains(fClass) &&
            !fClass.contains(stClass)) {
          return false;
        }
      }
      if (_saSectionFilter != 'All') {
        final stSection =
            (st['section'] ?? st['sec'] ?? '').toString().trim().toLowerCase();
        final fSection = _saSectionFilter.trim().toLowerCase();
        if (stSection != fSection && !stSection.contains(fSection)) {
          return false;
        }
      }
      if (_saStatusFilter != 'All') {
        final stStatus = (st['status'] ?? st['user_status'] ?? '')
            .toString()
            .trim()
            .toLowerCase();
        final fStatus = _saStatusFilter.trim().toLowerCase();
        if (stStatus != fStatus) {
          return false;
        }
      }
      if (_saSearchQuery.isNotEmpty) {
        final q = _saSearchQuery.trim().toLowerCase();
        final name =
            (st['full_name'] ?? st['name'] ?? '').toString().toLowerCase();
        final role =
            (st['role'] ?? st['user_role'] ?? '').toString().toLowerCase();
        final roll =
            (st['roll_number'] ?? st['roll_no'] ?? '').toString().toLowerCase();
        final cls = (st['class_name'] ?? st['class'] ?? st['grade'] ?? '')
            .toString()
            .toLowerCase();
        final sec = (st['section'] ?? '').toString().toLowerCase();
        final phone = (st['phone'] ?? '').toString().toLowerCase();
        if (!name.contains(q) &&
            !role.contains(q) &&
            !roll.contains(q) &&
            !cls.contains(q) &&
            !sec.contains(q) &&
            !phone.contains(q)) {
          return false;
        }
      }
      return true;
    }).toList();

    final totalPassengers = filteredPassengers.length;
    final totalPages = (totalPassengers / _saPageSize).ceil().clamp(1, 9999);
    if (_saCurrentPage > totalPages) {
      _saCurrentPage = totalPages;
    }
    final startIdx = (_saCurrentPage - 1) * _saPageSize;
    final endIdx = (startIdx + _saPageSize > totalPassengers)
        ? totalPassengers
        : startIdx + _saPageSize;
    final paginatedPassengers =
        (totalPassengers > 0 && startIdx < totalPassengers)
            ? filteredPassengers.sublist(startIdx, endIdx)
            : [];

    final isSaMobile = MediaQuery.sizeOf(context).width < 680;
    final List<LatLng> saPolyPoints = _saRoutePolylinePoints.length >= 2
        ? _saRoutePolylinePoints
        : _saStops
            .map((s) {
              final sLat = double.tryParse(s['latitude']?.toString() ?? '');
              final sLon = double.tryParse(s['longitude']?.toString() ?? '');
              if (sLat == null || sLon == null) return null;
              return LatLng(sLat, sLon);
            })
            .whereType<LatLng>()
            .toList();
    final List<Marker> saMarkers = [
      ..._saStops.map((s) {
        final sLat = double.tryParse(s['latitude']?.toString() ?? '');
        final sLon = double.tryParse(s['longitude']?.toString() ?? '');
        if (sLat == null || sLon == null) return null;
        return Marker(
          point: LatLng(sLat, sLon),
          width: 14,
          height: 14,
          child: Container(
            decoration: BoxDecoration(
              color: Colors.white,
              shape: BoxShape.circle,
              border: Border.all(color: _accent, width: 2.5),
            ),
          ),
        );
      }).whereType<Marker>(),
      Marker(
        point: stopPos,
        width: 44,
        height: 44,
        child: Icon(Icons.location_on,
            size: 40, color: Theme.of(context).colorScheme.primary),
      ),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: EdgeInsets.all(isSaMobile ? 12 : 16),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text('Selected Stop',
                          style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: _textPrimary)),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: _isDark
                              ? const Color(0xFF312E81)
                              : const Color(0xFFEEF2FF),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(stopCode,
                            style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.bold,
                                color: Theme.of(context).colorScheme.primary)),
                      ),
                      ConstrainedBox(
                        constraints:
                            BoxConstraints(maxWidth: isSaMobile ? 220 : 280),
                        child: Text(
                          stopName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: GoogleFonts.inter(
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: _textPrimary),
                        ),
                      ),
                    ],
                  ),
                  Wrap(
                    spacing: 8,
                    runSpacing: 6,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 9, vertical: 4),
                        decoration: BoxDecoration(
                          color: _inputBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: _border),
                        ),
                        child: Text('Pickup Only',
                            style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: _textSecondary)),
                      ),
                      OutlinedButton.icon(
                        onPressed: () =>
                            _showStopDetailsDialog(_saSelectedStop),
                        icon: const Icon(Icons.info_outline_rounded, size: 14),
                        label: Text('Stop Details',
                            style: GoogleFonts.inter(
                                fontSize: 11, fontWeight: FontWeight.w600)),
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 6),
                          side: BorderSide(color: _border),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text('$routeName • Pickup Only • ETA: $eta',
                  style:
                      GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
              const SizedBox(height: 12),
              Container(
                height: isSaMobile ? 260 : 210,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _border),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(10),
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: _saMapController,
                        options: MapOptions(
                          initialCenter: stopPos,
                          initialZoom: 14.5,
                          onMapReady: () {
                            _focusSaMapOnStop(_saSelectedStop);
                          },
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: kOsmTileUrlTemplate,
                            tileProvider: CancellableNetworkTileProvider(),
                            userAgentPackageName: 'com.edushamiit.admin',
                            maxZoom: 19,
                          ),
                          if (saPolyPoints.length >= 2)
                            PolylineLayer(
                              polylines: [
                                Polyline(
                                  points: saPolyPoints,
                                  color: _accent,
                                  strokeWidth: 4.0,
                                ),
                              ],
                            ),
                          MarkerLayer(markers: saMarkers),
                        ],
                      ),
                      Positioned(
                        top: 10,
                        right: 10,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () => _openFullscreenOsmMap(
                              title: '$stopName • $routeName',
                              subtitle: 'ETA: $eta',
                              initialCenter: stopPos,
                              polylinePoints: saPolyPoints,
                              markers: saMarkers,
                              fitPoints: saPolyPoints.length >= 2
                                  ? saPolyPoints
                                  : [stopPos],
                            ),
                            borderRadius: BorderRadius.circular(10),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 10, vertical: 6),
                              decoration: BoxDecoration(
                                color: _cardBg.withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: _border),
                                boxShadow: [
                                  BoxShadow(
                                      color:
                                          Colors.black.withValues(alpha: 0.14),
                                      blurRadius: 8)
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.fullscreen_rounded,
                                      size: 16, color: _accent),
                                  const SizedBox(width: 4),
                                  Text('Fullscreen',
                                      style: GoogleFonts.inter(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: _textPrimary)),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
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
              Text('Assign Passengers',
                  style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 12,
                runSpacing: 12,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  SizedBox(
                    width: 260,
                    height: 38,
                    child: TextField(
                      controller: _saSearchController,
                      style: GoogleFonts.inter(fontSize: 12),
                      onChanged: (val) {
                        setState(() {
                          _saSearchQuery = val;
                          _saCurrentPage = 1;
                        });
                      },
                      decoration: InputDecoration(
                        hintText:
                            'Search passengers by name, email, role, class...',
                        hintStyle: GoogleFonts.inter(
                            fontSize: 11, color: _textSecondary),
                        prefixIcon: Icon(Icons.search_rounded,
                            size: 16, color: _textSecondary),
                        contentPadding: const EdgeInsets.symmetric(
                            vertical: 0, horizontal: 10),
                        filled: true,
                        fillColor: _inputBg,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _border)),
                        enabledBorder: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(8),
                            borderSide: BorderSide(color: _border)),
                      ),
                    ),
                  ),
                  _buildSaFilterDropdown(
                      'Role', _saRoleFilter, _saAvailableRoles, (val) {
                    if (val != null)
                      setState(() {
                        _saRoleFilter = val;
                        _saCurrentPage = 1;
                      });
                  }),
                  _buildSaFilterDropdown(
                      'Class', _saClassFilter, _saAvailableClasses, (val) {
                    if (val != null)
                      setState(() {
                        _saClassFilter = val;
                        _saCurrentPage = 1;
                      });
                  }),
                  _buildSaFilterDropdown(
                      'Section', _saSectionFilter, _saAvailableSections, (val) {
                    if (val != null)
                      setState(() {
                        _saSectionFilter = val;
                        _saCurrentPage = 1;
                      });
                  }),
                  _buildSaFilterDropdown(
                      'Status', _saStatusFilter, _saAvailableStatuses, (val) {
                    if (val != null)
                      setState(() {
                        _saStatusFilter = val;
                        _saCurrentPage = 1;
                      });
                  }),
                ],
              ),
              const SizedBox(height: 16),
              if (filteredPassengers.isEmpty)
                Container(
                  height: 200,
                  alignment: Alignment.center,
                  child: Text('No matching passengers found',
                      style: GoogleFonts.inter(
                          fontSize: 13, color: _textSecondary)),
                )
              else ...[
                LayoutBuilder(
                  builder: (context, tableConstraints) =>
                      DesktopHorizontalScrollbar(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: ConstrainedBox(
                        constraints: BoxConstraints(
                            minWidth:
                                math.max(tableConstraints.maxWidth, 920)),
                        child: ResizableDataTable(
                          showCheckboxColumn: false,
                          sortColumnIndex: _saSortColIdx,
                          sortAscending: _saSortDir == 'ASC',
                          headingRowHeight: 44,
                          horizontalMargin: 16,
                          columnSpacing: 16,
                          headingRowColor: WidgetStateProperty.all(_isDark
                              ? const Color(0xFF0F172A)
                              : const Color(0xFFF8FAFC)),
                        dataRowMinHeight: 48,
                        dataRowMaxHeight: 56,
                        columns: [
                          DataColumn(
                            label: Checkbox(
                              value: paginatedPassengers.isNotEmpty &&
                                  paginatedPassengers.every((s) =>
                                      _saSelectedStudentIds
                                          .contains(s['id'].toString())),
                              onChanged: (val) {
                                setState(() {
                                  if (val == true) {
                                    _saSelectedStudentIds.addAll(
                                        paginatedPassengers
                                            .map((s) => s['id'].toString()));
                                  } else {
                                    for (var s in paginatedPassengers) {
                                      _saSelectedStudentIds
                                          .remove(s['id'].toString());
                                    }
                                  }
                                });
                              },
                            ),
                          ),
                          DataColumn(
                              onSort: (i, a) =>
                                  _onSortPassengers(i, 'full_name', a),
                              label: Text('Passenger Name',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                          DataColumn(
                              onSort: (i, a) =>
                                  _onSortPassengers(i, 'email', a),
                              label: Text('Email',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                          DataColumn(
                              onSort: (i, a) => _onSortPassengers(i, 'role', a),
                              label: Text('Role',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                          DataColumn(
                              onSort: (i, a) =>
                                  _onSortPassengers(i, 'class_name', a),
                              label: Text('Class / Section',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                          DataColumn(
                              onSort: (i, a) =>
                                  _onSortPassengers(i, 'status', a),
                              label: Text('Status',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                          DataColumn(
                              onSort: (i, a) =>
                                  _onSortPassengers(i, 'phone', a),
                              label: Text('Contact',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.bold,
                                      fontSize: 11))),
                        ],
                        rows: paginatedPassengers.map((st) {
                          final sId = st['id'].toString();
                          final isChecked = _saSelectedStudentIds.contains(sId);
                          final name = st['full_name'] ?? st['name'] ?? 'User';
                          final rawEmail =
                              st['email'] ?? st['email_id'] ?? st['user_email'];
                          final email = (rawEmail != null &&
                                  rawEmail.toString().trim().isNotEmpty &&
                                  rawEmail.toString() != '—')
                              ? rawEmail.toString()
                              : '${name.toString().trim().toLowerCase().replaceAll(' ', '.')}@shamiit.edu.in';
                          final role = st['role'] ?? 'Student';
                          final cls = st['class_name'] != null
                              ? '${st['class_name']} - ${st['section']}'
                              : 'Staff / General';
                          final status = st['status'] ?? 'Active';
                          final phone = st['phone'] ?? '—';

                          Color roleColor = const Color(0xFF4F46E5);
                          if (role.toLowerCase().contains('teacher'))
                            roleColor = const Color(0xFF10B981);
                          if (role.toLowerCase().contains('parent'))
                            roleColor = const Color(0xFFF59E0B);
                          if (role.toLowerCase().contains('staff') ||
                              role.toLowerCase().contains('admin'))
                            roleColor = const Color(0xFF8B5CF6);

                          final rawAvatarRaw = (st['avatar_url'] ??
                                  st['avatar'] ??
                                  st['photo_url'] ??
                                  st['profile_photo'])
                              ?.toString()
                              .trim();
                          final rawAvatar = (rawAvatarRaw != null &&
                                  rawAvatarRaw.isNotEmpty &&
                                  rawAvatarRaw != 'null' &&
                                  rawAvatarRaw != '—')
                              ? AppConfig.resolveUrl(rawAvatarRaw)
                              : '';
                          final hasAvatar = rawAvatar.isNotEmpty;

                          return DataRow(
                            selected: isChecked,
                            onSelectChanged: (val) {
                              setState(() {
                                if (val == true) {
                                  _saSelectedStudentIds.add(sId);
                                } else {
                                  _saSelectedStudentIds.remove(sId);
                                }
                              });
                            },
                            cells: [
                              DataCell(
                                Checkbox(
                                  value: isChecked,
                                  onChanged: (val) {
                                    setState(() {
                                      if (val == true) {
                                        _saSelectedStudentIds.add(sId);
                                      } else {
                                        _saSelectedStudentIds.remove(sId);
                                      }
                                    });
                                  },
                                ),
                              ),
                              DataCell(Row(
                                children: [
                                  CircleAvatar(
                                    radius: 14,
                                    backgroundImage: hasAvatar
                                        ? NetworkImage(rawAvatar)
                                        : null,
                                    backgroundColor:
                                        roleColor.withValues(alpha: 0.1),
                                    child: !hasAvatar
                                        ? Text(
                                            name.isNotEmpty
                                                ? name[0].toUpperCase()
                                                : 'U',
                                            style: GoogleFonts.inter(
                                                fontSize: 11,
                                                fontWeight: FontWeight.bold,
                                                color: roleColor))
                                        : null,
                                  ),
                                  const SizedBox(width: 8),
                                  Text(name,
                                      style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600)),
                                ],
                              )),
                              DataCell(Text(email,
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary))),
                              DataCell(Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: roleColor.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(role,
                                    style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: roleColor)),
                              )),
                              DataCell(Text(cls,
                                  style: GoogleFonts.inter(fontSize: 11))),
                              DataCell(Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: status.toLowerCase() == 'active'
                                      ? _green.withValues(alpha: 0.1)
                                      : _red.withValues(alpha: 0.1),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(status,
                                    style: GoogleFonts.inter(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: status.toLowerCase() == 'active'
                                            ? _green
                                            : _red)),
                              )),
                              DataCell(Row(
                                children: [
                                  Icon(Icons.phone_outlined,
                                      size: 12, color: _textSecondary),
                                  const SizedBox(width: 4),
                                  Text(phone,
                                      style: GoogleFonts.inter(
                                          fontSize: 11, color: _textSecondary)),
                                ],
                              )),
                            ],
                          );
                        }).toList(),
                        ),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                // Pagination Bar
                AppPaginationBar(
                  currentPage: _saCurrentPage,
                  totalItems: totalPassengers,
                  pageSize: _saPageSize,
                  pageSizes: const [5, 10, 20, 50],
                  itemLabel: 'passengers',
                  showContainer: false,
                  surfaceColor: _cardBg,
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  onPageChanged: (page) =>
                      setState(() => _saCurrentPage = page),
                  onPageSizeChanged: (val) => setState(() {
                    _saPageSize = val;
                    _saCurrentPage = 1;
                  }),
                ),
              ],
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Wrap(
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    runSpacing: 4,
                    children: [
                      Text(
                        '${_saSelectedStudentIds.length} Passengers Selected',
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary),
                      ),
                      if (_saSelectedStudentIds.isNotEmpty)
                        TextButton(
                          onPressed: () =>
                              setState(() => _saSelectedStudentIds.clear()),
                          child: Text('Clear Selection',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: _red,
                                  fontWeight: FontWeight.w600)),
                        ),
                      if (filteredPassengers.length >
                          _saSelectedStudentIds.length)
                        TextButton(
                          onPressed: () => setState(() {
                            _saSelectedStudentIds.addAll(filteredPassengers
                                .map((s) => s['id'].toString()));
                          }),
                          child: Text(
                              'Select All (${filteredPassengers.length})',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  color: Theme.of(context).colorScheme.primary,
                                  fontWeight: FontWeight.w600)),
                        ),
                    ],
                  ),
                  ElevatedButton.icon(
                    onPressed: _saSelectedStudentIds.isEmpty || _saIsSaving
                        ? null
                        : _assignSelectedStudentsToStop,
                    icon: _saIsSaving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                                strokeWidth: 2, color: Colors.white))
                        : const Icon(Icons.check_rounded, size: 16),
                    label: Text(
                        'Assign ${_saSelectedStudentIds.length} Passengers',
                        style: GoogleFonts.inter(
                            fontSize: 12, fontWeight: FontWeight.bold)),
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Theme.of(context).colorScheme.primary,
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(
                          horizontal: 20, vertical: 12),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSaRightColumn() {
    final routeName = _saSelectedRoute?['route_name'] ?? '—';
    final stopName = _saSelectedStop?['stop_name'] ?? '—';
    final stopCode = _saSelectedStop?['stop_code'] ?? '—';
    final stopType = _saSelectedStop?['stop_type'] ?? 'Pickup Only';
    final stopId = _saSelectedStop?['id']?.toString() ?? '';

    final totalCount =
        _saStopStudentCounts[stopId] ?? _saAssignedStudents.length;

    // Remaining capacity calculation: vehicle capacity minus total assigned passengers across all stops of the route
    dynamic assignedVehicle;
    if (_saSelectedRoute != null) {
      final vId = _saSelectedRoute!['vehicle_id']?.toString() ??
          _saSelectedRoute!['vehicle']?['id']?.toString();
      if (vId != null && vId.isNotEmpty) {
        assignedVehicle = _vehicles.firstWhere(
          (v) => v['id']?.toString() == vId,
          orElse: () => _saSelectedRoute!['vehicle'] is Map
              ? _saSelectedRoute!['vehicle']
              : null,
        );
      } else if (_saSelectedRoute!['vehicle'] is Map) {
        assignedVehicle = _saSelectedRoute!['vehicle'];
      }
    }

    int? vehicleCapacity;
    if (assignedVehicle != null) {
      final capRaw = assignedVehicle['total_capacity'] ??
          assignedVehicle['seating_capacity'] ??
          assignedVehicle['capacity'] ??
          assignedVehicle['seat_capacity'] ??
          assignedVehicle['vehicle_capacity'] ??
          _saSelectedRoute?['total_capacity'] ??
          _saSelectedRoute?['capacity'] ??
          _saSelectedRoute?['vehicle_capacity'];
      if (capRaw != null) {
        vehicleCapacity = int.tryParse(capRaw.toString());
      }
      if (vehicleCapacity == null || vehicleCapacity <= 0) {
        final cat = (assignedVehicle['vehicle_type'] ??
                assignedVehicle['category'] ??
                assignedVehicle['type'] ??
                'Bus')
            .toString()
            .toLowerCase();
        if (cat.contains('bus')) {
          vehicleCapacity = 52;
        } else if (cat.contains('van') ||
            cat.contains('traveler') ||
            cat.contains('mini')) {
          vehicleCapacity = 24;
        } else if (cat.contains('car') || cat.contains('suv')) {
          vehicleCapacity = 7;
        } else {
          vehicleCapacity = 40;
        }
      }
    } else if (_saSelectedRoute != null) {
      final routeCapRaw = _saSelectedRoute!['total_capacity'] ??
          _saSelectedRoute!['capacity'] ??
          _saSelectedRoute!['vehicle_capacity'] ??
          _saSelectedRoute!['max_capacity'];
      if (routeCapRaw != null) {
        vehicleCapacity = int.tryParse(routeCapRaw.toString());
      }
    }

    int totalAssignedToRoute = 0;
    if (_saStopStudentCounts.isNotEmpty) {
      for (var count in _saStopStudentCounts.values) {
        if (count is num) {
          totalAssignedToRoute += count.toInt();
        } else if (count != null) {
          totalAssignedToRoute += int.tryParse(count.toString()) ?? 0;
        }
      }
    } else {
      totalAssignedToRoute = _saAssignedStudents.length;
    }

    String remainingCapacityStr;
    if (assignedVehicle == null && vehicleCapacity == null) {
      remainingCapacityStr = 'No Vehicle Assigned';
    } else {
      final cap = vehicleCapacity ?? 40;
      final remaining = cap - totalAssignedToRoute;
      remainingCapacityStr =
          '$remaining seats ($totalAssignedToRoute / $cap assigned)';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: _cardBg,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: _border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Assignment Summary',
                  style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary)),
              const SizedBox(height: 12),
              _buildSaSummaryRow(Icons.alt_route_rounded, 'Route', routeName),
              const SizedBox(height: 8),
              _buildSaSummaryRow(Icons.place_rounded, 'Stop',
                  stopCode != '—' ? '$stopName ($stopCode)' : stopName),
              const SizedBox(height: 8),
              _buildSaSummaryRow(
                  Icons.directions_bus_rounded, 'Stop Type', stopType),
              const SizedBox(height: 8),
              _buildSaSummaryRow(Icons.people_alt_rounded,
                  'Total Passengers at Stop', '$totalCount'),
              const SizedBox(height: 8),
              _buildSaSummaryRow(Icons.check_circle_rounded,
                  'Currently Assigned', '${_saAssignedStudents.length}'),
              const SizedBox(height: 8),
              _buildSaSummaryRow(Icons.event_seat_rounded, 'Remaining Capacity',
                  remainingCapacityStr),
            ],
          ),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Assigned Passengers (${_saAssignedStudents.length})',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: _textPrimary),
                    ),
                  ),
                  if (_saAssignedStudents.isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InkWell(
                      onTap: () {
                        final ids = _saAssignedStudents
                            .map((s) => s['id'].toString())
                            .toList();
                        _unassignStudentsFromStop(ids);
                      },
                      child: Text('Remove All',
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _red)),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 12),
              if (_saIsLoadingStudents)
                const Center(
                    child: Padding(
                        padding: EdgeInsets.all(16),
                        child: CircularProgressIndicator(strokeWidth: 2)))
              else if (_saAssignedStudents.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  child: Center(
                    child: Text('No passengers assigned to this stop yet',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                  ),
                )
              else
                ListView.separated(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  itemCount: _saAssignedStudents.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 8),
                  itemBuilder: (context, index) {
                    final st = _saAssignedStudents[index];
                    final name = st['full_name'] ?? st['name'] ?? 'User';
                    final rawEmail =
                        st['email'] ?? st['email_id'] ?? st['user_email'];
                    final email = (rawEmail != null &&
                            rawEmail.toString().trim().isNotEmpty &&
                            rawEmail.toString() != '—')
                        ? rawEmail.toString()
                        : '${name.toString().trim().toLowerCase().replaceAll(' ', '.')}@shamiit.edu.in';
                    final role = st['role'] ?? 'Student';
                    final clsStr = (st['class_name'] != null &&
                            st['class_name'].toString() != 'null')
                        ? st['class_name'].toString()
                        : 'Staff';
                    final subtitle = '$email • $clsStr';

                    final rawAvatarRaw = (st['avatar_url'] ??
                            st['avatar'] ??
                            st['photo_url'] ??
                            st['profile_photo'])
                        ?.toString()
                        .trim();
                    final rawAvatar = (rawAvatarRaw != null &&
                            rawAvatarRaw.isNotEmpty &&
                            rawAvatarRaw != 'null' &&
                            rawAvatarRaw != '—')
                        ? AppConfig.resolveUrl(rawAvatarRaw)
                        : '';
                    final hasAvatar = rawAvatar.isNotEmpty;

                    return Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: _inputBg,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _border),
                      ),
                      child: Row(
                        children: [
                          CircleAvatar(
                            radius: 14,
                            backgroundImage:
                                hasAvatar ? NetworkImage(rawAvatar) : null,
                            backgroundColor: const Color(0xFFEEF2FF),
                            child: !hasAvatar
                                ? Text(
                                    name.isNotEmpty
                                        ? name[0].toUpperCase()
                                        : 'U',
                                    style: GoogleFonts.inter(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: Theme.of(context)
                                            .colorScheme
                                            .primary))
                                : null,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    Expanded(
                                        child: Text(name,
                                            style: GoogleFonts.inter(
                                                fontSize: 12,
                                                fontWeight: FontWeight.bold,
                                                color: _textPrimary),
                                            overflow: TextOverflow.ellipsis)),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                          horizontal: 6, vertical: 1),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFEEF2FF),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(role,
                                          style: GoogleFonts.inter(
                                              fontSize: 9,
                                              fontWeight: FontWeight.bold,
                                              color: Theme.of(context)
                                                  .colorScheme
                                                  .primary)),
                                    ),
                                  ],
                                ),
                                Text(subtitle,
                                    style: GoogleFonts.inter(
                                        fontSize: 10, color: _textSecondary),
                                    overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                          IconButton(
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(),
                            icon: Icon(Icons.close_rounded,
                                size: 16, color: _textSecondary),
                            onPressed: () => _unassignStudentsFromStop(
                                [st['id'].toString()]),
                          ),
                        ],
                      ),
                    );
                  },
                ),
            ],
          ),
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Recent Assignments',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: _textPrimary),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: Text(
                      'View All',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: Theme.of(context).colorScheme.primary),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ..._saRecentAssignmentsLog.map((log) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(6),
                        decoration: const BoxDecoration(
                          color: Color(0xFFEEF2FF),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.assignment_ind_outlined,
                            size: 14,
                            color: Theme.of(context).colorScheme.primary),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(log['stop_name'] as String,
                                style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                            Text('${log['count']} Passengers Assigned',
                                style: GoogleFonts.inter(
                                    fontSize: 10, color: _textSecondary)),
                          ],
                        ),
                      ),
                      Text(log['time'] as String,
                          style: GoogleFonts.inter(
                              fontSize: 10, color: _textSecondary)),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSaSummaryRow(IconData icon, String label, String value) {
    return Row(
      children: [
        Icon(icon, size: 14, color: _textSecondary),
        const SizedBox(width: 8),
        Expanded(
          flex: 5,
          child: Text(
            '$label:',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(fontSize: 11, color: _textSecondary),
          ),
        ),
        const SizedBox(width: 6),
        Flexible(
          flex: 4,
          child: Align(
            alignment: Alignment.centerRight,
            child: Text(
              value,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary),
              textAlign: TextAlign.right,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSaFilterDropdown(String label, String value,
      List<String> options, ValueChanged<String?> onChanged) {
    final validVal = options.contains(value) ? value : 'All';
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: validVal,
          style: GoogleFonts.inter(fontSize: 11, color: _textPrimary),
          items: options.map((opt) {
            return DropdownMenuItem<String>(
              value: opt,
              child: Text(opt == 'All' ? 'All ${label}s' : opt),
            );
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  double _calculateOsmRouteDistance(
      double lat1, double lon1, double lat2, double lon2) {
    if (lat1 == 0.0 || lon1 == 0.0 || lat2 == 0.0 || lon2 == 0.0) return 0.0;
    if ((lat1 - lat2).abs() < 0.00001 && (lon1 - lon2).abs() < 0.00001)
      return 0.0;

    const p = 0.017453292519943295; // Math.PI / 180
    final a = 0.5 -
        math.cos((lat2 - lat1) * p) / 2 +
        math.cos(lat1 * p) *
            math.cos(lat2 * p) *
            (1 - math.cos((lon2 - lon1) * p)) /
            2;
    final straightKm = 12742 * math.asin(math.sqrt(a)); // 2 * R; R = 6371 km
    // Apply OSM road routing winding factor (~1.30x) for actual road route distance
    final roadKm = straightKm * 1.30;
    return double.parse(roadKm.toStringAsFixed(1));
  }

  String _calculateDepartureTime(dynamic arrivalRaw, dynamic departureRaw) {
    if (departureRaw != null &&
        departureRaw.toString().trim().isNotEmpty &&
        departureRaw.toString().trim() != '—') {
      return _formatTime(departureRaw);
    }

    if (arrivalRaw == null ||
        arrivalRaw.toString().trim().isEmpty ||
        arrivalRaw.toString().trim() == '—') {
      return '—';
    }

    try {
      final arrStr = arrivalRaw.toString().trim();
      int hour = 0;
      int minute = 0;

      final isPm = arrStr.toUpperCase().contains('PM');
      final isAm = arrStr.toUpperCase().contains('AM');
      final cleanStr = arrStr.replaceAll(RegExp(r'[^\d:]'), '');
      final parts = cleanStr.split(':');
      if (parts.isNotEmpty) {
        hour = int.tryParse(parts[0]) ?? 0;
      }
      if (parts.length > 1) {
        minute = int.tryParse(parts[1]) ?? 0;
      }

      if (isPm && hour < 12) hour += 12;
      if (isAm && hour == 12) hour = 0;

      final now = DateTime.now();
      final arrivalDt = DateTime(now.year, now.month, now.day, hour, minute);
      final departureDt = arrivalDt.add(const Duration(minutes: 5));

      final depHour12 = departureDt.hour == 0
          ? 12
          : (departureDt.hour > 12 ? departureDt.hour - 12 : departureDt.hour);
      final period = departureDt.hour >= 12 ? 'PM' : 'AM';
      final depMinStr = departureDt.minute.toString().padLeft(2, '0');
      final depHourStr = depHour12.toString().padLeft(2, '0');

      return '$depHourStr:$depMinStr $period';
    } catch (_) {
      return '—';
    }
  }

  void _showStopDetailsDialog(dynamic stop) {
    if (stop == null) return;
    final stopName = stop['stop_name'] ?? 'Stop';
    final stopCode = stop['stop_code'] ?? 'ST-001';
    final sequence = stop['stop_sequence']?.toString() ?? '1';
    final arrivalTime = _formatTime(stop['estimated_arrival']);
    final departureTime = _calculateDepartureTime(
        stop['estimated_arrival'], stop['estimated_departure']);

    final lat = double.tryParse(stop['latitude']?.toString() ?? '') ?? 0.0;
    final lon = double.tryParse(stop['longitude']?.toString() ?? '') ?? 0.0;
    final count = _saStopStudentCounts[stop['id']?.toString()] ?? 0;

    double distKm = 0.0;
    if (stop['distance_from_previous'] != null) {
      distKm =
          double.tryParse(stop['distance_from_previous'].toString()) ?? 0.0;
    }

    if (distKm == 0.0 && _saStops.isNotEmpty) {
      final idx = _saStops
          .indexWhere((s) => s['id']?.toString() == stop['id']?.toString());
      if (idx > 0) {
        final prevStop = _saStops[idx - 1];
        final prevLat =
            double.tryParse(prevStop['latitude']?.toString() ?? '') ?? 0.0;
        final prevLon =
            double.tryParse(prevStop['longitude']?.toString() ?? '') ?? 0.0;
        if (prevLat != 0.0 && prevLon != 0.0 && lat != 0.0 && lon != 0.0) {
          distKm = _calculateOsmRouteDistance(prevLat, prevLon, lat, lon);
        }
      }
    }
    final distanceStr = '$distKm km';

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const ResponsiveInsetPadding(maxWidth: 520),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: const Color(0xFFEEF2FF),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(Icons.place_rounded,
                  color: Theme.of(context).colorScheme.primary, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(stopName,
                      style: GoogleFonts.inter(
                          fontSize: 16, fontWeight: FontWeight.bold)),
                  Text('Stop Code: $stopCode • Sequence #$sequence',
                      style: GoogleFonts.inter(
                          fontSize: 11, color: _textSecondary)),
                ],
              ),
            ),
          ],
        ),
        content: SizedBox(
          width: math.min(420.0, MediaQuery.sizeOf(ctx).width - 80),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _buildStopInfoDetailRow('Estimated Arrival', arrivalTime),
              _buildStopInfoDetailRow('Estimated Departure', departureTime),
              _buildStopInfoDetailRow('Distance from Prev Stop', distanceStr),
              _buildStopInfoDetailRow(
                  'Assigned Passengers', '$count passengers'),
              _buildStopInfoDetailRow(
                  'GPS Coordinates', lat != 0.0 ? '$lat, $lon' : '—'),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: Text('Close',
                style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
    );
  }

  Widget _buildStopInfoDetailRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          Text(value,
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
        ],
      ),
    );
  }
}

class PieChartPainter extends CustomPainter {
  final double completedPct;
  final double ongoingPct;
  final double scheduledPct;
  final double cancelledPct;

  PieChartPainter({
    required this.completedPct,
    required this.ongoingPct,
    required this.scheduledPct,
    required this.cancelledPct,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 14
      ..strokeCap = StrokeCap.round;

    double startAngle = -3.14159 / 2;

    if (completedPct > 0) {
      paint.color = const Color(0xFF10B981);
      final sweepAngle = 2 * 3.14159 * completedPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (ongoingPct > 0) {
      paint.color = Colors.blue;
      final sweepAngle = 2 * 3.14159 * ongoingPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (scheduledPct > 0) {
      paint.color = const Color(0xFFF59E0B);
      final sweepAngle = 2 * 3.14159 * scheduledPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (cancelledPct > 0) {
      paint.color = const Color(0xFFEF4444);
      final sweepAngle = 2 * 3.14159 * cancelledPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class CustomDonutPainter extends CustomPainter {
  final double completed;
  final double onTime;
  final double delayed;
  final double cancelled;
  final double total;

  CustomDonutPainter({
    required this.completed,
    required this.onTime,
    required this.delayed,
    required this.cancelled,
    required this.total,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final trackPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..color = const Color(0xFFE2E8F0);
    canvas.drawCircle(center, radius, trackPaint);

    if (total <= 0) return;

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.square;

    double startAngle = -math.pi / 2;

    final double onTimePct = onTime / total;
    final double delayedPct = delayed / total;
    final double cancelledPct = cancelled / total;

    final double otherCompleted = math.max(0.0, completed - onTime - delayed);
    final double otherCompletedPct = otherCompleted / total;

    if (onTimePct > 0) {
      paint.color = const Color(0xFF3B82F6); // Blue
      final sweepAngle = 2 * math.pi * onTimePct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (otherCompletedPct > 0) {
      paint.color = const Color(0xFF22C55E); // Green
      final sweepAngle = 2 * math.pi * otherCompletedPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (delayedPct > 0) {
      paint.color = const Color(0xFFF59E0B); // Orange
      final sweepAngle = 2 * math.pi * delayedPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (cancelledPct > 0) {
      paint.color = const Color(0xFFEF4444); // Red
      final sweepAngle = 2 * math.pi * cancelledPct;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class CustomBarPainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final Color barColor;
  final bool isDark;

  CustomBarPainter(
      {required this.data, required this.barColor, this.isDark = false});

  @override
  void paint(Canvas canvas, Size size) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    if (data.isEmpty) return;

    final paint = Paint()..color = barColor;
    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    final textPainter = TextPainter(textDirection: TextDirection.ltr);

    double maxVal = 0.0;
    for (var d in data) {
      final val = double.tryParse(d['value']?.toString() ?? '0') ?? 0.0;
      if (val > maxVal) maxVal = val;
    }
    if (maxVal == 0) maxVal = 100.0;
    maxVal = (maxVal / 1000).ceil() * 1000.0;

    final double graphHeight = size.height - 30;
    final double graphWidth = size.width - 40;

    for (int i = 0; i <= 4; i++) {
      final double y = graphHeight - (i * (graphHeight / 4)) + 5;
      final int gridVal = (maxVal * i / 4).toInt();

      canvas.drawLine(Offset(40, y), Offset(size.width, y), gridPaint);

      String gridText = '$gridVal';
      if (gridVal >= 1000) {
        gridText = '${(gridVal / 1000).toStringAsFixed(0)}K';
      }
      textPainter.text = TextSpan(
        text: gridText,
        style: GoogleFonts.inter(
            fontSize: 8,
            color: const Color(0xFF94A3B8),
            fontWeight: FontWeight.bold),
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(5, y - textPainter.height / 2));
    }

    final double barSpacing = graphWidth / data.length;
    final double barWidth = math.max(12.0, barSpacing * 0.4);

    for (int i = 0; i < data.length; i++) {
      final double val =
          double.tryParse(data[i]['value']?.toString() ?? '0') ?? 0.0;
      final double barHeight = (val / maxVal) * (graphHeight - 10);
      final double x = 40 + (i * barSpacing) + (barSpacing - barWidth) / 2;
      final double y = graphHeight + 5 - barHeight;

      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x, y, barWidth, barHeight),
        const Radius.circular(4),
      );
      canvas.drawRRect(rect, paint);

      final labelVal = val.toInt();
      textPainter.text = TextSpan(
        text: '$labelVal',
        style: GoogleFonts.inter(
            fontSize: 8, fontWeight: FontWeight.bold, color: textPrimary),
      );
      textPainter.layout();
      textPainter.paint(
          canvas,
          Offset(x + (barWidth - textPainter.width) / 2,
              y - textPainter.height - 4));

      textPainter.text = TextSpan(
        text: data[i]['label'] ?? '',
        style: GoogleFonts.inter(fontSize: 8, color: textSecondary),
      );
      textPainter.layout();
      textPainter.paint(canvas,
          Offset(x + (barWidth - textPainter.width) / 2, graphHeight + 12));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class CustomLinePainter extends CustomPainter {
  final List<Map<String, dynamic>> data;
  final Color lineColor;
  final bool isDark;

  CustomLinePainter(
      {required this.data, required this.lineColor, this.isDark = false});

  @override
  void paint(Canvas canvas, Size size) {
    final textPrimary = isDark ? Colors.white : const Color(0xFF0F172A);
    final textSecondary =
        isDark ? const Color(0xFF94A3B8) : const Color(0xFF64748B);
    if (data.isEmpty) return;

    final gridPaint = Paint()
      ..color = const Color(0xFFE2E8F0)
      ..strokeWidth = 1
      ..style = PaintingStyle.stroke;

    final linePaint = Paint()
      ..color = lineColor
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final pointPaint = Paint()
      ..color = lineColor
      ..style = PaintingStyle.fill;

    final pointBorderPaint = Paint()
      ..color = Colors.white
      ..strokeWidth = 2
      ..style = PaintingStyle.stroke;

    final textPainter = TextPainter(textDirection: TextDirection.ltr);

    final double graphHeight = size.height - 30;
    final double graphWidth = size.width - 45;

    for (int i = 0; i <= 4; i++) {
      final double y = graphHeight - (i * (graphHeight / 4)) + 5;
      final int gridVal = i * 25;

      canvas.drawLine(Offset(45, y), Offset(size.width, y), gridPaint);

      textPainter.text = TextSpan(
        text: '$gridVal%',
        style: GoogleFonts.inter(
            fontSize: 8,
            color: const Color(0xFF94A3B8),
            fontWeight: FontWeight.bold),
      );
      textPainter.layout();
      textPainter.paint(canvas, Offset(5, y - textPainter.height / 2));
    }

    final List<Offset> points = [];
    final double stepX = data.length > 1 ? graphWidth / (data.length - 1) : 0.0;

    for (int i = 0; i < data.length; i++) {
      final double val =
          double.tryParse(data[i]['value']?.toString() ?? '0') ?? 0.0;
      final double x =
          data.length == 1 ? 45 + (graphWidth / 2) : 45 + (i * stepX);
      final double y = graphHeight + 5 - ((val / 100) * (graphHeight - 10));
      points.add(Offset(x, y));
    }

    final path = Path()..moveTo(points[0].dx, points[0].dy);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }
    canvas.drawPath(path, linePaint);

    for (int i = 0; i < points.length; i++) {
      final double val =
          double.tryParse(data[i]['value']?.toString() ?? '0') ?? 0.0;
      final offset = points[i];

      canvas.drawCircle(offset, 5, pointPaint);
      canvas.drawCircle(offset, 5, pointBorderPaint);

      textPainter.text = TextSpan(
        text: '${val.toStringAsFixed(1)}%',
        style: GoogleFonts.inter(
            fontSize: 8, fontWeight: FontWeight.bold, color: textPrimary),
      );
      textPainter.layout();
      textPainter.paint(
          canvas,
          Offset(offset.dx - textPainter.width / 2,
              offset.dy - textPainter.height - 6));

      textPainter.text = TextSpan(
        text: data[i]['label'] ?? '',
        style: GoogleFonts.inter(fontSize: 8, color: textSecondary),
      );
      textPainter.layout();
      textPainter.paint(
          canvas, Offset(offset.dx - textPainter.width / 2, graphHeight + 12));
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}

class CustomRouteDonutPainter extends CustomPainter {
  final double val1;
  final double val2;
  final double val3;
  final Color col1;
  final Color col2;
  final Color col3;
  final double total;

  CustomRouteDonutPainter({
    required this.val1,
    required this.val2,
    required this.val3,
    required this.col1,
    required this.col2,
    required this.col3,
    required this.total,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (total <= 0) return;
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 10;
    final rect = Rect.fromCircle(center: center, radius: radius);

    final paint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;

    double startAngle = -math.pi / 2;

    final double pct1 = val1 / total;
    final double pct2 = val2 / total;
    final double pct3 = val3 / total;

    if (pct1 > 0) {
      paint.color = col1;
      final sweepAngle = 2 * math.pi * pct1;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (pct2 > 0) {
      paint.color = col2;
      final sweepAngle = 2 * math.pi * pct2;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
      startAngle += sweepAngle;
    }
    if (pct3 > 0) {
      paint.color = col3;
      final sweepAngle = 2 * math.pi * pct3;
      canvas.drawArc(rect, startAngle, sweepAngle, false, paint);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => true;
}
