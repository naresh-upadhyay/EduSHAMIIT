import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:geolocator/geolocator.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/osm_routing_helper.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'transport_header_and_tabs.dart';
import 'package:edu_shamiit_core/widgets/app_gradient_switch.dart';

class StudentLiveTrackingTab extends StatefulWidget {
  final StudentTransportOverview overview;
  final List<LatLng> routePolyline;
  final MapController mapController;
  final bool isNetworkOffline;
  final Future<void> Function() onRefresh;
  final ValueChanged<String> onSwitchDirection;
  final VoidCallback onViewRoute;
  final VoidCallback onViewMyBus;
  final VoidCallback onContactOffice;
  final VoidCallback onReportIssue;
  final Future<void> Function({
    required String status,
    String? note,
    required bool shareLocation,
    double? latitude,
    double? longitude,
    double? accuracyM,
  }) onUpdateAvailability;

  const StudentLiveTrackingTab({
    super.key,
    required this.overview,
    required this.routePolyline,
    required this.mapController,
    required this.isNetworkOffline,
    required this.onRefresh,
    required this.onSwitchDirection,
    required this.onViewRoute,
    required this.onViewMyBus,
    required this.onContactOffice,
    required this.onReportIssue,
    required this.onUpdateAvailability,
  });

  @override
  State<StudentLiveTrackingTab> createState() => _StudentLiveTrackingTabState();
}

class _StudentLiveTrackingTabState extends State<StudentLiveTrackingTab> {
  late String _availStatus;
  late bool _shareLocation;
  late TextEditingController _noteCtrl;
  bool _updatingAvail = false;

  @override
  void initState() {
    super.initState();
    _availStatus = widget.overview.availability.status;
    _shareLocation = widget.overview.availability.shareLocation;
    _noteCtrl = TextEditingController(text: widget.overview.availability.note);
  }

  @override
  void didUpdateWidget(covariant StudentLiveTrackingTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.overview.availability.status != widget.overview.availability.status ||
        oldWidget.overview.availability.shareLocation != widget.overview.availability.shareLocation) {
      _availStatus = widget.overview.availability.status;
      _shareLocation = widget.overview.availability.shareLocation;
    }
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    super.dispose();
  }

  LatLng _defaultMapCenter() {
    final gps = widget.overview.gps;
    if (gps.hasCoordinates) {
      return LatLng(gps.latitude!, gps.longitude!);
    }
    final myStop = widget.overview.myStopCard;
    if (myStop?.latitude != null && myStop?.longitude != null) {
      return LatLng(myStop!.latitude!, myStop.longitude!);
    }
    for (final s in widget.overview.stops) {
      if (s.latitude != null && s.longitude != null) {
        return LatLng(s.latitude!, s.longitude!);
      }
    }
    return const LatLng(28.6280, 77.3780);
  }

  void _recenterMap() {
    final target = _defaultMapCenter();
    try {
      widget.mapController.move(target, 14.2);
    } catch (_) {}
  }

  void _fitRouteBounds([MapController? customController]) {
    final ctrl = customController ?? widget.mapController;
    final pts = <LatLng>[
      ...widget.routePolyline,
      ...widget.overview.stops
          .where((s) => s.latitude != null && s.longitude != null)
          .map((s) => LatLng(s.latitude!, s.longitude!)),
      if (widget.overview.gps.hasCoordinates)
        LatLng(widget.overview.gps.latitude!, widget.overview.gps.longitude!),
    ];
    if (pts.length < 2) {
      _recenterMap();
      return;
    }
    try {
      ctrl.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.all(36),
        ),
      );
    } catch (_) {
      _recenterMap();
    }
  }

  List<Marker> _buildMapMarkers({
    required List<TransportStopItem> stopPoints,
    required TransportStopItem? instituteStop,
    required StudentStopCard? myStop,
    required LatLng? myStopPoint,
    required LatLng? busPoint,
    required String busLabel,
  }) {
    final gps = widget.overview.gps;
    final o = widget.overview;
    return [
      ...stopPoints.map((s) {
        if (s.isMyStop || (instituteStop != null && s.id == instituteStop.id)) {
          return Marker(
            point: LatLng(s.latitude!, s.longitude!),
            width: 0,
            height: 0,
            child: const SizedBox.shrink(),
          );
        }
        return Marker(
          point: LatLng(s.latitude!, s.longitude!),
          width: 22,
          height: 22,
          child: Tooltip(
            message: '${s.stopName} (${s.scheduledTime ?? ''})',
            child: Container(
              decoration: BoxDecoration(
                color: s.isCompleted ? TransportTheme.green : Colors.white,
                shape: BoxShape.circle,
                border: Border.all(
                  color: s.isCompleted ? Colors.white : const Color(0xFF4F46E5),
                  width: 3,
                ),
                boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
              ),
            ),
          ),
        );
      }),
      if (myStopPoint != null)
        Marker(
          point: myStopPoint,
          width: 155,
          height: 68,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: TransportTheme.green,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
                ),
                child: const Icon(Icons.home_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: const Color(0xFFECFDF5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: TransportTheme.green.withValues(alpha: 0.5)),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: Text(
                  'My Stop (${myStop?.pickupStopName ?? ''})',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: const Color(0xFF166534),
                  ),
                ),
              ),
            ],
          ),
        ),
      if (instituteStop != null)
        Marker(
          point: LatLng(instituteStop.latitude!, instituteStop.longitude!),
          width: 110,
          height: 58,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: TransportTheme.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 6)],
                ),
                child: const Icon(Icons.school_rounded, color: Colors.white, size: 18),
              ),
              const SizedBox(height: 2),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(8),
                  boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 4)],
                ),
                child: Text(
                  instituteStop.stopName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 9.5,
                    fontWeight: FontWeight.w800,
                    color: TransportTheme.textPrimary,
                  ),
                ),
              ),
            ],
          ),
        ),
      if (busPoint != null)
        Marker(
          point: busPoint,
          width: 170,
          height: 92,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: gps.isLive
                        ? TransportTheme.green.withValues(alpha: 0.45)
                        : TransportTheme.amber.withValues(alpha: 0.55),
                  ),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 8)],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      busLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: TransportTheme.textPrimary,
                      ),
                    ),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: gps.isLive ? TransportTheme.green : TransportTheme.amber,
                            shape: BoxShape.circle,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Text(
                          gps.isLive
                              ? (o.eta.etaMyStopMinutes != null
                                  ? '${o.eta.etaMyStopMinutes} min away'
                                  : 'On Route')
                              : 'Last Known',
                          style: GoogleFonts.inter(
                            fontSize: 10,
                            fontWeight: FontWeight.w700,
                            color: gps.isLive ? TransportTheme.green : TransportTheme.amber,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 3),
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: const Color(0xFFF59E0B),
                  shape: BoxShape.circle,
                  border: Border.all(color: Colors.white, width: 2.5),
                  boxShadow: const [BoxShadow(color: Colors.black38, blurRadius: 6)],
                ),
                child: const Icon(
                  Icons.directions_bus_filled_rounded,
                  color: Colors.white,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
    ];
  }

  void _openFullscreenMap({
    required List<LatLng> polylinePoints,
    required List<Marker> markers,
    required String busLabel,
  }) {
    Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => _FullScreenStudentMapPage(
          overview: widget.overview,
          initialCenter: _defaultMapCenter(),
          polylinePoints: polylinePoints,
          markers: markers,
          busLabel: busLabel,
          lastUpdatedText: _formatLastUpdated(widget.overview.gps.lastUpdated),
          onRefresh: widget.onRefresh,
          onSwitchDirection: widget.onSwitchDirection,
        ),
      ),
    );
  }

  String _formatLastUpdated(DateTime? dt) {
    if (dt == null) return 'No ping yet';
    final diff = DateTime.now().toUtc().difference(dt.toUtc());
    if (diff.inSeconds < 45) return 'Updated now';
    if (diff.inMinutes < 60) return '${diff.inMinutes} min ago';
    return DateFormatter.formatTime(dt);
  }

  Future<void> _submitAvailability(String status, bool shareLoc) async {
    setState(() => _updatingAvail = true);
    double? lat;
    double? lng;
    double? acc;

    try {
      if (shareLoc && status != 'not_travelling') {
        final serviceEnabled = await Geolocator.isLocationServiceEnabled();
        if (!serviceEnabled) {
          throw Exception('Device GPS is turned off. Turn on Location to share your pin.');
        }
        var perm = await Geolocator.checkPermission();
        if (perm == LocationPermission.denied) {
          perm = await Geolocator.requestPermission();
        }
        if (perm == LocationPermission.denied || perm == LocationPermission.deniedForever) {
          throw Exception('Location permission denied. Grant permission to share your pin.');
        }
        final pos = await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.high,
            timeLimit: Duration(seconds: 8),
          ),
        );
        lat = pos.latitude;
        lng = pos.longitude;
        acc = pos.accuracy;
      }

      await widget.onUpdateAvailability(
        status: status,
        note: _noteCtrl.text.trim(),
        shareLocation: shareLoc && status != 'not_travelling',
        latitude: lat,
        longitude: lng,
        accuracyM: acc,
      );

      if (mounted) {
        setState(() {
          _availStatus = status;
          _shareLocation = shareLoc && status != 'not_travelling';
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              status == 'not_travelling'
                  ? 'Updated: Not Travelling today (Driver notified)'
                  : (shareLoc
                      ? 'Status & live pin shared with Driver'
                      : 'Travel availability updated'),
            ),
            backgroundColor: TransportTheme.green,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('$e'), backgroundColor: TransportTheme.red),
        );
      }
    } finally {
      if (mounted) setState(() => _updatingAvail = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.overview;
    final gps = o.gps;
    final calc = o.calculatedStatus;
    final busLabel = (o.vehicle?.busNumber ?? '').isNotEmpty
        ? o.vehicle!.busNumber
        : 'Institute Bus';

    Color statusDotColor = TransportTheme.textSecondary;
    if (calc.tone == 'live' || calc.tone == 'success') {
      statusDotColor = TransportTheme.green;
    } else if (calc.tone == 'warning' || calc.tone == 'info') {
      statusDotColor = TransportTheme.amber;
    } else if (calc.tone == 'danger') {
      statusDotColor = TransportTheme.red;
    }

    final stopPoints = o.stops
        .where((s) => s.latitude != null && s.longitude != null)
        .toList();

    final polylinePoints = widget.routePolyline.isNotEmpty
        ? widget.routePolyline
        : stopPoints.map((s) => LatLng(s.latitude!, s.longitude!)).toList();

    final LatLng? busPoint =
        gps.hasCoordinates ? LatLng(gps.latitude!, gps.longitude!) : null;
    final myStop = o.myStopCard;
    final LatLng? myStopPoint =
        (myStop?.latitude != null && myStop?.longitude != null)
            ? LatLng(myStop!.latitude!, myStop.longitude!)
            : null;
    final instituteStop = stopPoints.isNotEmpty ? stopPoints.last : null;

    return RefreshIndicator(
      onRefresh: widget.onRefresh,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 28),
        children: [
          // Top Status Pill Banner (matches Visual Ref 2 left)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: TransportTheme.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0A0F172A),
                  blurRadius: 8,
                  offset: Offset(0, 2),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 10,
                  height: 10,
                  decoration: BoxDecoration(
                    color: statusDotColor,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 9),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        calc.label,
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: TransportTheme.textPrimary,
                        ),
                      ),
                      if (calc.sublabel.isNotEmpty)
                        Text(
                          calc.sublabel,
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: TransportTheme.textSecondary,
                          ),
                        ),
                    ],
                  ),
                ),
                const SizedBox(width: 8),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      _formatLastUpdated(gps.lastUpdated),
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: gps.isLive
                            ? TransportTheme.green
                            : TransportTheme.textSecondary,
                      ),
                    ),
                    InkWell(
                      onTap: widget.onRefresh,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.refresh_rounded,
                                size: 15, color: TransportTheme.primary),
                            const SizedBox(width: 3),
                            Text(
                              'Refresh',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: TransportTheme.primary,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          // Explicit Network / Stale GPS Warning Banner (NEVER disguise old GPS as live)
          if (widget.isNetworkOffline || (gps.warningMessage ?? '').isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
              decoration: BoxDecoration(
                color: widget.isNetworkOffline
                    ? TransportTheme.redSoft
                    : TransportTheme.amberSoft,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: (widget.isNetworkOffline
                          ? TransportTheme.red
                          : TransportTheme.amber)
                      .withValues(alpha: 0.4),
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    widget.isNetworkOffline
                        ? Icons.wifi_off_rounded
                        : Icons.gps_off_rounded,
                    size: 18,
                    color: widget.isNetworkOffline
                        ? TransportTheme.red
                        : TransportTheme.amber,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      widget.isNetworkOffline
                          ? 'Network disconnected. Showing last synced bus status.'
                          : gps.warningMessage!,
                      style: GoogleFonts.inter(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: widget.isNetworkOffline
                            ? const Color(0xFF991B1B)
                            : const Color(0xFF92400E),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],

          const SizedBox(height: 10),

          // Interactive Map Area (Spacious mobile-first viewport + 1-tap Fullscreen)
          Builder(
            builder: (ctx) {
              final markers = _buildMapMarkers(
                stopPoints: stopPoints,
                instituteStop: instituteStop,
                myStop: myStop,
                myStopPoint: myStopPoint,
                busPoint: busPoint,
                busLabel: busLabel,
              );
              final double mapHeight = (MediaQuery.sizeOf(ctx).height * 0.48).clamp(360.0, 480.0);

              return Container(
                height: mapHeight,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: TransportTheme.border),
                  boxShadow: const [
                    BoxShadow(
                      color: Color(0x140F172A),
                      blurRadius: 14,
                      offset: Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(19),
                  child: Stack(
                    children: [
                      FlutterMap(
                        mapController: widget.mapController,
                        options: MapOptions(
                          initialCenter: _defaultMapCenter(),
                          initialZoom: 13.6,
                        ),
                        children: [
                          TileLayer(
                            urlTemplate: kOsmTileUrlTemplate,
                            userAgentPackageName: 'com.shamiit.edu_shamiit_admin',
                            maxZoom: 19,
                          ),
                          if (polylinePoints.length >= 2)
                            PolylineLayer(
                              polylines: [
                                Polyline(
                                  points: polylinePoints,
                                  strokeWidth: 5.5,
                                  color: const Color(0xFF4F46E5),
                                ),
                              ],
                            ),
                          MarkerLayer(markers: markers),
                        ],
                      ),

                      // Top-left Direction Switcher (Pickup / Drop)
                      Positioned(
                        top: 10,
                        left: 10,
                        child: Container(
                          padding: const EdgeInsets.all(3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(color: Colors.black12, blurRadius: 6),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _MapToggleChip(
                                label: 'Pickup',
                                selected: o.tripDirection == 'pickup',
                                onTap: () => widget.onSwitchDirection('pickup'),
                              ),
                              _MapToggleChip(
                                label: 'Drop',
                                selected: o.tripDirection == 'drop',
                                onTap: () => widget.onSwitchDirection('drop'),
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Top-right Fullscreen Map Button
                      Positioned(
                        top: 10,
                        right: 10,
                        child: Material(
                          color: Colors.transparent,
                          child: InkWell(
                            onTap: () => _openFullscreenMap(
                              polylinePoints: polylinePoints,
                              markers: markers,
                              busLabel: busLabel,
                            ),
                            borderRadius: BorderRadius.circular(12),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.94),
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: const [
                                  BoxShadow(color: Colors.black12, blurRadius: 6),
                                ],
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(Icons.fullscreen_rounded, size: 17, color: TransportTheme.primary),
                                  const SizedBox(width: 4),
                                  Text(
                                    'Fullscreen',
                                    style: GoogleFonts.inter(
                                      fontSize: 11,
                                      fontWeight: FontWeight.w700,
                                      color: TransportTheme.textPrimary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),

                      // Bottom-left Live ETA Pill
                      Positioned(
                        left: 10,
                        bottom: 10,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.94),
                            borderRadius: BorderRadius.circular(12),
                            boxShadow: const [
                              BoxShadow(color: Colors.black12, blurRadius: 6),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 7,
                                height: 7,
                                decoration: BoxDecoration(
                                  color: gps.isLive ? TransportTheme.green : statusDotColor,
                                  shape: BoxShape.circle,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                o.eta.etaMyStopMinutes != null
                                    ? 'ETA ${o.eta.etaMyStopMinutes} min'
                                    : (gps.isLive ? 'On Route' : calc.label),
                                style: GoogleFonts.inter(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: TransportTheme.textPrimary,
                                ),
                              ),
                              if (o.eta.distanceToMyStopKm != null) ...[
                                Text(
                                  ' • ${o.eta.distanceToMyStopKm} km',
                                  style: GoogleFonts.inter(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: TransportTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),

                      // Bottom-right Recenter & Fit Bounds Controls
                      Positioned(
                        right: 10,
                        bottom: 10,
                        child: Column(
                          children: [
                            _MapCircleAction(
                              icon: Icons.my_location_rounded,
                              tooltip: 'Recenter',
                              onTap: _recenterMap,
                            ),
                            const SizedBox(height: 8),
                            _MapCircleAction(
                              icon: Icons.zoom_out_map_rounded,
                              tooltip: 'Fit Full Route',
                              onTap: _fitRouteBounds,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),

          const SizedBox(height: 12),

          // Bus Info & 3 ETA Cards Container (matches Visual Ref 2 left bottom)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: TransportTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      width: 64,
                      height: 46,
                      decoration: BoxDecoration(
                        gradient: const LinearGradient(
                          colors: [Color(0xFFFEF3C7), Color(0xFFFDE68A)],
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.directions_bus_filled_rounded,
                          size: 30, color: Color(0xFFD97706)),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            busLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 16,
                              fontWeight: FontWeight.w800,
                              color: TransportTheme.textPrimary,
                            ),
                          ),
                          Text(
                            'Route: ${o.route?.routeName ?? '--'} • ${o.tripDirection == 'drop' ? 'Return' : 'Morning'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 12,
                              color: TransportTheme.textSecondary,
                            ),
                          ),
                          if (o.driver != null && o.driver!.name.isNotEmpty)
                            Text(
                              'Driver: ${o.driver!.name}',
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                color: TransportTheme.textSecondary,
                              ),
                            ),
                        ],
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: gps.isLive ? TransportTheme.greenSoft : TransportTheme.amberSoft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        gps.isLive
                            ? 'On Route'
                            : (gps.gpsStatus == 'trip_completed'
                                ? 'Completed'
                                : (gps.gpsStatus == 'trip_not_started'
                                    ? 'Scheduled'
                                    : 'Offline')),
                        style: GoogleFonts.inter(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: gps.isLive ? TransportTheme.green : TransportTheme.amber,
                        ),
                      ),
                    ),
                  ],
                ),

                const SizedBox(height: 12),

                // 3 ETA Cards
                Row(
                  children: [
                    Expanded(
                      child: _EtaCard(
                        icon: Icons.access_time_rounded,
                        iconColor: TransportTheme.primary,
                        title: 'ETA to My Stop',
                        primary: o.eta.etaMyStopMinutes != null
                            ? '${o.eta.etaMyStopMinutes} min'
                            : '--',
                        secondary: o.eta.distanceToMyStopKm != null
                            ? '${o.eta.distanceToMyStopKm} km'
                            : _formatLastUpdated(o.eta.lastUpdated),
                        highlightColor: TransportTheme.green,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _EtaCard(
                        icon: Icons.location_on_outlined,
                        iconColor: TransportTheme.primary,
                        title: 'Next Stop',
                        primary: o.eta.nextStopName.isNotEmpty
                            ? o.eta.nextStopName
                            : '--',
                        secondary: o.eta.nextStopEtaMinutes != null
                            ? '(${o.eta.nextStopEtaMinutes} min)'
                            : '',
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: _EtaCard(
                        icon: Icons.flag_outlined,
                        iconColor: TransportTheme.primary,
                        title: 'Arrival at Institute',
                        primary: o.eta.instituteEtaClock.isNotEmpty
                            ? o.eta.instituteEtaClock
                            : '--',
                        secondary: o.eta.etaInstituteMinutes != null
                            ? '(In ${o.eta.etaInstituteMinutes} min)'
                            : '',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Today's Trip Status Timeline Card
          if (o.timeline.isNotEmpty)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: TransportTheme.border),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "Today's Trip Status",
                    style: GoogleFonts.inter(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: TransportTheme.textPrimary,
                    ),
                  ),
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: List.generate(o.timeline.length, (i) {
                      final step = o.timeline[i];
                      final isLast = i == o.timeline.length - 1;
                      return Expanded(
                        child: Column(
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: i == 0
                                      ? const SizedBox()
                                      : Container(
                                          height: 2.5,
                                          color: step.completed || step.active
                                              ? TransportTheme.green
                                              : const Color(0xFFE2E8F0),
                                        ),
                                ),
                                CircleAvatar(
                                  radius: 11,
                                  backgroundColor: step.completed
                                      ? TransportTheme.green
                                      : (step.active
                                          ? TransportTheme.primary
                                          : const Color(0xFFCBD5E1)),
                                  child: Icon(
                                    step.completed
                                        ? Icons.check_rounded
                                        : Icons.more_horiz_rounded,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                ),
                                Expanded(
                                  child: isLast
                                      ? const SizedBox()
                                      : Container(
                                          height: 2.5,
                                          color: step.completed
                                              ? TransportTheme.green
                                              : const Color(0xFFE2E8F0),
                                        ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 6),
                            Text(
                              step.label,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 11.5,
                                fontWeight: step.active || step.completed
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: TransportTheme.textPrimary,
                              ),
                            ),
                            Text(
                              step.time,
                              textAlign: TextAlign.center,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: GoogleFonts.inter(
                                fontSize: 10.5,
                                fontWeight: step.active
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: step.active
                                    ? TransportTheme.primary
                                    : TransportTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      );
                    }),
                  ),
                ],
              ),
            ),

          const SizedBox(height: 12),

          // Student Stop Card
          if (myStop != null)
            Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: TransportTheme.primarySoft,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: TransportTheme.primaryMid),
              ),
              child: Row(
                children: [
                  const CircleAvatar(
                    radius: 20,
                    backgroundColor: Color(0xFFDDD6FE),
                    child: Icon(Icons.person_pin_circle_rounded,
                        color: TransportTheme.primary, size: 22),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Your Stop: ${myStop.pickupStopName}',
                          style: GoogleFonts.inter(
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                            color: TransportTheme.textPrimary,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Pickup: ${myStop.pickupTime}  •  Drop: ${myStop.dropTime}',
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            color: TransportTheme.textPrimary,
                          ),
                        ),
                        if (myStop.landmark.isNotEmpty)
                          Text(
                            myStop.landmark,
                            style: GoogleFonts.inter(
                              fontSize: 11,
                              color: TransportTheme.textSecondary,
                            ),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Center Map on Stop',
                    icon: const CircleAvatar(
                      radius: 17,
                      backgroundColor: Colors.white,
                      child: Icon(Icons.location_on_outlined,
                          color: TransportTheme.primary, size: 19),
                    ),
                    onPressed: () {
                      if (myStopPoint != null) {
                        widget.mapController.move(myStopPoint, 15.0);
                      }
                    },
                  ),
                ],
              ),
            ),

          const SizedBox(height: 12),

          // Student Availability & Live Pin Sharing Card (Two-Way Driver Sync)
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: TransportTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    const Icon(Icons.share_location_rounded,
                        size: 19, color: TransportTheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        "Today's Travel Status & Live Pin",
                        style: GoogleFonts.inter(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          color: TransportTheme.textPrimary,
                        ),
                      ),
                    ),
                    if (_updatingAvail)
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                  ],
                ),
                const SizedBox(height: 4),
                Text(
                  'Let the driver know if you are waiting at your stop or not travelling today so they can save route time.',
                  style: GoogleFonts.inter(
                    fontSize: 11.5,
                    color: TransportTheme.textSecondary,
                  ),
                ),
                if (o.onLeaveToday) ...[
                  const SizedBox(height: 8),
                  Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: TransportTheme.amberSoft,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        const Icon(Icons.event_busy_rounded,
                            size: 17, color: TransportTheme.amber),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            'Approved Leave Active Today — Driver automatically notified to skip pickup.',
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: const Color(0xFF92400E),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 10),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _AvailabilityChip(
                      label: 'Going',
                      icon: Icons.directions_walk_rounded,
                      selected: _availStatus == 'going',
                      color: TransportTheme.primary,
                      onTap: () => _submitAvailability('going', _shareLocation),
                    ),
                    _AvailabilityChip(
                      label: 'At Stop',
                      icon: Icons.my_location_rounded,
                      selected: _availStatus == 'at_stop',
                      color: TransportTheme.green,
                      onTap: () => _submitAvailability('at_stop', true),
                    ),
                    _AvailabilityChip(
                      label: 'Not Travelling',
                      icon: Icons.cancel_outlined,
                      selected: _availStatus == 'not_travelling',
                      color: TransportTheme.amber,
                      onTap: () => _submitAvailability('not_travelling', false),
                    ),
                  ],
                ),
                if (_availStatus != 'not_travelling')
                  Material(
                    color: Colors.transparent,
                    child: AppGradientSwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: Text(
                        'Share my live GPS pin with Driver',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      value: _shareLocation,
                      activeThumbColor: Colors.white,
                      onChanged: _updatingAvail
                          ? null
                          : (val) => _submitAvailability(_availStatus, val),
                      activeTrackColor: TransportTheme.green,
                    ),
                  ),
              ],
            ),
          ),

          const SizedBox(height: 12),

          // Actions Row
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _ActionPill(
                icon: Icons.alt_route_rounded,
                label: 'View Route',
                onTap: widget.onViewRoute,
              ),
              _ActionPill(
                icon: Icons.directions_bus_outlined,
                label: 'View My Bus',
                onTap: widget.onViewMyBus,
              ),
              if (o.driver != null && o.driver!.canContact)
                _ActionPill(
                  icon: Icons.phone_outlined,
                  label: 'Contact Driver',
                  onTap: () => launchUrl(Uri.parse('tel:${o.driver!.phone}')),
                ),
              _ActionPill(
                icon: Icons.headset_mic_outlined,
                label: 'Transport Office',
                onTap: widget.onContactOffice,
              ),
              _ActionPill(
                icon: Icons.report_problem_outlined,
                label: 'Report Issue',
                onTap: widget.onReportIssue,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _MapToggleChip extends StatelessWidget {
  final String label;
  final bool selected;
  final VoidCallback onTap;

  const _MapToggleChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(9),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: selected ? TransportTheme.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(9),
        ),
        child: Text(
          label,
          style: GoogleFonts.inter(
            fontSize: 11,
            fontWeight: FontWeight.w700,
            color: selected ? Colors.white : TransportTheme.textPrimary,
          ),
        ),
      ),
    );
  }
}

class _MapCircleAction extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _MapCircleAction({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      shape: const CircleBorder(),
      elevation: 3,
      child: IconButton(
        tooltip: tooltip,
        onPressed: onTap,
        icon: Icon(icon, color: TransportTheme.primary, size: 20),
      ),
    );
  }
}

class _EtaCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String primary;
  final String secondary;
  final Color? highlightColor;

  const _EtaCard({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.primary,
    required this.secondary,
    this.highlightColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 14, color: iconColor),
              const SizedBox(width: 4),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                    color: TransportTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            primary,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: GoogleFonts.inter(
              fontSize: 13.5,
              fontWeight: FontWeight.w800,
              color: highlightColor ?? TransportTheme.textPrimary,
            ),
          ),
          if (secondary.isNotEmpty)
            Text(
              secondary,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: GoogleFonts.inter(
                fontSize: 10.5,
                color: TransportTheme.textSecondary,
              ),
            ),
        ],
      ),
    );
  }
}

class _AvailabilityChip extends StatelessWidget {
  final String label;
  final IconData icon;
  final bool selected;
  final Color color;
  final VoidCallback onTap;

  const _AvailabilityChip({
    required this.label,
    required this.icon,
    required this.selected,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: selected ? color : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: selected ? color : TransportTheme.border),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 15, color: selected ? Colors.white : color),
            const SizedBox(width: 5),
            Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: selected ? Colors.white : TransportTheme.textPrimary,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ActionPill extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;

  const _ActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return OutlinedButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 16),
      label: Text(label),
      style: OutlinedButton.styleFrom(
        foregroundColor: TransportTheme.primary,
        backgroundColor: Colors.white,
        side: const BorderSide(color: Color(0xFFC7D2FE)),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        textStyle: GoogleFonts.inter(fontSize: 12, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _FullScreenStudentMapPage extends StatefulWidget {
  final StudentTransportOverview overview;
  final LatLng initialCenter;
  final List<LatLng> polylinePoints;
  final List<Marker> markers;
  final String busLabel;
  final String lastUpdatedText;
  final Future<void> Function() onRefresh;
  final ValueChanged<String> onSwitchDirection;

  const _FullScreenStudentMapPage({
    required this.overview,
    required this.initialCenter,
    required this.polylinePoints,
    required this.markers,
    required this.busLabel,
    required this.lastUpdatedText,
    required this.onRefresh,
    required this.onSwitchDirection,
  });

  @override
  State<_FullScreenStudentMapPage> createState() => _FullScreenStudentMapPageState();
}

class _FullScreenStudentMapPageState extends State<_FullScreenStudentMapPage> {
  final MapController _fsCtrl = MapController();
  double _zoom = 14.0;
  late String _direction;

  @override
  void initState() {
    super.initState();
    _direction = widget.overview.tripDirection;
  }

  void _fitBounds() {
    final pts = <LatLng>[
      ...widget.polylinePoints,
      ...widget.overview.stops
          .where((s) => s.latitude != null && s.longitude != null)
          .map((s) => LatLng(s.latitude!, s.longitude!)),
      if (widget.overview.gps.hasCoordinates)
        LatLng(widget.overview.gps.latitude!, widget.overview.gps.longitude!),
    ];
    if (pts.length < 2) {
      _fsCtrl.move(widget.initialCenter, 14.5);
      return;
    }
    try {
      _fsCtrl.fitCamera(
        CameraFit.bounds(
          bounds: LatLngBounds.fromPoints(pts),
          padding: const EdgeInsets.fromLTRB(40, 110, 40, 140),
        ),
      );
    } catch (_) {
      _fsCtrl.move(widget.initialCenter, 14.5);
    }
  }

  @override
  Widget build(BuildContext context) {
    final o = widget.overview;
    final gps = o.gps;
    final calc = o.calculatedStatus;

    return Scaffold(
      backgroundColor: const Color(0xFF0F172A),
      body: Stack(
        children: [
          FlutterMap(
            mapController: _fsCtrl,
            options: MapOptions(
              initialCenter: widget.initialCenter,
              initialZoom: _zoom,
              minZoom: 3,
              maxZoom: 19,
              onMapReady: _fitBounds,
            ),
            children: [
              TileLayer(
                urlTemplate: kOsmTileUrlTemplate,
                userAgentPackageName: 'com.shamiit.edu_shamiit_admin',
                maxZoom: 19,
              ),
              if (widget.polylinePoints.length >= 2)
                PolylineLayer(
                  polylines: [
                    Polyline(
                      points: widget.polylinePoints,
                      strokeWidth: 6.0,
                      color: const Color(0xFF4F46E5),
                    ),
                  ],
                ),
              MarkerLayer(markers: widget.markers),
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
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(16),
                        boxShadow: const [
                          BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 4)),
                        ],
                      ),
                      child: Row(
                        children: [
                          IconButton(
                            onPressed: () => Navigator.of(context).pop(),
                            icon: const Icon(Icons.arrow_back_rounded, color: TransportTheme.textPrimary, size: 21),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '${widget.busLabel} • ${o.route?.routeName ?? 'Route'}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w800,
                                    color: TransportTheme.textPrimary,
                                  ),
                                ),
                                Text(
                                  '${calc.label} • ${widget.lastUpdatedText}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: GoogleFonts.inter(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w600,
                                    color: gps.isLive ? TransportTheme.green : TransportTheme.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          IconButton(
                            tooltip: 'Refresh',
                            onPressed: widget.onRefresh,
                            icon: const Icon(Icons.refresh_rounded, color: TransportTheme.primary, size: 20),
                            padding: EdgeInsets.zero,
                            constraints: const BoxConstraints(minWidth: 34, minHeight: 34),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: const [BoxShadow(color: Colors.black12, blurRadius: 6)],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MapToggleChip(
                            label: 'Pickup',
                            selected: _direction == 'pickup',
                            onTap: () {
                              setState(() => _direction = 'pickup');
                              widget.onSwitchDirection('pickup');
                            },
                          ),
                          _MapToggleChip(
                            label: 'Drop',
                            selected: _direction == 'drop',
                            onTap: () {
                              setState(() => _direction = 'drop');
                              widget.onSwitchDirection('drop');
                            },
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Bottom-Right Map Controls
          Positioned(
            right: 12,
            bottom: 126,
            child: SafeArea(
              top: false,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  _MapCircleAction(
                    icon: Icons.my_location_rounded,
                    tooltip: 'Recenter',
                    onTap: () {
                      _zoom = 15.0;
                      _fsCtrl.move(widget.initialCenter, _zoom);
                    },
                  ),
                  const SizedBox(height: 8),
                  _MapCircleAction(
                    icon: Icons.zoom_out_map_rounded,
                    tooltip: 'Fit Full Route',
                    onTap: _fitBounds,
                  ),
                  const SizedBox(height: 8),
                  _MapCircleAction(
                    icon: Icons.add_rounded,
                    tooltip: 'Zoom In',
                    onTap: () {
                      _zoom = (_zoom + 1.0).clamp(3.0, 19.0);
                      _fsCtrl.move(_fsCtrl.camera.center, _zoom);
                    },
                  ),
                  const SizedBox(height: 8),
                  _MapCircleAction(
                    icon: Icons.remove_rounded,
                    tooltip: 'Zoom Out',
                    onTap: () {
                      _zoom = (_zoom - 1.0).clamp(3.0, 19.0);
                      _fsCtrl.move(_fsCtrl.camera.center, _zoom);
                    },
                  ),
                ],
              ),
            ),
          ),

          // Bottom Floating ETA & My Stop Card
          Positioned(
            left: 12,
            right: 12,
            bottom: 12,
            child: SafeArea(
              top: false,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: const [
                    BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 4)),
                  ],
                ),
                child: Row(
                  children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: TransportTheme.primarySoft,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Icon(Icons.directions_bus_filled_rounded, color: TransportTheme.primary, size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            o.myStopCard != null
                                ? 'My Stop: ${o.myStopCard!.pickupStopName}'
                                : 'Next: ${o.eta.nextStopName.isNotEmpty ? o.eta.nextStopName : '--'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 13,
                              fontWeight: FontWeight.w800,
                              color: TransportTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            o.eta.etaMyStopMinutes != null
                                ? 'ETA ${o.eta.etaMyStopMinutes} min (${o.eta.distanceToMyStopKm ?? '--'} km) • Institute ${o.eta.instituteEtaClock.isNotEmpty ? o.eta.instituteEtaClock : '--'}'
                                : 'Next Stop: ${o.eta.nextStopName.isNotEmpty ? o.eta.nextStopName : '--'}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: GoogleFonts.inter(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                              color: TransportTheme.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                      decoration: BoxDecoration(
                        color: gps.isLive ? TransportTheme.greenSoft : TransportTheme.amberSoft,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Text(
                        gps.isLive ? 'LIVE' : 'STANDBY',
                        style: GoogleFonts.inter(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          color: gps.isLive ? TransportTheme.green : TransportTheme.amber,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
