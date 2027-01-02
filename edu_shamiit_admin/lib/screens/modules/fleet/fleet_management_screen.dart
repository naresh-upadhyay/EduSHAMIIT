import 'dart:async';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:file_picker/file_picker.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/utils/tab_url_sync.dart';
import 'package:flutter/foundation.dart' show kIsWeb;

class FleetManagementScreen extends ConsumerStatefulWidget {
  final int initialTab;
  const FleetManagementScreen({super.key, this.initialTab = 0});

  @override
  ConsumerState<FleetManagementScreen> createState() =>
      _FleetManagementScreenState();
}

class _FleetManagementScreenState extends ConsumerState<FleetManagementScreen>
    with SingleTickerProviderStateMixin {
  late TabController _tabController;

  // ═══════════════════ State ═══════════════════
  bool _isInitialLoading = true;
  final Set<int> _visitedTabs = <int>{};
  List<dynamic> _vehicles = [];
  List<dynamic> _categories = [];
  List<dynamic> _documents = [];
  List<dynamic> _drivers = [];
  Map<String, dynamic> _overviewStats = {};
  List<dynamic> _fuelLogs = [];
  List<dynamic> _fleetAlerts = [];

  // Selected vehicle & category for details panel
  dynamic _selectedVehicle;
  dynamic _selectedCategory;
  int _selectedDetailTab =
      0; // 0: Overview, 1: Details, 2: Documents, 3: Maintenance, 4: GPS
  List<dynamic> _vehicleMaintenance = [];
  bool _loadingVehicleDetails = false;

  Future<void> _fetchVehicleDetailData(dynamic vehicle,
      {bool silent = false}) async {
    if (vehicle == null) return;
    final vId = vehicle['id']?.toString();
    if (vId == null) return;

    if (!silent && mounted) setState(() => _loadingVehicleDetails = true);
    try {
      final docsRes = await ApiService()
          .get('/transport/documents?vehicle_id=$vId', useCache: false);
      final maintRes = await ApiService()
          .get('/transport/maintenance?vehicle_id=$vId', useCache: false);
      final gpsRes = await ApiService()
          .get('/transport/gps-devices?vehicle_id=$vId', useCache: false);

      if (mounted) {
        setState(() {
          if (docsRes['data'] is List) {
            final List fetched = docsRes['data'];
            for (var d in fetched) {
              if (!_documents.any((existing) => existing['id'] == d['id'])) {
                _documents.add(d);
              }
            }
          }
          if (maintRes['data'] is List) {
            _vehicleMaintenance = List<dynamic>.from(maintRes['data']);
          }
          if (gpsRes['data'] is List) {
            final List fetchedGps = gpsRes['data'];
            if (fetchedGps.isNotEmpty) {
              final g = fetchedGps.first;
              vehicle['gps_device_id'] = g['device_id'];
              vehicle['imei_no'] = g['imei_no'];
              vehicle['sim_no'] = g['sim_no'];
              vehicle['operator'] = g['operator'];
              vehicle['battery_level'] = g['battery_level'];
              vehicle['signal_strength_pct'] = g['signal_strength_pct'];
            }
          }
        });
      }
    } catch (e) {
      debugPrint("Error fetching vehicle details: $e");
    } finally {
      if (!silent && mounted) {
        setState(() => _loadingVehicleDetails = false);
      }
    }
  }

  // Filters & Pagination for Vehicles
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'All';
  String _categoryFilter = 'All';
  String _fuelFilter = 'All';
  int _currentPage = 1;
  int _pageSize = 10;
  String _vehSortBy = 'bus_number';
  String _vehSortDir = 'ASC';
  int? _vehSortColIdx = 0;

  // Filters & Pagination for Categories
  final TextEditingController _categorySearchController =
      TextEditingController();
  String _categorySearchQuery = '';
  String _categoryStatusFilter = 'All';
  String _categoryFuelFilter = 'All';
  String _categoryTransmissionFilter = 'All';
  int _categoryCurrentPage = 1;
  int _categoryPageSize = 10;
  String _catSortBy = 'name';
  String _catSortDir = 'ASC';
  int? _catSortColIdx = 0;

  // Filters & Pagination for Documents
  final TextEditingController _docSearchController = TextEditingController();
  String _docSearchQuery = '';
  String _docStatusFilter = 'All';
  String _docTypeFilter = 'All';
  String _selectedVehicleFilter = 'All';
  int _docCurrentPage = 1;
  int _docPageSize = 10;
  String _docSortBy = 'expiry_date';
  String _docSortDir = 'ASC';
  int? _docSortColIdx = 4;
  dynamic _selectedDocument;

  // ═══════════════════ Theme Tokens ═══════════════════
  static const _accent = Color(0xFF4F46E5); // indigo/purple accent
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
  StreamSubscription<TabSyncEvent>? _tabSyncSub;

  @override
  void initState() {
    super.initState();
    final initIdx = widget.initialTab.clamp(0, 3);
    _visitedTabs.add(initIdx);
    // 4 Tabs
    _tabController = TabController(
      length: 4,
      vsync: this,
      initialIndex: initIdx,
    );
    _tabController.addListener(() {
      if (mounted && !_tabController.indexIsChanging) {
        final idx = _tabController.index.clamp(0, 3);
        _visitedTabs.add(idx);
        if (!_loadedTabs.contains(idx)) {
          _loadTabIfNeeded(idx);
        }
        if (kIsWeb) {
          Future.microtask(() {
            try {
              updateTabUrl('/admin/fleet', idx);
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
    _categorySearchController.addListener(() {
      setState(() {
        _categorySearchQuery = _categorySearchController.text;
        _categoryCurrentPage = 1;
      });
    });
    _docSearchController.addListener(() {
      setState(() {
        _docSearchQuery = _docSearchController.text;
        _docCurrentPage = 1;
      });
    });
    _loadInitialData(initIdx);
    _tabSyncSub = listenTabSyncForPath('/admin/fleet', (tab) {
      if (!mounted) return;
      final targetIdx = tab.clamp(0, 3);
      _visitedTabs.add(targetIdx);
      if (_tabController.index != targetIdx) {
        _tabController.animateTo(targetIdx);
      }
      if (!_loadedTabs.contains(targetIdx)) {
        _loadTabIfNeeded(targetIdx);
      }
    });
  }

  Future<void> _loadOverviewStats() async {
    try {
      final results = await Future.wait([
        ApiService().get('/transport/fleet/overview-stats', useCache: false),
        ApiService().get('/transport/fuel-logs?page_size=50', useCache: false),
        ApiService().get('/transport/alerts?is_resolved=false&page_size=10',
            useCache: false),
      ]);
      if (!mounted) return;
      setState(() {
        if (results[0]['success'] == true && results[0]['data'] is Map) {
          _overviewStats = Map<String, dynamic>.from(results[0]['data'] as Map);
        }
        if (results[1]['data'] is List) {
          _fuelLogs = List<dynamic>.from(results[1]['data'] as List);
        }
        final alertsRaw = results[2]['data'];
        if (alertsRaw is Map && alertsRaw['alerts'] is List) {
          _fleetAlerts = List<dynamic>.from(alertsRaw['alerts'] as List);
        } else if (alertsRaw is List) {
          _fleetAlerts = List<dynamic>.from(alertsRaw);
        }
      });
    } catch (_) {}
  }

  Future<bool> _loadViaBootstrap() async {
    try {
      final res = await ApiService().get(
        '/transport/fleet/bootstrap',
        query: {
          'veh_sort_by': _vehSortBy,
          'veh_sort_dir': _vehSortDir,
          'cat_sort_by': _catSortBy,
          'cat_sort_dir': _catSortDir,
          'doc_sort_by': _docSortBy,
          'doc_sort_dir': _docSortDir,
        },
        useCache: false,
      );
      if (res['success'] != true || res['data'] is! Map) return false;
      final d = Map<String, dynamic>.from(res['data'] as Map);
      if (!mounted) return true;
      setState(() {
        if (d['overview_stats'] is Map) {
          _overviewStats = Map<String, dynamic>.from(d['overview_stats'] as Map);
        }
        if (d['fuel_logs'] is List) {
          _fuelLogs = List<dynamic>.from(d['fuel_logs'] as List);
        }
        final alertsRaw = d['alerts'];
        if (alertsRaw is Map && alertsRaw['alerts'] is List) {
          _fleetAlerts = List<dynamic>.from(alertsRaw['alerts'] as List);
        } else if (alertsRaw is List) {
          _fleetAlerts = List<dynamic>.from(alertsRaw);
        }
        final vehRaw = d['vehicles'];
        if (vehRaw is Map && vehRaw['vehicles'] is List) {
          _vehicles = List<dynamic>.from(vehRaw['vehicles'] as List);
        } else if (vehRaw is List) {
          _vehicles = List<dynamic>.from(vehRaw);
        }
        if (d['categories'] is List) {
          _categories = List<dynamic>.from(d['categories'] as List);
        }
        if (d['documents'] is List) {
          _documents = List<dynamic>.from(d['documents'] as List);
        }
        if (d['drivers'] is List) {
          _drivers = List<dynamic>.from(d['drivers'] as List);
        }
        if (_vehicles.isNotEmpty) {
          final match = _vehicles.firstWhere(
            (v) => v['id'] == _selectedVehicle?['id'],
            orElse: () => null,
          );
          _selectedVehicle = match ?? _vehicles.first;
        }
        if (_categories.isNotEmpty) {
          final match = _categories.firstWhere(
            (c) => c['id'] == _selectedCategory?['id'],
            orElse: () => null,
          );
          _selectedCategory = match ?? _categories.first;
        }
        if (_documents.isNotEmpty) {
          final match = _documents.firstWhere(
            (doc) => doc['id'] == _selectedDocument?['id'],
            orElse: () => null,
          );
          _selectedDocument = match ?? _documents.first;
        }
        _loadedTabs.addAll({0, 1, 2, 3});
      });
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _loadInitialData(int tabIndex) async {
    try {
      final ok = await _loadViaBootstrap();
      if (!ok) {
        await Future.wait([
          _loadTabIfNeeded(tabIndex, forceReload: true),
          if (tabIndex != 2 && !_loadedTabs.contains(2)) _loadTabIfNeeded(2),
          if (tabIndex != 3 && !_loadedTabs.contains(3)) _loadTabIfNeeded(3),
          _loadOverviewStats(),
        ]);
      }
    } finally {
      if (mounted) {
        setState(() => _isInitialLoading = false);
      }
    }
  }

  @override
  void didUpdateWidget(FleetManagementScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialTab != oldWidget.initialTab) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          final targetIdx = widget.initialTab.clamp(0, 3);
          _visitedTabs.add(targetIdx);
          _tabController.animateTo(targetIdx);
          if (!_loadedTabs.contains(targetIdx)) {
            _loadTabIfNeeded(targetIdx);
          }
        }
      });
    }
  }

  @override
  void dispose() {
    _tabSyncSub?.cancel();
    _tabController.dispose();
    _searchController.dispose();
    _categorySearchController.dispose();
    _docSearchController.dispose();
    super.dispose();
  }

  // ═══════════════════ Data Fetching ═══════════════════
  Future<void> _loadAll({bool showLoading = false}) async {
    _loadedTabs.clear();
    final ok = await _loadViaBootstrap();
    if (!ok) {
      await Future.wait([
        _loadTabIfNeeded(_tabController.index, forceReload: true),
        if (_tabController.index != 2) _loadTabIfNeeded(2, forceReload: true),
        if (_tabController.index != 3) _loadTabIfNeeded(3, forceReload: true),
        _loadOverviewStats(),
      ]);
    }
  }

  Future<void> _loadTabIfNeeded(int tabIndex,
      {bool forceReload = false}) async {
    if (!mounted) return;
    if (!forceReload && _loadedTabs.contains(tabIndex)) return;

    try {
      switch (tabIndex) {
        case 0: // Overview
        case 1: // Vehicles
          final res = await ApiService().get(
              '/transport/vehicles?page_size=100&sort_by=$_vehSortBy&sort_dir=$_vehSortDir',
              useCache: false);
          final raw = res['data'];
          if (raw is Map && raw['vehicles'] is List) {
            _vehicles = raw['vehicles'] as List;
          } else if (raw is List) {
            _vehicles = raw;
          } else {
            _vehicles = [];
          }
          try {
            final catRes = await ApiService().get(
                '/transport/categories?sort_by=$_catSortBy&sort_dir=$_catSortDir',
                useCache: false);
            final catRaw = catRes['data'];
            _categories = (catRaw is List) ? catRaw : [];
          } catch (_) {}
          try {
            final docRes = await ApiService().get(
                '/transport/documents?sort_by=$_docSortBy&sort_dir=$_docSortDir',
                useCache: false);
            final docRaw = docRes['data'];
            _documents = (docRaw is List) ? docRaw : [];
          } catch (_) {}
          try {
            final drvRes =
                await ApiService().get('/transport/drivers', useCache: false);
            final drvRaw = drvRes['data'];
            if (drvRaw is List) _drivers = drvRaw;
          } catch (_) {}
          if (_vehicles.isNotEmpty) {
            final match = _vehicles.firstWhere(
              (v) => v['id'] == _selectedVehicle?['id'],
              orElse: () => null,
            );
            _selectedVehicle = match ?? _vehicles.first;
          }
          break;
        case 2: // Categories
          final res = await ApiService().get(
              '/transport/categories?sort_by=$_catSortBy&sort_dir=$_catSortDir',
              useCache: false);
          final raw = res['data'];
          _categories = (raw is List) ? raw : [];
          try {
            final vehRes = await ApiService().get(
                '/transport/vehicles?page_size=100&sort_by=$_vehSortBy&sort_dir=$_vehSortDir',
                useCache: false);
            final vehRaw = vehRes['data'];
            if (vehRaw is Map && vehRaw['vehicles'] is List) {
              _vehicles = vehRaw['vehicles'] as List;
            } else if (vehRaw is List) {
              _vehicles = vehRaw;
            }
          } catch (_) {}
          if (_categories.isNotEmpty) {
            final match = _categories.firstWhere(
              (c) => c['id'] == _selectedCategory?['id'],
              orElse: () => null,
            );
            _selectedCategory = match ?? _categories.first;
          }
          break;
        case 3: // Documents
          final res = await ApiService().get(
              '/transport/documents?sort_by=$_docSortBy&sort_dir=$_docSortDir',
              useCache: false);
          final raw = res['data'];
          _documents = (raw is List) ? raw : [];
          if (_documents.isNotEmpty) {
            final match = _documents.firstWhere(
              (d) => d['id'] == _selectedDocument?['id'],
              orElse: () => null,
            );
            _selectedDocument = match ?? _documents.first;
          }
          break;
      }
      _loadedTabs.add(tabIndex);
      if (mounted) setState(() {});
    } catch (e) {
      debugPrint('Error loading fleet tab $tabIndex: $e');
    }
  }

  // ═══════════════════ Dynamic Categories & Filtered Lists ═══════════════════
  List<String> get _dynamicCategoryOptions {
    final list = <String>[];
    for (var c in _categories) {
      if (c is Map) {
        final status = (c['status'] ?? 'Active').toString().toLowerCase();
        if (status != 'active') {
          continue; // Only active categories visible in dropdowns
        }
        final name = c['name']?.toString().trim();
        if (name != null && name.isNotEmpty && !list.contains(name)) {
          list.add(name);
        }
      }
    }
    return list;
  }

  int _getCategoryVehicleCount(dynamic c) {
    if (c == null) return 0;
    if (c is Map) {
      if (c['total_vehicles'] is int) return c['total_vehicles'] as int;
      if (c['vehicle_count'] is int) return c['vehicle_count'] as int;
      if (c['total_vehicles'] != null) {
        final parsed = int.tryParse(c['total_vehicles'].toString());
        if (parsed != null) return parsed;
      }
    }
    final catId = c['id']?.toString();
    final catCode = c['category_code']?.toString().toLowerCase().trim();
    final catName = c['name']?.toString().toLowerCase().trim();

    return _vehicles.where((v) {
      if (v == null || v is! Map) return false;
      final vCatId = v['category_id']?.toString();
      final vCatCode = (v['category_code'] ?? v['category'])
          ?.toString()
          .toLowerCase()
          .trim();
      final vType =
          (v['vehicle_type'] ?? v['type'])?.toString().toLowerCase().trim();
      final vCatName = v['category_name']?.toString().toLowerCase().trim();

      if (catId != null && catId.isNotEmpty && vCatId == catId) return true;
      if (catCode != null && catCode.isNotEmpty && vCatCode == catCode) {
        return true;
      }
      if (vType != null &&
          vType.isNotEmpty &&
          (catName != null && vType == catName ||
              catCode != null && vType == catCode)) {
        return true;
      }
      if (vCatName != null &&
          vCatName.isNotEmpty &&
          catName != null &&
          vCatName == catName) {
        return true;
      }

      return false;
    }).length;
  }

  bool _vehicleMatchesStatus(dynamic v, String filter) {
    if (filter == 'All') return true;
    final liveStatus = (v['live_status'] ?? '').toString().toLowerCase().trim();
    final status = (v['status'] ?? '').toString().toLowerCase().trim();
    final f = filter.toLowerCase().trim();

    if (f == 'on_route' || f == 'on route') {
      return liveStatus == 'on_route' ||
          liveStatus == 'on route' ||
          liveStatus == 'in_transit';
    } else if (f == 'at_institute' || f == 'at institute') {
      return liveStatus == 'at_institute' || liveStatus == 'at institute';
    } else if (f == 'returning') {
      return liveStatus == 'returning' || liveStatus == 'on_return';
    } else if (f == 'delayed') {
      return liveStatus == 'delayed';
    } else if (f == 'offline') {
      return liveStatus == 'offline' ||
          liveStatus == 'inactive' ||
          status == 'inactive' ||
          status == 'offline';
    } else if (f == 'in maintenance') {
      return liveStatus == 'in_maintenance' ||
          liveStatus == 'maintenance' ||
          liveStatus == 'idle' ||
          status == 'in maintenance' ||
          status == 'maintenance' ||
          status == 'in_maintenance';
    }

    final normalizedF = f.replaceAll(' ', '_');
    return liveStatus == f ||
        liveStatus == normalizedF ||
        status == f ||
        status == normalizedF;
  }

  List<dynamic> get _filteredVehicles {
    return _vehicles.where((v) {
      final matchesSearch = _searchQuery.isEmpty ||
          (v['registration_no'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          (v['bus_number'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          (v['driver_name'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          (v['route_name'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          (v['chassis_no'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase()) ||
          (v['model'] ?? '')
              .toString()
              .toLowerCase()
              .contains(_searchQuery.toLowerCase());

      final matchesStatus = _vehicleMatchesStatus(v, _statusFilter);

      final matchesCategory = _categoryFilter == 'All' ||
          v['category_id']?.toString() == _categoryFilter ||
          (v['vehicle_type'] ?? '').toString().toLowerCase().trim() ==
              _categoryFilter.toLowerCase().trim() ||
          (v['category_name'] ?? '').toString().toLowerCase().trim() ==
              _categoryFilter.toLowerCase().trim() ||
          (v['category_code'] ?? '').toString().toLowerCase().trim() ==
              _categoryFilter.toLowerCase().trim() ||
          (v['category'] ?? '').toString().toLowerCase().trim() ==
              _categoryFilter.toLowerCase().trim();

      final matchesFuel = _fuelFilter == 'All' ||
          (v['fuel_type'] ?? '').toString().toLowerCase() ==
              _fuelFilter.toLowerCase();

      return matchesSearch && matchesStatus && matchesCategory && matchesFuel;
    }).toList();
  }

  List<dynamic> get _filteredCategories {
    return _categories.where((c) {
      final matchesSearch = _categorySearchQuery.isEmpty ||
          (c['name'] ?? '')
              .toLowerCase()
              .contains(_categorySearchQuery.toLowerCase()) ||
          (c['category_code'] ?? '')
              .toLowerCase()
              .contains(_categorySearchQuery.toLowerCase());

      final matchesStatus = _categoryStatusFilter == 'All' ||
          (c['status'] ?? '').toLowerCase() ==
              _categoryStatusFilter.toLowerCase();

      final matchesFuel = _categoryFuelFilter == 'All' ||
          (c['fuel_type'] ?? '').toLowerCase() ==
              _categoryFuelFilter.toLowerCase();

      final matchesTransmission = _categoryTransmissionFilter == 'All' ||
          (c['transmission'] ?? '').toLowerCase() ==
              _categoryTransmissionFilter.toLowerCase();

      return matchesSearch &&
          matchesStatus &&
          matchesFuel &&
          matchesTransmission;
    }).toList();
  }

  List<dynamic> get _filteredDocuments {
    return _documents.where((doc) {
      final matchesSearch = _docSearchQuery.isEmpty ||
          (doc['document_name'] ?? '')
              .toLowerCase()
              .contains(_docSearchQuery.toLowerCase()) ||
          (doc['document_type'] ?? '')
              .toLowerCase()
              .contains(_docSearchQuery.toLowerCase()) ||
          (doc['document_no'] ?? '')
              .toLowerCase()
              .contains(_docSearchQuery.toLowerCase()) ||
          (doc['remarks'] ?? '')
              .toLowerCase()
              .contains(_docSearchQuery.toLowerCase()) ||
          (doc['provider'] ?? '')
              .toLowerCase()
              .contains(_docSearchQuery.toLowerCase());

      final matchesStatus = _docStatusFilter == 'All' ||
          ((doc['computed_status'] ?? doc['status']) ?? '')
                  .toString()
                  .toLowerCase() ==
              _docStatusFilter.toLowerCase();

      final matchesType = _docTypeFilter == 'All' ||
          (doc['document_type'] ?? '').toLowerCase() ==
              _docTypeFilter.toLowerCase();

      final matchesVehicle = _selectedVehicleFilter == 'All' ||
          doc['vehicle_id']?.toString() == _selectedVehicleFilter ||
          doc['vehicle_no']?.toString() == _selectedVehicleFilter ||
          doc['registration_no']?.toString() == _selectedVehicleFilter ||
          doc['vehicles']?['id']?.toString() == _selectedVehicleFilter ||
          doc['vehicles']?['registration_no']?.toString() ==
              _selectedVehicleFilter ||
          doc['vehicles']?['bus_number']?.toString() ==
              _selectedVehicleFilter ||
          doc['bus_routes']?['id']?.toString() == _selectedVehicleFilter ||
          doc['bus_routes']?['registration_no']?.toString() ==
              _selectedVehicleFilter ||
          doc['bus_routes']?['bus_number']?.toString() ==
              _selectedVehicleFilter ||
          _vehicles.any((veh) =>
              veh['id']?.toString() == _selectedVehicleFilter &&
              (doc['vehicle_id']?.toString() == veh['id']?.toString() ||
                  doc['vehicle_id']?.toString() ==
                      veh['registration_no']?.toString() ||
                  doc['vehicles']?['registration_no'] ==
                      veh['registration_no'] ||
                  doc['bus_routes']?['registration_no'] ==
                      veh['registration_no'] ||
                  doc['bus_routes']?['bus_number'] == veh['bus_number']));

      return matchesSearch && matchesStatus && matchesType && matchesVehicle;
    }).toList();
  }

  // ═══════════════════ BUILD ═══════════════════
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final isDesktop = w >= 1100;

    if (_isInitialLoading) {
      return Scaffold(
        backgroundColor: _bg,
        body: const Center(
          child: CircularProgressIndicator(color: _accent),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _bg,
      body: SingleChildScrollView(
        padding: EdgeInsets.all(w < 700 ? 12 : 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildHeader(),
            SizedBox(height: w < 700 ? 14 : 20),
            _buildTabBar(),
            SizedBox(height: w < 700 ? 14 : 20),
            _buildTabContent(isDesktop),
          ],
        ),
      ),
    );
  }

  // ─────── HEADER ───────
  Widget _buildHeader() {
    String title = 'Overview';
    String desc =
        'Get a real-time overview of your entire fleet operations and performance.';
    Widget actions = Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.calendar_today_outlined, size: 14, color: _textSecondary),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              'Today, ${DateFormatter.formatDate(DateTime.now())}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: _textPrimary),
            ),
          ),
          const SizedBox(width: 4),
          Icon(Icons.keyboard_arrow_down, size: 16, color: _textSecondary),
        ],
      ),
    );

    if (_tabController.index == 1) {
      title = 'Fleet Management';
      desc = 'Manage and monitor all vehicles in your fleet.';
      final isBulkAdmin = ref.watch(isBulkAdminProvider);
      actions = Wrap(
        spacing: 10,
        runSpacing: 10,
        children: [
          if (isBulkAdmin && ref.watch(permissionProvider).canCreate('bus_tracking.screen.vehicles'))
            OutlinedButton.icon(
              onPressed: () {
                showDialog(
                  context: context,
                  builder: (_) => BulkDataTransferDialog(
                    title: 'Fleet Vehicles — Bulk Upload & Export',
                    subtitle:
                        'Download templates, import fleet vehicles, or export vehicle roster tagged to your institute.',
                    icon: Icons.directions_bus_rounded,
                    accentColor: _accent,
                    entities: const [
                      BulkTransferEntityConfig(
                        key: 'vehicles',
                        label: 'Fleet Vehicles',
                        templateEndpoint: '/transport/bulk/template',
                        uploadEndpoint: '/transport/bulk-import/upload',
                        exportEndpoint: '/transport/bulk/export',
                        templateBaseFileName: 'transport_vehicles_template',
                        exportBaseFileName: 'transport_vehicles_export',
                        extraFormFields: {'entity': 'vehicles'},
                        extraExportQuery: {'entity': 'vehicles'},
                        sampleCsvText:
                            'Vehicle No,Bus Number,Registration No,Make Model,Year,Fuel Type,Seating Capacity,Chassis No,Engine No,Status\nKA01-EDU-1001,BUS-01,KA01AB1001,Tata Starbus Ultra,2024,Diesel,48,CHS1001,ENG1001,Active',
                      ),
                    ],
                    onImportSuccess: () =>
                        _loadTabIfNeeded(1, forceReload: true),
                  ),
                );
              },
              icon: const Icon(Icons.cloud_upload_outlined, size: 16),
              label: const Text('Import / Export Vehicles'),
              style: OutlinedButton.styleFrom(
                foregroundColor: _textPrimary,
                side: BorderSide(color: _border),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          if (ref.watch(permissionProvider).canCreate('bus_tracking.screen.vehicles'))
            ElevatedButton.icon(
              onPressed: () => _showAddVehicleDialog(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Vehicle'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
        ],
      );
    } else if (_tabController.index == 2) {
      title = 'Vehicle Categories';
      desc = 'Create, update and manage vehicle categories for your fleet.';
      actions = ref.watch(permissionProvider).canCreate('bus_tracking.screen.vehicles')
          ? ElevatedButton.icon(
              onPressed: () => _showAddCategoryDialog(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Category'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            )
          : const SizedBox.shrink();
    } else if (_tabController.index == 3) {
      title = 'Vehicle Documents';
      desc = 'Manage all documents related to vehicles and track expiry dates.';
      actions = Wrap(
        spacing: 8,
        runSpacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          if (ref.watch(permissionProvider).canCreate('bus_tracking.screen.vehicles'))
            ElevatedButton.icon(
              onPressed: () => _showAddDocumentDialog(),
              icon: const Icon(Icons.add, size: 16),
              label: const Text('Add Document'),
              style: ElevatedButton.styleFrom(
                backgroundColor: _accent,
                foregroundColor: Colors.white,
                elevation: 0,
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              ),
            ),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 210),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: _cardBg,
                border: Border.all(color: _border),
                borderRadius: BorderRadius.circular(8),
              ),
              child: DropdownButtonHideUnderline(
                child: AppSearchableDropdown<String>.fromMenuItems(
                  value: _selectedVehicleFilter,
                  isExpanded: true,
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: _textPrimary),
                  items: [
                    const DropdownMenuItem(
                        value: 'All', child: Text('Select Vehicle: All')),
                    ..._vehicles.map((v) {
                      final reg =
                          v['registration_no'] ?? v['bus_number'] ?? 'Vehicle';
                      return DropdownMenuItem(
                          value: v['id'].toString(), child: Text(reg));
                    }),
                  ],
                  onChanged: (val) {
                    setState(() {
                      _selectedVehicleFilter = val!;
                      _docCurrentPage = 1;
                    });
                  },
                ),
              ),
            ),
          ),
          PopupMenuButton<String>(
            icon: Icon(Icons.more_vert, color: _textSecondary),
            tooltip: 'Document Actions',
            onSelected: (val) {
              if (val == 'refresh') {
                _loadTabIfNeeded(3, forceReload: true);
              } else if (val == 'clear_filter') {
                setState(() {
                  _selectedVehicleFilter = 'All';
                  _docCurrentPage = 1;
                });
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'refresh', child: Text('Refresh Documents')),
              PopupMenuItem(value: 'clear_filter', child: Text('Reset Vehicle Filter')),
            ],
          ),
        ],
      );
    }

    return SizedBox(
      width: double.infinity,
      child: Wrap(
        spacing: 12,
        runSpacing: 12,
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
                      color: _textPrimary),
                ),
                const SizedBox(height: 4),
                if (_tabController.index == 3) ...[
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Flexible(
                        child: Text('Fleet Management',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                                fontSize: 12, color: _textSecondary)),
                      ),
                      const SizedBox(width: 6),
                      Icon(Icons.chevron_right,
                          size: 12, color: _textSecondary),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text('Vehicle Documents',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                color: _textPrimary,
                                fontWeight: FontWeight.w500)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                ],
                Text(
                  desc,
                  style: GoogleFonts.inter(fontSize: 13, color: _textSecondary),
                ),
              ],
            ),
          ),
          actions,
        ],
      ),
    );
  }

  static const List<String> _fleetTabPermKeys = [
    'bus_tracking.screen.vehicles.tab.overview.view',
    'bus_tracking.screen.vehicles.tab.vehicles.view',
    'bus_tracking.screen.vehicles.tab.categories.view',
    'bus_tracking.screen.vehicles.tab.documents.view',
  ];

  // ─────── TAB BAR ───────
  Widget _buildTabBar() {
    final perm = ref.watch(permissionProvider);
    final visible = [
      for (int i = 0; i < _fleetTabPermKeys.length; i++)
        if (perm.isSystemRoot || perm.canViewTab(_fleetTabPermKeys[i])) i,
    ];
    final safeVisible = visible.isEmpty ? [0] : visible;
    if (!safeVisible.contains(_tabController.index)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !safeVisible.contains(_tabController.index)) {
          final first = safeVisible.first;
          _tabController.animateTo(first);
          _visitedTabs.add(first);
          _loadTabIfNeeded(first);
        }
      });
    }
    final allTabs = [
      _buildTabItem(Icons.grid_view_outlined, 'Overview'),
      _buildTabItem(Icons.directions_bus_outlined, 'Vehicles'),
      _buildTabItem(Icons.directions_bus_outlined, 'Vehicle Categories'),
      _buildTabItem(Icons.description_outlined, 'Vehicle Documents'),
    ];
    final currentPos = safeVisible.indexOf(_tabController.index);
    final activePos = currentPos >= 0 ? currentPos : 0;

    return DefaultTabController(
      key: ValueKey('fleet_tabs_${safeVisible.join("_")}_$activePos'),
      length: safeVisible.length,
      initialIndex: activePos,
      child: Container(
        height: 48,
        margin: const EdgeInsets.only(bottom: 24),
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
              _visitedTabs.add(index);
              if (!_loadedTabs.contains(index)) {
                _loadTabIfNeeded(index);
              }
              if (kIsWeb) {
                Future.microtask(() {
                  try {
                    updateTabUrl('/admin/fleet', index);
                    dispatchTabChanged();
                  } catch (_) {}
                });
              }
              setState(() {});
            },
            isScrollable: true,
            tabAlignment: TabAlignment.start,
            padding: EdgeInsets.zero,
            labelColor: const Color(0xFF4F46E5), // Indigo 600
            unselectedLabelColor: _textSecondary, // Slate 600
            indicatorColor: const Color(0xFF4F46E5),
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

  // ─────── TAB CONTENT ───────
  Widget _buildTabContent(bool isDesktop) {
    final activeIdx = _tabController.index.clamp(0, 3);
    _visitedTabs.add(activeIdx);

    return IndexedStack(
      index: activeIdx,
      children: [
        _visitedTabs.contains(0)
            ? _buildOverviewTabContent()
            : const SizedBox.shrink(),
        _visitedTabs.contains(1)
            ? _buildVehiclesTab(isDesktop)
            : const SizedBox.shrink(),
        _visitedTabs.contains(2)
            ? _buildCategoriesTab(isDesktop)
            : const SizedBox.shrink(),
        _visitedTabs.contains(3)
            ? _buildDocumentsTab()
            : const SizedBox.shrink(),
      ],
    );
  }

  // ═══════════════════ 1. OVERVIEW TAB ═══════════════════
  Widget _buildOverviewTabContent() {
    return Column(
      children: [
        _buildOverviewTopRowKPIs(),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            if (w < 1000) {
              return Column(
                children: [
                  _buildFleetUtilizationCard(),
                  const SizedBox(height: 20),
                  _buildVehicleStatusLineChartCard(),
                  const SizedBox(height: 20),
                  _buildAlertsNotificationsCard(),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildFleetUtilizationCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildVehicleStatusLineChartCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildAlertsNotificationsCard()),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            if (w < 1000) {
              return Column(
                children: [
                  _buildFuelSummaryCard(),
                  const SizedBox(height: 20),
                  _buildTopVehiclesDistanceCard(),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildFuelSummaryCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildTopVehiclesDistanceCard()),
              ],
            );
          },
        ),
        const SizedBox(height: 24),
        LayoutBuilder(
          builder: (context, constraints) {
            final w = constraints.maxWidth;
            if (w < 1000) {
              return Column(
                children: [
                  _buildMaintenanceOverviewCard(),
                  const SizedBox(height: 20),
                  _buildCostOverviewCard(),
                  const SizedBox(height: 20),
                  _buildQuickActionsGridCard(),
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: _buildMaintenanceOverviewCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildCostOverviewCard()),
                const SizedBox(width: 20),
                Expanded(child: _buildQuickActionsGridCard()),
              ],
            );
          },
        ),
      ],
    );
  }

  Widget _buildOverviewTopRowKPIs() {
    final total = _vehicles.length;
    final active = _vehicles
        .where((v) =>
            v['live_status'] == 'on_route' ||
            v['live_status'] == 'at_institute' ||
            v['live_status'] == 'returning' ||
            (v['status']?.toString().toLowerCase() == 'active'))
        .length;
    final maintenance = _vehicles
        .where((v) =>
            v['status']?.toString().toLowerCase() == 'in maintenance' ||
            v['status']?.toString().toLowerCase() == 'maintenance')
        .length;
    final inactive = _vehicles
        .where((v) =>
            v['live_status'] == 'offline' ||
            v['status']?.toString().toLowerCase() == 'inactive')
        .length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final cards = [
          _buildOverviewKpiCard('Total Vehicles', '$total', Colors.indigo,
              Icons.directions_bus, 'All Vehicles',
              onViewAll: () => _tabController.animateTo(1)),
          _buildOverviewKpiCard('Active Vehicles', '$active', Colors.green,
              Icons.check_circle_outline, _pct(active, total),
              onViewAll: () => _tabController.animateTo(1)),
          _buildOverviewKpiCard('Under Maintenance', '$maintenance',
              Colors.orange, Icons.build_outlined, _pct(maintenance, total),
              onViewAll: () => _tabController.animateTo(1)),
          _buildOverviewKpiCard('Out of Service', '$inactive', Colors.red,
              Icons.bus_alert_outlined, _pct(inactive, total),
              onViewAll: () => _tabController.animateTo(1)),
        ];
        if (constraints.maxWidth < 760) {
          final int cols = constraints.maxWidth < 340 ? 1 : 2;
          final double cw =
              ((constraints.maxWidth - (cols - 1) * 12) / cols).floorToDouble();
          return Wrap(
            spacing: 12,
            runSpacing: 12,
            children: cards.map((c) => SizedBox(width: cw, child: c)).toList(),
          );
        }
        return Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 12),
            Expanded(child: cards[1]),
            const SizedBox(width: 12),
            Expanded(child: cards[2]),
            const SizedBox(width: 12),
            Expanded(child: cards[3]),
          ],
        );
      },
    );
  }

  Widget _buildOverviewKpiCard(
      String label, String value, Color color, IconData icon, String sub,
      {VoidCallback? onViewAll}) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: color.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Icon(icon, color: color, size: 20),
              ),
              const Spacer(),
              InkWell(
                onTap: onViewAll,
                child: Text(
                  'View all',
                  style: GoogleFonts.inter(
                      fontSize: 10, color: _blue, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(value,
              style: GoogleFonts.inter(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 2),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  style: GoogleFonts.inter(fontSize: 11, color: _textSecondary),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  sub,
                  style: GoogleFonts.inter(
                      fontSize: 10, color: color, fontWeight: FontWeight.w600),
                  overflow: TextOverflow.ellipsis,
                  maxLines: 1,
                  textAlign: TextAlign.end,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFleetUtilizationCard() {
    final total = _vehicles.length;
    final inUse = _vehicles
        .where((v) => ['on_route', 'at_institute', 'returning', 'delayed']
            .contains(v['live_status']))
        .length;
    final idle = _vehicles.where((v) => v['live_status'] == 'idle').length;
    final maint = _vehicles
        .where((v) => v['status']?.toString().toLowerCase() == 'in maintenance')
        .length;
    final outOfSvc = _vehicles
        .where((v) => v['status']?.toString().toLowerCase() == 'inactive')
        .length;
    final utilRatio = total > 0 ? (inUse / total).clamp(0.0, 1.0) : 0.0;
    final utilPctStr = total > 0 ? '${(utilRatio * 100).round()}%' : '0%';

    return Container(
      constraints: const BoxConstraints(minHeight: 260),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Fleet Utilization',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, constraints) {
            final chart = Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: CircularProgressIndicator(
                    value: utilRatio,
                    strokeWidth: 14,
                    backgroundColor: _border,
                    valueColor: const AlwaysStoppedAnimation<Color>(_green),
                  ),
                ),
                Text(utilPctStr,
                    style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ],
            );
            final legend = Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _legendRow('In Use', '$inUse (${_pct(inUse, total)})', _green),
                const SizedBox(height: 8),
                _legendRow('Idle', '$idle (${_pct(idle, total)})', _orange),
                const SizedBox(height: 8),
                _legendRow(
                    'Maintenance', '$maint (${_pct(maint, total)})', _accent),
                const SizedBox(height: 8),
                _legendRow('Out of Service',
                    '$outOfSvc (${_pct(outOfSvc, total)})', _red),
              ],
            );
            if (constraints.maxWidth < 280) {
              return Column(
                children: [
                  chart,
                  const SizedBox(height: 16),
                  legend,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: Center(child: chart)),
                const SizedBox(width: 12),
                Flexible(child: legend),
              ],
            );
          }),
        ],
      ),
    );
  }

  Widget _legendRow(String label, String value, Color color) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 8),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style:
                      GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
              Text(value,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildVehicleStatusLineChartCard() {
    final activity = (_overviewStats['daily_activity'] as List?) ?? [];
    final ratios = activity
        .map((d) => double.tryParse('${d['ratio'] ?? d['count'] ?? 0}') ?? 0.0)
        .toList();
    return Container(
      height: 290,
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Trip Activity Trend',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                    border: Border.all(color: _border),
                    borderRadius: BorderRadius.circular(6)),
                child: Text('Last 7 Days',
                    style:
                        GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
              ),
            ],
          ),
          const SizedBox(height: 20),
          Expanded(
            child: ratios.isEmpty
                ? Center(
                    child: Text('No trip activity recorded in the last 7 days.',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                  )
                : CustomPaint(
                    painter:
                        _LineChartPainter(values: ratios, gridColor: _border),
                    child: Container(),
                  ),
          ),
        ],
      ),
    );
  }

  Widget _buildAlertsNotificationsCard() {
    final expiringDocs = _documents.where((d) {
      final s = (d['status'] ?? '').toString().toLowerCase();
      return s == 'expired' || s == 'expiring soon';
    }).length;
    final maintSummary = (_overviewStats['maintenance_summary'] as Map?) ?? {};
    final dueMaint = int.tryParse('${maintSummary['pending'] ?? 0}') ?? 0;

    final List<Widget> items = [];
    for (final a in _fleetAlerts.take(3)) {
      final sev = (a['severity'] ?? 'info').toString().toLowerCase();
      items.add(_alertItem(
        a['title']?.toString() ?? 'Alert',
        a['message']?.toString() ?? '',
        _fmtShortAgo(a['created_at']?.toString()),
        sev == 'critical' ? _red : (sev == 'warning' ? _orange : _blue),
        Icons.warning_amber,
      ));
    }
    if (expiringDocs > 0) {
      items.add(_alertItem(
          '$expiringDocs document(s) expired / expiring',
          'Check Vehicle Documents tab',
          'Compliance',
          _red,
          Icons.description));
    }
    if (dueMaint > 0) {
      items.add(_alertItem('$dueMaint maintenance record(s) pending',
          'Schedule service inspection', 'Service', _blue, Icons.build));
    }

    return Container(
      constraints: const BoxConstraints(minHeight: 260),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Alerts & Notifications',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          if (items.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text('All vehicles and compliance docs are up to date.',
                    textAlign: TextAlign.center,
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
              ),
            )
          else
            ...items.take(4),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: () => context.go('/admin/alerts-notifications'),
              child: Text('View all alerts',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _blue, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  String _fmtShortAgo(String? iso) {
    if (iso == null) return '';
    final dt = DateFormatter.parseUtc(iso);
    if (dt == null) return '';
    final diff = DateTime.now().toUtc().difference(dt);
    if (diff.inMinutes < 60) return '${max(1, diff.inMinutes)}m ago';
    if (diff.inHours < 24) return '${diff.inHours}h ago';
    return '${diff.inDays}d ago';
  }

  Widget _alertItem(
      String title, String sub, String time, Color color, IconData icon) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8.0),
      child: Row(
        children: [
          Icon(icon, color: color, size: 16),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title,
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary),
                    overflow: TextOverflow.ellipsis),
                Text(sub,
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary),
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
          Text(time,
              style: GoogleFonts.inter(fontSize: 9, color: _textSecondary)),
        ],
      ),
    );
  }

  Widget _buildFuelSummaryCard() {
    final fuelMap = (_overviewStats['fuel_summary'] as Map?) ?? {};
    final totalL = double.tryParse('${fuelMap['total_liters'] ?? 0}') ?? 0.0;
    final dieselL = double.tryParse('${fuelMap['diesel_liters'] ?? 0}') ?? 0.0;
    final petrolL = double.tryParse('${fuelMap['petrol_liters'] ?? 0}') ?? 0.0;
    final cngL = double.tryParse('${fuelMap['cng_liters'] ?? 0}') ?? 0.0;
    final dieselRatio = totalL > 0 ? (dieselL / totalL).clamp(0.0, 1.0) : 0.0;

    return Container(
      constraints: const BoxConstraints(minHeight: 260),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Fuel Summary',
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              Text('This Month',
                  style:
                      GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
            ],
          ),
          const SizedBox(height: 20),
          LayoutBuilder(builder: (context, constraints) {
            final chart = Stack(
              alignment: Alignment.center,
              children: [
                SizedBox(
                  width: 112,
                  height: 112,
                  child: CircularProgressIndicator(
                    value: dieselRatio,
                    strokeWidth: 14,
                    backgroundColor: _border,
                    valueColor: const AlwaysStoppedAnimation<Color>(_green),
                  ),
                ),
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Text('${totalL.toStringAsFixed(1)} L',
                        style: GoogleFonts.inter(
                            fontSize: 15,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    Text('Total Fuel',
                        style: GoogleFonts.inter(
                            fontSize: 9, color: _textSecondary)),
                  ],
                ),
              ],
            );
            final legend = Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _legendRow('Diesel', '${dieselL.toStringAsFixed(1)} L', _green),
                const SizedBox(height: 8),
                _legendRow(
                    'Petrol', '${petrolL.toStringAsFixed(1)} L', _orange),
                const SizedBox(height: 8),
                _legendRow('CNG', '${cngL.toStringAsFixed(1)} L', _blue),
              ],
            );
            if (constraints.maxWidth < 280) {
              return Column(
                children: [
                  chart,
                  const SizedBox(height: 16),
                  legend,
                ],
              );
            }
            return Row(
              children: [
                Expanded(child: Center(child: chart)),
                const SizedBox(width: 12),
                Flexible(child: legend),
              ],
            );
          }),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: _showFuelLogsDialog,
              child: Text('Manage Fuel Logs',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _blue, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopVehiclesDistanceCard() {
    final sorted = List<dynamic>.from(_vehicles)
      ..sort((a, b) => ((int.tryParse('${b['odometer_km'] ?? 0}') ?? 0)
          .compareTo(int.tryParse('${a['odometer_km'] ?? 0}') ?? 0)));
    final top = sorted.take(5).toList();
    final maxOdo = top.isNotEmpty
        ? max(1, int.tryParse('${top.first['odometer_km'] ?? 0}') ?? 1)
        : 1;

    return Container(
      constraints: const BoxConstraints(minHeight: 260),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Top Vehicles by Odometer',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              const SizedBox(width: 8),
              Text('Current Fleet',
                  style:
                      GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
            ],
          ),
          const SizedBox(height: 12),
          if (top.isEmpty)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 48),
              child: Center(
                child: Text('No vehicle odometer data yet.',
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
              ),
            )
          else
            ...List.generate(top.length, (i) {
              final v = top[i];
              final odo = int.tryParse('${v['odometer_km'] ?? 0}') ?? 0;
              return _topVehicleRow(
                '${i + 1}.',
                v['vehicle_no']?.toString() ??
                    v['registration_no']?.toString() ??
                    'Bus',
                '${NumberFormat('#,###').format(odo)} km',
                (odo / maxOdo).clamp(0.0, 1.0),
              );
            }),
          const SizedBox(height: 8),
          Center(
            child: TextButton(
              onPressed: () => _tabController.animateTo(1),
              child: Text('View all vehicles',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _blue, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _topVehicleRow(String index, String reg, String val, double pct) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6.0),
      child: Row(
        children: [
          Text(index,
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
          const SizedBox(width: 4),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(reg,
                        style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                    Text(val,
                        style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.bold,
                            color: _textPrimary)),
                  ],
                ),
                const SizedBox(height: 4),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: pct,
                    minHeight: 6,
                    backgroundColor: _border,
                    valueColor: const AlwaysStoppedAnimation<Color>(_green),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMaintenanceOverviewCard() {
    final ms = (_overviewStats['maintenance_summary'] as Map?) ?? {};
    final total = int.tryParse('${ms['total'] ?? 0}') ?? 0;
    final completed = int.tryParse('${ms['completed'] ?? 0}') ?? 0;
    final inProg = int.tryParse('${ms['in_progress'] ?? 0}') ?? 0;
    final pending = int.tryParse('${ms['pending'] ?? 0}') ?? 0;

    return Container(
      constraints: const BoxConstraints(minHeight: 180),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Maintenance Overview',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              const SizedBox(width: 8),
              Text('All Records',
                  style:
                      GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
            ],
          ),
          const SizedBox(height: 20),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              Expanded(child: _maintenanceStatItem('Total', '$total', _blue)),
              Expanded(
                  child:
                      _maintenanceStatItem('Completed', '$completed', _green)),
              Expanded(
                  child:
                      _maintenanceStatItem('In Progress', '$inProg', _orange)),
              Expanded(
                  child: _maintenanceStatItem('Pending', '$pending', _red)),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: () {
                _tabController.animateTo(1);
                if (_selectedVehicle != null) {
                  setState(() => _selectedDetailTab = 3);
                }
              },
              child: Text('View maintenance',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _blue, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _maintenanceStatItem(String label, String value, Color color) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(value,
              style: GoogleFonts.inter(
                  fontSize: 16, fontWeight: FontWeight.bold, color: color)),
        ),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(label,
              style: GoogleFonts.inter(fontSize: 9, color: _textSecondary)),
        ),
      ],
    );
  }

  Widget _buildCostOverviewCard() {
    final cs = (_overviewStats['cost_summary'] as Map?) ?? {};
    final fuelCost = double.tryParse('${cs['fuel_cost'] ?? 0}') ?? 0.0;
    final maintCost = double.tryParse('${cs['maintenance_cost'] ?? 0}') ?? 0.0;
    final totalCost = fuelCost + maintCost;

    return Container(
      constraints: const BoxConstraints(minHeight: 180),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text('Cost Overview',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              Text('This Month',
                  style:
                      GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
            ],
          ),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: _costOverviewItem(
                    'Total Cost',
                    '₹ ${NumberFormat('#,##0').format(totalCost)}',
                    _accent,
                    '100%'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _costOverviewItem(
                    'Fuel Cost',
                    '₹ ${NumberFormat('#,##0').format(fuelCost)}',
                    _green,
                    totalCost > 0
                        ? '${(fuelCost / totalCost * 100).round()}%'
                        : '0%'),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _costOverviewItem(
                    'Service Cost',
                    '₹ ${NumberFormat('#,##0').format(maintCost)}',
                    _blue,
                    totalCost > 0
                        ? '${(maintCost / totalCost * 100).round()}%'
                        : '0%'),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Center(
            child: TextButton(
              onPressed: _showFuelLogsDialog,
              child: Text('View fuel & cost logs',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _blue, fontWeight: FontWeight.bold)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _costOverviewItem(String label, String val, Color color, String pct) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(fontSize: 9.5, color: _textSecondary)),
        const SizedBox(height: 2),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(val,
              style: GoogleFonts.inter(
                  fontSize: 12.5,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
        ),
        const SizedBox(height: 2),
        Text(pct,
            style: GoogleFonts.inter(
                fontSize: 9.5, color: color, fontWeight: FontWeight.bold)),
      ],
    );
  }

  Widget _buildQuickActionsGridCard() {
    return Container(
      constraints: const BoxConstraints(minHeight: 180),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
          color: _cardBg,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('Quick Actions',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final cols = constraints.maxWidth < 380 ? 2 : 3;
              return GridView.count(
                shrinkWrap: true,
                crossAxisCount: cols,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
                childAspectRatio: cols == 2 ? 2.6 : 2.2,
                physics: const NeverScrollableScrollPhysics(),
                children: [
                  _quickActionMiniItem('Add Vehicle', Icons.add_circle_outline,
                      _accent, () => _showAddVehicleDialog()),
                  _quickActionMiniItem('Add Category', Icons.category_outlined,
                      _blue, () => _showAddCategoryDialog()),
                  _quickActionMiniItem('Add Document', Icons.note_add_outlined,
                      Colors.teal, () => _showAddDocumentDialog()),
                  _quickActionMiniItem(
                      'Add Service',
                      Icons.build_outlined,
                      _orange,
                      () => _showAddServiceRecordDialog(_selectedVehicle)),
                  _quickActionMiniItem(
                      'Log Fuel',
                      Icons.local_gas_station_outlined,
                      Colors.indigo,
                      _showFuelLogsDialog),
                  _quickActionMiniItem(
                      'View Reports',
                      Icons.analytics_outlined,
                      _accent,
                      () => context.go('/admin/route-management?tab=3')),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _quickActionMiniItem(
      String label, IconData icon, Color color, VoidCallback onTap) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 13, color: color),
      label: Text(
        label,
        style: GoogleFonts.inter(
            fontSize: 10, color: _textPrimary, fontWeight: FontWeight.w600),
        overflow: TextOverflow.ellipsis,
        maxLines: 1,
      ),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
        side: BorderSide(color: _border),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
      ),
    );
  }

  // ═══════════════════ 2. VEHICLES TAB ═══════════════════
  Widget _buildVehiclesTab(bool isDesktop) {
    if (!isDesktop) {
      return Column(
        children: [
          _buildVehiclesTopKPIRow(),
          const SizedBox(height: 20),
          _buildVehiclesFilterBar(),
          const SizedBox(height: 20),
          _buildVehiclesTable(),
          if (_selectedVehicle != null) ...[
            const SizedBox(height: 20),
            _buildDetailsPane(),
          ],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            children: [
              _buildVehiclesTopKPIRow(),
              const SizedBox(height: 20),
              _buildVehiclesFilterBar(),
              const SizedBox(height: 20),
              _buildVehiclesTable(),
            ],
          ),
        ),
        if (_selectedVehicle != null) ...[
          const SizedBox(width: 20),
          Expanded(
            flex: 2,
            child: _buildDetailsPane(),
          ),
        ],
      ],
    );
  }

  Widget _buildVehiclesTopKPIRow() {
    final totalVehicles = _vehicles.length;
    final active = _vehicles
        .where((v) =>
            _vehicleMatchesStatus(v, 'On Route') ||
            _vehicleMatchesStatus(v, 'Arrived'))
        .length;
    final maintenance = _vehicles
        .where((v) => _vehicleMatchesStatus(v, 'In Maintenance'))
        .length;
    final inactive =
        _vehicles.where((v) => _vehicleMatchesStatus(v, 'Offline')).length;
    final totalSeats = _vehicles.fold<int>(
        0, (sum, v) => sum + (v['total_capacity'] as int? ?? 52));

    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        const double spacing = 12.0;
        final int cols;
        if (width >= 1100) {
          cols = 6;
        } else if (width >= 750) {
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
          children: [
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Total Vehicles',
                    '$totalVehicles',
                    Icons.directions_bus_rounded,
                    const Color(0xFF4F46E5),
                    '100% Fleet')),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Active Vehicles',
                    '$active',
                    Icons.directions_bus_filled_rounded,
                    const Color(0xFF10B981),
                    _pct(active, totalVehicles))),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'In Maintenance',
                    maintenance.toString().padLeft(2, '0'),
                    Icons.build_circle_rounded,
                    const Color(0xFFF59E0B),
                    _pct(maintenance, totalVehicles))),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Inactive Vehicles',
                    inactive.toString().padLeft(2, '0'),
                    Icons.bus_alert_rounded,
                    const Color(0xFF64748B),
                    _pct(inactive, totalVehicles))),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Avg Utilization',
                    '78.45%',
                    Icons.speed_rounded,
                    const Color(0xFF10B981),
                    'This Month')),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Total Capacity',
                    NumberFormat('#,###').format(totalSeats),
                    Icons.airline_seat_recline_normal_rounded,
                    const Color(0xFF8B5CF6),
                    'Seats Total')),
          ],
        );
      },
    );
  }

  Widget _buildKpiCardMini(String title, String value, IconData icon,
      Color color, String badgeText) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border, width: 1.2),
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
                    badgeText,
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

  Widget _buildVehiclesFilterBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border, width: 1.2),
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
          final isWide = constraints.maxWidth >= 960;
          final searchWidget = SizedBox(
            height: 38,
            child: TextField(
              controller: _searchController,
              style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
              decoration: InputDecoration(
                hintText: 'Search bus number, registration no., driver...',
                hintStyle:
                    GoogleFonts.inter(fontSize: 12, color: _textSecondary),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 18, color: _textSecondary),
                filled: true,
                fillColor: _inputBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide:
                      const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          );

          final refreshButton = IconButton(
            onPressed: () => _loadAll(showLoading: true),
            icon: Icon(Icons.refresh_rounded, size: 18, color: _textSecondary),
            tooltip: 'Refresh Vehicles Data',
          );

          final dropdowns = [
            _buildDropdown('All Status', _statusFilter, [
              'All',
              'On Route',
              'Arrived',
              'Returning',
              'Delayed',
              'Offline',
              'In Maintenance'
            ], (val) {
              setState(() => _statusFilter = val ?? 'All');
            }, width: 140),
            _buildDropdown(
                'All Categories',
                (['All', ..._dynamicCategoryOptions].contains(_categoryFilter)
                    ? _categoryFilter
                    : 'All'),
                ['All', ..._dynamicCategoryOptions], (val) {
              setState(() => _categoryFilter = val ?? 'All');
            }, width: 150),
            _buildDropdown('All Fuel Types', _fuelFilter,
                ['All', 'Diesel', 'Petrol', 'CNG', 'Electric'], (val) {
              setState(() => _fuelFilter = val ?? 'All');
            }, width: 140),
            SizedBox(
              height: 38,
              child: ElevatedButton.icon(
                onPressed: () {
                  setState(() {
                    _searchController.clear();
                    _statusFilter = 'All';
                    _categoryFilter = 'All';
                    _fuelFilter = 'All';
                    _currentPage = 1;
                  });
                },
                icon: const Icon(Icons.filter_list_rounded, size: 15),
                label: const Text('Reset'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _isDark
                      ? const Color(0xFF312E81)
                      : const Color(0xFFEEF2FF),
                  foregroundColor: _isDark
                      ? const Color(0xFF818CF8)
                      : const Color(0xFF4F46E5),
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
            ),
            refreshButton,
          ];

          if (isWide) {
            return Row(
              children: [
                Expanded(child: searchWidget),
                const SizedBox(width: 10),
                ...dropdowns
                    .expand((w) => [w, const SizedBox(width: 10)])
                    .toList()
                  ..removeLast(),
              ],
            );
          } else {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchWidget,
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: dropdowns,
                ),
              ],
            );
          }
        },
      ),
    );
  }

  Future<void> _onSortVehicles(int colIdx, String field, bool asc) async {
    setState(() {
      _vehSortColIdx = colIdx;
      _vehSortBy = field;
      _vehSortDir = asc ? 'ASC' : 'DESC';
      _currentPage = 1;
    });
    await _loadTabIfNeeded(1, forceReload: true);
  }

  Future<void> _onSortCategories(int colIdx, String field, bool asc) async {
    setState(() {
      _catSortColIdx = colIdx;
      _catSortBy = field;
      _catSortDir = asc ? 'ASC' : 'DESC';
      _categoryCurrentPage = 1;
    });
    await _loadTabIfNeeded(2, forceReload: true);
  }

  Future<void> _onSortDocuments(int colIdx, String field, bool asc) async {
    setState(() {
      _docSortColIdx = colIdx;
      _docSortBy = field;
      _docSortDir = asc ? 'ASC' : 'DESC';
      _docCurrentPage = 1;
    });
    await _loadTabIfNeeded(3, forceReload: true);
  }

  Widget _buildVehiclesTable() {
    final list = _filteredVehicles;
    final total = list.length;
    final maxPage = max(1, (total / _pageSize).ceil());
    final safePage = _currentPage.clamp(1, maxPage);
    final start = (safePage - 1) * _pageSize;
    final paginated = list.skip(start).take(_pageSize).toList();

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(minWidth: max(constraints.maxWidth, 1100.0)),
                child: ResizableDataTable(
                  horizontalMargin: 16,
                  columnSpacing: 24,
                  headingRowHeight: 46,
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 64,
                  headingRowColor: WidgetStateProperty.all(_isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC)),
                  headingTextStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary),
                  showCheckboxColumn: false,
                  sortColumnIndex: _vehSortColIdx,
                  sortAscending: _vehSortDir == 'ASC',
                columns: [
                  DataColumn(
                      label: const Text('Bus Number'),
                      onSort: (i, a) => _onSortVehicles(i, 'bus_number', a)),
                  DataColumn(
                      label: const Text('Registration No.'),
                      onSort: (i, a) =>
                          _onSortVehicles(i, 'registration_no', a)),
                  DataColumn(
                      label: const Text('Category'),
                      onSort: (i, a) => _onSortVehicles(i, 'vehicle_type', a)),
                  DataColumn(
                      label: const Text('Status'),
                      onSort: (i, a) => _onSortVehicles(i, 'status', a)),
                  DataColumn(
                      label: const Text('Fuel'),
                      onSort: (i, a) => _onSortVehicles(i, 'fuel_type', a)),
                  DataColumn(
                      label: const Text('Capacity'),
                      onSort: (i, a) => _onSortVehicles(i, 'capacity', a)),
                  DataColumn(
                      label: const Text('Live Status'),
                      onSort: (i, a) => _onSortVehicles(i, 'live_status', a)),
                  DataColumn(
                      label: const Text('Last Updated'),
                      onSort: (i, a) => _onSortVehicles(i, 'updated_at', a)),
                  const DataColumn(label: Text('Actions')),
                ],
                rows: paginated.map((v) {
                  final isSel = _selectedVehicle?['id'] == v['id'];
                  return DataRow(
                    selected: isSel,
                    onSelectChanged: (_) {
                      setState(() {
                        _selectedVehicle = v;
                      });
                      _fetchVehicleDetailData(v);
                    },
                    cells: [
                      DataCell(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                                color: _bg,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Icon(
                                Icons.directions_bus_filled_outlined,
                                size: 14,
                                color: _accent),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                              v['bus_number'] ?? '—',
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                        ],
                      )),
                      DataCell(Text(v['registration_no'] ?? '—')),
                      DataCell(Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Builder(builder: (_) {
                            final catLabel = (v['category_name'] ??
                                    v['vehicle_type'] ??
                                    '')
                                .toString()
                                .trim();
                            return Text(
                              catLabel.isNotEmpty ? catLabel : 'Unassigned',
                              style: GoogleFonts.inter(
                                fontWeight: FontWeight.w500,
                                color: catLabel.isNotEmpty
                                    ? _textPrimary
                                    : _textSecondary,
                              ),
                            );
                          }),
                          Text(
                              v['total_capacity'] != null
                                  ? '${v['total_capacity']} Seats'
                                  : '— Seats',
                              style: GoogleFonts.inter(
                                  fontSize: 10, color: _textSecondary)),
                        ],
                      )),
                      DataCell(
                          _buildStatusBadge(v['live_status'] ?? 'offline')),
                      DataCell(_buildFuelIndicator(v['fuel_level_pct'])),
                      DataCell(Text('${v['total_capacity'] ?? '—'}')),
                      DataCell(_buildSpeedBadge(v['speed_kmh'])),
                      DataCell(Text(_formatRelativeTime(v['updated_at']))),
                      DataCell(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                              tooltip: 'Locate / Inspect Vehicle',
                              icon:
                                  const Icon(Icons.pin_drop_outlined, size: 16),
                              onPressed: () {
                                setState(() => _selectedVehicle = v);
                                _fetchVehicleDetailData(v);
                              }),
                          IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              onPressed: () => _showEditVehicleDialog(v)),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 16),
                            tooltip: 'More actions',
                            onSelected: (val) {
                              if (val == 'edit') {
                                _showEditVehicleDialog(v);
                              } else if (val == 'delete') {
                                _deleteVehicleDialog(v);
                              }
                            },
                            itemBuilder: (ctx) => [
                              PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit_outlined,
                                        size: 16, color: _textPrimary),
                                    const SizedBox(width: 8),
                                    const Text('Edit Vehicle'),
                                  ],
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(Icons.delete_outline,
                                        size: 16, color: _red),
                                    SizedBox(width: 8),
                                    Text('Delete Vehicle',
                                        style: TextStyle(color: _red)),
                                  ],
                                ),
                              ),
                            ],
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
          const Divider(height: 1),
          _buildPaginationBar(total),
        ],
      ),
    );
  }

  Widget _buildFuelIndicator(int? fuelPct) {
    if (fuelPct == null) {
      return Text('—', style: TextStyle(color: _textSecondary));
    }
    Color c = _green;
    if (fuelPct < 20) {
      c = _red;
    } else if (fuelPct < 50) {
      c = _orange;
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.battery_3_bar, color: c, size: 14),
          const SizedBox(width: 4),
          Text('$fuelPct%',
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _textPrimary)),
        ],
      ),
    );
  }

  Widget _buildSpeedBadge(int? speed) {
    Widget badge;
    if (speed == null || speed == 0) {
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: _blue.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12)),
        child: Text('0 km/h',
            style: GoogleFonts.inter(
                fontSize: 11, color: _blue, fontWeight: FontWeight.w600)),
      );
    } else {
      Color c = _green;
      if (speed > 50) c = _red;
      badge = Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: c.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12)),
        child: Text('$speed km/h',
            style: GoogleFonts.inter(
                fontSize: 11, color: c, fontWeight: FontWeight.w600)),
      );
    }
    return FittedBox(fit: BoxFit.scaleDown, child: badge);
  }

  Widget _buildStatusBadge(String status) {
    Color c = _gray;
    String label = 'Offline';
    if (status == 'on_route') {
      c = _green;
      label = 'On Route';
    } else if (status == 'at_institute') {
      c = _blue;
      label = 'Arrived';
    } else if (status == 'returning') {
      c = _orange;
      label = 'Returning';
    } else if (status == 'delayed') {
      c = _red;
      label = 'Delayed';
    } else if (status == 'idle') {
      c = _orange;
      label = 'In Maintenance';
    } else if (status == 'inactive') {
      c = _red;
      label = 'Inactive';
    }
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
        decoration: BoxDecoration(
            color: c.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12)),
        child: Text(label,
            style: GoogleFonts.inter(
                fontSize: 10, color: c, fontWeight: FontWeight.w600)),
      ),
    );
  }

  Widget _buildLiveStatusBadge(String? liveStatus) {
    Color c = _gray;
    String txt = 'Offline';
    if (liveStatus == 'on_route') {
      c = _green;
      txt = 'On Route';
    } else if (liveStatus == 'at_institute') {
      c = _blue;
      txt = 'Arrived';
    } else if (liveStatus == 'returning') {
      c = _orange;
      txt = 'Returning';
    } else if (liveStatus == 'delayed') {
      c = _red;
      txt = 'Delayed';
    } else if (liveStatus == 'idle') {
      c = _orange;
      txt = 'In Maintenance';
    }
    return Row(
      children: [
        Container(
            width: 6,
            height: 6,
            decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
        const SizedBox(width: 6),
        Text(txt,
            style: GoogleFonts.inter(
                fontSize: 11, color: c, fontWeight: FontWeight.w600)),
      ],
    );
  }

  Widget _buildPaginationBar(int total) {
    return AppPaginationBar(
      currentPage: _currentPage,
      totalItems: total,
      pageSize: _pageSize,
      pageSizes: const [5, 10, 20, 50],
      itemLabel: 'vehicles',
      showContainer: false,
      surfaceColor: _cardBg,
      padding: const EdgeInsets.all(12),
      onPageChanged: (page) => setState(() => _currentPage = page),
      onPageSizeChanged: (val) => setState(() {
        _pageSize = val;
        _currentPage = 1;
      }),
    );
  }

  // ─────── VEHICLE DETAILS PANEL (RIGHT SIDE) ───────
  Widget _buildDetailsPane() {
    final v = _selectedVehicle!;
    final loc = v['latest_location'] ?? v['current_location'] ?? {};

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Pane Header
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 48,
                    height: 48,
                    color: _bg,
                    child: const Icon(Icons.directions_bus,
                        color: _accent, size: 28),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(v['registration_no'] ?? '—',
                              style: GoogleFonts.inter(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: _textPrimary)),
                          const SizedBox(width: 8),
                          _buildLiveStatusBadge(v['live_status']),
                        ],
                      ),
                      Text(
                          '${v['vehicle_type'] ?? 'AC Bus'} • ${v['total_capacity'] ?? 52} Seats',
                          style: GoogleFonts.inter(
                              fontSize: 12, color: _textSecondary)),
                    ],
                  ),
                ),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _selectedVehicle = null)),
              ],
            ),
          ),
          const Divider(height: 1),
          // Details Tabs
          _buildDetailsTabs(),
          const Divider(height: 1),
          // Tab View Content
          _buildDetailsTabContent(v, loc),
          const Divider(height: 1),
          // Actions footer
          _buildDetailsActionsFooter(v),
        ],
      ),
    );
  }

  Widget _buildDetailsTabs() {
    final tabs = ['Overview', 'Details', 'Documents', 'Maintenance'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(
        children: List.generate(tabs.length, (idx) {
          final isSel = _selectedDetailTab == idx;
          return InkWell(
            onTap: () {
              setState(() => _selectedDetailTab = idx);
              if (idx == 3 && _selectedVehicle != null) {
                _fetchVehicleDetailData(_selectedVehicle);
              }
            },
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: Border(
                    bottom: BorderSide(
                        color: isSel ? _accent : Colors.transparent, width: 2)),
              ),
              child: Text(tabs[idx],
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: isSel ? FontWeight.w600 : FontWeight.normal,
                      color: isSel ? _accent : _textSecondary)),
            ),
          );
        }),
      ),
    );
  }

  Widget _buildDetailsTabContent(dynamic v, Map loc) {
    if (_selectedDetailTab == 0) {
      // OVERVIEW
      Map<String, dynamic>? findDoc(List<String> kws) {
        for (var kw in kws) {
          for (var doc in _documents) {
            final vId = doc['vehicle_id']?.toString();
            final matchesVeh = vId == v['id']?.toString() ||
                vId == v['registration_no']?.toString() ||
                (doc['bus_routes'] != null &&
                    (doc['bus_routes']['id']?.toString() ==
                            v['id']?.toString() ||
                        doc['bus_routes']['registration_no'] ==
                            v['registration_no'] ||
                        doc['bus_routes']['bus_number'] == v['bus_number']));
            if (!matchesVeh) continue;

            final name = (doc['document_name'] ?? doc['document_type'] ?? '')
                .toString()
                .toLowerCase();
            final type = (doc['document_type'] ?? '').toString().toLowerCase();
            if (name.contains(kw.toLowerCase()) ||
                type.contains(kw.toLowerCase())) {
              return Map<String, dynamic>.from(doc);
            }
          }
        }
        return null;
      }

      Map<String, String> evalDocInfo(Map<String, dynamic>? doc) {
        if (doc == null) {
          return {
            'expiry': 'Not Present',
            'status': 'Not Present',
            'doc_no': 'Not Present'
          };
        }
        final rawExp = doc['expiry_date']?.toString();
        final formattedExp = _formatDate(rawExp);
        String status = (doc['status'] ?? 'Valid').toString();

        if (rawExp != null && rawExp.trim().isNotEmpty) {
          try {
            final dt = DateTime.parse(rawExp.trim());
            if (dt.isBefore(DateTime.now())) {
              status = 'Expired';
            }
          } catch (_) {}
        }

        final docNo = (doc['document_no'] ??
                doc['policy_no'] ??
                doc['puc_no'] ??
                'Not Present')
            .toString();
        return {'expiry': formattedExp, 'status': status, 'doc_no': docNo};
      }

      final insDoc = findDoc(['insurance']);
      final fitDoc = findDoc(['fitness']);
      final polDoc = findDoc(['pollution', 'puc']);
      final permitDoc = findDoc(['permit']);
      final rcDoc = findDoc(['registration', 'rc']);

      final insInfo = evalDocInfo(insDoc);
      final fitInfo = evalDocInfo(fitDoc);
      final polInfo = evalDocInfo(polDoc);
      final permitInfo = evalDocInfo(permitDoc);

      final chassisNo =
          rcDoc != null && (rcDoc['document_no'] ?? '').toString().isNotEmpty
              ? rcDoc['document_no'].toString()
              : (v['chassis_no'] ?? '—');

      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _buildDetailRow('Registration No.', v['registration_no'] ?? '—'),
            _buildDetailRow('Chassis No.', chassisNo),
            _buildDetailRow('Engine No.', v['engine_no'] ?? '—'),
            _buildDetailRow(
                'Vehicle Category',
                ((v['category_name'] ?? v['vehicle_type'] ?? '')
                        .toString()
                        .trim()
                        .isNotEmpty)
                    ? (v['category_name'] ?? v['vehicle_type']).toString()
                    : '—'),
            _buildDetailRow('Fuel Type', v['fuel_type'] ?? '—'),
            _buildDetailRow('Model / Make', v['model'] ?? '—'),
            _buildDetailRow(
                'Manufacturing Year', v['year_of_mfg'] != null ? '${v['year_of_mfg']}' : '—'),
            _buildDetailRow('Color', v['color'] ?? '—'),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Insurance Valid Till',
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
                Row(
                  children: [
                    Text(insInfo['expiry']!,
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary)),
                    const SizedBox(width: 6),
                    _buildValidTag(insInfo['status']!),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Fitness Valid Till',
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
                Row(
                  children: [
                    Text(fitInfo['expiry']!,
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary)),
                    const SizedBox(width: 6),
                    _buildValidTag(fitInfo['status']!),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Pollution Valid Till',
                    style:
                        GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
                Row(
                  children: [
                    Text(polInfo['expiry']!,
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary)),
                    const SizedBox(width: 6),
                    _buildValidTag(polInfo['status']!),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            _buildDetailRow('PUC No.', polInfo['doc_no']!),
            _buildDetailRow('Permit No.', permitInfo['doc_no']!),
            _buildDetailRow('Capacity', v['total_capacity'] != null ? '${v['total_capacity']} Seats' : '—'),
            const SizedBox(height: 16),
            GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: 2,
              crossAxisSpacing: 10,
              mainAxisSpacing: 10,
              childAspectRatio: 2.2,
              children: [
                _buildTrackingMiniCard(
                    'Live Speed',
                    '${v['speed_kmh'] ?? v['speed'] ?? 0} km/h',
                    Icons.speed,
                    _green),
                _buildTrackingMiniCard(
                    'Current Location',
                    v['next_stop'] ?? v['current_location_name'] ?? 'Not Reported',
                    Icons.pin_drop,
                    _green),
                _buildTrackingMiniCard(
                    'Next Stop',
                    v['next_stop'] ?? 'Not Assigned',
                    Icons.directions_bus,
                    _blue,
                    sub: 'ETA: ${v['next_stop_eta'] ?? '—'}'),
                _buildTrackingMiniCard(
                    'Students Onboard',
                    '${v['students_on_board'] ?? 0} / ${v['total_capacity'] ?? 0}',
                    Icons.people,
                    Colors.purple),
              ],
            ),
          ],
        ),
      );
    } else if (_selectedDetailTab == 1) {
      // DETAILS (TECHNICAL SPECS)
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Technical & Vehicle Specs',
                style: GoogleFonts.inter(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: _textPrimary)),
            const SizedBox(height: 12),
            _buildDetailRow('Bus Number', v['bus_number'] ?? v['vehicle_no'] ?? '—'),
            _buildDetailRow(
                'Seating Capacity', v['total_capacity'] != null ? '${v['total_capacity']} Seats' : '—'),
            _buildDetailRow(
                'Luggage Capacity', v['luggage_capacity'] ?? '—'),
            _buildDetailRow(
                'Fuel Tank Capacity', v['fuel_tank_capacity'] ?? '—'),
            _buildDetailRow('Transmission', v['transmission'] ?? '—'),
            _buildDetailRow(
                'Odometer Reading', v['odometer_km'] != null ? '${v['odometer_km']} km' : '—'),
            _buildDetailRow('Speed Governor',
                v['speed_governor'] ?? 'Not recorded'),
            _buildDetailRow(
                'CCTV Cameras', v['cctv_installed'] ?? 'Not recorded'),
            _buildDetailRow('Emergency SOS Button',
                v['panic_button'] ?? 'Not recorded'),
            _buildDetailRow(
                'First Aid Kit Expiry', v['first_aid_expiry'] ?? 'Not recorded'),
            _buildDetailRow('Fire Extinguisher Expiry',
                v['fire_extinguisher_expiry'] ?? 'Not recorded'),
            _buildDetailRow(
                'Last Serviced Date', v['last_serviced_date'] ?? 'Not recorded'),
            _buildDetailRow('Ownership', v['ownership_type'] ?? 'Institute Owned'),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: const Color(0xFFEEF2FF),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(
                children: [
                  const Icon(Icons.shield_outlined, color: _accent, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'All safety standards & RTO compliance regulations verified for student transport.',
                      style: GoogleFonts.inter(
                          fontSize: 11,
                          color: _accent,
                          fontWeight: FontWeight.w500),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      );
    } else if (_selectedDetailTab == 2) {
      // DOCUMENTS
      final vehicleDocs = _documents.where((d) {
        final vId = d['vehicle_id']?.toString();
        final matchesVeh = vId == v['id']?.toString() ||
            vId == v['registration_no']?.toString() ||
            (d['vehicle_number'] != null &&
                d['vehicle_number'].toString().toLowerCase() ==
                    (v['registration_no'] ?? '').toString().toLowerCase()) ||
            (d['vehicle_no'] != null &&
                d['vehicle_no'].toString().toLowerCase() ==
                    (v['registration_no'] ?? '').toString().toLowerCase()) ||
            (d['bus_routes'] != null &&
                (d['bus_routes']['id']?.toString() == v['id']?.toString() ||
                    d['bus_routes']['registration_no'] ==
                        v['registration_no'] ||
                    d['bus_routes']['bus_number'] == v['bus_number']));
        return matchesVeh;
      }).toList();

      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Vehicle Documents (${vehicleDocs.length})',
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                ElevatedButton.icon(
                  onPressed: () => _showAddDocumentDialog(v),
                  icon: const Icon(Icons.upload_file, size: 14),
                  label: const Text('Add Document'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    textStyle: GoogleFonts.inter(
                        fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (vehicleDocs.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: _bg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _border)),
                child: Column(
                  children: [
                    Icon(Icons.folder_open, size: 36, color: _textSecondary),
                    const SizedBox(height: 8),
                    Text('No documents uploaded for this vehicle yet.',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: () => _showAddDocumentDialog(v),
                      icon: const Icon(Icons.upload_file, size: 14),
                      label: const Text('Upload Document'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _accent,
                          foregroundColor: Colors.white),
                    ),
                  ],
                ),
              )
            else
              ...vehicleDocs.map((doc) => _buildVehicleDocItem(
                    doc['document_name'] ?? doc['document_type'] ?? 'Document',
                    (doc['document_no'] ?? doc['policy_no'] ?? '—').toString(),
                    (doc['status'] ?? 'Valid').toString(),
                    _formatDate(doc['expiry_date']),
                    Icons.insert_drive_file,
                  )),
          ],
        ),
      );
    } else if (_selectedDetailTab == 3) {
      // MAINTENANCE
      return Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Maintenance History',
                    style: GoogleFonts.inter(
                        fontSize: 14,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                ElevatedButton.icon(
                  onPressed: () => _showAddServiceRecordDialog(v),
                  icon: const Icon(Icons.build_outlined, size: 14),
                  label: const Text('Add Service'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    textStyle: GoogleFonts.inter(
                        fontSize: 11, fontWeight: FontWeight.w600),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (_loadingVehicleDetails)
              const Center(
                  child: Padding(
                      padding: EdgeInsets.all(20),
                      child: CircularProgressIndicator()))
            else if (_vehicleMaintenance.isEmpty)
              Container(
                padding: const EdgeInsets.all(20),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                    color: _bg,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _border)),
                child: Column(
                  children: [
                    Icon(Icons.build_circle_outlined,
                        size: 36, color: _textSecondary),
                    const SizedBox(height: 8),
                    Text('No maintenance records logged for this vehicle yet.',
                        style: GoogleFonts.inter(
                            fontSize: 12, color: _textSecondary)),
                    const SizedBox(height: 12),
                    ElevatedButton.icon(
                      onPressed: () => _showAddServiceRecordDialog(v),
                      icon: const Icon(Icons.add, size: 14),
                      label: const Text('Add Service Record'),
                      style: ElevatedButton.styleFrom(
                          backgroundColor: _accent,
                          foregroundColor: Colors.white),
                    ),
                  ],
                ),
              )
            else
              ..._vehicleMaintenance.map((m) {
                final statusStr = (m['status'] ?? 'Completed').toString();
                Color sColor = _green;
                if (statusStr.toLowerCase().contains('progress')) {
                  sColor = _blue;
                } else if (statusStr.toLowerCase().contains('scheduled')) {
                  sColor = _orange;
                }

                return _buildMaintenanceHistoryCard(
                  item: m,
                  vehicle: v,
                  type: (m['service_type'] ?? 'Maintenance Service').toString(),
                  date: _formatDate(m['service_date']),
                  garage: (m['vendor_workshop'] ?? 'Authorized Workshop')
                      .toString(),
                  cost: '₹${m['cost'] ?? 0}',
                  odometer: '${m['odometer_km'] ?? 0} km',
                  status: statusStr,
                  statusColor: sColor,
                );
              }),
          ],
        ),
      );
    }
    return const SizedBox();
  }

  Widget _buildVehicleDocItem(
      String name, String docNo, String status, String expiry, IconData icon) {
    final isValid = status.toLowerCase() == 'valid';
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _border)),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: _accent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(6)),
            child: Icon(icon, color: _accent, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(name,
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                Text('Doc No: $docNo • Expiry: $expiry',
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: isValid
                  ? _green.withValues(alpha: 0.1)
                  : _orange.withValues(alpha: 0.1),
              borderRadius: BorderRadius.circular(4),
            ),
            child: Text(
              status,
              style: GoogleFonts.inter(
                  fontSize: 10,
                  color: isValid ? _green : _orange,
                  fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMaintenanceHistoryCard({
    required dynamic item,
    required dynamic vehicle,
    required String type,
    required String date,
    required String garage,
    required String cost,
    required String odometer,
    required String status,
    required Color statusColor,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: _bg,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: _border)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(type,
                    style: GoogleFonts.inter(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
              ),
              Text(cost,
                  style: GoogleFonts.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: _accent)),
              if (item != null)
                PopupMenuButton<String>(
                  icon: const Icon(Icons.more_vert, size: 16),
                  tooltip: 'Actions',
                  onSelected: (val) async {
                    if (val == 'edit') {
                      _showEditServiceRecordDialog(item, vehicle);
                    } else if (val == 'delete') {
                      _deleteServiceRecordDialog(item, vehicle);
                    } else if (val == 'Completed' ||
                        val == 'In Progress' ||
                        val == 'Scheduled') {
                      _updateMaintenanceStatus(item, vehicle, val);
                    }
                  },
                  itemBuilder: (ctx) => [
                    PopupMenuItem(
                      enabled: false,
                      child: Text('Change Status:',
                          style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: _textSecondary)),
                    ),
                    const PopupMenuItem(
                        value: 'Completed', child: Text('Mark as Completed')),
                    const PopupMenuItem(
                        value: 'In Progress',
                        child: Text('Mark as In Progress')),
                    const PopupMenuItem(
                        value: 'Scheduled', child: Text('Mark as Scheduled')),
                    const PopupMenuDivider(),
                    PopupMenuItem(
                      value: 'edit',
                      child: Row(
                        children: [
                          Icon(Icons.edit_outlined,
                              size: 16, color: _textPrimary),
                          const SizedBox(width: 8),
                          const Text('Edit Record'),
                        ],
                      ),
                    ),
                    const PopupMenuItem(
                      value: 'delete',
                      child: Row(
                        children: [
                          Icon(Icons.delete_outline, size: 16, color: _red),
                          SizedBox(width: 8),
                          Text('Delete Record', style: TextStyle(color: _red)),
                        ],
                      ),
                    ),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 4),
          Text('$garage • $date',
              style: GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
          const SizedBox(height: 6),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Odometer: $odometer',
                  style:
                      GoogleFonts.inter(fontSize: 11, color: _textSecondary)),
              InkWell(
                onTap: item != null
                    ? () => _showStatusPickerModal(item, vehicle)
                    : null,
                child: Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: statusColor.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(4)),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(status,
                          style: GoogleFonts.inter(
                              fontSize: 10,
                              color: statusColor,
                              fontWeight: FontWeight.bold)),
                      if (item != null) ...[
                        const SizedBox(width: 4),
                        Icon(Icons.arrow_drop_down,
                            size: 14, color: statusColor),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _updateMaintenanceStatus(
      dynamic item, dynamic vehicle, String newStatus) async {
    try {
      if (item is Map) {
        setState(() {
          item['status'] = newStatus;
        });
      }
      await ApiService().put('/transport/maintenance/${item['id']}', {
        'status': newStatus,
      });
      await _fetchVehicleDetailData(vehicle, silent: true);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Status updated to $newStatus')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Error updating status: $e')),
        );
      }
    }
  }

  void _showStatusPickerModal(dynamic item, dynamic vehicle) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) {
        return AppModalSheetWrapper(
          backgroundColor: _cardBg,
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Change Maintenance Status',
                    style: GoogleFonts.inter(
                        fontSize: 14, fontWeight: FontWeight.bold)),
                const SizedBox(height: 12),
                ListTile(
                  leading: const Icon(Icons.check_circle_outline, color: _green),
                  title: const Text('Completed'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _updateMaintenanceStatus(item, vehicle, 'Completed');
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.autorenew, color: _blue),
                  title: const Text('In Progress'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _updateMaintenanceStatus(item, vehicle, 'In Progress');
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.schedule, color: _orange),
                  title: const Text('Scheduled'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _updateMaintenanceStatus(item, vehicle, 'Scheduled');
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _showEditServiceRecordDialog(dynamic item, dynamic vehicle) {
    final formKey = GlobalKey<FormState>();
    final typeCtrl = TextEditingController(text: item['service_type'] ?? '');
    final vendorCtrl =
        TextEditingController(text: item['vendor_workshop'] ?? '');
    final costCtrl = TextEditingController(text: '${item['cost'] ?? 0}');
    final odoCtrl = TextEditingController(text: '${item['odometer_km'] ?? 0}');
    String status = item['status'] ?? 'Completed';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              scrollable: true,
              insetPadding: const ResponsiveInsetPadding(maxWidth: 490),
              title: Text('Edit Service Record',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(450.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: typeCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Service Type / Work Done'),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: vendorCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Workshop / Garage Vendor'),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: costCtrl,
                              decoration:
                                  const InputDecoration(labelText: 'Cost (₹)'),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: odoCtrl,
                              decoration: const InputDecoration(
                                  labelText: 'Odometer (km)'),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: status,
                        decoration:
                            const InputDecoration(labelText: 'Service Status'),
                        items: SystemLookupService.instance.cachedLabels('MAINTENANCE_TASK_STATUS', platformMode: false, fallback: const ['Completed', 'In Progress', 'Scheduled'])
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (val) => setDialogState(() => status = val!),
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
                      try {
                        if (item is Map) {
                          setState(() {
                            item['service_type'] = typeCtrl.text.trim();
                            item['vendor_workshop'] = vendorCtrl.text.trim();
                            item['cost'] =
                                double.tryParse(costCtrl.text.trim()) ?? 0.0;
                            item['odometer_km'] =
                                int.tryParse(odoCtrl.text.trim()) ?? 0;
                            item['status'] = status;
                          });
                        }
                        await ApiService()
                            .put('/transport/maintenance/${item['id']}', {
                          'service_type': typeCtrl.text.trim(),
                          'vendor_workshop': vendorCtrl.text.trim(),
                          'cost': double.tryParse(costCtrl.text.trim()) ?? 0.0,
                          'odometer_km': int.tryParse(odoCtrl.text.trim()) ?? 0,
                          'status': status,
                        });
                        await _fetchVehicleDetailData(vehicle, silent: true);
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Service record updated successfully.')),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('Error updating: $e')));
                        }
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Save Changes'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteServiceRecordDialog(dynamic item, dynamic vehicle) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text('Delete Maintenance Log',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: Text(
              'Are you sure you want to delete service record "${item['service_type']}"?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  if (item is Map) {
                    setState(() {
                      _vehicleMaintenance
                          .removeWhere((m) => m['id'] == item['id']);
                    });
                  }
                  await ApiService()
                      .delete('/transport/maintenance/${item['id']}');
                  await _fetchVehicleDetailData(vehicle, silent: true);
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                          content:
                              Text('Service record deleted successfully.')),
                    );
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx).showSnackBar(
                        SnackBar(content: Text('Error deleting: $e')));
                  }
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

  Widget _buildValidTag(String status) {
    final sLower = status.toLowerCase();
    final isValid = sLower == 'valid' || sLower.contains('active');
    final isNotPresent = sLower.contains('not present') ||
        sLower.contains('missing') ||
        sLower == '—';

    final Color badgeColor =
        isValid ? _green : (isNotPresent ? Colors.orange : _red);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: badgeColor.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Text(
        status,
        style: GoogleFonts.inter(
            fontSize: 9, color: badgeColor, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _buildTrackingMiniCard(
      String label, String value, IconData icon, Color color,
      {String? sub}) {
    return Container(
      padding: const EdgeInsets.all(8),
      decoration:
          BoxDecoration(color: _bg, borderRadius: BorderRadius.circular(8)),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(
                color: color.withValues(alpha: 0.1), shape: BoxShape.circle),
            child: Icon(icon, color: color, size: 16),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(value,
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary),
                    overflow: TextOverflow.ellipsis),
                Text(label,
                    style:
                        GoogleFonts.inter(fontSize: 9, color: _textSecondary),
                    overflow: TextOverflow.ellipsis),
                if (sub != null)
                  Text(sub,
                      style: GoogleFonts.inter(
                          fontSize: 9,
                          color: color,
                          fontWeight: FontWeight.w600),
                      overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDetailRow(String label, String val) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          Text(val,
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: _textPrimary)),
        ],
      ),
    );
  }

  Widget _buildDetailsActionsFooter(dynamic v) {
    return Padding(
      padding: const EdgeInsets.all(14),
      child: SizedBox(
        width: double.infinity,
        child: Wrap(
          alignment: WrapAlignment.spaceEvenly,
          spacing: 8,
          runSpacing: 8,
          children: [
            _detailsFooterBtn(Icons.map_outlined, 'View on Map',
                () => _showLiveTrackingMapDialog(v)),
            _detailsFooterBtn(Icons.edit_outlined, 'Edit Vehicle',
                () => _showEditVehicleDialog(v)),
            _detailsFooterBtn(Icons.person_outline, 'Assign Driver',
                () => _showAssignDriverDialog(v)),
            _detailsFooterBtn(Icons.route_outlined, 'Assign Route',
                () => _showAssignRouteDialog(v)),
            PopupMenuButton<String>(
              tooltip: 'More options',
              onSelected: (val) {
                if (val == 'maintenance') {
                  _showAddServiceRecordDialog(v);
                } else if (val == 'document') {
                  _showAddDocumentDialog();
                } else if (val == 'delete') {
                  _deleteVehicleDialog(v);
                }
              },
              itemBuilder: (ctx) => [
                const PopupMenuItem(
                    value: 'maintenance',
                    child: Row(children: [
                      Icon(Icons.build_outlined, size: 16),
                      SizedBox(width: 8),
                      Text('Schedule Maintenance')
                    ])),
                const PopupMenuItem(
                    value: 'document',
                    child: Row(children: [
                      Icon(Icons.upload_file_outlined, size: 16),
                      SizedBox(width: 8),
                      Text('Upload Document')
                    ])),
                const PopupMenuItem(
                    value: 'delete',
                    child: Row(children: [
                      Icon(Icons.delete_outline, size: 16, color: _red),
                      SizedBox(width: 8),
                      Text('Delete Vehicle', style: TextStyle(color: _red))
                    ])),
              ],
              child: Padding(
                padding: const EdgeInsets.all(6),
                child: Column(
                  children: [
                    const Icon(Icons.more_horiz, size: 18, color: _accent),
                    const SizedBox(height: 4),
                    Text('More',
                        style: GoogleFonts.inter(
                            fontSize: 9, color: _textSecondary)),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showAssignDriverDialog(dynamic v) {
    final driversFuture =
        ApiService().get('/transport/drivers?page_size=100', useCache: false);
    showDialog(
      context: context,
      builder: (ctx) {
        String? selectedDriverId = v['driver_id']?.toString();
        String? selectedDriverName = v['driver_name']?.toString();
        String? selectedDriverPhone = v['driver_phone']?.toString();
        bool initialized = false;
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
          title: Text(
              'Assign Driver to ${v['vehicle_no'] ?? v['registration_no'] ?? 'Vehicle'}',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: FutureBuilder<Map<String, dynamic>>(
            future: driversFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SizedBox(
                    height: 100,
                    child: Center(child: CircularProgressIndicator()));
              }
              final raw = snapshot.data?['data'];
              final driversList = (raw is List) ? raw : [];
              if (driversList.isEmpty) {
                return const Text(
                    'No drivers available. Please add drivers in Driver Management first.');
              }
              if (!initialized) {
                initialized = true;
                final matched = driversList.cast<dynamic>().firstWhere(
                      (d) =>
                          (selectedDriverId != null &&
                              d['id']?.toString() == selectedDriverId) ||
                          (selectedDriverName != null &&
                              (d['full_name'] ?? d['name']) ==
                                  selectedDriverName),
                      orElse: () => null,
                    );
                if (matched != null) {
                  selectedDriverId = matched['id']?.toString();
                  selectedDriverName =
                      (matched['full_name'] ?? matched['name'])?.toString();
                  selectedDriverPhone =
                      (matched['phone_number'] ?? matched['phone'])?.toString();
                } else {
                  selectedDriverId = null;
                }
              }
              return StatefulBuilder(
                builder: (context, setDialogState) {
                  return AppSearchableDropdownFormField<String?>.fromMenuItems(
                    initialValue: selectedDriverId,
                    decoration:
                        const InputDecoration(labelText: 'Select Driver'),
                    items: [
                      const DropdownMenuItem<String?>(
                          value: null,
                          child: Text('Unassigned (Clear Driver)')),
                      ...driversList.map((d) {
                        final id = d['id']?.toString();
                        final name = d['full_name'] ?? d['name'] ?? 'Driver';
                        final phone = d['phone_number'] ?? d['phone'] ?? '';
                        return DropdownMenuItem<String?>(
                            value: id, child: Text('$name ($phone)'));
                      }),
                    ],
                    onChanged: (val) {
                      setDialogState(() {
                        selectedDriverId = val;
                        if (val == null) {
                          selectedDriverName = null;
                          selectedDriverPhone = null;
                        } else {
                          final d = driversList.cast<dynamic>().firstWhere(
                                (item) => item['id']?.toString() == val,
                                orElse: () => null,
                              );
                          selectedDriverName =
                              (d?['full_name'] ?? d?['name'])?.toString();
                          selectedDriverPhone =
                              (d?['phone_number'] ?? d?['phone'])?.toString();
                        }
                      });
                    },
                  );
                },
              );
            },
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService().put('/transport/vehicles/${v['id']}', {
                    'driver_id': selectedDriverId,
                    'driver_name': selectedDriverName,
                    'driver_phone': selectedDriverPhone,
                  });
                  _loadAll();
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(selectedDriverName == null
                            ? 'Driver unassigned from ${v['vehicle_no'] ?? v['registration_no']}'
                            : 'Driver $selectedDriverName assigned to ${v['vehicle_no'] ?? v['registration_no']}'),
                      ),
                    );
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('Error: $e')));
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _accent, foregroundColor: Colors.white),
              child: const Text('Save Assignment'),
            ),
          ],
        );
      },
    );
  }

  void _showAssignRouteDialog(dynamic v) {
    final routesFuture =
        ApiService().get('/transport/routes?page_size=100', useCache: false);
    showDialog(
      context: context,
      builder: (ctx) {
        String? selectedRouteId = v['route_id']?.toString();
        String? selectedRouteName = v['route_name']?.toString();
        bool initialized = false;
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
          title: Text(
              'Assign Route to ${v['vehicle_no'] ?? v['registration_no'] ?? 'Vehicle'}',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: FutureBuilder<Map<String, dynamic>>(
            future: routesFuture,
            builder: (context, snapshot) {
              if (snapshot.connectionState == ConnectionState.waiting) {
                return const SizedBox(
                    height: 100,
                    child: Center(child: CircularProgressIndicator()));
              }
              final raw = snapshot.data?['data'];
              final routesList = (raw is List) ? raw : [];
              if (routesList.isEmpty) {
                return const Text(
                    'No routes available. Please create routes in Route Management first.');
              }
              if (!initialized) {
                initialized = true;
                final matched = routesList.cast<dynamic>().firstWhere(
                      (r) =>
                          r['vehicle_id']?.toString() == v['id']?.toString() ||
                          (selectedRouteId != null &&
                              r['id']?.toString() == selectedRouteId) ||
                          (selectedRouteName != null &&
                              (r['route_name'] ?? r['name']) ==
                                  selectedRouteName),
                      orElse: () => null,
                    );
                selectedRouteId = matched?['id']?.toString();
                selectedRouteName =
                    (matched?['route_name'] ?? matched?['name'])?.toString();
              }
              return StatefulBuilder(
                builder: (context, setDialogState) {
                  return AppSearchableDropdownFormField<String?>.fromMenuItems(
                    initialValue: selectedRouteId,
                    decoration:
                        const InputDecoration(labelText: 'Select Route'),
                    items: [
                      const DropdownMenuItem<String?>(
                          value: null, child: Text('None (Unassign Route)')),
                      ...routesList.map((r) {
                        final name = r['route_name'] ?? r['name'] ?? 'Route';
                        final code = r['route_code'] ?? '';
                        return DropdownMenuItem<String?>(
                          value: r['id']?.toString(),
                          child: Text('$name ($code)'),
                        );
                      }),
                    ],
                    onChanged: (val) {
                      setDialogState(() {
                        selectedRouteId = val;
                        if (val == null) {
                          selectedRouteName = null;
                        } else {
                          final r = routesList.cast<dynamic>().firstWhere(
                                (item) => item['id']?.toString() == val,
                                orElse: () => null,
                              );
                          selectedRouteName =
                              (r?['route_name'] ?? r?['name'])?.toString();
                        }
                      });
                    },
                  );
                },
              );
            },
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  if (selectedRouteId != null) {
                    await ApiService()
                        .put('/transport/routes/$selectedRouteId', {
                      'vehicle_id': v['id'],
                    });
                  } else if (v['route_id'] != null) {
                    await ApiService()
                        .put('/transport/routes/${v['route_id']}', {
                      'vehicle_id': null,
                    });
                  }
                  _loadAll();
                  if (ctx.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(selectedRouteName == null
                            ? 'Route unassigned from vehicle'
                            : 'Route $selectedRouteName assigned to ${v['vehicle_no'] ?? v['registration_no']}'),
                      ),
                    );
                  }
                } catch (e) {
                  if (ctx.mounted) {
                    ScaffoldMessenger.of(ctx)
                        .showSnackBar(SnackBar(content: Text('Error: $e')));
                  }
                }
              },
              style: ElevatedButton.styleFrom(
                  backgroundColor: _accent, foregroundColor: Colors.white),
              child: const Text('Save Route'),
            ),
          ],
        );
      },
    );
  }

  void _showAddServiceRecordDialog(dynamic v) {
    final formKey = GlobalKey<FormState>();
    final typeCtrl = TextEditingController(text: 'Routine Oil & Filter Change');
    final vendorCtrl =
        TextEditingController(text: 'Tata Motors Authorized Service Center');
    final costCtrl = TextEditingController(text: '12400');
    final odoCtrl = TextEditingController(text: '45000');
    String status = 'Completed';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              scrollable: true,
              insetPadding: const ResponsiveInsetPadding(maxWidth: 490),
              title: Text('Add Service Record – ${v['registration_no']}',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(450.0, MediaQuery.sizeOf(context).width - 80),
                child: Form(
                  key: formKey,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      TextFormField(
                        controller: typeCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Service Type / Work Done'),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      TextFormField(
                        controller: vendorCtrl,
                        decoration: const InputDecoration(
                            labelText: 'Workshop / Garage Vendor'),
                        validator: (val) =>
                            val == null || val.isEmpty ? 'Required' : null,
                      ),
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          Expanded(
                            child: TextFormField(
                              controller: costCtrl,
                              decoration:
                                  const InputDecoration(labelText: 'Cost (₹)'),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: TextFormField(
                              controller: odoCtrl,
                              decoration: const InputDecoration(
                                  labelText: 'Odometer (km)'),
                              keyboardType: TextInputType.number,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: status,
                        decoration:
                            const InputDecoration(labelText: 'Service Status'),
                        items: SystemLookupService.instance.cachedLabels('MAINTENANCE_TASK_STATUS', platformMode: false, fallback: const ['Completed', 'In Progress', 'Scheduled'])
                            .map((s) =>
                                DropdownMenuItem(value: s, child: Text(s)))
                            .toList(),
                        onChanged: (val) => setDialogState(() => status = val!),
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
                      try {
                        final postRes =
                            await ApiService().post('/transport/maintenance', {
                          'vehicle_id': v['id'],
                          'service_type': typeCtrl.text.trim(),
                          'vendor_workshop': vendorCtrl.text.trim(),
                          'cost': double.tryParse(costCtrl.text.trim()) ?? 0.0,
                          'odometer_km': int.tryParse(odoCtrl.text.trim()) ?? 0,
                          'status': status,
                        });
                        if (postRes['data'] != null && postRes['data'] is Map) {
                          setState(() {
                            _vehicleMaintenance.insert(0, postRes['data']);
                          });
                        }
                        await _fetchVehicleDetailData(v, silent: true);
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                                content: Text(
                                    'Service record logged successfully.')),
                          );
                        }
                      } catch (e) {
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                              SnackBar(content: Text('Error saving: $e')));
                        }
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Save Record'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _detailsFooterBtn(IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Padding(
        padding: const EdgeInsets.all(6),
        child: Column(
          children: [
            Icon(icon, size: 18, color: _accent),
            const SizedBox(height: 4),
            Text(label,
                style: GoogleFonts.inter(fontSize: 9, color: _textSecondary)),
          ],
        ),
      ),
    );
  }

  // ═══════════════════ 3. VEHICLE CATEGORIES TAB ═══════════════════
  Widget _buildCategoriesTab(bool isDesktop) {
    if (!isDesktop) {
      return Column(
        children: [
          _buildCategoriesKPIs(),
          const SizedBox(height: 20),
          _buildCategoriesFilterBar(),
          const SizedBox(height: 20),
          _buildCategoriesTable(),
          if (_selectedCategory != null) ...[
            const SizedBox(height: 20),
            _buildCategoryDetailsPane(),
          ],
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 3,
          child: Column(
            children: [
              _buildCategoriesKPIs(),
              const SizedBox(height: 20),
              _buildCategoriesFilterBar(),
              const SizedBox(height: 20),
              _buildCategoriesTable(),
            ],
          ),
        ),
        if (_selectedCategory != null) ...[
          const SizedBox(width: 20),
          Expanded(
            flex: 2,
            child: _buildCategoryDetailsPane(),
          ),
        ],
      ],
    );
  }

  Widget _buildCategoriesKPIs() {
    final totalCats = _categories.length;
    final active = _categories.where((c) => c['status'] == 'Active').length;
    final inactive = _categories.where((c) => c['status'] == 'Inactive').length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double width = constraints.maxWidth;
        const double spacing = 12.0;
        final int cols = width >= 780 ? 3 : (width >= 480 ? 2 : 1);
        final double totalSpacing = (cols - 1) * spacing;
        final double cardWidth =
            ((width - totalSpacing) / cols).floorToDouble();

        return Wrap(
          spacing: spacing,
          runSpacing: spacing,
          children: [
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Total Categories',
                    '$totalCats',
                    Icons.category_rounded,
                    const Color(0xFF4F46E5),
                    'All Categories')),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Active Categories',
                    '$active',
                    Icons.check_circle_rounded,
                    const Color(0xFF10B981),
                    _pct(active, totalCats))),
            SizedBox(
                width: cardWidth,
                child: _buildKpiCardMini(
                    'Inactive Categories',
                    '$inactive',
                    Icons.pause_circle_filled_rounded,
                    const Color(0xFFEF4444),
                    _pct(inactive, totalCats))),
          ],
        );
      },
    );
  }

  Widget _buildCategoriesFilterBar() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border, width: 1.2),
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
          final isWide = constraints.maxWidth >= 960;
          final searchWidget = SizedBox(
            height: 38,
            child: TextField(
              controller: _categorySearchController,
              style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
              decoration: InputDecoration(
                hintText: 'Search categories by name or type...',
                hintStyle:
                    GoogleFonts.inter(fontSize: 12, color: _textSecondary),
                prefixIcon:
                    Icon(Icons.search_rounded, size: 18, color: _textSecondary),
                filled: true,
                fillColor: _inputBg,
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _border),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: _border),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide:
                      const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
                ),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              ),
            ),
          );

          final dropdowns = [
            _buildDropdown('All Status', _categoryStatusFilter,
                ['All', 'Active', 'Inactive'], (val) {
              setState(() => _categoryStatusFilter = val ?? 'All');
            }, width: 130),
            _buildDropdown('All Fuel Types', _categoryFuelFilter,
                ['All', 'Diesel', 'Petrol', 'CNG', 'Electric'], (val) {
              setState(() => _categoryFuelFilter = val ?? 'All');
            }, width: 140),
            _buildDropdown('All Transmissions', _categoryTransmissionFilter,
                ['All', 'Manual', 'Automatic'], (val) {
              setState(() => _categoryTransmissionFilter = val ?? 'All');
            }, width: 150),
            SizedBox(
              height: 38,
              child: ElevatedButton.icon(
                onPressed: () {
                  setState(() {
                    _categorySearchController.clear();
                    _categoryStatusFilter = 'All';
                    _categoryFuelFilter = 'All';
                    _categoryTransmissionFilter = 'All';
                    _categoryCurrentPage = 1;
                  });
                },
                icon: const Icon(Icons.filter_list_rounded, size: 15),
                label: const Text('Reset'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _isDark
                      ? const Color(0xFF312E81)
                      : const Color(0xFFEEF2FF),
                  foregroundColor: _isDark
                      ? const Color(0xFF818CF8)
                      : const Color(0xFF4F46E5),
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
            ),
            IconButton(
              icon: Icon(Icons.refresh, size: 18, color: _textSecondary),
              onPressed: _loadAll,
            ),
          ];

          if (isWide) {
            return Row(
              children: [
                Expanded(child: searchWidget),
                const SizedBox(width: 10),
                ...dropdowns
                    .expand((w) => [w, const SizedBox(width: 10)])
                    .toList()
                  ..removeLast(),
              ],
            );
          } else {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                searchWidget,
                const SizedBox(height: 10),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: dropdowns,
                ),
              ],
            );
          }
        },
      ),
    );
  }

  Widget _buildCategoriesTable() {
    final list = _filteredCategories;
    final total = list.length;
    final maxPage = max(1, (total / _categoryPageSize).ceil());
    final safePage = _categoryCurrentPage.clamp(1, maxPage);
    final start = (safePage - 1) * _categoryPageSize;
    final paginated = list.skip(start).take(_categoryPageSize).toList();

    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints:
                    BoxConstraints(minWidth: max(constraints.maxWidth, 1100.0)),
                child: ResizableDataTable(
                  horizontalMargin: 16,
                  columnSpacing: 24,
                  headingRowHeight: 46,
                  dataRowMinHeight: 56,
                  dataRowMaxHeight: 64,
                  headingRowColor: WidgetStateProperty.all(_isDark
                      ? const Color(0xFF0F172A)
                      : const Color(0xFFF8FAFC)),
                  headingTextStyle: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary),
                  showCheckboxColumn: false,
                  sortColumnIndex: _catSortColIdx,
                  sortAscending: _catSortDir == 'ASC',
                columns: [
                  DataColumn(
                      label: const Text('Category Name'),
                      onSort: (i, a) => _onSortCategories(i, 'name', a)),
                  DataColumn(
                      label: const Text('Category Code'),
                      onSort: (i, a) =>
                          _onSortCategories(i, 'category_code', a)),
                  DataColumn(
                      label: const Text('Vehicle Type'),
                      onSort: (i, a) => _onSortCategories(i, 'description', a)),
                  DataColumn(
                      label: const Text('Fuel Type'),
                      onSort: (i, a) => _onSortCategories(i, 'fuel_type', a)),
                  DataColumn(
                      label: const Text('Transmission'),
                      onSort: (i, a) =>
                          _onSortCategories(i, 'transmission', a)),
                  DataColumn(
                      label: const Text('Seating Capacity'),
                      onSort: (i, a) => _onSortCategories(i, 'capacity', a)),
                  DataColumn(
                      label: const Text('Luggage Capacity'),
                      onSort: (i, a) =>
                          _onSortCategories(i, 'luggage_capacity', a)),
                  DataColumn(
                      label: const Text('Total Vehicles'),
                      onSort: (i, a) =>
                          _onSortCategories(i, 'total_vehicles', a)),
                  DataColumn(
                      label: const Text('Status'),
                      onSort: (i, a) => _onSortCategories(i, 'status', a)),
                  const DataColumn(label: Text('Actions')),
                ],
                rows: paginated.map((c) {
                  final isSel = _selectedCategory?['id'] == c['id'];
                  final count = _getCategoryVehicleCount(c);
                  return DataRow(
                    selected: isSel,
                    onSelectChanged: (_) {
                      setState(() {
                        _selectedCategory = c;
                      });
                    },
                    cells: [
                      DataCell(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 24,
                            height: 24,
                            decoration: BoxDecoration(
                                color: _bg,
                                borderRadius: BorderRadius.circular(4)),
                            child: const Icon(Icons.category_outlined,
                                size: 14, color: _accent),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(c['name'] ?? '—',
                                    style: GoogleFonts.inter(
                                        fontWeight: FontWeight.w600),
                                    overflow: TextOverflow.ellipsis),
                                if (c['description'] != null)
                                  Text(c['description'],
                                      style: GoogleFonts.inter(
                                          fontSize: 10, color: _textSecondary),
                                      overflow: TextOverflow.ellipsis),
                              ],
                            ),
                          ),
                        ],
                      )),
                      DataCell(Text(c['category_code'] ?? '—')),
                      DataCell(Text(c['vehicle_type'] ?? 'Bus')),
                      DataCell(Text(c['fuel_type'] ?? 'Diesel')),
                      DataCell(Text(c['transmission'] ?? 'Manual')),
                      DataCell(Text('${c['capacity'] ?? 52}')),
                      DataCell(Text(c['luggage_capacity'] ?? '500 L')),
                      DataCell(Text('$count')),
                      DataCell(_buildCatStatusBadge(c['status'] ?? 'Active')),
                      DataCell(Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                              icon: const Icon(Icons.edit_outlined, size: 16),
                              onPressed: () => _showEditCategoryDialog(c)),
                          PopupMenuButton<String>(
                            icon: const Icon(Icons.more_vert, size: 16),
                            tooltip: 'More actions',
                            onSelected: (val) {
                              if (val == 'edit') {
                                _showEditCategoryDialog(c);
                              } else if (val == 'delete') {
                                _deleteCategoryDialog(c);
                              }
                            },
                            itemBuilder: (ctx) => [
                              PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit_outlined,
                                        size: 16, color: _textPrimary),
                                    const SizedBox(width: 8),
                                    const Text('Edit Category'),
                                  ],
                                ),
                              ),
                              PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(
                                        count > 0
                                            ? Icons.lock_outline
                                            : Icons.delete_outline,
                                        size: 16,
                                        color:
                                            count > 0 ? _textSecondary : _red),
                                    const SizedBox(width: 8),
                                    Text(
                                        count > 0
                                            ? 'Delete Locked ($count vehicles)'
                                            : 'Delete Category',
                                        style: TextStyle(
                                            color: count > 0
                                                ? _textSecondary
                                                : _red)),
                                  ],
                                ),
                              ),
                            ],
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
          const Divider(height: 1),
          _buildCategoryPaginationBar(total),
        ],
      ),
    );
  }

  Widget _buildCatStatusBadge(String status) {
    Color c = status.toLowerCase() == 'active' ? _green : _red;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
          color: c.withValues(alpha: 0.1),
          borderRadius: BorderRadius.circular(12)),
      child: Text(status,
          style: GoogleFonts.inter(
              fontSize: 10, color: c, fontWeight: FontWeight.w600)),
    );
  }

  Widget _buildCategoryPaginationBar(int total) {
    return AppPaginationBar(
      currentPage: _categoryCurrentPage,
      totalItems: total,
      pageSize: _categoryPageSize,
      pageSizes: const [5, 10, 20, 50],
      itemLabel: 'categories',
      showContainer: false,
      surfaceColor: _cardBg,
      padding: const EdgeInsets.all(12),
      onPageChanged: (page) => setState(() => _categoryCurrentPage = page),
      onPageSizeChanged: (val) => setState(() {
        _categoryPageSize = val;
        _categoryCurrentPage = 1;
      }),
    );
  }

  Widget _buildCategoryDetailsPane() {
    final c = _selectedCategory!;
    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _border, width: 1.5),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Pane Header
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    width: 48,
                    height: 48,
                    color: _bg,
                    child: const Icon(Icons.category, color: _accent, size: 28),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Flexible(
                            child: Text(c['name'] ?? '—',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: GoogleFonts.inter(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                    color: _textPrimary)),
                          ),
                          const SizedBox(width: 8),
                          _buildCatStatusBadge(c['status'] ?? 'Active'),
                        ],
                      ),
                      Text('Code: ${c['category_code'] ?? '—'}',
                          style: GoogleFonts.inter(
                              fontSize: 12, color: _textSecondary)),
                    ],
                  ),
                ),
                IconButton(
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(() => _selectedCategory = null)),
              ],
            ),
          ),
          const Divider(height: 1),
          // Category Details Tab Content
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Description',
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                const SizedBox(height: 6),
                Text(
                  c['description'] ?? 'No description provided.',
                  style: GoogleFonts.inter(
                      fontSize: 12, color: _textSecondary, height: 1.4),
                ),
                const SizedBox(height: 16),
                const Divider(),
                const SizedBox(height: 16),
                _buildDetailRow('Vehicle Type', c['vehicle_type'] ?? 'Bus'),
                _buildDetailRow('Fuel Type', c['fuel_type'] ?? 'Diesel'),
                _buildDetailRow('Transmission', c['transmission'] ?? 'Manual'),
                _buildDetailRow(
                    'Seating Capacity', '${c['capacity'] ?? 52} Seats'),
                _buildDetailRow(
                    'Luggage Capacity', c['luggage_capacity'] ?? '500 L'),
                _buildDetailRow(
                    'Total Vehicles', '${_getCategoryVehicleCount(c)}'),
                _buildDetailRow('Status', c['status'] ?? 'Active'),
                _buildDetailRow('Created On', _formatDateTime(c['created_at'])),
                _buildDetailRow(
                    'Created By', c['created_by'] ?? 'Transport Manager'),
                _buildDetailRow(
                    'Last Updated', _formatDateTime(c['updated_at'])),
                _buildDetailRow(
                    'Updated By', c['updated_by'] ?? 'Transport Manager'),
              ],
            ),
          ),
          const Divider(height: 1),
          // Quick actions
          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Quick Actions',
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: _textPrimary)),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: ElevatedButton.icon(
                        onPressed: () => _showEditCategoryDialog(c),
                        icon: const Icon(Icons.edit, size: 14),
                        label: const Text('Edit Category'),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: _accent,
                          foregroundColor: Colors.white,
                          elevation: 0,
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(8)),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Builder(builder: (_) {
                        final assignedCount = _getCategoryVehicleCount(c);
                        final locked = assignedCount > 0;
                        return Tooltip(
                          message: locked
                              ? 'Cannot delete while $assignedCount vehicle(s) assigned'
                              : 'Delete Category',
                          child: OutlinedButton.icon(
                            onPressed: () => _deleteCategoryDialog(c),
                            icon: Icon(
                                locked
                                    ? Icons.lock_outline
                                    : Icons.delete_outline,
                                size: 14),
                            label: Text(locked
                                ? 'Locked ($assignedCount)'
                                : 'Delete'),
                            style: OutlinedButton.styleFrom(
                              foregroundColor:
                                  locked ? _textSecondary : _red,
                              side: BorderSide(
                                  color: locked ? _border : _red),
                              padding: const EdgeInsets.symmetric(vertical: 12),
                              shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8)),
                            ),
                          ),
                        );
                      }),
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

  String _parseIsoUtc(dynamic dtStr) {
    if (dtStr == null || dtStr.toString().isEmpty) return '';
    String s = dtStr.toString().trim();
    if (!s.endsWith('Z') && !s.contains('+') && !s.contains('-', 10)) {
      s = '${s}Z';
    }
    return s;
  }

  String _formatDateTime(dynamic dtStr) {
    if (dtStr == null || dtStr.toString().isEmpty) return '—';
    return DateFormatter.formatDateTime(dtStr, fallback: dtStr.toString());
  }

  String _formatRelativeTime(dynamic dtStr) {
    if (dtStr == null || dtStr.toString().isEmpty) return '—';
    try {
      final dt = DateFormatter.parseUtc(dtStr);
      if (dt == null) return '—';
      final diff = DateTime.now().toUtc().difference(dt);

      if (diff.isNegative || diff.inSeconds < 45) return 'Just now';
      if (diff.inSeconds < 60) return '${diff.inSeconds}s ago';
      if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
      if (diff.inHours < 24) return '${diff.inHours}h ago';
      if (diff.inDays < 30) return '${diff.inDays}d ago';
      final months = diff.inDays ~/ 30;
      if (months < 12) return '${months}mo ago';
      return '${diff.inDays ~/ 365}y ago';
    } catch (_) {
      return '—';
    }
  }

  // ═══════════════════ 4. VEHICLE DOCUMENTS TAB ═══════════════════
  // ═══════════════════ 4. VEHICLE DOCUMENTS TAB ═══════════════════
  Widget _buildDocumentsTab() {
    return LayoutBuilder(
      builder: (context, constraints) {
        final availableWidth = constraints.maxWidth;
        final isDesktop = availableWidth >= 1100;

        // Stats calculation
        final totalDocs = _documents.length;
        final validDocs = _documents
            .where((d) => (d['status'] ?? '').toLowerCase() == 'valid')
            .length;
        final expiringSoonDocs = _documents
            .where((d) =>
                (d['status'] ?? '').toLowerCase() == 'expiring soon' ||
                (d['status'] ?? '').toLowerCase() == 'expiring_soon')
            .length;
        final expiredDocs = _documents
            .where((d) => (d['status'] ?? '').toLowerCase() == 'expired')
            .length;

        final thisMonthDocs = _documents.where((d) {
          final dateStr = d['uploaded_on'] ?? d['created_at'];
          if (dateStr == null) return false;
          try {
            final date = DateTime.parse(dateStr);
            final now = DateTime.now();
            return date.year == now.year && date.month == now.month;
          } catch (_) {
            return false;
          }
        }).length;

        final validPct = totalDocs > 0 ? (validDocs / totalDocs * 100) : 0.0;
        final expiringPct =
            totalDocs > 0 ? (expiringSoonDocs / totalDocs * 100) : 0.0;
        final expiredPct =
            totalDocs > 0 ? (expiredDocs / totalDocs * 100) : 0.0;

        // KPI card columns based on available width
        int kpiColumns = 5;
        if (availableWidth < 340) {
          kpiColumns = 1;
        } else if (availableWidth < 700) {
          kpiColumns = 2;
        } else if (availableWidth < 950) {
          kpiColumns = 2;
        } else if (availableWidth < 1300) {
          kpiColumns = 3;
        }

        final kpiCardWidth =
            ((availableWidth - (kpiColumns - 1) * 12) / kpiColumns)
                .floorToDouble();

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // 1. Stats Wrap
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                _buildDocKpiCard(
                    'Total Documents',
                    '$totalDocs',
                    'All vehicles',
                    const Color(0xFF8B5CF6),
                    Icons.description_outlined,
                    null,
                    kpiCardWidth),
                _buildDocKpiCard(
                    'Valid Documents',
                    '$validDocs',
                    '${validPct.toStringAsFixed(1)}%',
                    const Color(0xFF10B981),
                    Icons.check_circle_outline,
                    _green,
                    kpiCardWidth),
                _buildDocKpiCard(
                    'Expiring Soon (30 Days)',
                    '$expiringSoonDocs',
                    '${expiringPct.toStringAsFixed(1)}%',
                    const Color(0xFFF59E0B),
                    Icons.access_time,
                    _orange,
                    kpiCardWidth),
                _buildDocKpiCard(
                    'Expired Documents',
                    '$expiredDocs',
                    '${expiredPct.toStringAsFixed(1)}%',
                    const Color(0xFFEF4444),
                    Icons.warning_amber_outlined,
                    _red,
                    kpiCardWidth),
                _buildDocKpiCard(
                    'Documents Uploaded\nThis Month',
                    '$thisMonthDocs',
                    'New uploads',
                    const Color(0xFF3B82F6),
                    Icons.file_upload_outlined,
                    null,
                    kpiCardWidth),
              ],
            ),
            const SizedBox(height: 20),

            // 2. Filters & Content Section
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
                  if (isDesktop)
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 7, child: _buildTableSection()),
                        Expanded(
                          flex: 3,
                          child: Container(
                            decoration: BoxDecoration(
                              border: Border(left: BorderSide(color: _border)),
                            ),
                            child: _buildDetailsPanelSection(),
                          ),
                        ),
                      ],
                    )
                  else ...[
                    _buildTableSection(),
                    Divider(height: 1, color: _border),
                    _buildDetailsPanelSection(),
                  ],
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDocKpiCard(String title, String value, String subtitle,
      Color color, IconData icon, Color? valueColor, double width) {
    return Container(
      width: width,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _border, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: _isDark ? 0.3 : 0.03),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Row(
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
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: GoogleFonts.inter(
                      fontSize: 11,
                      fontWeight: FontWeight.w500,
                      color: _textSecondary),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
                const SizedBox(height: 2),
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
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            color: _textPrimary,
                            height: 1.1),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: valueColor ?? color),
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

  Widget _buildFiltersSection(double availableWidth) {
    final showWrap = availableWidth < 1250;

    final searchWidget = SizedBox(
      height: 38,
      width: showWrap ? (availableWidth < 600 ? double.infinity : 280) : null,
      child: TextField(
        controller: _docSearchController,
        textAlignVertical: TextAlignVertical.center,
        style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
        decoration: InputDecoration(
          hintText: 'Search documents by name or type...',
          hintStyle: GoogleFonts.inter(fontSize: 12, color: _textSecondary),
          prefixIcon:
              Icon(Icons.search_rounded, size: 18, color: _textSecondary),
          suffixIcon: _docSearchController.text.isNotEmpty
              ? IconButton(
                  icon: Icon(Icons.close_rounded,
                      size: 16, color: _textSecondary),
                  onPressed: () {
                    _docSearchController.clear();
                    setState(() {});
                  },
                )
              : null,
          filled: true,
          fillColor: _inputBg,
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _border),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide(color: _border),
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: const BorderSide(color: Color(0xFF4F46E5), width: 1.5),
          ),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        ),
      ),
    );

    final statusWidget = SizedBox(
      width: showWrap ? (availableWidth < 600 ? double.infinity : 150) : null,
      child: _buildFilterDropdown(
        value: _docStatusFilter,
        items: SystemLookupService.instance.cachedLabels('DOCUMENT_EXPIRY_STATUS', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Valid', 'Expiring Soon', 'Expired']),
        label: 'Status',
        onChanged: (val) {
          setState(() {
            _docStatusFilter = val!;
            _docCurrentPage = 1;
          });
        },
      ),
    );

    final typeWidget = SizedBox(
      width: showWrap ? (availableWidth < 600 ? double.infinity : 150) : null,
      child: _buildFilterDropdown(
        value: _docTypeFilter,
        items: SystemLookupService.instance.cachedLabels('VEHICLE_DOCUMENT_TYPE', platformMode: false, includeAll: true, allLabel: 'All', fallback: const ['Registration', 'Insurance', 'Pollution', 'Fitness', 'Permit', 'Other']),
        label: 'Type',
        onChanged: (val) {
          setState(() {
            _docTypeFilter = val!;
            _docCurrentPage = 1;
          });
        },
      ),
    );

    final vehicleWidget = Container(
      height: 38,
      width: showWrap ? (availableWidth < 600 ? double.infinity : 180) : null,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _border),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: _selectedVehicleFilter,
          isExpanded: true,
          dropdownColor: _cardBg,
          iconEnabledColor: _textSecondary,
          style: GoogleFonts.inter(
              fontSize: 13, color: _textPrimary, fontWeight: FontWeight.w500),
          items: [
            DropdownMenuItem(
                value: 'All',
                child: Text('All Vehicles',
                    style: GoogleFonts.inter(color: _textPrimary))),
            ..._vehicles.map((v) {
              final reg = v['registration_no'] ?? v['bus_number'] ?? 'Vehicle';
              return DropdownMenuItem(
                  value: v['id'].toString(),
                  child:
                      Text(reg, style: GoogleFonts.inter(color: _textPrimary)));
            }),
          ],
          onChanged: (val) {
            setState(() {
              _selectedVehicleFilter = val!;
              _docCurrentPage = 1;
            });
          },
        ),
      ),
    );

    final actionsWidget = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        OutlinedButton.icon(
          onPressed: () => _showAddOrEditDocumentDialog(),
          icon: const Icon(Icons.add_rounded, size: 16),
          label: const Text('Add Document'),
          style: OutlinedButton.styleFrom(
            foregroundColor: _accent,
            side: BorderSide(color: _accent.withValues(alpha: 0.45)),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          ),
        ),
        const SizedBox(width: 8),
        IconButton(
          tooltip: 'Reset filters & refresh documents',
          icon: Icon(Icons.refresh, size: 18, color: _textSecondary),
          onPressed: () {
            setState(() {
              _docSearchController.clear();
              _docStatusFilter = 'All';
              _docTypeFilter = 'All';
              _selectedVehicleFilter = 'All';
              _docCurrentPage = 1;
            });
            _loadAll(showLoading: false);
          },
          style: IconButton.styleFrom(
            side: BorderSide(color: _border),
            shape:
                RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          ),
        ),
      ],
    );

    if (showWrap) {
      return Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: _cardBg,
          border: Border(bottom: BorderSide(color: _border)),
        ),
        child: Wrap(
          spacing: 12,
          runSpacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            searchWidget,
            statusWidget,
            typeWidget,
            vehicleWidget,
            actionsWidget,
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: _cardBg,
        border: Border(bottom: BorderSide(color: _border)),
      ),
      child: Row(
        children: [
          Expanded(flex: 3, child: searchWidget),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: statusWidget),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: typeWidget),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: vehicleWidget),
          const SizedBox(width: 12),
          actionsWidget,
        ],
      ),
    );
  }

  Widget _buildFilterDropdown({
    required String value,
    required List<String> items,
    required String label,
    required ValueChanged<String?> onChanged,
  }) {
    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: _inputBg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: _border),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          value: value,
          isExpanded: true,
          dropdownColor: _cardBg,
          iconEnabledColor: _textSecondary,
          style: GoogleFonts.inter(
              fontSize: 13, color: _textPrimary, fontWeight: FontWeight.w500),
          items: items.map((s) {
            final allLabel = label == 'Status'
                ? 'All Statuses'
                : (label == 'Type' ? 'All Types' : 'All ${label}s');
            return DropdownMenuItem(
                value: s,
                child: Text(s == 'All' ? allLabel : s,
                    style: GoogleFonts.inter(color: _textPrimary)));
          }).toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  Widget _buildTableSection() {
    final filtered = _filteredDocuments;
    final total = filtered.length;
    final totalPages = max(1, (total + _docPageSize - 1) ~/ _docPageSize);
    final safePage = _docCurrentPage.clamp(1, totalPages);
    final startIdx = (safePage - 1) * _docPageSize;
    final endIdx = min(startIdx + _docPageSize, total);
    final paginated =
        startIdx < total ? filtered.sublist(startIdx, endIdx) : <dynamic>[];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) => SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: ConstrainedBox(
              constraints:
                  BoxConstraints(minWidth: max(constraints.maxWidth, 1100.0)),
              child: ResizableDataTable(
                columnSpacing: 16,
                horizontalMargin: 16,
                showCheckboxColumn: false,
                sortColumnIndex: _docSortColIdx,
                sortAscending: _docSortDir == 'ASC',
                headingRowHeight: 46,
                dataRowMinHeight: 64,
                dataRowMaxHeight: 64,
                headingRowColor: WidgetStateProperty.all(_isDark
                    ? const Color(0xFF0F172A)
                    : const Color(0xFFF8FAFC)),
              columns: [
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'document_no', a),
                    label: Text('Document Name',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'document_type', a),
                    label: Text('Document Type',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'bus_number', a),
                    label: Text('Vehicle Number',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'issued_date', a),
                    label: Text('Issue Date',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'expiry_date', a),
                    label: Text('Expiry Date',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'status', a),
                    label: Text('Status',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    onSort: (i, a) => _onSortDocuments(i, 'uploaded_on', a),
                    label: Text('Uploaded On',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
                DataColumn(
                    label: Text('Actions',
                        style: GoogleFonts.inter(
                            fontWeight: FontWeight.bold, color: _textPrimary))),
              ],
              rows: paginated.map((doc) {
                final isSelected = _selectedDocument != null &&
                    _selectedDocument['id'] == doc['id'];
                return DataRow(
                  selected: isSelected,
                  onSelectChanged: (_) {
                    setState(() {
                      _selectedDocument = doc;
                    });
                  },
                  cells: [
                    DataCell(
                      SizedBox(
                        width: 200,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _buildDocIcon(doc['document_type'] ?? 'Other'),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  Text(
                                    doc['document_name'] ??
                                        doc['document_type'] ??
                                        'Document',
                                    style: GoogleFonts.inter(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                        color: _textPrimary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    doc['remarks'] ?? 'RC Book',
                                    style: GoogleFonts.inter(
                                        fontSize: 10, color: _textSecondary),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    DataCell(Text(doc['document_type'] ?? '—',
                        style: GoogleFonts.inter(fontSize: 13))),
                    DataCell(
                      SizedBox(
                        width: 120,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              doc['vehicles']?['registration_no'] ??
                                  doc['vehicles']?['bus_number'] ??
                                  doc['transport_routes']?['registration_no'] ??
                                  doc['transport_routes']?['bus_number'] ??
                                  doc['bus_routes']?['registration_no'] ??
                                  doc['bus_routes']?['bus_number'] ??
                                  '—',
                              style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: _textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              (doc['vehicles']?['vehicle_type'] ??
                                          doc['transport_routes']?['vehicle_type'] ??
                                          doc['bus_routes']?['vehicle_type'] ??
                                          '')
                                      .toString()
                                      .trim()
                                      .isNotEmpty
                                  ? (doc['vehicles']?['vehicle_type'] ??
                                          doc['transport_routes']?['vehicle_type'] ??
                                          doc['bus_routes']?['vehicle_type'])
                                      .toString()
                                  : 'Unassigned',
                              style: GoogleFonts.inter(
                                  fontSize: 10, color: _textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                    DataCell(Text(_formatDate(doc['issued_date']),
                        style: GoogleFonts.inter(fontSize: 13))),
                    DataCell(
                      SizedBox(
                        width: 110,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _formatDate(doc['expiry_date']),
                              style: GoogleFonts.inter(
                                  fontSize: 13,
                                  fontWeight: FontWeight.w600,
                                  color: (doc['status'] == 'Expired' ||
                                          doc['status'] == 'Expiring Soon')
                                      ? _orange
                                      : _textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            if (doc['status'] == 'Expired' ||
                                doc['status'] == 'Expiring Soon')
                              Text(
                                _getDaysLeftText(
                                    doc['expiry_date'], doc['status']),
                                style: GoogleFonts.inter(
                                    fontSize: 10,
                                    fontWeight: FontWeight.bold,
                                    color: doc['status'] == 'Expired'
                                        ? _red
                                        : _orange),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                          ],
                        ),
                      ),
                    ),
                    DataCell(_buildDocStatusBadge(
                        doc['computed_status'] ?? doc['status'] ?? 'Valid')),
                    DataCell(
                      SizedBox(
                        width: 140,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              _formatDate(
                                  doc['uploaded_on'] ?? doc['created_at']),
                              style: GoogleFonts.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: _textPrimary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              'by ${doc['uploaded_by'] ?? "Transport Manager"}',
                              style: GoogleFonts.inter(
                                  fontSize: 10, color: _textSecondary),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ),
                    DataCell(
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            tooltip: 'View Details',
                            icon: const Icon(Icons.remove_red_eye_outlined,
                                size: 18),
                            onPressed: () {
                              setState(() {
                                _selectedDocument = doc;
                              });
                            },
                          ),
                          IconButton(
                            tooltip: 'Edit Document',
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            onPressed: () =>
                                _showAddOrEditDocumentDialog(existingDoc: doc),
                          ),
                          IconButton(
                            tooltip: 'Delete Document',
                            icon: const Icon(Icons.delete_outline,
                                size: 18, color: _red),
                            onPressed: () => _deleteDocument(doc['id']),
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

        // Pagination footer
        AppPaginationBar(
          currentPage: _docCurrentPage,
          totalItems: total,
          pageSize: _docPageSize,
          pageSizes: const [5, 10, 20, 50],
          itemLabel: 'documents',
          showContainer: false,
          surfaceColor: _cardBg,
          accentColor: _accent,
          padding: const EdgeInsets.all(14),
          onPageChanged: (page) => setState(() => _docCurrentPage = page),
          onPageSizeChanged: (val) => setState(() {
            _docPageSize = val;
            _docCurrentPage = 1;
          }),
        ),
      ],
    );
  }

  Widget _buildDetailsPanelSection() {
    if (_selectedDocument == null) {
      return Container(
        height: 400,
        alignment: Alignment.center,
        child: Text('Select a document to view details',
            style: GoogleFonts.inter(color: _textSecondary)),
      );
    }

    final doc = _selectedDocument;

    return Container(
      padding: const EdgeInsets.all(16),
      color: _cardBg,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('Document Details',
                  style: GoogleFonts.inter(
                      fontSize: 16,
                      fontWeight: FontWeight.bold,
                      color: _textPrimary)),
            ],
          ),
          const SizedBox(height: 16),
          _buildMockDocumentPreview(doc),
          const SizedBox(height: 16),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  onPressed: () async {
                    final rawUrl = doc['document_url'] as String?;
                    final url = AppConfig.resolveUrl(rawUrl);
                    if (url.isNotEmpty) {
                      final uri = Uri.parse(url);
                      try {
                        await launchUrl(uri,
                            mode: LaunchMode.externalApplication);
                      } catch (_) {
                        if (mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Could not open document link.'),
                              backgroundColor: Colors.red,
                            ),
                          );
                        }
                      }
                    } else {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'No file attachment found for this document.'),
                            backgroundColor: Colors.orange,
                          ),
                        );
                      }
                    }
                  },
                  icon: const Icon(Icons.download, size: 16),
                  label: const Text('Download'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                    padding: const EdgeInsets.symmetric(vertical: 12),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: () => _showAddOrEditDocumentDialog(existingDoc: doc),
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
                style: OutlinedButton.styleFrom(
                  foregroundColor: _accent,
                  side: BorderSide(color: _accent),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                  padding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 12),
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _buildDocDetailRow('Document Type', doc['document_type'] ?? '—'),
          _buildDocDetailRow('Document No.', doc['document_no'] ?? '—'),
          _buildDocDetailRow(
              'Vehicle Number',
              doc['vehicles']?['registration_no'] ??
                  doc['vehicles']?['bus_number'] ??
                  doc['transport_routes']?['registration_no'] ??
                  doc['transport_routes']?['bus_number'] ??
                  doc['bus_routes']?['registration_no'] ??
                  doc['bus_routes']?['bus_number'] ??
                  '—'),
          _buildDocDetailRow(
              'Vehicle Category',
              ((doc['vehicles']?['vehicle_type'] ??
                          doc['transport_routes']?['vehicle_type'] ??
                          doc['bus_routes']?['vehicle_type'] ??
                          '')
                      .toString()
                      .trim()
                      .isNotEmpty)
                  ? (doc['vehicles']?['vehicle_type'] ??
                          doc['transport_routes']?['vehicle_type'] ??
                          doc['bus_routes']?['vehicle_type'])
                      .toString()
                  : 'Unassigned'),
          _buildDocDetailRow('Issue Date', _formatDate(doc['issued_date'])),
          _buildDocDetailRow(
            'Expiry Date',
            _formatDate(doc['expiry_date']),
            suffix:
                (doc['status'] == 'Expired' || doc['status'] == 'Expiring Soon')
                    ? _getDaysLeftText(doc['expiry_date'], doc['status'])
                    : null,
            suffixColor: doc['status'] == 'Expired' ? _red : _orange,
          ),
          _buildDocDetailRow('Policy Number', doc['policy_no'] ?? '—'),
          _buildDocDetailRow('Insurance Provider', doc['provider'] ?? '—'),
          _buildDocDetailRow('Uploaded On',
              _formatDate(doc['uploaded_on'] ?? doc['created_at'])),
          _buildDocDetailRow('Uploaded By', doc['uploaded_by'] ?? '—'),
          _buildDocDetailRow('Remarks', doc['remarks'] ?? '—'),
          const SizedBox(height: 24),
          Text('Quick Actions',
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
          const SizedBox(height: 12),
          _buildQuickActionButton(Icons.file_upload_outlined, 'Upload New Document',
              () => _showAddOrEditDocumentDialog()),
          const SizedBox(height: 8),
          _buildQuickActionButton(
              Icons.history_outlined, 'View Vehicle Document History', () {
            final vDocs = _documents
                .where((d) =>
                    d['vehicle_id']?.toString() ==
                    doc['vehicle_id']?.toString())
                .toList();
            showDialog(
              context: context,
              builder: (ctx) => AlertDialog(
                insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
                title: Text('Vehicle Document History',
                    style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
                content: SizedBox(
                  width: min(440.0, MediaQuery.sizeOf(ctx).width - 80),
                  child: vDocs.isEmpty
                      ? const Text('No history records found for this vehicle.')
                      : Column(
                          mainAxisSize: MainAxisSize.min,
                          children: vDocs
                              .map((d) => ListTile(
                                    dense: true,
                                    contentPadding: EdgeInsets.zero,
                                    leading: _buildDocIcon(
                                        d['document_type'] ?? 'Other'),
                                    title: Text(
                                        d['document_name'] ??
                                            d['document_type'] ??
                                            'Document',
                                        style: GoogleFonts.inter(
                                            fontWeight: FontWeight.w600,
                                            fontSize: 13)),
                                    subtitle: Text(
                                        'No: ${d['document_no'] ?? '—'} · Exp: ${_formatDate(d['expiry_date'])}',
                                        style: GoogleFonts.inter(fontSize: 11)),
                                    trailing: _buildDocStatusBadge(
                                        d['computed_status'] ??
                                            d['status'] ??
                                            'Valid'),
                                  ))
                              .toList(),
                        ),
                ),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text('Close')),
                ],
              ),
            );
          }),
          const SizedBox(height: 8),
          _buildQuickActionButton(
              Icons.edit_calendar_outlined, 'Renew / Edit Expiry Date',
              () => _showAddOrEditDocumentDialog(existingDoc: doc)),
        ],
      ),
    );
  }

  Widget _buildDocDetailRow(String label, String value,
      {String? suffix, Color? suffixColor}) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            flex: 4,
            child: Text(label,
                style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          ),
          Expanded(
            flex: 6,
            child: Wrap(
              children: [
                Text(value,
                    style: GoogleFonts.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: _textPrimary)),
                if (suffix != null) ...[
                  const SizedBox(width: 4),
                  Text(suffix,
                      style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.bold,
                          color: suffixColor ?? _orange)),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildQuickActionButton(
      IconData icon, String label, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
          border: Border.all(color: _border),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          children: [
            Icon(icon, size: 18, color: _accent),
            const SizedBox(width: 12),
            Text(label,
                style: GoogleFonts.inter(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: _textPrimary)),
            const Spacer(),
            Icon(Icons.arrow_forward_ios, size: 12, color: _textSecondary),
          ],
        ),
      ),
    );
  }

  Widget _buildMockDocumentPreview(dynamic doc) {
    final docUrl = AppConfig.resolveUrl(doc['document_url']?.toString());
    if (docUrl.isNotEmpty) {
      final lowerUrl = docUrl.toLowerCase();
      final isImage = lowerUrl.contains('.jpg') ||
          lowerUrl.contains('.png') ||
          lowerUrl.contains('.jpeg') ||
          lowerUrl.contains('.webp') ||
          lowerUrl.contains('.gif') ||
          lowerUrl.contains('/storage/v1/object/');
      if (isImage) {
        return Container(
          height: 180,
          width: double.infinity,
          decoration: BoxDecoration(
            color: _isDark ? const Color(0xFF0F172A) : Colors.white,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: _border),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.05),
                blurRadius: 10,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.network(
              docUrl,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) {
                return _buildFallbackMockPreview(doc);
              },
            ),
          ),
        );
      }
    }
    return _buildFallbackMockPreview(doc);
  }

  Widget _buildFallbackMockPreview(dynamic doc) {
    final docType = (doc['document_type'] ?? 'Other').toString().toLowerCase();

    Color primaryColor = const Color(0xFF4F46E5);
    String headerText = "OFFICIAL DOCUMENT";
    String subText =
        doc['document_name'] ?? doc['document_no'] ?? 'CERTIFICATE';

    if (docType.contains('insurance')) {
      primaryColor = const Color(0xFF1E3A8A);
      headerText = (doc['issuing_authority']?.toString().isNotEmpty == true)
          ? doc['issuing_authority'].toString().toUpperCase()
          : "VEHICLE INSURANCE AUTHORITY";
      subText = "MOTOR INSURANCE POLICY";
    } else if (docType.contains('registration') || docType.contains('rc')) {
      primaryColor = const Color(0xFF065F46);
      headerText = "REGIONAL TRANSPORT OFFICE";
      subText = "REGISTRATION CERTIFICATE (FORM 23)";
    } else if (docType.contains('pollution') || docType.contains('puc')) {
      primaryColor = const Color(0xFF9D174D);
      headerText = "POLLUTION UNDER CONTROL";
      subText = "PUC CERTIFICATE";
    } else if (docType.contains('fitness')) {
      primaryColor = const Color(0xFF9A3412);
      headerText = "TRANSPORT DEPARTMENT";
      subText = "CERTIFICATE OF FITNESS";
    } else if (docType.contains('permit')) {
      primaryColor = const Color(0xFF0369A1);
      headerText = "STATE TRANSPORT AUTHORITY";
      subText = "NATIONAL PERMIT CERTIFICATE";
    }

    return Container(
      height: 180,
      width: double.infinity,
      decoration: BoxDecoration(
        color: _isDark ? const Color(0xFF0F172A) : Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _border),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.05),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Stack(
        children: [
          Container(
            height: 10,
            decoration: BoxDecoration(
              color: primaryColor,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(8),
                topRight: Radius.circular(8),
              ),
            ),
          ),
          Padding(
            padding:
                const EdgeInsets.only(top: 20, left: 16, right: 16, bottom: 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            headerText,
                            style: GoogleFonts.inter(
                              fontSize: 9,
                              fontWeight: FontWeight.w800,
                              color: primaryColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            subText,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              fontWeight: FontWeight.bold,
                              color: const Color(0xFF1E293B),
                            ),
                          ),
                        ],
                      ),
                    ),
                    Icon(
                      Icons.verified_user,
                      size: 24,
                      color: primaryColor.withValues(alpha: 0.8),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                const Divider(height: 1, color: Color(0xFFE2E8F0)),
                const SizedBox(height: 12),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildMockTextColumn(
                        "DOC NO", doc['document_no'] ?? "RC-UP16-99218"),
                    _buildMockTextColumn(
                        "VEHICLE NO",
                        doc['transport_routes']?['registration_no'] ??
                            doc['transport_routes']?['bus_number'] ??
                            doc['bus_routes']?['registration_no'] ??
                            doc['bus_routes']?['bus_number'] ??
                            "UP16 ET 1234"),
                  ],
                ),
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    _buildMockTextColumn(
                        "EXPIRY DATE", _formatDate(doc['expiry_date'])),
                    _buildMockTextColumn("STATUS", doc['status'] ?? "Valid"),
                  ],
                ),
                const Spacer(),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Container(
                      width: 50,
                      height: 4,
                      color: const Color(0xFFCBD5E1),
                    ),
                    Container(
                      width: 20,
                      height: 20,
                      decoration: BoxDecoration(
                        border: Border.all(
                            color: primaryColor.withValues(alpha: 0.5)),
                        borderRadius: BorderRadius.circular(2),
                      ),
                      child:
                          Icon(Icons.qr_code_2, size: 16, color: primaryColor),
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

  Widget _buildMockTextColumn(String label, String value) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: GoogleFonts.inter(
              fontSize: 7,
              fontWeight: FontWeight.bold,
              color: const Color(0xFF94A3B8)),
        ),
        const SizedBox(height: 1),
        Text(
          value,
          style: GoogleFonts.inter(
              fontSize: 9,
              fontWeight: FontWeight.w600,
              color: const Color(0xFF334155)),
        ),
      ],
    );
  }

  Widget _buildDocIcon(String type) {
    IconData icon;
    Color color;
    switch (type.toLowerCase()) {
      case 'registration':
        icon = Icons.picture_as_pdf;
        color = _red;
        break;
      case 'insurance':
        icon = Icons.picture_as_pdf;
        color = _blue;
        break;
      case 'pollution':
        icon = Icons.picture_as_pdf;
        color = _green;
        break;
      case 'fitness':
        icon = Icons.picture_as_pdf;
        color = _orange;
        break;
      case 'permit':
        icon = Icons.picture_as_pdf;
        color = _accent;
        break;
      default:
        icon = Icons.image;
        color = _gray;
    }
    return Container(
      padding: const EdgeInsets.all(6),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(4),
      ),
      child: Icon(icon, color: color, size: 16),
    );
  }

  Widget _buildDocStatusBadge(String status) {
    Color color;
    Color bg;

    switch (status.toLowerCase()) {
      case 'valid':
        color = _green;
        bg = _green.withValues(alpha: 0.1);
        break;
      case 'permanent':
        color = Colors.teal;
        bg = Colors.teal.withValues(alpha: 0.1);
        break;
      case 'expiring soon':
      case 'expiring_soon':
        color = _orange;
        bg = _orange.withValues(alpha: 0.1);
        break;
      case 'expiring today':
      case 'expiring_today':
        color = _red;
        bg = _red.withValues(alpha: 0.1);
        break;
      case 'expired':
        color = _red;
        bg = _red.withValues(alpha: 0.1);
        break;
      default:
        color = _gray;
        bg = _gray.withValues(alpha: 0.1);
        status = 'N/A';
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        status.toUpperCase(),
        style: GoogleFonts.inter(
            fontSize: 10, color: color, fontWeight: FontWeight.bold),
      ),
    );
  }

  Future<void> _deleteDocument(dynamic docId) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        title: const Text('Delete Document'),
        content: const Text('Are you sure you want to delete this document?'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancel')),
          TextButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Delete', style: TextStyle(color: Colors.red))),
        ],
      ),
    );

    if (confirm == true) {
      try {
        await ApiService().delete('/transport/documents/$docId');
        if (_selectedDocument != null && _selectedDocument['id'] == docId) {
          setState(() => _selectedDocument = null);
        }
        await _loadAll();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
                content: Text('Document deleted successfully'),
                backgroundColor: Colors.green),
          );
        }
      } catch (e) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
                content: Text('Failed to delete document: $e'),
                backgroundColor: Colors.red),
          );
        }
      }
    }
  }

  String _formatDate(String? dateStr) {
    if (dateStr == null || dateStr.isEmpty) return '—';
    return DateFormatter.formatDate(dateStr, fallback: dateStr);
  }

  String _getDaysLeftText(String? expiryStr, String status) {
    if (expiryStr == null || expiryStr.isEmpty) return '';
    try {
      final expiry = DateTime.parse(expiryStr);
      final today = DateTime.now();
      final diff = expiry
          .difference(DateTime(today.year, today.month, today.day))
          .inDays;
      if (diff < 0) {
        return '(${diff.abs()} Days Ago)';
      } else if (diff == 0) {
        return '(Today)';
      } else {
        return '($diff Days Left)';
      }
    } catch (_) {
      return '';
    }
  }

  void _showAddDocumentDialog([dynamic initialVehicle]) =>
      _showAddOrEditDocumentDialog(initialVehicle: initialVehicle);

  void _showAddOrEditDocumentDialog({
    dynamic initialVehicle,
    dynamic existingDoc,
  }) {
    final isEdit = existingDoc != null;
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController(
        text: existingDoc?['document_name']?.toString() ?? '');
    final noCtrl = TextEditingController(
        text: existingDoc?['document_no']?.toString() ?? '');
    final remarksCtrl =
        TextEditingController(text: existingDoc?['remarks']?.toString() ?? '');
    final policyCtrl = TextEditingController(
        text: existingDoc?['policy_no']?.toString() ?? '');
    final providerCtrl =
        TextEditingController(text: existingDoc?['provider']?.toString() ?? '');

    String? selectedVehicleId = (existingDoc?['vehicle_id'] ??
            (initialVehicle != null
                ? initialVehicle['id']
                : _selectedVehicle?['id']))
        ?.toString();
    if ((selectedVehicleId == null || selectedVehicleId.isEmpty) &&
        _vehicles.isNotEmpty) {
      selectedVehicleId = _vehicles.first['id']?.toString();
    }
    const allowedDocTypes = [
      'Registration',
      'Insurance',
      'Pollution',
      'Fitness',
      'Permit',
      'Other'
    ];
    final existingType = existingDoc?['document_type']?.toString() ?? 'Registration';
    String docType =
        allowedDocTypes.contains(existingType) ? existingType : 'Other';
    const allowedStatuses = ['Valid', 'Expiring Soon', 'Expired'];
    final existingStatus = existingDoc?['status']?.toString() ?? 'Valid';
    String status =
        allowedStatuses.contains(existingStatus) ? existingStatus : 'Valid';

    DateTime issuedDate = DateTime.tryParse(
            existingDoc?['issued_date']?.toString() ?? '') ??
        DateTime.now().subtract(const Duration(days: 30));
    DateTime expiryDate = DateTime.tryParse(
            existingDoc?['expiry_date']?.toString() ?? '') ??
        DateTime.now().add(const Duration(days: 335));
    String? existingUrl = existingDoc?['document_url']?.toString();

    // File picker state
    PlatformFile? pickedFile;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            Future<void> selectIssuedDate() async {
              final picked = await showDatePicker(
                context: context,
                initialDate: issuedDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) {
                setDialogState(() => issuedDate = picked);
              }
            }

            Future<void> selectExpiryDate() async {
              final picked = await showDatePicker(
                context: context,
                initialDate: expiryDate,
                firstDate: DateTime(2000),
                lastDate: DateTime(2100),
              );
              if (picked != null) {
                setDialogState(() => expiryDate = picked);
              }
            }

            Future<void> pickFile() async {
              try {
                final result = await FilePicker.platform.pickFiles(
                  type: FileType.custom,
                  allowedExtensions: ['pdf', 'png', 'jpg', 'jpeg', 'webp'],
                  withData: true,
                );
                if (result != null && result.files.isNotEmpty) {
                  setDialogState(() {
                    pickedFile = result.files.first;
                  });
                }
              } catch (_) {}
            }

            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
              title: Text(isEdit ? 'Edit Vehicle Document' : 'Upload Document',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(500.0, MediaQuery.sizeOf(context).width - 80),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  clipBehavior: Clip.hardEdge,
                  child: Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: selectedVehicleId,
                          decoration: const InputDecoration(
                              labelText: 'Select Vehicle'),
                          items: _vehicles.map((v) {
                            final reg = v['registration_no'] ??
                                v['bus_number'] ??
                                'Vehicle';
                            return DropdownMenuItem(
                                value: v['id'].toString(), child: Text(reg));
                          }).toList(),
                          onChanged: (val) =>
                              setDialogState(() => selectedVehicleId = val),
                          validator: (val) => val == null ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: docType,
                          decoration:
                              const InputDecoration(labelText: 'Document Type'),
                          items: SystemLookupService.instance.cachedLabels('VEHICLE_DOCUMENT_TYPE', platformMode: false, fallback: const ['Registration', 'Insurance', 'Pollution', 'Fitness', 'Permit', 'Other'])
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => docType = val!),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Document Name',
                              hintText: 'e.g. Registration Certificate'),
                          validator: (val) =>
                              val == null || val.isEmpty ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: noCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Document Number',
                              hintText: 'e.g. RC-UP16-1234'),
                          validator: (val) =>
                              val == null || val.isEmpty ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: InkWell(
                                onTap: selectIssuedDate,
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                      labelText: 'Issue Date'),
                                  child: Text(DateFormatter.formatDate(issuedDate)),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: InkWell(
                                onTap: selectExpiryDate,
                                child: InputDecorator(
                                  decoration: const InputDecoration(
                                      labelText: 'Expiry Date'),
                                  child: Text(DateFormatter.formatDate(expiryDate)),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: status,
                          decoration:
                              const InputDecoration(labelText: 'Status'),
                          items: SystemLookupService.instance.cachedLabels('DOCUMENT_EXPIRY_STATUS', platformMode: false, fallback: const ['Valid', 'Expiring Soon', 'Expired'])
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => status = val!),
                        ),
                        const SizedBox(height: 12),
                        if (docType == 'Insurance') ...[
                          TextFormField(
                            controller: policyCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Policy Number',
                                hintText: 'e.g. POL-123456'),
                            validator: (val) =>
                                val == null || val.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 12),
                          TextFormField(
                            controller: providerCtrl,
                            decoration: const InputDecoration(
                                labelText: 'Insurance Provider',
                                hintText: 'e.g. HDFC ERGO'),
                            validator: (val) =>
                                val == null || val.isEmpty ? 'Required' : null,
                          ),
                          const SizedBox(height: 12),
                        ],
                        TextFormField(
                          controller: remarksCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Remarks / Subtitle',
                              hintText: 'e.g. RC Book'),
                        ),
                        const SizedBox(height: 16),
                        Text('Document File Attachment',
                            style: GoogleFonts.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.bold,
                                color: _textSecondary)),
                        const SizedBox(height: 8),
                        Row(
                          children: [
                            ElevatedButton.icon(
                              onPressed: pickFile,
                              icon: const Icon(Icons.attach_file, size: 16),
                              label: const Text('Attach File'),
                              style: ElevatedButton.styleFrom(
                                backgroundColor: _accent.withValues(alpha: 0.1),
                                foregroundColor: _accent,
                                elevation: 0,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(
                                pickedFile != null
                                    ? pickedFile!.name
                                    : (existingUrl != null &&
                                            existingUrl.isNotEmpty
                                        ? 'Existing attachment linked (upload to replace)'
                                        : 'No file chosen'),
                                style: GoogleFonts.inter(
                                    fontSize: 12, color: _textSecondary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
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
                      final messenger = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      try {
                        String? fileUrl = existingUrl;
                        if (pickedFile != null && pickedFile!.bytes != null) {
                          final uploadResponse =
                              await ApiService().multipartPostBytes(
                            '/transport/documents/upload',
                            pickedFile!.bytes!,
                            pickedFile!.name,
                            'file',
                          );
                          if (uploadResponse['success'] == true) {
                            fileUrl = uploadResponse['data']?['url'] as String?;
                          }
                        }

                        final data = {
                          "vehicle_id": selectedVehicleId,
                          "document_type": docType,
                          "document_name": nameCtrl.text,
                          "document_no": noCtrl.text,
                          "issued_date":
                              DateFormat('yyyy-MM-dd').format(issuedDate),
                          "expiry_date":
                              DateFormat('yyyy-MM-dd').format(expiryDate),
                          "status": status,
                          "remarks": remarksCtrl.text.isEmpty
                              ? null
                              : remarksCtrl.text,
                          "policy_no":
                              docType == 'Insurance' ? policyCtrl.text : null,
                          "provider":
                              docType == 'Insurance' ? providerCtrl.text : null,
                          "uploaded_by": "Transport Manager",
                          if (fileUrl != null && fileUrl.isNotEmpty)
                            "document_url": fileUrl,
                        };
                        if (isEdit) {
                          await ApiService().put(
                              '/transport/documents/${existingDoc['id']}',
                              data);
                        } else {
                          await ApiService().post('/transport/documents', data);
                        }
                        try {
                          final docRes = await ApiService()
                              .get('/transport/documents', useCache: false);
                          final docRaw = docRes['data'];
                          if (mounted) {
                            setState(() {
                              _documents = (docRaw is List) ? docRaw : [];
                              if (isEdit) {
                                final updated = _documents
                                    .where(
                                        (d) => d['id'] == existingDoc['id'])
                                    .firstOrNull;
                                if (updated != null) {
                                  _selectedDocument = updated;
                                }
                              }
                            });
                          }
                        } catch (_) {}
                        _loadAll();
                        messenger.showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Document updated successfully'
                                  : 'Document uploaded successfully'),
                              backgroundColor: Colors.green),
                        );
                      } catch (e) {
                        messenger.showSnackBar(
                          SnackBar(
                              content: Text(isEdit
                                  ? 'Failed to update document: $e'
                                  : 'Failed to upload document: $e'),
                              backgroundColor: Colors.red),
                        );
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: Text(isEdit ? 'Save Changes' : 'Upload'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  // ═══════════════════ Dialogs & Actions ═══════════════════
  void _showAddVehicleDialog() {
    final formKey = GlobalKey<FormState>();
    final busNumCtrl = TextEditingController();
    final regNumCtrl = TextEditingController();
    final driverNameCtrl = TextEditingController();
    final driverPhoneCtrl = TextEditingController();
    final routeNameCtrl = TextEditingController();
    final modelCtrl = TextEditingController();
    final mfgYearCtrl = TextEditingController();
    final capacityCtrl = TextEditingController(text: '52');
    final chassisCtrl = TextEditingController();
    final engineCtrl = TextEditingController();
    final colorCtrl = TextEditingController();
    final pucCtrl = TextEditingController();
    final permitCtrl = TextEditingController();

    final luggageCtrl = TextEditingController();
    final fuelTankCtrl = TextEditingController();
    final odoCtrl = TextEditingController();
    final firstAidCtrl = TextEditingController();
    final fireExtCtrl = TextEditingController();
    final lastServicedCtrl = TextEditingController();

    final vehicleTypeList = ['Unassigned', ..._dynamicCategoryOptions];
    String vehicleType = _dynamicCategoryOptions.isNotEmpty
        ? _dynamicCategoryOptions.first
        : 'Unassigned';
    String fuelType = 'Diesel';
    String liveStatus = 'offline';
    String status = 'Active';

    String selectedDriverId = 'none';
    String transmission = 'Manual';
    String speedGovernor = 'Fitted (Max 60 km/h)';
    String cctvInstalled = '4 HD Cameras (Active)';
    String panicButton = 'Installed & Working';
    String ownershipType = 'Institute Owned';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 640),
              title: Text('Add New Vehicle',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(600.0, MediaQuery.sizeOf(context).width - 80),
                height: (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom -
                        160)
                    .clamp(220.0, 620.0),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  clipBehavior: Clip.hardEdge,
                  child: Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: busNumCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Bus Number',
                                    hintText: 'e.g. UP16 ET 1234'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: regNumCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Registration No.',
                                    hintText: 'e.g. UP16 ET 1234'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: vehicleType,
                          decoration: const InputDecoration(
                              labelText: 'Vehicle Category / Type'),
                          items: vehicleTypeList
                              .toSet()
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => vehicleType = val!),
                        ),
                        const SizedBox(height: 6),
                        Builder(
                          builder: (context) {
                            final cat = _categories.firstWhere(
                              (c) =>
                                  (c['name'] ?? '')
                                          .toString()
                                          .toLowerCase()
                                          .trim() ==
                                      vehicleType.toLowerCase().trim() ||
                                  (c['category_code'] ?? '')
                                          .toString()
                                          .toLowerCase()
                                          .trim() ==
                                      vehicleType.toLowerCase().trim() ||
                                  (c['id'] ?? '').toString() == vehicleType,
                              orElse: () => null,
                            );
                            final fuel = cat?['fuel_type'] ?? 'Diesel';
                            final cap = cat?['capacity'] ?? 52;
                            final trans = cat?['transmission'] ?? 'Manual';
                            final lug = cat?['luggage_capacity'] ?? '500 L';
                            return Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: _accent.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: _accent.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.auto_awesome,
                                      size: 16, color: _accent),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Category Specs (Auto-Inherited): $fuel  •  $cap Seats  •  $trans  •  Luggage: $lug',
                                      style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _accent),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: Builder(
                                builder: (_) {
                                  final liveOpts = SystemLookupService.instance.cachedOptions(
                                    'VEHICLE_LIVE_STATUS',
                                    platformMode: false,
                                    fallback: const [
                                      SystemLookupOption(code: 'on_route', label: 'On Route'),
                                      SystemLookupOption(code: 'at_stop', label: 'At Stop'),
                                      SystemLookupOption(code: 'at_institute', label: 'Arrived at Campus'),
                                      SystemLookupOption(code: 'returning', label: 'Returning'),
                                      SystemLookupOption(code: 'delayed', label: 'Delayed'),
                                      SystemLookupOption(code: 'idle', label: 'Idle'),
                                      SystemLookupOption(code: 'in_maintenance', label: 'In Maintenance'),
                                      SystemLookupOption(code: 'offline', label: 'Offline'),
                                    ],
                                  );
                                  final liveVal = liveOpts.any((o) => o.code == liveStatus)
                                      ? liveStatus
                                      : liveOpts.first.code;
                                  return AppSearchableDropdownFormField<
                                      String>.fromMenuItems(
                                    initialValue: liveVal,
                                    decoration: const InputDecoration(
                                        labelText: 'Live Status'),
                                    items: liveOpts
                                        .map((s) => DropdownMenuItem(
                                            value: s.code, child: Text(s.label)))
                                        .toList(),
                                    onChanged: (val) =>
                                        setDialogState(() => liveStatus = val ?? liveVal),
                                  );
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: status,
                                decoration:
                                    const InputDecoration(labelText: 'Status'),
                                items: SystemLookupService.instance.cachedLabels('VEHICLE_STATUS', platformMode: false, fallback: const ['Active', 'Inactive', 'In Maintenance'])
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
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: chassisCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Chassis No.'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: engineCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Engine No.'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: modelCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Model / Make'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: mfgYearCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'Mfg Year',
                                  suffixIcon: Icon(
                                      Icons.calendar_today_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final curYear =
                                      int.tryParse(mfgYearCtrl.text) ??
                                          DateTime.now().year;
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: DateTime(curYear),
                                    firstDate: DateTime(1980),
                                    lastDate: DateTime(2100),
                                    initialDatePickerMode: DatePickerMode.year,
                                  );
                                  if (picked != null) {
                                    setDialogState(() =>
                                        mfgYearCtrl.text = '${picked.year}');
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: colorCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Color'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: pucCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'PUC No.'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: permitCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Permit No.'),
                        ),
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 8),
                        Text('Technical & Vehicle Specs',
                            style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _accent)),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: fuelTankCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Fuel Tank Capacity'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: odoCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Odometer Reading (km)'),
                                keyboardType: TextInputType.number,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: speedGovernor,
                                decoration: const InputDecoration(
                                    labelText: 'Speed Governor'),
                                items: SystemLookupService.instance.cachedLabels('SPEED_GOVERNOR_STATUS', platformMode: false, fallback: const ['Fitted (Max 60 km/h)', 'Not Fitted'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => speedGovernor = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: cctvInstalled,
                                decoration: const InputDecoration(
                                    labelText: 'CCTV Cameras'),
                                items: SystemLookupService.instance.cachedLabels('CCTV_STATUS', platformMode: false, fallback: const ['4 HD Cameras (Active)', 'Installed', 'Not Installed'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => cctvInstalled = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: panicButton,
                                decoration: const InputDecoration(
                                    labelText: 'Emergency SOS Button'),
                                items: SystemLookupService.instance.cachedLabels('GPS_TRACKER_STATUS', platformMode: false, fallback: const ['Installed & Working', 'Not Installed'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => panicButton = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: ownershipType,
                                decoration: const InputDecoration(
                                    labelText: 'Ownership Type'),
                                items: SystemLookupService.instance.cachedLabels('OWNERSHIP_TYPE', platformMode: false, fallback: const ['Institute Owned', 'Leased', 'Contracted'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => ownershipType = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: firstAidCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'First Aid Kit Expiry',
                                  hintText: 'YYYY-MM-DD',
                                  suffixIcon: Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final cur =
                                      DateTime.tryParse(firstAidCtrl.text) ??
                                          DateTime.now();
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: cur,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (picked != null) {
                                    setDialogState(() {
                                      firstAidCtrl.text =
                                          "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: fireExtCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'Fire Extinguisher Expiry',
                                  hintText: 'YYYY-MM-DD',
                                  suffixIcon: Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final cur =
                                      DateTime.tryParse(fireExtCtrl.text) ??
                                          DateTime.now();
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: cur,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (picked != null) {
                                    setDialogState(() {
                                      fireExtCtrl.text =
                                          "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                                    });
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: lastServicedCtrl,
                          readOnly: true,
                          decoration: const InputDecoration(
                            labelText: 'Last Serviced Date',
                            hintText: 'YYYY-MM-DD',
                            suffixIcon:
                                Icon(Icons.calendar_month_outlined, size: 18),
                          ),
                          onTap: () async {
                            final cur =
                                DateTime.tryParse(lastServicedCtrl.text) ??
                                    DateTime.now();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: cur,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null) {
                              setDialogState(() {
                                lastServicedCtrl.text =
                                    "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                              });
                            }
                          },
                        ),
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
                    if (formKey.currentState!.validate()) {
                      try {
                        final matchedCat = _categories
                            .where((c) =>
                                (c['name'] ?? '')
                                    .toString()
                                    .toLowerCase()
                                    .trim() ==
                                vehicleType.toLowerCase().trim())
                            .firstOrNull;
                        final payload = <String, dynamic>{
                          'bus_number': busNumCtrl.text,
                          'registration_no': regNumCtrl.text,
                          if (vehicleType != 'Unassigned')
                            'vehicle_type': vehicleType,
                          if (matchedCat != null && matchedCat['id'] != null)
                            'category_id': matchedCat['id'],
                          'fuel_type': fuelType,
                          'live_status': liveStatus,
                          'status': status,
                          'total_capacity':
                              int.tryParse(capacityCtrl.text) ?? 52,
                        };
                        if (selectedDriverId != 'none') {
                          payload['driver_id'] = selectedDriverId;
                          if (driverNameCtrl.text.isNotEmpty) {
                            payload['driver_name'] = driverNameCtrl.text;
                          }
                          if (driverPhoneCtrl.text.isNotEmpty) {
                            payload['driver_phone'] = driverPhoneCtrl.text;
                          }
                        }
                        if (routeNameCtrl.text.isNotEmpty) {
                          payload['route_name'] = routeNameCtrl.text;
                        }
                        if (chassisCtrl.text.isNotEmpty) {
                          payload['chassis_no'] = chassisCtrl.text;
                        }
                        if (engineCtrl.text.isNotEmpty) {
                          payload['engine_no'] = engineCtrl.text;
                        }
                        if (modelCtrl.text.isNotEmpty) {
                          payload['model'] = modelCtrl.text;
                        }
                        if (mfgYearCtrl.text.isNotEmpty) {
                          payload['year_of_mfg'] =
                              int.tryParse(mfgYearCtrl.text);
                        }
                        if (colorCtrl.text.isNotEmpty) {
                          payload['color'] = colorCtrl.text;
                        }
                        if (pucCtrl.text.isNotEmpty) {
                          payload['puc_no'] = pucCtrl.text;
                        }
                        if (permitCtrl.text.isNotEmpty) {
                          payload['permit_no'] = permitCtrl.text;
                        }
                        if (luggageCtrl.text.isNotEmpty) {
                          payload['luggage_capacity'] = luggageCtrl.text;
                        }
                        if (fuelTankCtrl.text.isNotEmpty) {
                          payload['fuel_tank_capacity'] = fuelTankCtrl.text;
                        }
                        payload['transmission'] = transmission;
                        if (odoCtrl.text.isNotEmpty) {
                          payload['odometer_km'] = int.tryParse(odoCtrl.text);
                        }
                        payload['speed_governor'] = speedGovernor;
                        payload['cctv_installed'] = cctvInstalled;
                        payload['panic_button'] = panicButton;
                        if (firstAidCtrl.text.isNotEmpty) {
                          payload['first_aid_expiry'] = firstAidCtrl.text;
                        }
                        if (fireExtCtrl.text.isNotEmpty) {
                          payload['fire_extinguisher_expiry'] =
                              fireExtCtrl.text;
                        }
                        if (lastServicedCtrl.text.isNotEmpty) {
                          payload['last_serviced_date'] = lastServicedCtrl.text;
                        }
                        payload['ownership_type'] = ownershipType;
                        // Remove any null values
                        payload.removeWhere((k, v) => v == null);
                        await ApiService().post('/transport/vehicles', payload);
                        _loadAll();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('Error: $e')));
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showEditVehicleDialog(dynamic v) {
    final formKey = GlobalKey<FormState>();
    final busNumCtrl = TextEditingController(text: v['bus_number']);
    final regNumCtrl = TextEditingController(text: v['registration_no']);
    final driverNameCtrl = TextEditingController(text: v['driver_name']);
    final driverPhoneCtrl = TextEditingController(text: v['driver_phone']);
    final routeNameCtrl = TextEditingController(text: v['route_name']);
    final modelCtrl = TextEditingController(text: v['model']);
    final mfgYearCtrl = TextEditingController(
        text: v['year_of_mfg'] != null ? '${v['year_of_mfg']}' : '');
    final capacityCtrl =
        TextEditingController(text: '${v['total_capacity'] ?? 52}');
    final chassisCtrl = TextEditingController(text: v['chassis_no']);
    final engineCtrl = TextEditingController(text: v['engine_no']);
    final colorCtrl = TextEditingController(text: v['color']);
    final pucCtrl = TextEditingController(text: v['puc_no']);
    final permitCtrl = TextEditingController(text: v['permit_no']);

    final luggageCtrl =
        TextEditingController(text: v['luggage_capacity'] ?? '');
    final fuelTankCtrl =
        TextEditingController(text: v['fuel_tank_capacity'] ?? '');
    final odoCtrl = TextEditingController(
        text: v['odometer_km'] != null ? '${v['odometer_km']}' : '');
    final firstAidCtrl =
        TextEditingController(text: v['first_aid_expiry'] ?? '');
    final fireExtCtrl =
        TextEditingController(text: v['fire_extinguisher_expiry'] ?? '');
    final lastServicedCtrl =
        TextEditingController(text: v['last_serviced_date'] ?? '');

    String vehicleType = ((v['category_name'] ?? v['vehicle_type'] ?? '')
                .toString()
                .trim()
                .isNotEmpty)
        ? (v['category_name'] ?? v['vehicle_type']).toString().trim()
        : 'Unassigned';
    String fuelType = v['fuel_type'] ?? 'Diesel';
    String liveStatus = v['live_status'] ?? 'offline';
    String status = v['status'] ?? 'Active';
    String selectedDriverId = 'none';
    if (v['driver_id'] != null) {
      selectedDriverId = v['driver_id'].toString();
    } else if (v['driver_name'] != null &&
        v['driver_name'].toString().isNotEmpty) {
      for (var d in _drivers) {
        if (d is Map) {
          final dName = (d['name'] ?? '').toString().toLowerCase().trim();
          final dPhone = (d['phone'] ?? '').toString().trim();
          final vName =
              (v['driver_name'] ?? '').toString().toLowerCase().trim();
          final vPhone = (v['driver_phone'] ?? '').toString().trim();
          if ((vName.isNotEmpty && dName == vName) ||
              (vPhone.isNotEmpty && dPhone == vPhone)) {
            selectedDriverId = d['id'].toString();
            break;
          }
        }
      }
    }
    String transmission = v['transmission'] ?? 'Manual';
    String speedGovernor = v['speed_governor'] ?? 'Fitted (Max 60 km/h)';
    String cctvInstalled = v['cctv_installed'] ?? '4 HD Cameras (Active)';
    String panicButton = v['panic_button'] ?? 'Installed & Working';
    String ownershipType = v['ownership_type'] ?? 'Institute Owned';

    final vehicleTypeList = ['Unassigned', ..._dynamicCategoryOptions];
    if (!vehicleTypeList.contains(vehicleType)) {
      vehicleTypeList.add(vehicleType);
    }

    final fuelTypeList = SystemLookupService.instance.cachedLabels(
      'FUEL_TYPE',
      platformMode: false,
      fallback: const ['Diesel', 'Petrol', 'CNG', 'Electric', 'Hybrid'],
    );
    if (!fuelTypeList.contains(fuelType)) fuelTypeList.add(fuelType);

    final liveStatusList = SystemLookupService.instance
        .cachedOptions(
          'VEHICLE_LIVE_STATUS',
          platformMode: false,
          fallback: const [
            SystemLookupOption(code: 'on_route', label: 'On Route'),
            SystemLookupOption(code: 'at_stop', label: 'At Stop'),
            SystemLookupOption(code: 'at_institute', label: 'Arrived at Campus'),
            SystemLookupOption(code: 'returning', label: 'Returning'),
            SystemLookupOption(code: 'delayed', label: 'Delayed'),
            SystemLookupOption(code: 'idle', label: 'Idle'),
            SystemLookupOption(code: 'in_maintenance', label: 'In Maintenance'),
            SystemLookupOption(code: 'offline', label: 'Offline'),
          ],
        )
        .map((e) => e.code)
        .toList();
    if (!liveStatusList.contains(liveStatus)) liveStatusList.add(liveStatus);

    final statusList = SystemLookupService.instance.cachedLabels(
      'VEHICLE_STATUS',
      platformMode: false,
      fallback: const ['Active', 'Inactive', 'In Maintenance'],
    );
    if (!statusList.contains(status)) statusList.add(status);

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 640),
              title: Text('Edit Vehicle',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(600.0, MediaQuery.sizeOf(context).width - 80),
                height: (MediaQuery.sizeOf(context).height -
                        MediaQuery.viewInsetsOf(context).bottom -
                        160)
                    .clamp(220.0, 620.0),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  clipBehavior: Clip.hardEdge,
                  child: Form(
                    key: formKey,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: busNumCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Bus Number'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: regNumCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Registration No.'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: vehicleType,
                          decoration: const InputDecoration(
                              labelText: 'Vehicle Category / Type'),
                          items: vehicleTypeList
                              .toSet()
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => vehicleType = val!),
                        ),
                        const SizedBox(height: 6),
                        Builder(
                          builder: (context) {
                            final cat = _categories.firstWhere(
                              (c) =>
                                  (c['name'] ?? '')
                                          .toString()
                                          .toLowerCase()
                                          .trim() ==
                                      vehicleType.toLowerCase().trim() ||
                                  (c['category_code'] ?? '')
                                          .toString()
                                          .toLowerCase()
                                          .trim() ==
                                      vehicleType.toLowerCase().trim() ||
                                  (c['id'] ?? '').toString() == vehicleType,
                              orElse: () => null,
                            );
                            final fuel = cat?['fuel_type'] ?? 'Diesel';
                            final cap = cat?['capacity'] ?? 52;
                            final trans = cat?['transmission'] ?? 'Manual';
                            final lug = cat?['luggage_capacity'] ?? '500 L';
                            return Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 12, vertical: 8),
                              decoration: BoxDecoration(
                                color: _accent.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(
                                    color: _accent.withValues(alpha: 0.2)),
                              ),
                              child: Row(
                                children: [
                                  const Icon(Icons.auto_awesome,
                                      size: 16, color: _accent),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Category Specs (Auto-Inherited): $fuel  •  $cap Seats  •  $trans  •  Luggage: $lug',
                                      style: GoogleFonts.inter(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: _accent),
                                    ),
                                  ),
                                ],
                              ),
                            );
                          },
                        ),
                        const SizedBox(height: 12),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: liveStatus,
                                decoration: const InputDecoration(
                                    labelText: 'Live Status'),
                                items: liveStatusList
                                    .toSet()
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => liveStatus = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: status,
                                decoration:
                                    const InputDecoration(labelText: 'Status'),
                                items: statusList
                                    .toSet()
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
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: chassisCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Chassis No.'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: engineCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Engine No.'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: modelCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Model / Make'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: mfgYearCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'Mfg Year',
                                  suffixIcon: Icon(
                                      Icons.calendar_today_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final curYear =
                                      int.tryParse(mfgYearCtrl.text) ??
                                          DateTime.now().year;
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: DateTime(curYear),
                                    firstDate: DateTime(1980),
                                    lastDate: DateTime(2100),
                                    initialDatePickerMode: DatePickerMode.year,
                                  );
                                  if (picked != null) {
                                    setDialogState(() =>
                                        mfgYearCtrl.text = '${picked.year}');
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: colorCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'Color'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: pucCtrl,
                                decoration:
                                    const InputDecoration(labelText: 'PUC No.'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: permitCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Permit No.'),
                        ),
                        const SizedBox(height: 16),
                        const Divider(),
                        const SizedBox(height: 8),
                        Text('Technical & Vehicle Specs',
                            style: GoogleFonts.inter(
                                fontSize: 13,
                                fontWeight: FontWeight.bold,
                                color: _accent)),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: fuelTankCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Fuel Tank Capacity'),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: odoCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Odometer Reading (km)'),
                                keyboardType: TextInputType.number,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: speedGovernor,
                                decoration: const InputDecoration(
                                    labelText: 'Speed Governor'),
                                items: SystemLookupService.instance.cachedLabels('SPEED_GOVERNOR_STATUS', platformMode: false, fallback: const ['Fitted (Max 60 km/h)', 'Not Fitted'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => speedGovernor = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: cctvInstalled,
                                decoration: const InputDecoration(
                                    labelText: 'CCTV Cameras'),
                                items: SystemLookupService.instance.cachedLabels('CCTV_STATUS', platformMode: false, fallback: const ['4 HD Cameras (Active)', 'Installed', 'Not Installed'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => cctvInstalled = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: panicButton,
                                decoration: const InputDecoration(
                                    labelText: 'Emergency SOS Button'),
                                items: SystemLookupService.instance.cachedLabels('GPS_TRACKER_STATUS', platformMode: false, fallback: const ['Installed & Working', 'Not Installed'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => panicButton = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: ownershipType,
                                decoration: const InputDecoration(
                                    labelText: 'Ownership Type'),
                                items: SystemLookupService.instance.cachedLabels('OWNERSHIP_TYPE', platformMode: false, fallback: const ['Institute Owned', 'Leased', 'Contracted'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => ownershipType = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: firstAidCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'First Aid Kit Expiry',
                                  hintText: 'YYYY-MM-DD',
                                  suffixIcon: Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final cur =
                                      DateTime.tryParse(firstAidCtrl.text) ??
                                          DateTime.now();
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: cur,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (picked != null) {
                                    setDialogState(() {
                                      firstAidCtrl.text =
                                          "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                                    });
                                  }
                                },
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: fireExtCtrl,
                                readOnly: true,
                                decoration: const InputDecoration(
                                  labelText: 'Fire Extinguisher Expiry',
                                  hintText: 'YYYY-MM-DD',
                                  suffixIcon: Icon(
                                      Icons.calendar_month_outlined,
                                      size: 18),
                                ),
                                onTap: () async {
                                  final cur =
                                      DateTime.tryParse(fireExtCtrl.text) ??
                                          DateTime.now();
                                  final picked = await showDatePicker(
                                    context: context,
                                    initialDate: cur,
                                    firstDate: DateTime(2000),
                                    lastDate: DateTime(2100),
                                  );
                                  if (picked != null) {
                                    setDialogState(() {
                                      fireExtCtrl.text =
                                          "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                                    });
                                  }
                                },
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: lastServicedCtrl,
                          readOnly: true,
                          decoration: const InputDecoration(
                            labelText: 'Last Serviced Date',
                            hintText: 'YYYY-MM-DD',
                            suffixIcon:
                                Icon(Icons.calendar_month_outlined, size: 18),
                          ),
                          onTap: () async {
                            final cur =
                                DateTime.tryParse(lastServicedCtrl.text) ??
                                    DateTime.now();
                            final picked = await showDatePicker(
                              context: context,
                              initialDate: cur,
                              firstDate: DateTime(2000),
                              lastDate: DateTime(2100),
                            );
                            if (picked != null) {
                              setDialogState(() {
                                lastServicedCtrl.text =
                                    "${picked.year}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}";
                              });
                            }
                          },
                        ),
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
                    if (formKey.currentState!.validate()) {
                      try {
                        final matchedCat = _categories
                            .where((c) =>
                                (c['name'] ?? '')
                                    .toString()
                                    .toLowerCase()
                                    .trim() ==
                                vehicleType.toLowerCase().trim())
                            .firstOrNull;
                        final parsedMfgYear = mfgYearCtrl.text.trim().isNotEmpty
                            ? int.tryParse(mfgYearCtrl.text.trim())
                            : null;
                        final parsedOdo = odoCtrl.text.trim().isNotEmpty
                            ? (int.tryParse(odoCtrl.text.trim()) ?? 0)
                            : 0;
                        await ApiService()
                            .put('/transport/vehicles/${v['id']}', {
                          'bus_number': busNumCtrl.text.trim(),
                          'registration_no': regNumCtrl.text.trim(),
                          'vehicle_type':
                              vehicleType == 'Unassigned' ? null : vehicleType,
                          'category_id':
                              vehicleType == 'Unassigned' ? null : matchedCat?['id'],
                          'fuel_type': fuelType,
                          'driver_name': selectedDriverId == 'none'
                              ? null
                              : (driverNameCtrl.text.trim().isEmpty
                                  ? null
                                  : driverNameCtrl.text.trim()),
                          'driver_phone': selectedDriverId == 'none'
                              ? null
                              : (driverPhoneCtrl.text.trim().isEmpty
                                  ? null
                                  : driverPhoneCtrl.text.trim()),
                          'driver_id': selectedDriverId == 'none'
                              ? null
                              : selectedDriverId,
                          'route_name': routeNameCtrl.text.trim(),
                          'total_capacity':
                              int.tryParse(capacityCtrl.text.trim()) ?? 52,
                          'live_status': liveStatus,
                          'status': status,
                          'chassis_no': chassisCtrl.text.trim(),
                          'engine_no': engineCtrl.text.trim(),
                          'model': modelCtrl.text.trim(),
                          'year_of_mfg': parsedMfgYear,
                          'color': colorCtrl.text.trim(),
                          'puc_no': pucCtrl.text.trim(),
                          'permit_no': permitCtrl.text.trim(),
                          'luggage_capacity': luggageCtrl.text.trim(),
                          'fuel_tank_capacity': fuelTankCtrl.text.trim(),
                          'transmission': transmission,
                          'odometer_km': parsedOdo,
                          'speed_governor': speedGovernor,
                          'cctv_installed': cctvInstalled,
                          'panic_button': panicButton,
                          'first_aid_expiry': firstAidCtrl.text.trim(),
                          'fire_extinguisher_expiry': fireExtCtrl.text.trim(),
                          'last_serviced_date': lastServicedCtrl.text.trim(),
                          'ownership_type': ownershipType,
                        });
                        setState(() {
                          v['bus_number'] = busNumCtrl.text.trim();
                          v['registration_no'] = regNumCtrl.text.trim();
                          v['vehicle_type'] =
                              vehicleType == 'Unassigned' ? null : vehicleType;
                          v['category_name'] =
                              vehicleType == 'Unassigned' ? null : vehicleType;
                          v['fuel_type'] = fuelType;
                          v['driver_name'] = driverNameCtrl.text.trim();
                          v['driver_phone'] = driverPhoneCtrl.text.trim();
                          v['route_name'] = routeNameCtrl.text.trim();
                          v['total_capacity'] =
                              int.tryParse(capacityCtrl.text.trim()) ?? 52;
                          v['live_status'] = liveStatus;
                          v['status'] = status;
                          v['chassis_no'] = chassisCtrl.text.trim();
                          v['engine_no'] = engineCtrl.text.trim();
                          v['model'] = modelCtrl.text.trim();
                          v['year_of_mfg'] = parsedMfgYear;
                          v['color'] = colorCtrl.text.trim();
                          v['puc_no'] = pucCtrl.text.trim();
                          v['permit_no'] = permitCtrl.text.trim();
                          v['luggage_capacity'] = luggageCtrl.text.trim();
                          v['fuel_tank_capacity'] = fuelTankCtrl.text.trim();
                          v['transmission'] = transmission;
                          v['odometer_km'] = parsedOdo;
                          v['speed_governor'] = speedGovernor;
                          v['cctv_installed'] = cctvInstalled;
                          v['panic_button'] = panicButton;
                          v['first_aid_expiry'] = firstAidCtrl.text.trim();
                          v['fire_extinguisher_expiry'] = fireExtCtrl.text.trim();
                          v['last_serviced_date'] = lastServicedCtrl.text.trim();
                          v['ownership_type'] = ownershipType;

                          if (_selectedVehicle != null &&
                              _selectedVehicle!['id'] == v['id']) {
                            _selectedVehicle = Map<String, dynamic>.from(v);
                          }
                          final idx = _vehicles
                              .indexWhere((item) => item['id'] == v['id']);
                          if (idx != -1) {
                            _vehicles[idx] = Map<String, dynamic>.from(v);
                          }
                        });
                        _loadAll();
                        if (ctx.mounted) {
                          Navigator.pop(ctx);
                        }
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Vehicle updated successfully'),
                              backgroundColor: Colors.green,
                            ),
                          );
                        }
                      } catch (e) {
                        final msg = e
                            .toString()
                            .replaceAll(
                                RegExp(r'^(ApiException:|Exception:)\s*'), '')
                            .trim();
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            SnackBar(
                              content: Text(msg.isNotEmpty
                                  ? msg
                                  : 'Failed to update vehicle'),
                              backgroundColor: Colors.red,
                            ),
                          );
                        }
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteVehicleDialog(dynamic v) {
    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text('Delete Vehicle',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: Text(
              'Are you sure you want to delete vehicle ${v['registration_no'] ?? ''}? This action cannot be undone.'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  setState(() {
                    _vehicles.removeWhere((item) => item['id'] == v['id']);
                    if (_selectedVehicle?['id'] == v['id']) {
                      _selectedVehicle =
                          _vehicles.isNotEmpty ? _vehicles.first : null;
                    }
                  });
                  await ApiService().delete('/transport/vehicles/${v['id']}');
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('Error: $e')));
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

  void _showAddCategoryDialog() {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController();
    final codeCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    final capCtrl = TextEditingController(text: '52');
    final luggageCtrl = TextEditingController(text: '500 L');

    String vehicleType = 'Bus';
    String fuelType = 'Diesel';
    String transmission = 'Manual';
    String status = 'Active';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
              title: Text('Add New Category',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(500.0, MediaQuery.sizeOf(context).width - 80),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  clipBehavior: Clip.hardEdge,
                  child: Form(
                    key: formKey,
                    child: Column(
                      children: [
                        TextFormField(
                          controller: nameCtrl,
                          decoration: const InputDecoration(
                              labelText: 'Category Name',
                              hintText: 'e.g. AC Bus (52 Seater)'),
                          validator: (val) =>
                              val == null || val.isEmpty ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: codeCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Category Code',
                                    hintText: 'e.g. ACB-52'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: vehicleType,
                                decoration: const InputDecoration(
                                    labelText: 'Vehicle Type'),
                                items: SystemLookupService.instance.cachedLabels('VEHICLE_TYPE', platformMode: false, fallback: const ['Bus', 'Mini Bus', 'Van', 'Coach'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => vehicleType = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: fuelType,
                                decoration: const InputDecoration(
                                    labelText: 'Fuel Type'),
                                items: SystemLookupService.instance.cachedLabels('FUEL_TYPE', platformMode: false, fallback: const ['Diesel', 'Petrol', 'CNG', 'Electric'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => fuelType = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: transmission,
                                decoration: const InputDecoration(
                                    labelText: 'Transmission'),
                                items: SystemLookupService.instance.cachedLabels('TRANSMISSION_TYPE', platformMode: false, fallback: const ['Manual', 'Automatic'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => transmission = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: capCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Seating Capacity'),
                                keyboardType: TextInputType.number,
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: luggageCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Luggage Capacity'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: status,
                          decoration:
                              const InputDecoration(labelText: 'Status'),
                          items: SystemLookupService.instance.cachedLabels('RECORD_STATUS', platformMode: false, fallback: const ['Active', 'Inactive'])
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => status = val!),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: descCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Description'),
                          maxLines: 2,
                        ),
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
                    if (formKey.currentState!.validate()) {
                      try {
                        await ApiService().post('/transport/categories', {
                          'name': nameCtrl.text,
                          'category_code': codeCtrl.text,
                          'vehicle_type': vehicleType,
                          'fuel_type': fuelType,
                          'transmission': transmission,
                          'capacity': int.tryParse(capCtrl.text) ?? 52,
                          'luggage_capacity': luggageCtrl.text,
                          'status': status,
                          'description': descCtrl.text,
                        });
                        _loadAll();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('Error: $e')));
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Add'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _showEditCategoryDialog(dynamic c) {
    final formKey = GlobalKey<FormState>();
    final nameCtrl = TextEditingController(text: c['name']);
    final codeCtrl = TextEditingController(text: c['category_code']);
    final descCtrl = TextEditingController(text: c['description']);
    final capCtrl = TextEditingController(text: '${c['capacity'] ?? 52}');
    final luggageCtrl =
        TextEditingController(text: c['luggage_capacity'] ?? '500 L');

    String vehicleType = c['vehicle_type'] ?? 'Bus';
    String fuelType = c['fuel_type'] ?? 'Diesel';
    String transmission = c['transmission'] ?? 'Manual';
    String status = c['status'] ?? 'Active';

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setDialogState) {
            return AlertDialog(
              insetPadding: const ResponsiveInsetPadding(maxWidth: 540),
              title: Text('Edit Category',
                  style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
              content: SizedBox(
                width: min(500.0, MediaQuery.sizeOf(context).width - 80),
                child: SingleChildScrollView(
                  padding: const EdgeInsets.only(top: 10, bottom: 4),
                  clipBehavior: Clip.hardEdge,
                  child: Form(
                    key: formKey,
                    child: Column(
                      children: [
                        TextFormField(
                          controller: nameCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Category Name'),
                          validator: (val) =>
                              val == null || val.isEmpty ? 'Required' : null,
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: codeCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Category Code'),
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: vehicleType,
                                decoration: const InputDecoration(
                                    labelText: 'Vehicle Type'),
                                items: SystemLookupService.instance.cachedLabels('VEHICLE_TYPE', platformMode: false, fallback: const ['Bus', 'Mini Bus', 'Van', 'Coach'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => vehicleType = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: fuelType,
                                decoration: const InputDecoration(
                                    labelText: 'Fuel Type'),
                                items: SystemLookupService.instance.cachedLabels('FUEL_TYPE', platformMode: false, fallback: const ['Diesel', 'Petrol', 'CNG', 'Electric'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => fuelType = val!),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: AppSearchableDropdownFormField<
                                  String>.fromMenuItems(
                                initialValue: transmission,
                                decoration: const InputDecoration(
                                    labelText: 'Transmission'),
                                items: SystemLookupService.instance.cachedLabels('TRANSMISSION_TYPE', platformMode: false, fallback: const ['Manual', 'Automatic'])
                                    .map((s) => DropdownMenuItem(
                                        value: s, child: Text(s)))
                                    .toList(),
                                onChanged: (val) =>
                                    setDialogState(() => transmission = val!),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        Row(
                          children: [
                            Expanded(
                              child: TextFormField(
                                controller: capCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Seating Capacity'),
                                keyboardType: TextInputType.number,
                                validator: (val) => val == null || val.isEmpty
                                    ? 'Required'
                                    : null,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: TextFormField(
                                controller: luggageCtrl,
                                decoration: const InputDecoration(
                                    labelText: 'Luggage Capacity'),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 12),
                        AppSearchableDropdownFormField<String>.fromMenuItems(
                          initialValue: status,
                          decoration:
                              const InputDecoration(labelText: 'Status'),
                          items: SystemLookupService.instance.cachedLabels('RECORD_STATUS', platformMode: false, fallback: const ['Active', 'Inactive'])
                              .map((s) =>
                                  DropdownMenuItem(value: s, child: Text(s)))
                              .toList(),
                          onChanged: (val) =>
                              setDialogState(() => status = val!),
                        ),
                        const SizedBox(height: 12),
                        TextFormField(
                          controller: descCtrl,
                          decoration:
                              const InputDecoration(labelText: 'Description'),
                          maxLines: 2,
                        ),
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
                    if (formKey.currentState!.validate()) {
                      try {
                        await ApiService()
                            .put('/transport/categories/${c['id']}', {
                          'name': nameCtrl.text,
                          'category_code': codeCtrl.text,
                          'vehicle_type': vehicleType,
                          'fuel_type': fuelType,
                          'transmission': transmission,
                          'capacity': int.tryParse(capCtrl.text) ?? 52,
                          'luggage_capacity': luggageCtrl.text,
                          'status': status,
                          'description': descCtrl.text,
                        });
                        _loadAll();
                        if (ctx.mounted) Navigator.pop(ctx);
                      } catch (e) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('Error: $e')));
                      }
                    }
                  },
                  style: ElevatedButton.styleFrom(
                      backgroundColor: _accent, foregroundColor: Colors.white),
                  child: const Text('Save'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _deleteCategoryDialog(dynamic c) {
    final assignedVehiclesCount = _getCategoryVehicleCount(c);
    if (assignedVehiclesCount > 0) {
      showDialog(
        context: context,
        builder: (ctx) {
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            title: Text('Cannot Delete Category',
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.bold, color: _red)),
            content: Text(
              'Category "${c['name'] ?? ''}" has $assignedVehiclesCount vehicle(s) currently assigned to it. '
              'Categories with assigned vehicles cannot be deleted. Please reassign or remove the vehicles first.',
              style: GoogleFonts.inter(fontSize: 13),
            ),
            actions: [
              ElevatedButton(
                onPressed: () => Navigator.pop(ctx),
                style: ElevatedButton.styleFrom(
                    backgroundColor: _accent, foregroundColor: Colors.white),
                child: const Text('OK'),
              ),
            ],
          );
        },
      );
      return;
    }

    showDialog(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          title: Text('Delete Category',
              style: GoogleFonts.inter(fontWeight: FontWeight.bold)),
          content: Text(
              'Are you sure you want to delete category ${c['name'] ?? ''}?'),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                try {
                  await ApiService().delete('/transport/categories/${c['id']}');
                  _loadAll();
                  if (ctx.mounted) Navigator.pop(ctx);
                } catch (e) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('Error: $e')));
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

  Widget _buildDropdown(String hint, String value, List<String> items,
      Function(String?) onChanged,
      {double? width}) {
    final list = List<String>.from(items);
    if (value != 'All' && !list.contains(value)) {
      list.add(value);
    }
    return Container(
      width: width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String>.fromMenuItems(
          isExpanded: width != null,
          dropdownColor: _cardBg,
          iconEnabledColor: _textSecondary,
          style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
          value: (value == 'All' || !list.contains(value)) ? null : value,
          hint: Text(hint,
              style: GoogleFonts.inter(fontSize: 13, color: _textSecondary),
              overflow: TextOverflow.ellipsis),
          items: list
              .map((i) => DropdownMenuItem<String>(
                  value: i,
                  child: Text(i,
                      style:
                          GoogleFonts.inter(fontSize: 13, color: _textPrimary),
                      overflow: TextOverflow.ellipsis)))
              .toList(),
          onChanged: onChanged,
        ),
      ),
    );
  }

  String _pct(int part, int total) {
    if (total == 0) return '0%';
    return '${(part / total * 100).toStringAsFixed(1)}%';
  }

  void _showFuelLogsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final fuelCtrl = TextEditingController();
          final costCtrl = TextEditingController();
          final odoCtrl = TextEditingController();
          String fuelType = 'Diesel';
          String? selectedVehicleId =
              _vehicles.isNotEmpty ? _vehicles.first['id']?.toString() : null;
          return AlertDialog(
            insetPadding: const ResponsiveInsetPadding(),
            backgroundColor: _cardBg,
            title: Text('Fuel Logs & Cost Tracker',
                style: GoogleFonts.inter(
                    fontWeight: FontWeight.bold, color: _textPrimary)),
            content: SizedBox(
              width: min(680.0, MediaQuery.sizeOf(ctx).width - 80),
              height: min(480.0, MediaQuery.sizeOf(ctx).height * 0.72),
              child: Column(
                children: [
                  if (_vehicles.isNotEmpty)
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        SizedBox(
                          width: 150,
                          child: AppSearchableDropdownFormField<String>.fromMenuItems(
                            initialValue: selectedVehicleId,
                            isExpanded: true,
                            decoration: const InputDecoration(
                                labelText: 'Vehicle', isDense: true),
                            items: _vehicles
                                .map((v) => DropdownMenuItem<String>(
                                      value: v['id']?.toString(),
                                      child: Text(
                                        '${v['vehicle_no'] ?? v['registration_no'] ?? 'Bus'}',
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ))
                                .toList(),
                            onChanged: (val) => selectedVehicleId = val,
                          ),
                        ),
                        SizedBox(
                          width: 105,
                          child: AppSearchableDropdownFormField<String>.fromMenuItems(
                            initialValue: fuelType,
                            isExpanded: true,
                            decoration: const InputDecoration(
                                labelText: 'Fuel', isDense: true),
                            items: SystemLookupService.instance.cachedLabels('FUEL_TYPE', platformMode: false, fallback: const ['Diesel', 'Petrol', 'CNG', 'Electric'])
                                .map((f) =>
                                    DropdownMenuItem(value: f, child: Text(f)))
                                .toList(),
                            onChanged: (val) => fuelType = val ?? 'Diesel',
                          ),
                        ),
                        SizedBox(
                          width: 82,
                          child: TextField(
                            controller: fuelCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'Liters', isDense: true),
                          ),
                        ),
                        SizedBox(
                          width: 92,
                          child: TextField(
                            controller: costCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'Cost (₹)', isDense: true),
                          ),
                        ),
                        SizedBox(
                          width: 95,
                          child: TextField(
                            controller: odoCtrl,
                            keyboardType: TextInputType.number,
                            decoration: const InputDecoration(
                                labelText: 'Odometer', isDense: true),
                          ),
                        ),
                        ElevatedButton(
                          onPressed: () async {
                            final qty = double.tryParse(fuelCtrl.text) ?? 0;
                            final cost = double.tryParse(costCtrl.text) ?? 0;
                            if (selectedVehicleId == null || qty <= 0) return;
                            try {
                              await ApiService().post('/transport/fuel-logs', {
                                'vehicle_id': selectedVehicleId,
                                'fuel_type': fuelType,
                                'quantity_liters': qty,
                                'total_cost': cost,
                                'odometer_km': int.tryParse(odoCtrl.text) ?? 0,
                                'filled_at': DateFormat('yyyy-MM-dd')
                                    .format(DateTime.now()),
                              });
                              await _loadOverviewStats();
                              setDlgState(() {});
                              fuelCtrl.clear();
                              costCtrl.clear();
                              odoCtrl.clear();
                            } catch (e) {
                              if (mounted) {
                                ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                        content:
                                            Text('Failed to log fuel: $e')));
                              }
                            }
                          },
                          style: ElevatedButton.styleFrom(
                              backgroundColor: _accent,
                              foregroundColor: Colors.white),
                          child: const Text('Add'),
                        ),
                      ],
                    ),
                  const SizedBox(height: 16),
                  Expanded(
                    child: _fuelLogs.isEmpty
                        ? Center(
                            child: Text('No fuel entries logged yet.',
                                style:
                                    GoogleFonts.inter(color: _textSecondary)))
                        : ListView.separated(
                            itemCount: _fuelLogs.length,
                            separatorBuilder: (_, __) =>
                                Divider(height: 1, color: _border),
                            itemBuilder: (_, idx) {
                              final log = _fuelLogs[idx];
                              final veh = _vehicles.cast<dynamic>().firstWhere(
                                    (v) =>
                                        v['id']?.toString() ==
                                        log['vehicle_id']?.toString(),
                                    orElse: () => null,
                                  );
                              return ListTile(
                                dense: true,
                                leading: const Icon(
                                    Icons.local_gas_station_outlined,
                                    color: _green),
                                title: Text(
                                  '${veh?['vehicle_no'] ?? veh?['registration_no'] ?? 'Vehicle'} • ${log['fuel_type']} (${log['quantity_liters']} L)',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary),
                                ),
                                subtitle: Text(
                                  'Date: ${log['filled_at'] ?? '—'} • Cost: ₹${log['total_cost'] ?? 0} • Odometer: ${log['odometer_km'] ?? 0} km',
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(Icons.delete_outline,
                                      color: _red, size: 18),
                                  onPressed: () async {
                                    await ApiService().delete(
                                        '/transport/fuel-logs/${log['id']}');
                                    await _loadOverviewStats();
                                    setDlgState(() {});
                                  },
                                ),
                              );
                            },
                          ),
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'))
            ],
          );
        },
      ),
    );
  }

  void _showLiveTrackingMapDialog(dynamic doc) {
    final locData = doc['latest_location'] ?? doc['current_location'];
    final latLng = _parseLocation(locData, doc);
    final hasGps = _hasValidGps(locData, doc);
    final vehLabel = doc['vehicle_no'] ??
        doc['registration_no'] ??
        doc['bus_number'] ??
        doc['device_id'] ??
        'Vehicle';
    final locMap = locData is Map ? locData : <String, dynamic>{};
    final routeId = doc['route_id']?.toString();

    List<LatLng> routePolyline = [];
    List<LatLng> stopCoords = [];
    bool routeLoadStarted = false;

    showDialog(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            if (!routeLoadStarted && routeId != null && routeId.isNotEmpty) {
              routeLoadStarted = true;
              ApiService()
                  .get('/transport/routes/$routeId', useCache: false)
                  .then((res) async {
                final stops = (res['data']?['stops'] as List?) ?? const [];
                final coords = <OsmCoord>[];
                for (final s in stops) {
                  final lat = double.tryParse(s['latitude']?.toString() ?? '');
                  final lng = double.tryParse(s['longitude']?.toString() ?? '');
                  if (lat != null && lng != null && lat != 0.0 && lng != 0.0) {
                    coords.add(OsmCoord(lat, lng));
                  }
                }
                if (coords.length >= 2) {
                  final osmPts = await OsmRoutingHelper.fetchRoadPolyline(
                    coords,
                    userAgent: 'EduSHAMIIT-Admin/1.0 (com.edushamiit.admin)',
                  );
                  if (ctx.mounted) {
                    setDlgState(() {
                      stopCoords =
                          coords.map((c) => LatLng(c.lat, c.lng)).toList();
                      routePolyline =
                          osmPts.map((c) => LatLng(c.lat, c.lng)).toList();
                    });
                  }
                }
              }).catchError((_) {});
            }

            final mq = MediaQuery.sizeOf(ctx);
            final isMobileDlg = mq.width < 768;

            final mapBody = Column(
              children: [
                // Dialog Title/Header bar
                Container(
                  padding: EdgeInsets.fromLTRB(
                    16,
                    isMobileDlg ? MediaQuery.paddingOf(ctx).top + 10 : 14,
                    12,
                    12,
                  ),
                  decoration: BoxDecoration(
                    color: _accent,
                    borderRadius: isMobileDlg
                        ? BorderRadius.zero
                        : const BorderRadius.only(
                            topLeft: Radius.circular(16),
                            topRight: Radius.circular(16),
                          ),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.map, color: Colors.white, size: 20),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Live GPS – $vehLabel',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontSize: 15,
                                  fontWeight: FontWeight.bold,
                                  color: Colors.white),
                            ),
                            Text(
                              'Route: ${doc['route_name'] ?? 'Unassigned'} • ${doc['live_status'] ?? doc['status'] ?? 'offline'}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                  fontSize: 11.5,
                                  color: Colors.white.withValues(alpha: 0.85)),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close, color: Colors.white),
                        onPressed: () => Navigator.pop(ctx),
                      ),
                    ],
                  ),
                ),

                // Map Area (OpenStreetMap + OSM Polyline)
                Expanded(
                  child: Stack(
                    children: [
                      FlutterMap(
                        options: MapOptions(
                          initialCenter: latLng,
                          initialZoom: hasGps ? 15.0 : 5.0,
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: kOsmTileUrlTemplate,
                            userAgentPackageName: 'com.edushamiit.admin',
                            maxZoom: 19,
                            tileProvider: CancellableNetworkTileProvider(),
                          ),
                          if (routePolyline.length >= 2)
                            PolylineLayer(
                              polylines: [
                                Polyline(
                                  points: routePolyline,
                                  color: _accent,
                                  strokeWidth: 4.5,
                                ),
                              ],
                            ),
                          if (stopCoords.isNotEmpty)
                            MarkerLayer(
                              markers: stopCoords
                                  .map(
                                    (pt) => Marker(
                                      point: pt,
                                      width: 16,
                                      height: 16,
                                      child: Container(
                                        decoration: BoxDecoration(
                                          color: Colors.white,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                              color: _accent, width: 3),
                                        ),
                                      ),
                                    ),
                                  )
                                  .toList(),
                            ),
                          if (hasGps)
                            MarkerLayer(
                              markers: [
                                Marker(
                                  point: latLng,
                                  width: 80,
                                  height: 80,
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      _PulseAnimationRing(),
                                      Container(
                                        padding: const EdgeInsets.all(8),
                                        decoration: const BoxDecoration(
                                          color: _accent,
                                          shape: BoxShape.circle,
                                          boxShadow: [
                                            BoxShadow(
                                                color: Colors.black26,
                                                blurRadius: 8,
                                                offset: Offset(0, 4)),
                                          ],
                                        ),
                                        child: const Icon(Icons.navigation,
                                            color: Colors.white, size: 16),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),

                      // Floating Stats Card (compact bottom card on mobile, top-left on desktop)
                      Positioned(
                        top: isMobileDlg ? null : 20,
                        bottom: isMobileDlg ? 12 : null,
                        left: 12,
                        right: isMobileDlg ? 12 : null,
                        child: SafeArea(
                          top: false,
                          child: Card(
                            color: _cardBg.withValues(alpha: 0.96),
                            elevation: 6,
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(14)),
                            child: Container(
                              width: isMobileDlg ? null : 240,
                              padding: const EdgeInsets.all(14),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      Text('Real-time Metrics',
                                          style: GoogleFonts.inter(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 13,
                                              color: _textPrimary)),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 8, vertical: 3),
                                        decoration: BoxDecoration(
                                          color: (hasGps
                                                  ? Colors.green
                                                  : Colors.orange)
                                              .withValues(alpha: 0.14),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                        ),
                                        child: Text(
                                          hasGps ? 'GPS Fixed' : 'No GPS',
                                          style: GoogleFonts.inter(
                                              fontSize: 10,
                                              fontWeight: FontWeight.bold,
                                              color: hasGps
                                                  ? Colors.green
                                                  : Colors.orange),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const Divider(height: 14),
                                  _buildMapMetricRow('Speed',
                                      '${locMap['speed'] ?? doc['speed'] ?? 0} km/h'),
                                  _buildMapMetricRow(
                                      'Battery',
                                      doc['battery_level'] != null
                                          ? '${doc['battery_level']}%'
                                          : 'N/A'),
                                  _buildMapMetricRow(
                                      'Signal',
                                      doc['signal_strength_pct'] != null
                                          ? '${doc['signal_strength_pct']}%'
                                          : 'N/A'),
                                  _buildMapMetricRow(
                                      'Last Ping',
                                      _fmtShortAgo(locMap['recorded_at']
                                                      ?.toString() ??
                                                  doc['last_ping_at']
                                                      ?.toString())
                                              .isEmpty
                                          ? 'No ping'
                                          : _fmtShortAgo(locMap['recorded_at']
                                                  ?.toString() ??
                                              doc['last_ping_at']?.toString())),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            );

            return Dialog(
              insetPadding: isMobileDlg
                  ? EdgeInsets.zero
                  : const EdgeInsets.symmetric(horizontal: 24, vertical: 24),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(isMobileDlg ? 0 : 16),
              ),
              clipBehavior: Clip.antiAlias,
              child: SizedBox(
                width: isMobileDlg ? mq.width : 800,
                height: isMobileDlg ? mq.height : 600,
                child: mapBody,
              ),
            );
          },
        );
      },
    );
  }

  Widget _buildMapMetricRow(String label, String val) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(label,
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          Text(val,
              style: GoogleFonts.inter(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: _textPrimary)),
        ],
      ),
    );
  }

  bool _hasValidGps(dynamic locData, dynamic doc) {
    if (locData is Map &&
        locData['latitude'] != null &&
        locData['longitude'] != null) {
      final lat = double.tryParse('${locData['latitude']}');
      final lng = double.tryParse('${locData['longitude']}');
      return lat != null && lng != null && !(lat == 0 && lng == 0);
    }
    if (doc['current_lat'] != null && doc['current_lng'] != null) {
      return true;
    }
    if (locData is String &&
        RegExp(r'-?\d+\.\d+').allMatches(locData).length >= 2) {
      return true;
    }
    return false;
  }

  LatLng _parseLocation(dynamic locData, [dynamic doc]) {
    if (locData is Map &&
        locData['latitude'] != null &&
        locData['longitude'] != null) {
      final lat = double.tryParse('${locData['latitude']}');
      final lng = double.tryParse('${locData['longitude']}');
      if (lat != null && lng != null) return LatLng(lat, lng);
    }
    if (doc is Map &&
        doc['current_lat'] != null &&
        doc['current_lng'] != null) {
      final lat = double.tryParse('${doc['current_lat']}');
      final lng = double.tryParse('${doc['current_lng']}');
      if (lat != null && lng != null) return LatLng(lat, lng);
    }
    if (locData is String) {
      try {
        final regEx = RegExp(r'(-?\d+\.\d+)');
        final matches = regEx.allMatches(locData).toList();
        if (matches.length >= 2) {
          final lat = double.parse(matches[0].group(0)!);
          final lng = double.parse(matches[1].group(0)!);
          return LatLng(lat, lng);
        }
      } catch (_) {}
    }
    return const LatLng(20.5937, 78.9629);
  }
}

class _PulseAnimationRing extends StatefulWidget {
  @override
  State<_PulseAnimationRing> createState() => _PulseAnimationRingState();
}

class _PulseAnimationRingState extends State<_PulseAnimationRing>
    with SingleTickerProviderStateMixin {
  late AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) {
        return Container(
          width: 20.0 + (_controller.value * 60.0),
          height: 20.0 + (_controller.value * 60.0),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Theme.of(context)
                .colorScheme
                .primary
                .withValues(alpha: 1.0 - _controller.value),
            border: Border.all(
              color: Theme.of(context)
                  .colorScheme
                  .primary
                  .withValues(alpha: 1.0 - _controller.value),
              width: 2,
            ),
          ),
        );
      },
    );
  }
}

// ═══════════════════ Line Chart Painter ═══════════════════
class _LineChartPainter extends CustomPainter {
  final List<double> values;
  final Color gridColor;
  const _LineChartPainter(
      {required this.values, this.gridColor = const Color(0xFFE2E8F0)});

  @override
  void paint(Canvas canvas, Size size) {
    if (values.isEmpty) return;
    final paint = Paint()
      ..color = const Color(0xFF22C55E)
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..color = const Color(0xFF22C55E).withValues(alpha: 0.08)
      ..style = PaintingStyle.fill;

    final gridPaint = Paint()
      ..color = gridColor
      ..strokeWidth = 1;

    final maxVal = values.fold<double>(1.0, (m, v) => v > m ? v : m);
    final denom = values.length > 1 ? values.length - 1 : 1;
    final points = <Offset>[];
    for (int i = 0; i < values.length; i++) {
      final x = values.length == 1 ? size.width / 2 : size.width * (i / denom);
      final normalized = (values[i] / maxVal).clamp(0.0, 1.0);
      final y = size.height * (1.0 - normalized * 0.85) - 6;
      points.add(Offset(x, y.clamp(6.0, size.height - 6.0)));
    }

    // Draw horizontal grid lines
    for (int i = 0; i <= 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final path = Path()..moveTo(points[0].dx, points[0].dy);
    for (int i = 1; i < points.length; i++) {
      path.lineTo(points[i].dx, points[i].dy);
    }

    final fillPath = Path()
      ..moveTo(points[0].dx, size.height)
      ..lineTo(points[0].dx, points[0].dy);
    for (int i = 1; i < points.length; i++) {
      fillPath.lineTo(points[i].dx, points[i].dy);
    }
    fillPath
      ..lineTo(points.last.dx, size.height)
      ..close();

    canvas.drawPath(fillPath, fillPaint);
    canvas.drawPath(path, paint);

    // Draw point dots
    final dotPaint = Paint()..color = const Color(0xFF22C55E);
    final dotBg = Paint()..color = Colors.white;
    for (var pt in points) {
      canvas.drawCircle(pt, 6, dotPaint);
      canvas.drawCircle(pt, 3, dotBg);
    }
  }

  @override
  bool shouldRepaint(covariant _LineChartPainter oldDelegate) =>
      oldDelegate.values != values;
}
