import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_map_cancellable_tile_provider/flutter_map_cancellable_tile_provider.dart';
import 'package:go_router/go_router.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart' hide Path;
import 'package:qr_flutter/qr_flutter.dart';
import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:edu_shamiit_core/utils/fullscreen_helper.dart';

class VehicleLiveDashboardScreen extends ConsumerStatefulWidget {
  const VehicleLiveDashboardScreen({super.key});

  @override
  ConsumerState<VehicleLiveDashboardScreen> createState() =>
      _VehicleLiveDashboardScreenState();
}

class _VehicleLiveDashboardScreenState
    extends ConsumerState<VehicleLiveDashboardScreen> {
  // ═══════════════════ State ═══════════════════
  Map<String, dynamic> _summary = {};
  List<dynamic> _vehicles = [];
  List<dynamic> _routes = [];
  List<dynamic> _alerts = [];
  List<dynamic> _trips = [];
  List<dynamic> _topDelayed = [];
  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isFullscreen = false;
  String? _selectedRouteId;
  String? _errorMessage;
  dynamic _popupVehicle; // vehicle shown in map popup
  List<LatLng> _activeRoutePolyline = [];
  List<LatLng> _activeStopPoints = [];
  String? _loadedPolylineRouteId;
  DateTime _lastUpdated = DateTime.now();
  Timer? _refreshTimer;
  final MapController _mapController = MapController();
  String _tripsSortBy = 'scheduled_start';
  String _tripsSortDir = 'ASC';
  int? _tripsSortColIdx = 3;

  // ═══════════════════ Lifecycle ═══════════════════
  @override
  void initState() {
    super.initState();
    _loadAll();
    _refreshTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && PageVisibilityService.instance.isVisible) {
        _loadAll(silent: true);
      }
    });
  }

  @override
  void dispose() {
    _refreshTimer?.cancel();
    _mapController.dispose();
    super.dispose();
  }

  List<dynamic> _extractList(dynamic raw, List<String> nestedKeys) {
    if (raw is List) return raw;
    if (raw is Map) {
      for (final k in nestedKeys) {
        if (raw[k] is List) return raw[k] as List<dynamic>;
      }
    }
    return [];
  }

  Map<String, dynamic>? _vehicleLocation(dynamic v) {
    if (v is! Map) return null;
    final loc = v['latest_location'] ?? v['current_location'];
    if (loc is Map) return Map<String, dynamic>.from(loc);
    final lat = v['current_lat'];
    final lng = v['current_lng'];
    if (lat != null && lng != null) {
      return {
        'latitude': lat,
        'longitude': lng,
        'speed': v['speed'] ?? 0,
        'heading': v['heading'] ?? 0,
        'recorded_at': v['last_ping_at'],
      };
    }
    return null;
  }

  LatLng? _vehiclePoint(dynamic v) {
    final loc = _vehicleLocation(v);
    if (loc == null) return null;
    final lat = loc['latitude'] is num
        ? (loc['latitude'] as num).toDouble()
        : double.tryParse('${loc['latitude']}');
    final lng = loc['longitude'] is num
        ? (loc['longitude'] as num).toDouble()
        : double.tryParse('${loc['longitude']}');
    if (lat == null || lng == null || (lat == 0 && lng == 0)) return null;
    return LatLng(lat, lng);
  }

  // ═══════════════════ Data ═══════════════════
  Future<void> _loadAll({bool silent = false}) async {
    if (!silent) {
      setState(() {
        _isLoading = true;
        _errorMessage = null;
      });
    } else {
      setState(() => _isRefreshing = true);
    }
    try {
      final results = await Future.wait([
        _fetch('/transport/dashboard/summary'),
        _fetch('/transport/vehicles?page_size=100'),
        _fetch('/transport/alerts?is_resolved=false&page_size=50'),
        _fetch(
            '/transport/trips?page_size=50&today=true&sort_by=$_tripsSortBy&sort_dir=$_tripsSortDir'),
        _fetch('/transport/top-delayed?limit=5'),
        _fetch('/transport/routes?page_size=100'),
      ]);
      if (!mounted) return;
      final bool allFailed = results.every((r) => r == null);
      final parsedVehicles =
          _extractList(results[1]?['data'], ['vehicles', 'items']);
      final parsedRoutes =
          _extractList(results[5]?['data'], ['routes', 'items']);
      setState(() {
        _summary = (results[0]?['data'] as Map<String, dynamic>?) ?? {};
        _vehicles = parsedVehicles;
        _alerts = _extractList(results[2]?['data'], ['alerts', 'items']);
        _trips = _extractList(results[3]?['data'], ['trips', 'items']);
        _topDelayed = _extractList(results[4]?['data'], ['vehicles', 'items']);
        _routes = parsedRoutes;
        _isLoading = false;
        _isRefreshing = false;
        _lastUpdated = DateTime.now();
        _errorMessage = allFailed
            ? 'Could not reach transport telemetry service. Pull down or tap Retry.'
            : null;
        if (_popupVehicle != null) {
          final updated = _vehicles.cast<dynamic>().firstWhere(
                (v) => v['id'] == _popupVehicle['id'],
                orElse: () => null,
              );
          _popupVehicle = updated;
        }
        _popupVehicle ??= _vehicles.cast<dynamic>().firstWhere(
              (v) => _vehiclePoint(v) != null,
              orElse: () => _vehicles.isNotEmpty ? _vehicles.first : null,
            );
      });
      _loadSelectedRoutePolyline();
    } catch (e) {
      if (mounted) {
        setState(() {
          _isLoading = false;
          _isRefreshing = false;
          _errorMessage = 'Failed to load live dashboard: $e';
        });
      }
    }
  }

  Future<void> _onSortTrips(int colIdx, String field, bool asc) async {
    setState(() {
      _tripsSortColIdx = colIdx;
      _tripsSortBy = field;
      _tripsSortDir = asc ? 'ASC' : 'DESC';
    });
    final res = await _fetch(
        '/transport/trips?page_size=50&today=true&sort_by=$_tripsSortBy&sort_dir=$_tripsSortDir');
    if (mounted && res != null) {
      setState(() {
        _trips = _extractList(res['data'], ['trips', 'items']);
      });
    }
  }

  Future<Map<String, dynamic>?> _fetch(String path) async {
    try {
      return await ApiService().get(path, useCache: false);
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadSelectedRoutePolyline() async {
    String? targetRouteId = _selectedRouteId ?? _popupVehicle?['route_id']?.toString();
    if ((targetRouteId == null || targetRouteId.isEmpty) && _popupVehicle != null) {
      final vehId = _popupVehicle['id']?.toString();
      final matched = _routes.cast<dynamic>().firstWhere(
            (r) => r['vehicle_id']?.toString() == vehId,
            orElse: () => null,
          );
      targetRouteId = matched?['id']?.toString();
    }
    if ((targetRouteId == null || targetRouteId.isEmpty) && _routes.isNotEmpty) {
      targetRouteId = _routes.first['id']?.toString();
    }
    if (targetRouteId == null || targetRouteId.isEmpty) {
      if (mounted && _activeRoutePolyline.isNotEmpty) {
        setState(() {
          _activeRoutePolyline = [];
          _activeStopPoints = [];
          _loadedPolylineRouteId = null;
        });
      }
      return;
    }
    if (_loadedPolylineRouteId == targetRouteId && _activeRoutePolyline.isNotEmpty) {
      return;
    }
    try {
      final res = await ApiService().get('/transport/routes/$targetRouteId', useCache: false);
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
        if (mounted) {
          setState(() {
            _loadedPolylineRouteId = targetRouteId;
            _activeStopPoints = coords.map((c) => LatLng(c.lat, c.lng)).toList();
            _activeRoutePolyline = osmPts.map((c) => LatLng(c.lat, c.lng)).toList();
          });
        }
      }
    } catch (_) {}
  }

  Future<void> _resolveAlert(String id) async {
    try {
      await ApiService()
          .put('/transport/alerts/$id/resolve', {'resolved_by': 'Admin'});
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Alert marked as resolved')),
        );
      }
      _loadAll(silent: true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              backgroundColor: _red,
              content: Text('Failed to resolve alert: $e')),
        );
      }
    }
  }

  List<dynamic> get _filteredVehicles {
    if (_selectedRouteId == null) return _vehicles;
    final routeObj = _routes.cast<dynamic>().firstWhere(
          (r) => r['id']?.toString() == _selectedRouteId,
          orElse: () => null,
        );
    final routeVehicleId = routeObj?['vehicle_id']?.toString();
    return _vehicles.where((v) {
      final matchesDirect = v['route_id']?.toString() == _selectedRouteId;
      final matchesRouteVeh =
          routeVehicleId != null && v['id']?.toString() == routeVehicleId;
      return matchesDirect || matchesRouteVeh;
    }).toList();
  }

  List<dynamic> get _filteredTrips {
    if (_selectedRouteId == null) return _trips;
    return _trips
        .where((t) => t['route_id']?.toString() == _selectedRouteId)
        .toList();
  }

  List<dynamic> get _filteredAlerts {
    if (_selectedRouteId == null) return _alerts;
    return _alerts
        .where((a) => a['route_id']?.toString() == _selectedRouteId)
        .toList();
  }

  // ═══════════════════ Computed ═══════════════════
  int get _totalVehicles => _asInt(_summary['total_vehicles']);
  int get _onRoute => _asInt(_summary['on_route']);
  int get _atInstitute => _asInt(_summary['at_institute']);
  int get _returning => _asInt(_summary['returning']);
  int get _delayed => _asInt(_summary['delayed']);
  int get _offline => _asInt(_summary['offline']);
  int get _studentsOnBoard => _asInt(_summary['students_on_board']);
  int get _activeTripsCount {
    final v = _asInt(_summary['active_trips']);
    return v > 0 ? v : _ongoingTrips.length;
  }

  List<dynamic> get _upcomingTrips =>
      _filteredTrips.where((t) => t['status'] == 'scheduled').toList();
  List<dynamic> get _completedTrips =>
      _filteredTrips.where((t) => t['status'] == 'completed').toList();
  List<dynamic> get _ongoingTrips =>
      _filteredTrips.where((t) => t['status'] == 'in_progress').toList();

  int _asInt(dynamic v) => (v is int) ? v : int.tryParse('$v') ?? 0;

  String _pct(int part, int total) {
    if (total == 0) return '0%';
    return '${(part / total * 100).toStringAsFixed(2)}%';
  }

  // ═══════════════════ Helpers ═══════════════════
  static const _accent = Color(0xFF6366F1);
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

  Color _statusColor(String? s) {
    switch (s) {
      case 'on_route':
        return _green;
      case 'at_institute':
        return _blue;
      case 'returning':
        return _orange;
      case 'delayed':
        return _red;
      default:
        return _gray;
    }
  }

  String _statusLabel(String? s) {
    switch (s) {
      case 'on_route':
        return 'On Route';
      case 'at_institute':
        return 'Arrived';
      case 'returning':
        return 'Returning';
      case 'delayed':
        return 'Delayed';
      case 'offline':
        return 'Offline';
      default:
        return s ?? 'Unknown';
    }
  }

  String _fmtTime(String? iso) {
    if (iso == null) return '—';
    return DateFormatter.formatTime(iso, fallback: '—');
  }

  // ═══════════════════ BUILD ═══════════════════
  @override
  Widget build(BuildContext context) {
    final w = MediaQuery.of(context).size.width;
    final isMobile = w < 768;

    if (_isLoading) {
      return Scaffold(
        backgroundColor: _bg,
        body: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const CircularProgressIndicator(color: _accent),
            const SizedBox(height: 16),
            Text('Loading Vehicle Dashboard…',
                style: GoogleFonts.inter(color: _textSecondary)),
          ]),
        ),
      );
    }

    return Scaffold(
      backgroundColor: _bg,
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: _loadAll,
          color: _accent,
          child: SingleChildScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            padding: EdgeInsets.fromLTRB(
              isMobile ? 16 : 24,
              isMobile && !hasShellTopBar(context) ? 48 : (isMobile ? 16 : 24),
              isMobile ? 16 : 24,
              isMobile ? 16 : 24,
            ),
            child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildHeader(isMobile),
              if (_errorMessage != null) ...[
                const SizedBox(height: 12),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: _red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: _red.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      const Icon(Icons.error_outline_rounded,
                          color: _red, size: 18),
                      const SizedBox(width: 10),
                      Expanded(
                          child: Text(_errorMessage!,
                              style: GoogleFonts.inter(
                                  fontSize: 12, color: _textPrimary))),
                      TextButton(
                          onPressed: _loadAll, child: const Text('Retry')),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 14),
              _buildMetricsRow(w),
              const SizedBox(height: 16),
              isMobile
                  ? Column(children: [
                      _buildMapPanel(
                        (MediaQuery.sizeOf(context).height * 0.52)
                            .clamp(400.0, 520.0),
                      ),
                      const SizedBox(height: 16),
                      _buildAlertsPanel(),
                      const SizedBox(height: 16),
                      _buildVehicleStatusPanel(),
                      const SizedBox(height: 16),
                      _buildQuickActionsPanel(),
                      const SizedBox(height: 16),
                      _buildTopDelayedPanel(),
                    ])
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(flex: 3, child: _buildMapPanel(500)),
                        const SizedBox(width: 16),
                        Expanded(
                            flex: 2,
                            child: Column(children: [
                              _buildAlertsPanel(),
                              const SizedBox(height: 16),
                              _buildVehicleStatusPanel(),
                              const SizedBox(height: 16),
                              _buildQuickActionsPanel(),
                              const SizedBox(height: 16),
                              _buildTopDelayedPanel(),
                            ])),
                      ],
                    ),
              const SizedBox(height: 20),
              isMobile
                  ? Column(children: [
                      _buildTripsSummary(),
                      const SizedBox(height: 16),
                      _buildUpcomingTrips(),
                    ])
                  : Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _buildTripsSummary()),
                        const SizedBox(width: 16),
                        Expanded(flex: 2, child: _buildUpcomingTrips()),
                      ],
                    ),
              const SizedBox(height: 24),
              _buildFooter(),
            ],
          ),
        ),
      ),
      ),
    );
  }

  // ─────── HEADER ───────
  Widget _routeFilterDropdown() {
    final validSelected =
        _routes.any((r) => r['id']?.toString() == _selectedRouteId)
            ? _selectedRouteId
            : null;
    return Container(
      height: 36,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
        color: _cardBg,
      ),
      child: DropdownButtonHideUnderline(
        child: AppSearchableDropdown<String?>.fromMenuItems(
          value: validSelected,
          dropdownColor: _cardBg,
          icon: Icon(Icons.keyboard_arrow_down_rounded,
              size: 18, color: _textSecondary),
          style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
          items: [
            DropdownMenuItem<String?>(
              value: null,
              child: Text('All Routes',
                  style: GoogleFonts.inter(fontSize: 13, color: _textPrimary)),
            ),
            ..._routes.map((r) => DropdownMenuItem<String?>(
                  value: r['id']?.toString(),
                  child: Text(
                    r['route_name']?.toString() ??
                        r['route_code']?.toString() ??
                        'Route',
                    style: GoogleFonts.inter(fontSize: 13, color: _textPrimary),
                  ),
                )),
          ],
          onChanged: (val) {
            setState(() {
              _selectedRouteId = val;
              _loadedPolylineRouteId = null;
              final list = _filteredVehicles;
              _popupVehicle = list.cast<dynamic>().firstWhere(
                    (v) => _vehiclePoint(v) != null,
                    orElse: () => list.isNotEmpty ? list.first : null,
                  );
            });
            _loadSelectedRoutePolyline();
            final pt =
                _popupVehicle != null ? _vehiclePoint(_popupVehicle) : null;
            if (pt != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _mapController.move(pt, 13.0);
              });
            }
          },
        ),
      ),
    );
  }

  Widget _buildHeader(bool isMobile) {
    final lastStr = DateFormatter.formatTime(_lastUpdated.toUtc(), withSeconds: true);
    if (isMobile) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Live Dashboard',
              style: GoogleFonts.inter(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
          const SizedBox(height: 4),
          Text('Real-time overview of all vehicles and transport operations',
              style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _routeFilterDropdown(),
              _refreshButton(),
              if (_isRefreshing)
                const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: _accent)),
              Text('Last updated: $lastStr',
                  style:
                      GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
            ],
          ),
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Live Dashboard',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary)),
              const SizedBox(height: 4),
              Text(
                  'Real-time overview of all vehicles and transport operations',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style:
                      GoogleFonts.inter(fontSize: 13, color: _textSecondary)),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Flexible(
          flex: 2,
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            alignment: WrapAlignment.end,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              _routeFilterDropdown(),
              _iconBtn(
                _isFullscreen
                    ? Icons.fullscreen_exit_rounded
                    : Icons.fullscreen_rounded,
                tooltip: _isFullscreen ? 'Exit Fullscreen' : 'Fullscreen',
                onPressed: () {
                  setState(() => _isFullscreen = !_isFullscreen);
                  toggleBrowserFullscreen(_isFullscreen);
                },
              ),
              _refreshButton(),
              if (_isRefreshing)
                const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: _accent)),
              Text('Last updated: $lastStr',
                  style:
                      GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
            ],
          ),
        ),
      ],
    );
  }

  Widget _refreshButton() {
    return ElevatedButton.icon(
      onPressed: _loadAll,
      icon: const Icon(Icons.refresh_rounded, size: 16),
      label: const Text('Refresh'),
      style: ElevatedButton.styleFrom(
        backgroundColor: _accent,
        foregroundColor: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w600),
      ),
    );
  }

  Widget _iconBtn(IconData icon, {VoidCallback? onPressed, String? tooltip}) {
    return Container(
      width: 36,
      height: 36,
      decoration: BoxDecoration(
        border: Border.all(color: _border),
        borderRadius: BorderRadius.circular(8),
        color: _cardBg,
      ),
      child: IconButton(
        onPressed: onPressed,
        tooltip: tooltip,
        icon: Icon(icon, size: 18, color: _textSecondary),
        padding: EdgeInsets.zero,
      ),
    );
  }

  // ─────── METRICS ROW ───────
  Widget _buildMetricsRow(double w) {
    final metrics = [
      _M('Total Vehicles', _totalVehicles, _pct(_totalVehicles, _totalVehicles),
          Icons.directions_bus_rounded, _accent),
      _M('On Route', _onRoute, _pct(_onRoute, _totalVehicles),
          Icons.location_on_rounded, _green),
      _M('Arrived at Institute', _atInstitute, _pct(_atInstitute, _totalVehicles),
          Icons.school_rounded, _blue),
      _M('Returning', _returning, _pct(_returning, _totalVehicles),
          Icons.u_turn_left_rounded, _orange),
      _M('Delayed', _delayed, _pct(_delayed, _totalVehicles),
          Icons.timer_outlined, _red),
      _M('Offline', _offline, _pct(_offline, _totalVehicles),
          Icons.wifi_off_rounded, _gray),
      _M('Active Trips', _activeTripsCount,
          _pct(_activeTripsCount, _totalVehicles),
          Icons.alt_route_rounded, const Color(0xFF0EA5E9)),
    ];

    if (w < 768) {
      final mobileCards = [
        _buildStudentsCard(),
        ...metrics.map((m) => _buildMetricCard(m)),
      ];
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int idx = 0; idx < mobileCards.length; idx++) ...[
                if (idx > 0) const SizedBox(width: 10),
                SizedBox(
                  width: idx == 0 ? 182 : 168,
                  child: mobileCards[idx],
                ),
              ],
            ],
          ),
        ),
      );
    }

    final allCards = [
      ...metrics.map((m) => _buildMetricCard(m)),
      _buildStudentsCard(),
    ];

    final int cols;
    const double spacing = 12.0;
    if (w >= 1650) {
      cols = 8;
    } else if (w >= 980) {
      cols = 4;
    } else {
      cols = 2;
    }

    final double totalSpacing = (cols - 1) * spacing;
    final double cardWidth = ((w - totalSpacing) / cols).floorToDouble();

    return Wrap(
      spacing: spacing,
      runSpacing: spacing,
      children:
          allCards.map((c) => SizedBox(width: cardWidth, child: c)).toList(),
    );
  }

  Widget _buildMetricCard(_M m) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
                color: m.color.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(10)),
            child: Icon(m.icon, color: m.color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Wrap(
                  spacing: 6,
                  runSpacing: 2,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    Text('${m.value}',
                        style: GoogleFonts.inter(
                            fontSize: 20,
                            fontWeight: FontWeight.w700,
                            color: _textPrimary,
                            height: 1)),
                    Text(m.pct,
                        style: GoogleFonts.inter(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: m.color)),
                  ],
                ),
                const SizedBox(height: 3),
                Text(m.label,
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildStudentsCard() {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: _accent.withValues(alpha: 0.05),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _accent.withValues(alpha: 0.2)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
                color: _accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.people_rounded, color: _accent, size: 19),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Students on Board',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style:
                        GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
                Text(NumberFormat('#,###').format(_studentsOnBoard),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: GoogleFonts.inter(
                        fontSize: 20,
                        fontWeight: FontWeight.w700,
                        color: _accent,
                        height: 1.15)),
                InkWell(
                  onTap: _showStudentsOnBoardDialog,
                  child: Text('View details',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 10,
                          color: _accent,
                          fontWeight: FontWeight.w600,
                          decoration: TextDecoration.underline)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  String get _tileUrlTemplate => kOsmTileUrlTemplate;

  List<Marker> _buildMarkers(List<dynamic> list) {
    final markers = <Marker>[];
    for (final v in list) {
      final pt = _vehiclePoint(v);
      if (pt == null) continue;
      final color = _statusColor(v['live_status']);
      markers.add(Marker(
        point: pt,
        width: 36,
        height: 44,
        child: GestureDetector(
          onTap: () {
            setState(() => _popupVehicle = v);
            _loadSelectedRoutePolyline();
            _mapController.move(pt, _mapController.camera.zoom);
          },
          child: _VehiclePin(
              color: color, isSelected: _popupVehicle?['id'] == v['id']),
        ),
      ));
    }
    return markers;
  }

  LatLng _computeMapCenter(List<Marker> markers) {
    if (markers.isEmpty) return const LatLng(20.5937, 78.9629);
    double latSum = 0, lngSum = 0;
    for (final m in markers) {
      latSum += m.point.latitude;
      lngSum += m.point.longitude;
    }
    return LatLng(latSum / markers.length, lngSum / markers.length);
  }

  // ─────── LIVE MAP ───────
  Widget _buildMapPanel(double height) {
    final visibleVehicles = _filteredVehicles;
    final markers = _buildMarkers(visibleVehicles);
    final center = _computeMapCenter(markers);

    return Container(
      height: height,
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        children: [
          // Map header
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
            child: Row(children: [
              Expanded(
                child: Text(
                  _selectedRouteId == null
                      ? 'Live Map - All Vehicles'
                      : 'Live Map - Filtered Route',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _textPrimary),
                ),
              ),
              const SizedBox(width: 8),
              _mapTab('OSM Map', true, () {}),
              const SizedBox(width: 4),
              _iconBtn(Icons.fullscreen_rounded,
                  tooltip: 'Expand Map', onPressed: _showFullscreenMapDialog),
            ]),
          ),
          Divider(height: 1, color: _border),
          // Map content
          Expanded(
            child: Stack(
              children: [
                ClipRRect(
                  borderRadius: const BorderRadius.only(
                      bottomLeft: Radius.circular(12),
                      bottomRight: Radius.circular(12)),
                  child: FlutterMap(
                    mapController: _mapController,
                    options: MapOptions(
                      initialCenter: center,
                      initialZoom: markers.isEmpty ? 5.0 : 13.0,
                      maxZoom: 18.0,
                      minZoom: 3.0,
                    ),
                    children: [
                      TileLayer(
                        urlTemplate: _tileUrlTemplate,
                        userAgentPackageName: 'com.edushamiit.admin',
                        maxZoom: 19,
                        tileProvider: CancellableNetworkTileProvider(),
                      ),
                      if (_activeRoutePolyline.length >= 2)
                        PolylineLayer(
                          polylines: [
                            Polyline(
                              points: _activeRoutePolyline,
                              color: _accent,
                              strokeWidth: 4.5,
                            ),
                          ],
                        ),
                      if (_activeStopPoints.isNotEmpty)
                        MarkerLayer(
                          markers: _activeStopPoints
                              .map(
                                (pt) => Marker(
                                  point: pt,
                                  width: 14,
                                  height: 14,
                                  child: Container(
                                    decoration: BoxDecoration(
                                      color: Colors.white,
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                          color: _accent, width: 2.5),
                                    ),
                                  ),
                                ),
                              )
                              .toList(),
                        ),
                      MarkerLayer(markers: markers),
                    ],
                  ),
                ),
                if (markers.isEmpty)
                  Positioned(
                    top: 12,
                    left: 16,
                    right: 16,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 8),
                      decoration: BoxDecoration(
                        color: _cardBg.withValues(alpha: 0.94),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: _border),
                      ),
                      child: Row(
                        children: [
                          const Icon(Icons.gps_off_rounded,
                              size: 16, color: _orange),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'No active GPS coordinates reported yet (${visibleVehicles.length} vehicles offline). Pins appear live once trips start.',
                              style: GoogleFonts.inter(
                                  fontSize: 11, color: _textSecondary),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                // Vehicle info popup card
                if (_popupVehicle != null) _buildVehiclePopup(),
                // Legend bar at bottom
                Positioned(
                  left: 0,
                  right: 0,
                  bottom: 0,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
                    decoration: BoxDecoration(
                      color: _cardBg.withValues(alpha: 0.92),
                      border: Border(top: BorderSide(color: _border)),
                    ),
                    child: Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 16,
                      runSpacing: 4,
                      children: [
                        _legendDot(_green, 'On Route'),
                        _legendDot(_blue, 'Arrived'),
                        _legendDot(_orange, 'Returning'),
                        _legendDot(_red, 'Delayed'),
                        _legendDot(_gray, 'Offline'),
                      ],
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

  Widget _mapTab(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.only(right: 4),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
        decoration: BoxDecoration(
          color: active ? _accent : Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: active ? _accent : _border),
        ),
        child: Text(label,
            style: GoogleFonts.inter(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: active ? Colors.white : _textSecondary)),
      ),
    );
  }

  Widget _legendDot(Color c, String label) {
    return Row(mainAxisSize: MainAxisSize.min, children: [
      Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
      const SizedBox(width: 4),
      Text(label,
          style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
    ]);
  }

  Widget _buildVehiclePopup() {
    final v = _popupVehicle!;
    final loc = _vehicleLocation(v);
    final color = _statusColor(v['live_status']);
    final speedNum = loc?['speed'] is num
        ? (loc?['speed'] as num).toDouble()
        : double.tryParse('${loc?['speed']}') ?? 0.0;
    return Positioned(
      left: 12,
      bottom: 44,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 250, minWidth: 200),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: _cardBg.withValues(alpha: 0.96),
            borderRadius: BorderRadius.circular(12),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withValues(alpha: 0.16),
                  blurRadius: 12,
                  offset: const Offset(0, 4))
            ],
            border: Border.all(color: _border),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(children: [
                Expanded(
                  child: Text(
                      v['vehicle_no'] ??
                          v['registration_no'] ??
                          v['bus_number'] ??
                          'Vehicle',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: _textPrimary)),
                ),
                const SizedBox(width: 4),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                      color: color, borderRadius: BorderRadius.circular(12)),
                  child: Text(_statusLabel(v['live_status']),
                      style: GoogleFonts.inter(
                          fontSize: 9,
                          fontWeight: FontWeight.w700,
                          color: Colors.white)),
                ),
                const SizedBox(width: 4),
                InkWell(
                  onTap: () => setState(() => _popupVehicle = null),
                  child:
                      Icon(Icons.close_rounded, size: 15, color: _textSecondary),
                ),
              ]),
              const SizedBox(height: 6),
              _popupRow('Route', v['route_name'] ?? '—'),
              _popupRow('Driver', v['driver_name'] ?? '—'),
              _popupRow('Speed', '${speedNum.toStringAsFixed(0)} km/h'),
              _popupRow(
                  'ETA',
                  loc?['eta_minutes'] != null
                      ? '${loc!['eta_minutes']} min'
                      : '—'),
              _popupRow('Students', '${v['students_on_board'] ?? 0}'),
              const SizedBox(height: 6),
              InkWell(
                onTap: () => _showVehicleDetailsDialog(v),
                child: Text('View Details',
                    style: GoogleFonts.inter(
                        fontSize: 11,
                        color: _accent,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.underline)),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _popupRow(String label, String value) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 3),
      child: Row(children: [
        SizedBox(
            width: 60,
            child: Text('$label:',
                style: GoogleFonts.inter(
                    fontSize: 10,
                    color: _textSecondary,
                    fontWeight: FontWeight.w500))),
        Expanded(
            child: Text(value,
                style: GoogleFonts.inter(
                    fontSize: 10,
                    color: _textPrimary,
                    fontWeight: FontWeight.w600))),
      ]),
    );
  }

  // ─────── LIVE ALERTS ───────
  Widget _buildAlertsPanel() {
    final visibleAlerts = _filteredAlerts;
    return _card(
      header: Row(children: [
        const Icon(Icons.notifications_active_rounded, size: 16, color: _red),
        const SizedBox(width: 6),
        Expanded(
          child: Text('Live Alerts & Notifications',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: _showAllAlertsDialog,
          child: Text('View All',
              style: GoogleFonts.inter(
                  fontSize: 12, color: _accent, fontWeight: FontWeight.w600)),
        ),
      ]),
      child: visibleAlerts.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(20),
              child: Center(
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.check_circle_outline_rounded,
                      color: _green, size: 28),
                  const SizedBox(height: 6),
                  Text('All clear',
                      style: GoogleFonts.inter(
                          color: _textSecondary, fontSize: 12)),
                ]),
              ),
            )
          : Column(
              children:
                  visibleAlerts.take(4).map((a) => _alertTile(a)).toList()),
    );
  }

  Widget _alertTile(dynamic a) {
    final sev = a['severity'] ?? 'info';
    final sevColor =
        sev == 'critical' ? _red : (sev == 'warning' ? _orange : _blue);
    final routeObj = a['transport_routes'] ?? a['bus_routes'];
    final canUpdate =
        ref.watch(permissionProvider).canUpdate('bus_tracking.screen.live_dashboard');
    return InkWell(
      onTap: canUpdate ? () => _confirmResolveAlert(a) : null,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
            border: Border(bottom: BorderSide(color: _border, width: 0.5))),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                  color: sevColor.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(6)),
              child:
                  Icon(Icons.warning_amber_rounded, color: sevColor, size: 14),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(a['title'] ?? 'Alert',
                        style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: _textPrimary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Text(routeObj?['route_name'] ?? a['message'] ?? '',
                        style: GoogleFonts.inter(
                            fontSize: 10, color: _textSecondary),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis),
                  ]),
            ),
            const SizedBox(width: 8),
            Text(_fmtTime(a['created_at']),
                style: GoogleFonts.inter(fontSize: 10, color: _textSecondary)),
          ],
        ),
      ),
    );
  }

  // ─────── VEHICLE STATUS (DONUT CHART) ───────
  Widget _buildVehicleStatusPanel() {
    final segments = [
      _DonutSeg('On Route', _onRoute, _green),
      _DonutSeg('Arrived', _atInstitute, _blue),
      _DonutSeg('Returning', _returning, _orange),
      _DonutSeg('Delayed', _delayed, _red),
      _DonutSeg('Offline', _offline, _gray),
    ];
    return _card(
      header: Row(children: [
        Expanded(
          child: Text('Vehicle Status',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: () => context.go('/admin/route-management?tab=3'),
          child: Text('View Report',
              style: GoogleFonts.inter(
                  fontSize: 12, color: _accent, fontWeight: FontWeight.w600)),
        ),
      ]),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final donut = SizedBox(
              width: 112,
              height: 112,
              child: CustomPaint(
                painter: _DonutChartPainter(
                    segments: segments, total: _totalVehicles, isDark: _isDark),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('$_totalVehicles',
                          style: GoogleFonts.inter(
                              fontSize: 22,
                              fontWeight: FontWeight.w800,
                              color: _textPrimary)),
                      Text('Total',
                          style: GoogleFonts.inter(
                              fontSize: 10, color: _textSecondary)),
                    ],
                  ),
                ),
              ),
            );
            final legend = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: segments
                  .map((s) => Padding(
                        padding: const EdgeInsets.only(bottom: 6),
                        child: Row(children: [
                          Container(
                              width: 8,
                              height: 8,
                              decoration: BoxDecoration(
                                  color: s.color, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Expanded(
                              child: Text(s.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary))),
                          const SizedBox(width: 4),
                          Text('${s.value}',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  color: _textPrimary)),
                          const SizedBox(width: 4),
                          Text('(${_pct(s.value, _totalVehicles)})',
                              style: GoogleFonts.inter(
                                  fontSize: 10, color: _textSecondary)),
                        ]),
                      ))
                  .toList(),
            );
            if (constraints.maxWidth < 290) {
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
      ),
    );
  }

  // ─────── QUICK ACTIONS ───────
  Widget _buildQuickActionsPanel() {
    final perm = ref.watch(permissionProvider);
    final actions = <_QA>[
      if (perm.canCreate('bus_tracking.screen.vehicles'))
        const _QA(Icons.directions_bus_rounded, 'Add Vehicle', _accent),
      if (perm.canCreate('bus_tracking.screen.drivers'))
        const _QA(Icons.person_add_alt_1_rounded, 'Add Driver', _accent),
      if (perm.canCreate('bus_tracking.screen.routes')) ...[
        const _QA(Icons.route_rounded, 'Add Route', _accent),
        const _QA(Icons.location_on_rounded, 'Add Stop', _accent),
      ],
      if (perm.canCreate('bus_tracking.screen.live_dashboard') ||
          perm.canUpdate('bus_tracking.screen.live_dashboard')) ...[
        const _QA(Icons.notifications_rounded, 'Send Notification', _accent),
        const _QA(Icons.add_road_rounded, 'Create Trip', _accent),
        const _QA(Icons.emergency_rounded, 'Emergency Alert', _red),
      ],
      const _QA(Icons.bar_chart_rounded, 'View Reports', _accent),
    ];
    return _card(
      header: Text('Quick Actions',
          style: GoogleFonts.inter(
              fontSize: 14, fontWeight: FontWeight.w700, color: _textPrimary)),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: LayoutBuilder(
          builder: (context, constraints) {
            final int cols = constraints.maxWidth < 360
                ? 2
                : (constraints.maxWidth < 520 ? 3 : 4);
            return GridView.builder(
              itemCount: actions.length,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: cols,
                mainAxisExtent: 82,
                crossAxisSpacing: 8,
                mainAxisSpacing: 8,
              ),
              itemBuilder: (context, index) {
                final a = actions[index];
                return InkWell(
                  onTap: () => _handleQuickAction(a.label),
                  borderRadius: BorderRadius.circular(8),
                  child: Container(
                    padding: const EdgeInsets.all(6),
                    decoration: BoxDecoration(
                      border: Border.all(color: _border),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(a.icon, color: a.color, size: 18),
                        const SizedBox(height: 4),
                        Text(a.label,
                            style: GoogleFonts.inter(
                                fontSize: 9.5,
                                fontWeight: FontWeight.w600,
                                color: _textPrimary),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  // ─────── TOP DELAYED ───────
  Widget _buildTopDelayedPanel() {
    return _card(
      header: Text('Top Delayed Vehicles',
          style: GoogleFonts.inter(
              fontSize: 14, fontWeight: FontWeight.w700, color: _textPrimary)),
      child: _topDelayed.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(16),
              child: Text('No delays detected 🎉',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 12)))
          : Column(
              children: [
                Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  child: Row(children: [
                    Expanded(
                        flex: 2,
                        child: Text('Vehicle',
                            style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _textSecondary))),
                    Expanded(
                        flex: 2,
                        child: Text('Route',
                            style: GoogleFonts.inter(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: _textSecondary))),
                    Text('Delay Time',
                        style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: _textSecondary)),
                  ]),
                ),
                ..._topDelayed.take(3).map((v) {
                  final delay = v['delay_minutes'] ?? 0;
                  return Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(
                        border: Border(
                            top: BorderSide(color: _border, width: 0.5))),
                    child: Row(children: [
                      Expanded(
                          flex: 2,
                          child: Text(
                              v['vehicle_no'] ??
                                  v['registration_no'] ??
                                  v['bus_number'] ??
                                  '—',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: _textPrimary))),
                      Expanded(
                          flex: 2,
                          child: Text(v['route_name'] ?? '—',
                              style: GoogleFonts.inter(
                                  fontSize: 11, color: _textSecondary))),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 8, vertical: 3),
                        decoration: BoxDecoration(
                            color: _red.withValues(alpha: 0.1),
                            borderRadius: BorderRadius.circular(8)),
                        child: Text('$delay mins',
                            style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: _red)),
                      ),
                    ]),
                  );
                }),
              ],
            ),
    );
  }

  // ─────── TRIPS SUMMARY ───────
  Widget _buildTripsSummary() {
    final totalTrips = _filteredTrips.length;
    final completed = _completedTrips.length;
    final ongoing = _ongoingTrips.length;
    final upcoming = _upcomingTrips.length;
    return _card(
      header: Row(children: [
        Expanded(
          child: Text("Today's Trips Summary",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: _showAllTripsDialog,
          child: Text('View All',
              style: GoogleFonts.inter(
                  fontSize: 12, color: _accent, fontWeight: FontWeight.w600)),
        ),
      ]),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(
          children: [
            _tripStatRow(Icons.circle, const Color(0xFF6366F1), 'Total Trips',
                totalTrips, ''),
            _tripStatRow(Icons.circle, _green, 'Completed Trips', completed,
                totalTrips > 0 ? _pct(completed, totalTrips) : '0%'),
            _tripStatRow(Icons.circle, _blue, 'Ongoing Trips', ongoing,
                totalTrips > 0 ? _pct(ongoing, totalTrips) : '0%'),
            _tripStatRow(Icons.circle, _orange, 'Upcoming Trips', upcoming,
                totalTrips > 0 ? _pct(upcoming, totalTrips) : '0%'),
            const SizedBox(height: 12),
            // QR code section
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: _accent.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: _accent.withValues(alpha: 0.15)),
              ),
              child: Row(children: [
                Container(
                  width: 60,
                  height: 60,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: _border),
                  ),
                  child: QrImageView(
                    data: '${AppConfig.baseUrl}/transport',
                    version: QrVersions.auto,
                    size: 52,
                    padding: EdgeInsets.zero,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Transport App',
                          style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _textPrimary)),
                      Text('Scan to open the driver / student transport portal',
                          style: GoogleFonts.inter(
                              fontSize: 10, color: _textSecondary)),
                    ],
                  ),
                ),
              ]),
            ),
          ],
        ),
      ),
    );
  }

  Widget _tripStatRow(
      IconData icon, Color color, String label, int value, String pct) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(children: [
        Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
        const SizedBox(width: 10),
        Expanded(
            child: Text(label,
                style: GoogleFonts.inter(fontSize: 12, color: _textSecondary))),
        Text('$value',
            style: GoogleFonts.inter(
                fontSize: 14,
                fontWeight: FontWeight.w700,
                color: _textPrimary)),
        if (pct.isNotEmpty) ...[
          const SizedBox(width: 8),
          Text(pct,
              style: GoogleFonts.inter(
                  fontSize: 11, fontWeight: FontWeight.w600, color: color)),
        ],
      ]),
    );
  }

  // ─────── UPCOMING TRIPS TABLE ───────
  Widget _buildUpcomingTrips() {
    final trips = _upcomingTrips.take(5).toList();
    // Also show starting_soon (in_progress) trips
    final allUpcoming = [
      ..._ongoingTrips.take(2),
      ...trips,
    ];
    return _card(
      header: Row(children: [
        Expanded(
          child: Text('Upcoming Trips',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: _textPrimary)),
        ),
        const SizedBox(width: 8),
        InkWell(
          onTap: _showAllTripsDialog,
          child: Text('View All',
              style: GoogleFonts.inter(
                  fontSize: 12, color: _accent, fontWeight: FontWeight.w600)),
        ),
      ]),
      child: allUpcoming.isEmpty
          ? Padding(
              padding: const EdgeInsets.all(20),
              child: Text('No upcoming trips scheduled',
                  style:
                      GoogleFonts.inter(color: _textSecondary, fontSize: 12)))
          : LayoutBuilder(
              builder: (context, constraints) {
                if (constraints.maxWidth < 520) {
                  return ListView.separated(
                    shrinkWrap: true,
                    physics: const NeverScrollableScrollPhysics(),
                    padding: const EdgeInsets.all(12),
                    itemCount: allUpcoming.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 8),
                    itemBuilder: (_, idx) {
                      final t = allUpcoming[idx];
                      final route = t['transport_routes'] ?? t['bus_routes'];
                      final status = t['status'] ?? 'scheduled';
                      final isStarting = status == 'in_progress';
                      return Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: _bg,
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: _border),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(route?['route_name'] ?? '—',
                                      style: GoogleFonts.inter(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 12,
                                          color: _textPrimary)),
                                ),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: (isStarting ? _orange : _blue)
                                        .withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Text(
                                      isStarting
                                          ? 'Starting Soon'
                                          : 'Scheduled',
                                      style: GoogleFonts.inter(
                                          fontSize: 10,
                                          fontWeight: FontWeight.w600,
                                          color:
                                              isStarting ? _orange : _blue)),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              '${route?['vehicle_no'] ?? route?['registration_no'] ?? route?['bus_number'] ?? '—'} • ${route?['driver_name'] ?? 'Unassigned'}',
                              style: GoogleFonts.inter(
                                  fontSize: 11, color: _textSecondary),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              'Start: ${_fmtTime(t['scheduled_start'])}',
                              style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: _textPrimary),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                }

                return SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                        minWidth: math.max(constraints.maxWidth, 620)),
                    child: ResizableDataTable(
                      headingRowHeight: 42,
                      dataRowMinHeight: 44,
                      dataRowMaxHeight: 48,
                      columnSpacing: 20,
                      horizontalMargin: 16,
                      headingRowColor: WidgetStateProperty.all(_isDark
                          ? const Color(0xFF0F172A)
                          : const Color(0xFFF8FAFC)),
                      headingTextStyle: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 0.3,
                          color: _textSecondary),
                      dataTextStyle:
                          GoogleFonts.inter(fontSize: 12, color: _textPrimary),
                      sortColumnIndex: _tripsSortColIdx,
                      sortAscending: _tripsSortDir == 'ASC',
                      columns: [
                        DataColumn(
                            label: const Text('ROUTE'),
                            onSort: (i, a) =>
                                _onSortTrips(i, 'route_name', a)),
                        DataColumn(
                            label: const Text('VEHICLE'),
                            onSort: (i, a) =>
                                _onSortTrips(i, 'vehicle_no', a)),
                        DataColumn(
                            label: const Text('DRIVER'),
                            onSort: (i, a) =>
                                _onSortTrips(i, 'driver_name', a)),
                        DataColumn(
                            label: const Text('START TIME'),
                            onSort: (i, a) =>
                                _onSortTrips(i, 'scheduled_start', a)),
                        DataColumn(
                            label: const Text('STATUS'),
                            onSort: (i, a) => _onSortTrips(i, 'status', a)),
                      ],
                      rows: allUpcoming.map((t) {
                        final route = t['transport_routes'] ?? t['bus_routes'];
                        final status = t['status'] ?? 'scheduled';
                        final isStarting = status == 'in_progress';
                        return DataRow(cells: [
                          DataCell(Text(route?['route_name'] ?? '—',
                              style: GoogleFonts.inter(
                                  fontWeight: FontWeight.w600))),
                          DataCell(Text(route?['vehicle_no'] ??
                              route?['registration_no'] ??
                              route?['bus_number'] ??
                              '—')),
                          DataCell(Text(route?['driver_name'] ?? '—')),
                          DataCell(Text(_fmtTime(t['scheduled_start']))),
                          DataCell(
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: isStarting
                                    ? _orange.withValues(alpha: 0.1)
                                    : _blue.withValues(alpha: 0.1),
                                borderRadius: BorderRadius.circular(12),
                              ),
                              child: Text(
                                  isStarting ? 'Starting Soon' : 'Scheduled',
                                  style: GoogleFonts.inter(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w600,
                                      color: isStarting ? _orange : _blue)),
                            ),
                          ),
                        ]);
                      }).toList(),
                    ),
                  ),
                );
              },
            ),
    );
  }

  // ─────── FOOTER ───────
  Widget _buildFooter() {
    return Center(
      child: Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Text(
            '© ${DateTime.now().year} EduSHAMIIT ERP. All rights reserved.',
            style: GoogleFonts.inter(fontSize: 12, color: _textSecondary)),
      ),
    );
  }

  // ─────── SHARED CARD ───────
  Widget _card({required Widget header, required Widget child}) {
    return Container(
      decoration: BoxDecoration(
        color: _cardBg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: _border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(14, 12, 14, 10),
            child: header,
          ),
          Divider(height: 1, color: _border),
          child,
        ],
      ),
    );
  }

  // ─────── ACTIONS & MODALS ───────
  void _handleQuickAction(String label) {
    switch (label) {
      case 'Add Vehicle':
        context.go('/admin/fleet');
        break;
      case 'Add Driver':
        context.go('/admin/driver-management');
        break;
      case 'Add Route':
        context.go('/admin/route-management');
        break;
      case 'Add Stop':
        context.go('/admin/route-management?tab=1');
        break;
      case 'Send Notification':
        _showBroadcastAlertDialog();
        break;
      case 'Create Trip':
        _showCreateTripDialog();
        break;
      case 'View Reports':
        context.go('/admin/route-management?tab=3');
        break;
      case 'Emergency Alert':
        context.go('/admin/emergency');
        break;
    }
  }

  void _confirmResolveAlert(dynamic alert) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        backgroundColor: _cardBg,
        title: Text(alert['title']?.toString() ?? 'Resolve Alert',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.w700, color: _textPrimary)),
        content: SingleChildScrollView(
          child: Text(
            alert['message']?.toString().isNotEmpty == true
                ? alert['message'].toString()
                : 'Mark this transport alert as resolved?',
            style: GoogleFonts.inter(color: _textSecondary, fontSize: 13),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
                backgroundColor: _green, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.pop(ctx);
              _resolveAlert(alert['id'].toString());
            },
            child: const Text('Mark Resolved'),
          ),
        ],
      ),
    );
  }

  void _showAllAlertsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 520),
        backgroundColor: _cardBg,
        title: Text('Live Alerts (${_filteredAlerts.length})',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.w700, color: _textPrimary)),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 480,
            maxHeight: (MediaQuery.sizeOf(ctx).height -
                    MediaQuery.viewInsetsOf(ctx).bottom -
                    160)
                .clamp(180.0, 380.0),
          ),
          child: SizedBox(
            width: double.maxFinite,
            child: _filteredAlerts.isEmpty
                ? Text('All clear — no unresolved alerts.',
                    style: GoogleFonts.inter(color: _textSecondary))
                : ListView(
                    shrinkWrap: true,
                    children: _filteredAlerts.map((a) {
                      return ListTile(
                        dense: true,
                        title: Text(a['title']?.toString() ?? 'Alert',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.w600,
                                color: _textPrimary)),
                        subtitle: Text(a['message']?.toString() ?? '',
                            style: GoogleFonts.inter(
                                fontSize: 11, color: _textSecondary)),
                        trailing: ref
                                .read(permissionProvider)
                                .canUpdate('bus_tracking.screen.live_dashboard')
                            ? TextButton(
                                onPressed: () {
                                  Navigator.pop(ctx);
                                  _resolveAlert(a['id'].toString());
                                },
                                child: const Text('Resolve'),
                              )
                            : null,
                      );
                    }).toList(),
                  ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close'))
        ],
      ),
    );
  }

  void _showAllTripsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 560),
        backgroundColor: _cardBg,
        title: Text("Today's Trips (${_filteredTrips.length})",
            style: GoogleFonts.inter(
                fontWeight: FontWeight.w700, color: _textPrimary)),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 520,
            maxHeight: (MediaQuery.sizeOf(ctx).height -
                    MediaQuery.viewInsetsOf(ctx).bottom -
                    160)
                .clamp(180.0, 400.0),
          ),
          child: SizedBox(
            width: double.maxFinite,
            child: _filteredTrips.isEmpty
                ? Text('No trips scheduled today.',
                    style: GoogleFonts.inter(color: _textSecondary))
                : ListView(
                    shrinkWrap: true,
                    children: _filteredTrips.map((t) {
                      final r = t['transport_routes'] ?? t['bus_routes'];
                      return ListTile(
                        dense: true,
                        title: Text(r?['route_name']?.toString() ?? 'Route',
                            style: GoogleFonts.inter(
                                fontWeight: FontWeight.w600,
                                color: _textPrimary)),
                        subtitle: Text(
                            '${r?['vehicle_no'] ?? r?['registration_no'] ?? 'Unassigned'} • ${_fmtTime(t['scheduled_start'])}',
                            style: GoogleFonts.inter(
                                fontSize: 11, color: _textSecondary)),
                        trailing: Chip(
                          label: Text(t['status']?.toString() ?? 'scheduled',
                              style: const TextStyle(fontSize: 10)),
                        ),
                      );
                    }).toList(),
                  ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close'))
        ],
      ),
    );
  }

  void _showStudentsOnBoardDialog() {
    final activeWithStudents = _filteredVehicles
        .where((v) =>
            _asInt(v['students_on_board']) > 0 ||
            v['live_status'] == 'on_route')
        .toList();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(maxWidth: 480),
        backgroundColor: _cardBg,
        title: Text('Students On Board ($_studentsOnBoard)',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.w700, color: _textPrimary)),
        content: ConstrainedBox(
          constraints: BoxConstraints(
            maxWidth: 440,
            maxHeight: (MediaQuery.sizeOf(ctx).height -
                    MediaQuery.viewInsetsOf(ctx).bottom -
                    160)
                .clamp(180.0, 360.0),
          ),
          child: SizedBox(
            width: double.maxFinite,
            child: activeWithStudents.isEmpty
                ? Text('No students currently onboard active buses.',
                    style: GoogleFonts.inter(color: _textSecondary))
                : ListView(
                    shrinkWrap: true,
                    children: activeWithStudents
                        .map((v) => ListTile(
                              dense: true,
                              leading: const Icon(Icons.directions_bus_rounded,
                                  color: _accent),
                              title: Text(
                                  v['vehicle_no'] ??
                                      v['registration_no'] ??
                                      'Bus',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w600,
                                      color: _textPrimary)),
                              subtitle: Text(
                                  'Route: ${v['route_name'] ?? '—'} • Driver: ${v['driver_name'] ?? '—'}',
                                  style: GoogleFonts.inter(
                                      fontSize: 11, color: _textSecondary)),
                              trailing: Text(
                                  '${_asInt(v['students_on_board'])} onboard',
                                  style: GoogleFonts.inter(
                                      fontWeight: FontWeight.w700,
                                      color: _accent)),
                            ))
                        .toList(),
                  ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close'))
        ],
      ),
    );
  }

  void _showVehicleDetailsDialog(dynamic v) {
    final loc = _vehicleLocation(v);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        insetPadding: const ResponsiveInsetPadding(),
        backgroundColor: _cardBg,
        title: Text(
            v['vehicle_no'] ?? v['registration_no'] ?? 'Vehicle Telemetry',
            style: GoogleFonts.inter(
                fontWeight: FontWeight.w700, color: _textPrimary)),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _popupRow('Status', _statusLabel(v['live_status'])),
              _popupRow('Model', v['make_model']?.toString() ?? '—'),
              _popupRow('Route', v['route_name']?.toString() ?? '—'),
              _popupRow('Driver', v['driver_name']?.toString() ?? '—'),
              _popupRow('Students', '${v['students_on_board'] ?? 0}'),
              _popupRow('Latitude', '${loc?['latitude'] ?? 'No GPS'}'),
              _popupRow('Longitude', '${loc?['longitude'] ?? 'No GPS'}'),
              _popupRow('Last Ping', _fmtTime(loc?['recorded_at']?.toString())),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text('Close')),
          ElevatedButton(
            onPressed: () {
              Navigator.pop(ctx);
              context.go('/admin/fleet');
            },
            child: const Text('Open Fleet'),
          ),
        ],
      ),
    );
  }

  void _showFullscreenMapDialog() {
    final fsMapController = MapController();
    dynamic selectedVeh = _popupVehicle;
    showDialog(
      context: context,
      useSafeArea: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) {
          final visible = _filteredVehicles;
          final markers = <Marker>[];
          for (final v in visible) {
            final pt = _vehiclePoint(v);
            if (pt == null) continue;
            final color = _statusColor(v['live_status']);
            markers.add(Marker(
              point: pt,
              width: 38,
              height: 46,
              child: GestureDetector(
                onTap: () {
                  setDlgState(() => selectedVeh = v);
                  setState(() => _popupVehicle = v);
                  _loadSelectedRoutePolyline();
                  fsMapController.move(pt, fsMapController.camera.zoom);
                },
                child: _VehiclePin(
                  color: color,
                  isSelected: selectedVeh?['id'] == v['id'],
                ),
              ),
            ));
          }
          final center = _computeMapCenter(markers);
          final loc = selectedVeh != null ? _vehicleLocation(selectedVeh) : null;

          return Dialog(
            insetPadding: EdgeInsets.zero,
            backgroundColor: _bg,
            child: Stack(
              children: [
                FlutterMap(
                  mapController: fsMapController,
                  options: MapOptions(
                    initialCenter: center,
                    initialZoom: markers.isEmpty ? 5.0 : 13.5,
                    maxZoom: 18.5,
                    minZoom: 3.0,
                  ),
                  children: [
                    TileLayer(
                      urlTemplate: _tileUrlTemplate,
                      userAgentPackageName: 'com.edushamiit.admin',
                      maxZoom: 19,
                      tileProvider: CancellableNetworkTileProvider(),
                    ),
                    if (_activeRoutePolyline.length >= 2)
                      PolylineLayer(
                        polylines: [
                          Polyline(
                            points: _activeRoutePolyline,
                            color: _accent,
                            strokeWidth: 4.5,
                          ),
                        ],
                      ),
                    if (_activeStopPoints.isNotEmpty)
                      MarkerLayer(
                        markers: _activeStopPoints
                            .map(
                              (pt) => Marker(
                                point: pt,
                                width: 14,
                                height: 14,
                                child: Container(
                                  decoration: BoxDecoration(
                                    color: Colors.white,
                                    shape: BoxShape.circle,
                                    border:
                                        Border.all(color: _accent, width: 2.5),
                                  ),
                                ),
                              ),
                            )
                            .toList(),
                      ),
                    MarkerLayer(markers: markers),
                  ],
                ),

                // Floating Top Bar
                Positioned(
                  top: 0,
                  left: 0,
                  right: 0,
                  child: SafeArea(
                    bottom: false,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 8),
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
                              constraints: const BoxConstraints(
                                  minWidth: 34, minHeight: 34),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    'Live Fleet Map',
                                    style: GoogleFonts.inter(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: _textPrimary),
                                  ),
                                  Text(
                                    '${markers.length} GPS pins • $_onRoute on route',
                                    style: GoogleFonts.inter(
                                        fontSize: 11, color: _textSecondary),
                                  ),
                                ],
                              ),
                            ),
                            IconButton(
                              tooltip: 'Refresh Telemetry',
                              onPressed: () async {
                                await _loadAll(silent: true);
                                if (ctx.mounted) setDlgState(() {});
                              },
                              icon: const Icon(Icons.refresh_rounded,
                                  color: _accent, size: 20),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Floating Bottom-Right Zoom & Fit Controls
                Positioned(
                  right: 12,
                  bottom: selectedVeh != null ? 148 : 56,
                  child: SafeArea(
                    top: false,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        FloatingActionButton.small(
                          heroTag: 'fsFleetFit',
                          onPressed: () {
                            final pts = [
                              ...markers.map((m) => m.point),
                              ..._activeRoutePolyline,
                              ..._activeStopPoints,
                            ];
                            if (pts.length >= 2) {
                              fsMapController.fitCamera(
                                CameraFit.bounds(
                                  bounds: LatLngBounds.fromPoints(pts),
                                  padding: const EdgeInsets.all(48),
                                ),
                              );
                            } else if (pts.isNotEmpty) {
                              fsMapController.move(pts.first, 14.0);
                            }
                          },
                          backgroundColor: _cardBg,
                          foregroundColor: _accent,
                          child: const Icon(Icons.zoom_out_map_rounded, size: 18),
                        ),
                        const SizedBox(height: 8),
                        FloatingActionButton.small(
                          heroTag: 'fsFleetZoomIn',
                          onPressed: () {
                            fsMapController.move(
                              fsMapController.camera.center,
                              (fsMapController.camera.zoom + 1.0)
                                  .clamp(3.0, 18.5),
                            );
                          },
                          backgroundColor: _cardBg,
                          foregroundColor: _textPrimary,
                          child: const Icon(Icons.add_rounded, size: 18),
                        ),
                        const SizedBox(height: 6),
                        FloatingActionButton.small(
                          heroTag: 'fsFleetZoomOut',
                          onPressed: () {
                            fsMapController.move(
                              fsMapController.camera.center,
                              (fsMapController.camera.zoom - 1.0)
                                  .clamp(3.0, 18.5),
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

                // Bottom Selected Vehicle Telemetry Card or Legend
                Positioned(
                  left: 12,
                  right: 12,
                  bottom: 12,
                  child: SafeArea(
                    top: false,
                    child: selectedVeh != null
                        ? Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                              color: _cardBg.withValues(alpha: 0.96),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: _border),
                              boxShadow: [
                                BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.16),
                                    blurRadius: 12,
                                    offset: const Offset(0, 4)),
                              ],
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 40,
                                  height: 40,
                                  decoration: BoxDecoration(
                                    color: _statusColor(
                                            selectedVeh['live_status'])
                                        .withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(10),
                                  ),
                                  child: Icon(Icons.directions_bus_rounded,
                                      color: _statusColor(
                                          selectedVeh['live_status']),
                                      size: 20),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        selectedVeh['vehicle_no'] ??
                                            selectedVeh['registration_no'] ??
                                            selectedVeh['bus_number'] ??
                                            'Vehicle',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w700,
                                            color: _textPrimary),
                                      ),
                                      Text(
                                        '${selectedVeh['route_name'] ?? '—'} • ${selectedVeh['driver_name'] ?? 'Unassigned'} • ${(loc?['speed'] ?? 0)} km/h',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: GoogleFonts.inter(
                                            fontSize: 11.5,
                                            color: _textSecondary),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      _showVehicleDetailsDialog(selectedVeh),
                                  icon: const Icon(Icons.info_outline_rounded,
                                      color: _accent, size: 20),
                                ),
                                IconButton(
                                  onPressed: () =>
                                      setDlgState(() => selectedVeh = null),
                                  icon: Icon(Icons.close_rounded,
                                      color: _textSecondary, size: 18),
                                ),
                              ],
                            ),
                          )
                        : Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 14, vertical: 8),
                            decoration: BoxDecoration(
                              color: _cardBg.withValues(alpha: 0.94),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: _border),
                            ),
                            child: Wrap(
                              alignment: WrapAlignment.center,
                              spacing: 14,
                              runSpacing: 4,
                              children: [
                                _legendDot(_green, 'On Route'),
                                _legendDot(_blue, 'Arrived'),
                                _legendDot(_orange, 'Returning'),
                                _legendDot(_red, 'Delayed'),
                                _legendDot(_gray, 'Offline'),
                              ],
                            ),
                          ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showBroadcastAlertDialog() {
    final titleCtrl = TextEditingController();
    final msgCtrl = TextEditingController();
    String severity = 'info';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: _cardBg,
          title: Text('Broadcast Transport Notification',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700, color: _textPrimary)),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
              TextField(
                  controller: titleCtrl,
                  decoration: const InputDecoration(
                      labelText: 'Title', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              TextField(
                  controller: msgCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(
                      labelText: 'Message', border: OutlineInputBorder())),
              const SizedBox(height: 12),
              AppSearchableDropdownFormField<String>.fromMenuItems(
                initialValue: severity,
                decoration: const InputDecoration(
                    labelText: 'Severity', border: OutlineInputBorder()),
                items: const [
                  DropdownMenuItem(value: 'info', child: Text('Info')),
                  DropdownMenuItem(value: 'warning', child: Text('Warning')),
                  DropdownMenuItem(value: 'critical', child: Text('Critical')),
                ],
                onChanged: (v) => setDlgState(() => severity = v ?? 'info'),
              ),
            ],
          ),
          ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () async {
                if (titleCtrl.text.trim().isEmpty) return;
                Navigator.pop(ctx);
                try {
                  await ApiService().post('/transport/alerts', {
                    'title': titleCtrl.text.trim(),
                    'message': msgCtrl.text.trim(),
                    'severity': severity,
                    'alert_type': 'broadcast',
                    if (_selectedRouteId != null) 'route_id': _selectedRouteId,
                  });
                  _loadAll(silent: true);
                } catch (e) {
                  if (mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                          backgroundColor: _red,
                          content: Text('Failed to send alert: $e')),
                    );
                  }
                }
              },
              child: const Text('Send Alert'),
            ),
          ],
        ),
      ),
    ).then((_) {
      titleCtrl.dispose();
      msgCtrl.dispose();
    });
  }

  void _showCreateTripDialog() {
    String? routeId =
        _routes.isNotEmpty ? _routes.first['id']?.toString() : null;
    String tripType = 'pickup';
    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          insetPadding: const ResponsiveInsetPadding(),
          backgroundColor: _cardBg,
          title: Text('Schedule New Trip',
              style: GoogleFonts.inter(
                  fontWeight: FontWeight.w700, color: _textPrimary)),
          content: _routes.isEmpty
              ? const Text(
                  'No routes found. Create a route first in Route Management.')
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: routeId,
                        decoration: const InputDecoration(
                            labelText: 'Route', border: OutlineInputBorder()),
                        items: _routes
                            .map((r) => DropdownMenuItem<String>(
                                  value: r['id']?.toString(),
                                  child: Text(
                                      r['route_name']?.toString() ?? 'Route'),
                                ))
                            .toList(),
                        onChanged: (v) => setDlgState(() => routeId = v),
                      ),
                      const SizedBox(height: 12),
                      AppSearchableDropdownFormField<String>.fromMenuItems(
                        initialValue: tripType,
                        decoration: const InputDecoration(
                            labelText: 'Trip Type',
                            border: OutlineInputBorder()),
                        items: const [
                          DropdownMenuItem(
                              value: 'pickup', child: Text('Morning Pickup')),
                          DropdownMenuItem(
                              value: 'drop', child: Text('Afternoon Drop')),
                        ],
                        onChanged: (v) =>
                            setDlgState(() => tripType = v ?? 'pickup'),
                      ),
                    ],
                  ),
                ),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel')),
            if (_routes.isNotEmpty)
              ElevatedButton(
                onPressed: () async {
                  if (routeId == null) return;
                  Navigator.pop(ctx);
                  try {
                    await ApiService().post('/transport/trips', {
                      'route_id': routeId,
                      'trip_type': tripType,
                      'status': 'scheduled',
                      'scheduled_start': DateTime.now().toIso8601String(),
                    });
                    _loadAll(silent: true);
                  } catch (e) {
                    if (mounted) {
                      ScaffoldMessenger.of(context).showSnackBar(
                        SnackBar(
                            backgroundColor: _red,
                            content: Text('Failed to create trip: $e')),
                      );
                    }
                  }
                },
                child: const Text('Create Trip'),
              ),
          ],
        ),
      ),
    );
  }
}

// ═══════════════════ DATA MODELS ═══════════════════
class _M {
  final String label;
  final int value;
  final String pct;
  final IconData icon;
  final Color color;
  const _M(this.label, this.value, this.pct, this.icon, this.color);
}

class _QA {
  final IconData icon;
  final String label;
  final Color color;
  const _QA(this.icon, this.label, this.color);
}

class _DonutSeg {
  final String label;
  final int value;
  final Color color;
  const _DonutSeg(this.label, this.value, this.color);
}

// ═══════════════════ VEHICLE PIN WIDGET ═══════════════════
class _VehiclePin extends StatelessWidget {
  final Color color;
  final bool isSelected;
  const _VehiclePin({required this.color, this.isSelected = false});

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: isSelected ? 32 : 26,
          height: isSelected ? 32 : 26,
          decoration: BoxDecoration(
            color: color,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white, width: 2.5),
            boxShadow: [
              BoxShadow(
                  color: color.withValues(alpha: 0.4),
                  blurRadius: isSelected ? 10 : 6,
                  spreadRadius: isSelected ? 2 : 0),
            ],
          ),
          child: Icon(Icons.directions_bus_rounded,
              color: Colors.white, size: isSelected ? 16 : 13),
        ),
        // Pin tail
        CustomPaint(
          size: const Size(10, 8),
          painter: _PinTailPainter(color),
        ),
      ],
    );
  }
}

class _PinTailPainter extends CustomPainter {
  final Color color;
  _PinTailPainter(this.color);
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

// ═══════════════════ DONUT CHART PAINTER ═══════════════════
class _DonutChartPainter extends CustomPainter {
  final List<_DonutSeg> segments;
  final int total;
  final bool isDark;
  _DonutChartPainter(
      {required this.segments, required this.total, this.isDark = false});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 8;
    const strokeWidth = 18.0;
    const gapAngle = 0.04;

    // Background circle
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = isDark ? const Color(0xFF334155) : const Color(0xFFF1F5F9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth,
    );

    if (total == 0) return;

    double startAngle = -pi / 2;
    for (final seg in segments) {
      if (seg.value == 0) continue;
      final sweepAngle = (seg.value / total) * 2 * pi - gapAngle;
      canvas.drawArc(
        Rect.fromCircle(center: center, radius: radius),
        startAngle,
        sweepAngle,
        false,
        Paint()
          ..color = seg.color
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeWidth
          ..strokeCap = StrokeCap.round,
      );
      startAngle += sweepAngle + gapAngle;
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => true;
}
