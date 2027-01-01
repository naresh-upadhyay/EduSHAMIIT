import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:web_socket_channel/web_socket_channel.dart';

import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/nav_helper.dart';
import 'package:edu_shamiit_core/utils/osm_routing_helper.dart';
import 'package:edu_shamiit_core/utils/page_visibility_service.dart';
import 'package:edu_shamiit_admin/student/core/services/student_api_service.dart';
import 'package:edu_shamiit_admin/student/shared/providers/shell_topbar_provider.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/transport_header_and_tabs.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/live_tracking_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/routes_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/schedule_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/my_bus_tab.dart';
import 'package:edu_shamiit_admin/student/features/student/transport/widgets/alerts_tab.dart';

class StudentTransport extends ConsumerStatefulWidget {
  final int initialTab;
  final String? initialTripId;
  const StudentTransport({
    super.key,
    this.initialTab = 0,
    this.initialTripId,
  });

  @override
  ConsumerState<StudentTransport> createState() => _StudentTransportState();
}

class _StudentTransportState extends ConsumerState<StudentTransport> {
  final StudentApiService _api = StudentApiService();
  final MapController _mapController = MapController();

  late int _activeTabIndex = widget.initialTab.clamp(0, 4); // 0: Live Tracking, 1: Routes, 2: Schedule, 3: My Bus, 4: Alerts
  String? _selectedStudentId;
  String? _tripDirection; // null | 'pickup' | 'drop'
  String _alertCategory = 'all';

  bool _isLoading = true;
  bool _isRefreshing = false;
  bool _isNetworkOffline = false;
  String? _error;

  StudentTransportOverview? _overview;
  StudentTransportRoutesData? _routesData;
  StudentTransportScheduleData? _scheduleData;
  StudentMyBusData? _myBusData;
  StudentTransportAlertsData _alertsData = StudentTransportAlertsData();
  TransportAlertPreferences _alertPrefs = TransportAlertPreferences();

  List<LatLng> _routePolyline = [];
  String _lastPolylineKey = '';

  WebSocketChannel? _wsChannel;
  StreamSubscription? _wsSubscription;
  Timer? _wsReconnectTimer;
  Timer? _fallbackPollTimer;
  String? _wsConnectedRouteId;
  late final _topBarNotifier = ref.read(shellTopBarContextProvider.notifier);

  @override
  void initState() {
    super.initState();
    _loadInitialData();
    _fallbackPollTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted || !PageVisibilityService.instance.isVisible) return;
      if (_wsConnectedRouteId != null && _wsChannel != null) return;
      _silentRefresh();
    });
  }

  @override
  void dispose() {
    _fallbackPollTimer?.cancel();
    _wsReconnectTimer?.cancel();
    _wsSubscription?.cancel();
    try {
      _wsChannel?.sink.close();
    } catch (_) {}
    _mapController.dispose();
    Future.microtask(() {
      try {
        if (_topBarNotifier.mounted) {
          _topBarNotifier.state = null;
        }
      } catch (_) {}
    });
    super.dispose();
  }

  void _syncShellTopBar() {
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final tabLabel = (_activeTabIndex >= 0 && _activeTabIndex < kStudentTransportTabs.length)
          ? kStudentTransportTabs[_activeTabIndex].label
          : 'Live Tracking';
      _topBarNotifier.state = ShellTopBarContext(
        routePrefix: '/student/transport',
        subtitle: tabLabel,
        wards: _overview?.wards ?? const <WardSummary>[],
        selectedWardId: _selectedStudentId,
        requesterRole: _overview?.requesterRole,
        isRefreshing: _isLoading,
        onRefresh: _loadInitialData,
        onSelectWard: (sid) {
          setState(() => _selectedStudentId = sid);
          _loadInitialData();
        },
        unreadAlertsCount: _alertsData.unreadCount,
        onBellTap: () => _switchTab(4),
      );
    });
  }

  Future<void> _loadInitialData() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final now = DateTime.now();
      final startStr = DateFormat('yyyy-MM-dd').format(now);
      final endStr = DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 6)));

      final overview = await _api.getTransportOverview(
        tripType: _tripDirection,
        studentId: _selectedStudentId,
      );

      final resolvedSid = overview.student?.id ?? _selectedStudentId;
      if (!mounted) return;

      setState(() {
        _overview = overview;
        _selectedStudentId = resolvedSid;
        _isNetworkOffline = false;
      });

      if (overview.assigned) {
        final routeId = overview.route?.id ?? overview.assignment?.routeId ?? '';
        _connectWebSocketIfNeeded(routeId);
        _resolveOSRMPolyline(overview.stops);
      }

      // Parallel fetch secondary tabs + alerts
      final results = await Future.wait([
        _api.getTransportRoutes(studentId: resolvedSid).catchError((_) =>
            StudentTransportRoutesData(overview: overview)),
        _api
            .getTransportSchedule(
              startDate: startStr,
              endDate: endStr,
              studentId: resolvedSid,
            )
            .catchError((_) => StudentTransportScheduleData(assigned: overview.assigned)),
        _api.getTransportMyBus(studentId: resolvedSid).catchError((_) =>
            StudentMyBusData(assigned: overview.assigned, overview: overview)),
        _api
            .getTransportAlerts(category: _alertCategory, studentId: resolvedSid)
            .catchError((_) => StudentTransportAlertsData()),
        _api
            .getTransportAlertPreferences()
            .catchError((_) => TransportAlertPreferences()),
      ]);

      if (!mounted) return;
      setState(() {
        _routesData = results[0] as StudentTransportRoutesData;
        _scheduleData = results[1] as StudentTransportScheduleData;
        _myBusData = results[2] as StudentMyBusData;
        _alertsData = results[3] as StudentTransportAlertsData;
        _alertPrefs = results[4] as TransportAlertPreferences;
        _isLoading = false;
      });
      _syncShellTopBar();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _isNetworkOffline = _overview != null;
        _error = e.toString().replaceFirst('ApiException: ', '');
      });
      _syncShellTopBar();
    }
  }

  Future<void> _silentRefresh() async {
    if (_isLoading || _isRefreshing) return;
    _isRefreshing = true;
    try {
      final results = await Future.wait<dynamic>([
        _api.getTransportOverview(
          tripType: _tripDirection,
          studentId: _selectedStudentId,
        ),
        _api
            .getTransportAlerts(category: _alertCategory, studentId: _selectedStudentId)
            .catchError((_) => _alertsData),
      ]);
      final overview = results[0];
      final alerts = results[1];
      if (!mounted) return;
      setState(() {
        _overview = overview;
        _alertsData = alerts;
        _isNetworkOffline = false;
      });
      if (overview.assigned) {
        final routeId = overview.route?.id ?? overview.assignment?.routeId ?? '';
        _connectWebSocketIfNeeded(routeId);
        _resolveOSRMPolyline(overview.stops);
      }
    } catch (_) {
      if (mounted && _overview != null) {
        setState(() => _isNetworkOffline = true);
      }
    } finally {
      _isRefreshing = false;
    }
  }

  Future<void> _connectWebSocketIfNeeded(String routeId) async {
    if (routeId.isEmpty) return;
    if (_wsConnectedRouteId == routeId && _wsChannel != null) return;

    _wsReconnectTimer?.cancel();
    await _wsSubscription?.cancel();
    try {
      await _wsChannel?.sink.close();
    } catch (_) {}

    final uri = await _api.buildTransportWebSocketUri(routeId);
    if (uri == null || !mounted) return;

    try {
      final channel = WebSocketChannel.connect(uri);
      _wsChannel = channel;
      _wsConnectedRouteId = routeId;

      _wsSubscription = channel.stream.listen(
        (raw) {
          _handleWsEvent(raw);
        },
        onError: (_) => _scheduleWsReconnect(routeId),
        onDone: () => _scheduleWsReconnect(routeId),
      );
    } catch (_) {
      _scheduleWsReconnect(routeId);
    }
  }

  void _scheduleWsReconnect(String routeId) {
    _wsConnectedRouteId = null;
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = Timer(const Duration(seconds: 6), () {
      if (mounted) _connectWebSocketIfNeeded(routeId);
    });
  }

  void _handleWsEvent(dynamic raw) {
    try {
      final msg = jsonDecode(raw.toString());
      if (msg is! Map<String, dynamic>) return;
      final event = (msg['event'] ?? '').toString();
      final payload = msg['payload'] as Map<String, dynamic>? ?? {};

      if (event == 'bus_location_updated' && _overview != null) {
        final lat = double.tryParse(payload['latitude']?.toString() ?? '');
        final lng = double.tryParse(payload['longitude']?.toString() ?? '');
        final speed = double.tryParse(payload['speed']?.toString() ?? '') ?? _overview!.gps.speed;
        final heading = double.tryParse(payload['heading']?.toString() ?? '') ?? _overview!.gps.heading;
        if (lat != null && lng != null && mounted) {
          final current = _overview!;
          setState(() {
            _overview = StudentTransportOverview(
              assigned: current.assigned,
              message: current.message,
              requesterRole: current.requesterRole,
              wards: current.wards,
              student: current.student,
              assignment: current.assignment,
              route: current.route,
              vehicle: current.vehicle,
              driver: current.driver,
              activeTrip: current.activeTrip,
              tripDirection: current.tripDirection,
              gps: TransportGpsState(
                latitude: lat,
                longitude: lng,
                speed: speed,
                heading: heading,
                lastUpdated: DateTime.now(),
                ageSeconds: 0,
                isStale: false,
                gpsStatus: 'live',
                warningMessage: null,
              ),
              calculatedStatus: current.calculatedStatus,
              eta: current.eta,
              timeline: current.timeline,
              myStopCard: current.myStopCard,
              studentTripStatus: current.studentTripStatus,
              onLeaveToday: current.onLeaveToday,
              leaveDetails: current.leaveDetails,
              availability: current.availability,
              stops: current.stops,
              recentUpdates: current.recentUpdates,
              emergencyContacts: current.emergencyContacts,
            );
          });
        }
      }

      if (event == 'trip_started' ||
          event == 'trip_ended' ||
          event == 'trip_completed' ||
          event == 'trip_paused' ||
          event == 'trip_resumed' ||
          event == 'trip_action' ||
          event == 'stop_completed' ||
          event == 'stop_skipped' ||
          event == 'student_status_updated' ||
          event == 'student_availability_updated' ||
          event == 'emergency_alert' ||
          event == 'route_deviation' ||
          event == 'route_deviation_alert' ||
          event == 'change_request_reviewed' ||
          event == 'route_change_reviewed') {
        _silentRefresh();
        if (event == 'change_request_reviewed' || event == 'route_change_reviewed') {
          _api
              .getTransportRoutes(studentId: _selectedStudentId)
              .then((r) {
            if (mounted) setState(() => _routesData = r);
          }).catchError((_) {});
        }
      }
    } catch (_) {}
  }

  Future<void> _resolveOSRMPolyline(List<TransportStopItem> stops) async {
    final pts = stops
        .where((s) => s.latitude != null && s.longitude != null)
        .map((s) => LatLng(s.latitude!, s.longitude!))
        .toList();
    if (pts.length < 2) return;

    final key = pts.map((p) => '${p.latitude},${p.longitude}').join(';');
    if (key == _lastPolylineKey && _routePolyline.length > 2) return;
    _lastPolylineKey = key;

    final osmCoords = await OsmRoutingHelper.fetchRoadPolyline(
      pts.map((p) => OsmCoord(p.latitude, p.longitude)).toList(),
      userAgent: 'EduSHAMIIT-Portal/1.0 (com.shamiit.edu_shamiit_admin)',
    );

    if (mounted) {
      setState(() {
        _routePolyline = osmCoords.map((c) => LatLng(c.lat, c.lng)).toList();
      });
    }
  }

  void _switchTab(int index) {
    setState(() => _activeTabIndex = index);
    _syncShellTopBar();
    if (index == 1 && _routesData == null) {
      _api.getTransportRoutes(studentId: _selectedStudentId).then((r) {
        if (mounted) setState(() => _routesData = r);
      }).catchError((_) {});
    } else if (index == 2 && _scheduleData == null) {
      final now = DateTime.now();
      _api
          .getTransportSchedule(
            startDate: DateFormat('yyyy-MM-dd').format(now),
            endDate: DateFormat('yyyy-MM-dd').format(now.add(const Duration(days: 6))),
            studentId: _selectedStudentId,
          )
          .then((s) {
        if (mounted) setState(() => _scheduleData = s);
      }).catchError((_) {});
    } else if (index == 3 && _myBusData == null) {
      _api.getTransportMyBus(studentId: _selectedStudentId).then((b) {
        if (mounted) setState(() => _myBusData = b);
      }).catchError((_) {});
    } else if (index == 4) {
      _api
          .getTransportAlerts(category: _alertCategory, studentId: _selectedStudentId)
          .then((a) {
        if (mounted) setState(() => _alertsData = a);
      }).catchError((_) {});
    }
  }

  void _openContactsSheet() {
    final contacts = _overview?.emergencyContacts ?? const <EmergencyContactItem>[];
    final driver = _overview?.driver;
    showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Transport Office & Contacts',
              style: GoogleFonts.inter(
                fontSize: 17,
                fontWeight: FontWeight.w800,
                color: TransportTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 12),
            if (driver != null && driver.canContact)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: TransportTheme.greenSoft,
                  child: Icon(Icons.directions_bus_rounded, color: TransportTheme.green),
                ),
                title: Text(driver.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('Assigned Driver • ${driver.phone}'),
                trailing: IconButton(
                  icon: const Icon(Icons.call_rounded, color: TransportTheme.green),
                  onPressed: () => launchUrl(Uri.parse('tel:${driver.phone}')),
                ),
              ),
            ...contacts.map(
              (c) => ListTile(
                contentPadding: EdgeInsets.zero,
                leading: const CircleAvatar(
                  backgroundColor: TransportTheme.primarySoft,
                  child: Icon(Icons.support_agent_rounded, color: TransportTheme.primary),
                ),
                title: Text(c.title, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${c.roleName} • ${c.phoneNumber}'),
                trailing: IconButton(
                  icon: const Icon(Icons.call_rounded, color: TransportTheme.primary),
                  onPressed: () => launchUrl(Uri.parse('tel:${c.phoneNumber}')),
                ),
              ),
            ),
            if ((driver == null || !driver.canContact) && contacts.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 12),
                child: Text(
                  'No emergency or transport office numbers configured yet.',
                  style: GoogleFonts.inter(color: TransportTheme.textSecondary),
                ),
              ),
          ],
        ),
      ),
    );
  }

  void _openReportIssueDialog() {
    final titleCtrl = TextEditingController(text: 'Transport Feedback / Issue');
    final msgCtrl = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Report Transport Issue'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: titleCtrl,
              decoration: const InputDecoration(labelText: 'Title', border: OutlineInputBorder()),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: msgCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Describe the issue',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              if (msgCtrl.text.trim().isEmpty) return;
              try {
                await _api.submitTransportIssue(
                  routeId: _overview?.route?.id,
                  title: titleCtrl.text.trim(),
                  message: msgCtrl.text.trim(),
                );
                if (ctx.mounted) Navigator.pop(ctx);
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      content: Text('Issue sent to Transport Office.'),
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
              }
            },
            child: const Text('Submit'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final wards = _overview?.wards ?? const <WardSummary>[];
    final showShellBar = hasShellTopBar(context);

    return Scaffold(
      backgroundColor: TransportTheme.bg,
      body: SafeArea(
        top: !showShellBar,
        child: Column(
          children: [
            if (!showShellBar)
              TransportHeaderBar(
                unreadAlertsCount: _alertsData.unreadCount,
                onBellTap: () => _switchTab(4),
                wards: wards,
                selectedStudentId: _selectedStudentId,
                requesterRole: _overview?.requesterRole,
                isRefreshing: _isLoading,
                onRefresh: _loadInitialData,
                onSelectWard: (sid) {
                  setState(() => _selectedStudentId = sid);
                  _loadInitialData();
                },
              ),
            TransportFiveTabBar(
              activeIndex: _activeTabIndex,
              onTabSelected: _switchTab,
              unreadAlertsCount: _alertsData.unreadCount,
            ),
            Expanded(
              child: _buildBody(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildBody() {
    if (_isLoading && _overview == null) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(color: TransportTheme.primary),
            SizedBox(height: 12),
            Text('Loading Institute Bus details...'),
          ],
        ),
      );
    }

    if (_error != null && _overview == null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.directions_bus_outlined,
                  size: 46, color: TransportTheme.textSecondary),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: GoogleFonts.inter(
                  fontSize: 13.5,
                  color: TransportTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 14),
              ElevatedButton.icon(
                onPressed: _loadInitialData,
                icon: const Icon(Icons.refresh_rounded, size: 17),
                label: const Text('Retry'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: TransportTheme.primary,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }

    final overview = _overview;
    if (overview == null) return const SizedBox.shrink();

    if (!overview.assigned && _activeTabIndex != 4) {
      return UnassignedTransportView(
        message: overview.message ??
            'No institute bus route assigned yet. Contact Transport Office.',
        availableRoutes: _routesData?.availableRoutes ?? const [],
        onRetry: _loadInitialData,
      );
    }

    switch (_activeTabIndex) {
      case 0:
        return StudentLiveTrackingTab(
          overview: overview,
          routePolyline: _routePolyline,
          mapController: _mapController,
          isNetworkOffline: _isNetworkOffline,
          onRefresh: _loadInitialData,
          onSwitchDirection: (dir) {
            setState(() => _tripDirection = dir);
            _loadInitialData();
          },
          onViewRoute: () => _switchTab(1),
          onViewMyBus: () => _switchTab(3),
          onContactOffice: _openContactsSheet,
          onReportIssue: _openReportIssueDialog,
          onUpdateAvailability: ({
            required String status,
            String? note,
            required bool shareLocation,
            double? latitude,
            double? longitude,
            double? accuracyM,
          }) async {
            await _api.setStudentTransportAvailability(
              status: status,
              tripType: overview.tripDirection,
              note: note,
              shareLocation: shareLocation,
              latitude: latitude,
              longitude: longitude,
              accuracyM: accuracyM,
              studentId: _selectedStudentId,
            );
            await _silentRefresh();
          },
        );

      case 1:
        final rData = _routesData ?? StudentTransportRoutesData(overview: overview);
        return StudentRoutesTab(
          routesData: rData,
          onViewOnMap: () => _switchTab(0),
          onContactOffice: _openContactsSheet,
          onSubmitChangeRequest: ({
            required String requestedRouteId,
            required String requestedStopId,
            String? requestedDropStopId,
            required String effectiveFrom,
            required String reason,
            String? notes,
          }) async {
            await _api.submitTransportChangeRequest(
              requestedRouteId: requestedRouteId,
              requestedStopId: requestedStopId,
              requestedDropStopId: requestedDropStopId,
              effectiveFrom: effectiveFrom,
              reason: reason,
              notes: notes,
              studentId: _selectedStudentId,
            );
            final refreshed = await _api.getTransportRoutes(studentId: _selectedStudentId);
            if (mounted) {
              setState(() => _routesData = refreshed);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Route change request submitted for approval.'),
                  backgroundColor: TransportTheme.green,
                ),
              );
            }
          },
        );

      case 2:
        final sData = _scheduleData ??
            StudentTransportScheduleData(assigned: overview.assigned);
        return StudentScheduleTab(
          scheduleData: sData,
          onReloadRange: (sd, ed) async {
            final res = await _api.getTransportSchedule(
              startDate: sd,
              endDate: ed,
              studentId: _selectedStudentId,
            );
            if (mounted) setState(() => _scheduleData = res);
          },
        );

      case 3:
        final mbData = _myBusData ??
            StudentMyBusData(assigned: overview.assigned, overview: overview);
        return StudentMyBusTab(
          myBusData: mbData,
          onBusOnMap: () => _switchTab(0),
          onViewFullRoute: () => _switchTab(1),
          onFetchBusPass: () => _api.getTransportBusPass(studentId: _selectedStudentId),
          onContactOffice: _openContactsSheet,
        );

      case 4:
      default:
        return StudentAlertsTab(
          alertsData: _alertsData,
          selectedCategory: _alertCategory,
          preferences: _alertPrefs,
          onSelectCategory: (cat) async {
            setState(() => _alertCategory = cat);
            final data = await _api.getTransportAlerts(
              category: cat,
              studentId: _selectedStudentId,
            );
            if (mounted) setState(() => _alertsData = data);
          },
          onMarkAllRead: () async {
            await _api.markTransportAlertsRead(studentId: _selectedStudentId);
            final data = await _api.getTransportAlerts(
              category: _alertCategory,
              studentId: _selectedStudentId,
            );
            if (mounted) setState(() => _alertsData = data);
          },
          onTapAlert: (item) async {
            if (!item.isRead && item.source == 'notification') {
              try {
                await _api.markTransportAlertsRead(
                  alertIds: [item.id],
                  studentId: _selectedStudentId,
                );
              } catch (_) {}
            }
            if (item.deepLinkTab == 'routes') {
              _switchTab(1);
            } else if (item.deepLinkTab == 'schedule') {
              _switchTab(2);
            } else if (item.deepLinkTab == 'my_bus') {
              _switchTab(3);
            } else {
              _switchTab(0);
            }
          },
          onSavePreferences: (updated) async {
            final saved = await _api.updateTransportAlertPreferences(updated);
            if (mounted) {
              setState(() => _alertPrefs = saved);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(
                  content: Text('Alert preferences saved'),
                  backgroundColor: TransportTheme.green,
                ),
              );
            }
          },
        );
    }
  }
}
