import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:intl/intl.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'transport_header_and_tabs.dart';

class StudentRoutesTab extends StatelessWidget {
  final StudentTransportRoutesData routesData;
  final VoidCallback onViewOnMap;
  final VoidCallback onContactOffice;
  final Future<void> Function({
    required String requestedRouteId,
    required String requestedStopId,
    String? requestedDropStopId,
    required String effectiveFrom,
    required String reason,
    String? notes,
  }) onSubmitChangeRequest;

  const StudentRoutesTab({
    super.key,
    required this.routesData,
    required this.onViewOnMap,
    required this.onContactOffice,
    required this.onSubmitChangeRequest,
  });

  @override
  Widget build(BuildContext context) {
    final overview = routesData.overview;
    final route = overview.route;
    final vehicle = overview.vehicle;
    final driver = overview.driver;
    final stops = overview.stops;
    final busLabel = (vehicle?.busNumber ?? '').isNotEmpty
        ? vehicle!.busNumber
        : 'Bus Assigned';
    final isActive = (overview.activeTrip?.status == 'in_progress' ||
        overview.activeTrip?.status == 'paused' ||
        (overview.assignment?.status ?? 'active') == 'active');

    return RefreshIndicator(
      onRefresh: () async {},
      child: ListView(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
        children: [
          // My Assigned Route Header Card
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: TransportTheme.border),
              boxShadow: const [
                BoxShadow(
                  color: Color(0x0A0F172A),
                  blurRadius: 10,
                  offset: Offset(0, 4),
                ),
              ],
            ),
            child: Row(
              children: [
                Container(
                  width: 78,
                  height: 58,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFFFEF3C7), Color(0xFFFDE68A)],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: const Color(0xFFF59E0B).withValues(alpha: 0.35)),
                  ),
                  child: const Icon(
                    Icons.directions_bus_filled_rounded,
                    size: 36,
                    color: Color(0xFFD97706),
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'My Assigned Route',
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        route?.routeName ?? 'Assigned Institute Route',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          color: TransportTheme.textPrimary,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Wrap(
                        spacing: 6,
                        runSpacing: 4,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            busLabel,
                            style: GoogleFonts.inter(
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                              color: TransportTheme.textPrimary,
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: isActive ? TransportTheme.greenSoft : const Color(0xFFF1F5F9),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              isActive ? 'Active' : 'Inactive',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: isActive ? TransportTheme.green : TransportTheme.textSecondary,
                              ),
                            ),
                          ),
                          if ((route?.routeCode ?? '').isNotEmpty)
                            Text(
                              route!.routeCode,
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: TransportTheme.primary,
                              ),
                            ),
                        ],
                      ),
                      if (driver != null && driver.name.isNotEmpty) ...[
                        const SizedBox(height: 4),
                        Text(
                          'Driver: ${driver.name}',
                          style: GoogleFonts.inter(
                            fontSize: 11.5,
                            color: TransportTheme.textSecondary,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Route Details Section
          Text(
            'Route Details',
            style: GoogleFonts.inter(
              fontSize: 16,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _MetricTile(
                  icon: Icons.pin_drop_outlined,
                  iconColor: TransportTheme.primary,
                  label: 'Total Stops',
                  value: '${stops.isNotEmpty ? stops.length : (route?.totalStops ?? 0)}',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.route_outlined,
                  iconColor: TransportTheme.primary,
                  label: 'Route Distance',
                  value: '${(route?.distanceKm ?? 0).toStringAsFixed(1)} km',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _MetricTile(
                  icon: Icons.schedule_rounded,
                  iconColor: TransportTheme.primary,
                  label: 'Est. Trip Time',
                  value: (route?.estimatedDurationMins ?? 0) > 0
                      ? '${route!.estimatedDurationMins} min'
                      : '--',
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: TransportTheme.border),
            ),
            child: Row(
              children: [
                const Icon(Icons.swap_vert_rounded, size: 16, color: TransportTheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Service Type: ${route?.routeType ?? 'Pickup & Drop'}  •  Direction: ${overview.tripDirection == 'drop' ? 'Drop (Institute → Home)' : 'Pickup (Home → Institute)'}',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: TransportTheme.textSecondary,
                    ),
                  ),
                ),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Route Stops Timeline Card
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: TransportTheme.border),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  overview.tripDirection == 'drop'
                      ? 'Route Stops (Institute to Drop)'
                      : 'Route Stops (Pickup to Institute)',
                  style: GoogleFonts.inter(
                    fontSize: 15.5,
                    fontWeight: FontWeight.w800,
                    color: TransportTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 14),
                if (stops.isEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Center(
                      child: Text(
                        'No stops configured for this route.',
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                    ),
                  )
                else
                  ...List.generate(stops.length, (i) {
                    final s = stops[i];
                    final isFirst = i == 0;
                    final isLast = i == stops.length - 1;
                    return InkWell(
                      onTap: () => _showStopDetailsSheet(context, s),
                      borderRadius: BorderRadius.circular(12),
                      child: _RouteStopTimelineRow(
                        stop: s,
                        isFirst: isFirst,
                        isLast: isLast,
                      ),
                    );
                  }),
              ],
            ),
          ),

          const SizedBox(height: 16),

          // Action Buttons (View on Map & Change Route Request)
          Row(
            children: [
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: onViewOnMap,
                  icon: const Icon(Icons.location_on_outlined, size: 18),
                  label: const Text('View on Map'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: TransportTheme.primary,
                    side: const BorderSide(color: Color(0xFFC7D2FE)),
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 13),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    textStyle: GoogleFonts.inter(fontSize: 13, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: routesData.availableRoutes.isEmpty
                      ? null
                      : () => _openChangeRouteSheet(context),
                  icon: const Icon(Icons.compare_arrows_rounded, size: 18),
                  label: const Text('Change Route\n(Request)', textAlign: TextAlign.center),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: TransportTheme.primary,
                    side: const BorderSide(color: Color(0xFFC7D2FE)),
                    backgroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    textStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            width: double.infinity,
            child: TextButton.icon(
              onPressed: onContactOffice,
              icon: const Icon(Icons.headset_mic_outlined, size: 17),
              label: const Text('Contact Transport Office'),
              style: TextButton.styleFrom(
                foregroundColor: TransportTheme.textSecondary,
                textStyle: GoogleFonts.inter(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
          ),

          if (routesData.changeRequests.isNotEmpty) ...[
            const SizedBox(height: 14),
            Text(
              'Route Change Requests',
              style: GoogleFonts.inter(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: TransportTheme.textPrimary,
              ),
            ),
            const SizedBox(height: 8),
            ...routesData.changeRequests.map((req) => _ChangeRequestCard(request: req)),
          ],
        ],
      ),
    );
  }

  void _showStopDetailsSheet(BuildContext context, TransportStopItem s) {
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
            Row(
              children: [
                CircleAvatar(
                  backgroundColor: s.isMyStop
                      ? TransportTheme.primarySoft
                      : const Color(0xFFF1F5F9),
                  child: Icon(
                    s.isMyStop ? Icons.home_rounded : Icons.place_rounded,
                    color: s.isMyStop ? TransportTheme.primary : TransportTheme.textSecondary,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        s.stopName,
                        style: GoogleFonts.inter(
                          fontSize: 16,
                          fontWeight: FontWeight.w800,
                          color: TransportTheme.textPrimary,
                        ),
                      ),
                      Text(
                        'Sequence #${s.sequence} • ${s.stopType}',
                        style: GoogleFonts.inter(
                          fontSize: 12,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (s.isMyStop)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(
                      color: TransportTheme.primarySoft,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: Text(
                      'My Stop',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: TransportTheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            _InfoLine(label: 'Scheduled Time', value: s.scheduledTime ?? '--'),
            if (s.actualArrival != null)
              _InfoLine(
                label: 'Actual Arrival',
                value: DateFormatter.formatTime(s.actualArrival!),
              ),
            if (s.landmark.isNotEmpty)
              _InfoLine(label: 'Landmark', value: s.landmark),
            _InfoLine(
              label: 'Status',
              value: s.isSkipped
                  ? 'Skipped (No students)'
                  : (s.isCompleted ? 'Completed' : 'Upcoming'),
            ),
            if (s.latitude != null && s.longitude != null)
              _InfoLine(
                label: 'Coordinates',
                value: '${s.latitude!.toStringAsFixed(5)}, ${s.longitude!.toStringAsFixed(5)}',
              ),
            const SizedBox(height: 16),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton.icon(
                onPressed: () {
                  Navigator.pop(ctx);
                  onViewOnMap();
                },
                icon: const Icon(Icons.map_outlined, size: 18),
                label: const Text('Show on Live Map'),
                style: ElevatedButton.styleFrom(
                  backgroundColor: TransportTheme.primary,
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openChangeRouteSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _ChangeRouteRequestSheet(
        availableRoutes: routesData.availableRoutes,
        currentRouteId: routesData.overview.route?.id,
        onSubmit: onSubmitChangeRequest,
      ),
    );
  }
}

class _MetricTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;

  const _MetricTile({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(icon, size: 15, color: iconColor),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: GoogleFonts.inter(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w600,
                    color: TransportTheme.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 15.5,
                fontWeight: FontWeight.w800,
                color: TransportTheme.textPrimary,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RouteStopTimelineRow extends StatelessWidget {
  final TransportStopItem stop;
  final bool isFirst;
  final bool isLast;

  const _RouteStopTimelineRow({
    required this.stop,
    required this.isFirst,
    required this.isLast,
  });

  @override
  Widget build(BuildContext context) {
    final isMine = stop.isMyStop;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
      decoration: BoxDecoration(
        color: isMine ? TransportTheme.primarySoft : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          SizedBox(
            width: 28,
            child: Column(
              children: [
                if (stop.isCompleted && !stop.isSkipped)
                  const CircleAvatar(
                    radius: 12,
                    backgroundColor: TransportTheme.green,
                    child: Icon(Icons.check_rounded, color: Colors.white, size: 14),
                  )
                else if (stop.isSkipped)
                  const CircleAvatar(
                    radius: 12,
                    backgroundColor: TransportTheme.amber,
                    child: Icon(Icons.skip_next_rounded, color: Colors.white, size: 14),
                  )
                else if (isLast)
                  const CircleAvatar(
                    radius: 12,
                    backgroundColor: TransportTheme.primary,
                    child: Icon(Icons.flag_rounded, color: Colors.white, size: 13),
                  )
                else
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: isMine
                        ? TransportTheme.primary
                        : TransportTheme.primarySoft,
                    child: Text(
                      '${stop.sequence}',
                      style: GoogleFonts.inter(
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        color: isMine ? Colors.white : TransportTheme.primary,
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RichText(
                  text: TextSpan(
                    style: GoogleFonts.inter(
                      fontSize: 13.5,
                      fontWeight: isMine || isFirst || isLast
                          ? FontWeight.w800
                          : FontWeight.w500,
                      color: isMine
                          ? TransportTheme.primary
                          : TransportTheme.textPrimary,
                    ),
                    children: [
                      TextSpan(text: stop.stopName),
                      if (isFirst)
                        TextSpan(
                          text: ' (Departure)',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w500,
                            color: TransportTheme.textSecondary,
                          ),
                        )
                      else if (isLast)
                        TextSpan(
                          text: ' (Arrival)',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w500,
                            color: TransportTheme.textSecondary,
                          ),
                        )
                      else if (isMine)
                        TextSpan(
                          text: ' (My Stop)',
                          style: GoogleFonts.inter(
                            fontWeight: FontWeight.w800,
                            color: TransportTheme.primary,
                          ),
                        ),
                    ],
                  ),
                ),
                if (stop.isSkipped)
                  Text(
                    'Skipped (all students absent)',
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: TransportTheme.amber,
                    ),
                  )
                else if (stop.actualArrival != null)
                  Text(
                    'Reached at ${DateFormatter.formatTime(stop.actualArrival!)}',
                    style: GoogleFonts.inter(
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                      color: TransportTheme.green,
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            stop.scheduledTime ?? '--',
            style: GoogleFonts.inter(
              fontSize: 13,
              fontWeight: isMine ? FontWeight.w800 : FontWeight.w600,
              color: isMine ? TransportTheme.primary : TransportTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangeRequestCard extends StatelessWidget {
  final RouteChangeRequestItem request;

  const _ChangeRequestCard({required this.request});

  @override
  Widget build(BuildContext context) {
    final s = request.status.toLowerCase();
    Color badgeBg = TransportTheme.primarySoft;
    Color badgeFg = TransportTheme.primary;
    if (s == 'approved' || s == 'completed') {
      badgeBg = TransportTheme.greenSoft;
      badgeFg = TransportTheme.green;
    } else if (s == 'rejected' || s == 'cancelled') {
      badgeBg = TransportTheme.redSoft;
      badgeFg = TransportTheme.red;
    } else if (s == 'under_review') {
      badgeBg = TransportTheme.amberSoft;
      badgeFg = TransportTheme.amber;
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  '${request.requestedRouteName} • ${request.requestedStopName}',
                  style: GoogleFonts.inter(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w700,
                    color: TransportTheme.textPrimary,
                  ),
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: badgeBg,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Text(
                  s.replaceAll('_', ' ').toUpperCase(),
                  style: GoogleFonts.inter(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    color: badgeFg,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 5),
          Text(
            'Effective From: ${request.effectiveFrom}  •  Reason: ${request.reason}',
            style: GoogleFonts.inter(fontSize: 12, color: TransportTheme.textSecondary),
          ),
          if (request.reviewRemarks.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(
              'Remarks: ${request.reviewRemarks}',
              style: GoogleFonts.inter(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: badgeFg,
              ),
            ),
          ],
        ],
      ),
    );
  }
}

class _InfoLine extends StatelessWidget {
  final String label;
  final String value;

  const _InfoLine({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 5),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 120,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 12.5,
                color: TransportTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 13,
                color: TransportTheme.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ChangeRouteRequestSheet extends StatefulWidget {
  final List<AvailableRouteOption> availableRoutes;
  final String? currentRouteId;
  final Future<void> Function({
    required String requestedRouteId,
    required String requestedStopId,
    String? requestedDropStopId,
    required String effectiveFrom,
    required String reason,
    String? notes,
  }) onSubmit;

  const _ChangeRouteRequestSheet({
    required this.availableRoutes,
    this.currentRouteId,
    required this.onSubmit,
  });

  @override
  State<_ChangeRouteRequestSheet> createState() => _ChangeRouteRequestSheetState();
}

class _ChangeRouteRequestSheetState extends State<_ChangeRouteRequestSheet> {
  final _formKey = GlobalKey<FormState>();
  final _reasonCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();

  late AvailableRouteOption _selectedRoute;
  AvailableRouteStopOption? _selectedStop;
  DateTime _effectiveDate = DateTime.now().add(const Duration(days: 1));
  bool _submitting = false;

  @override
  void initState() {
    super.initState();
    _selectedRoute = widget.availableRoutes.firstWhere(
      (r) => r.id != widget.currentRouteId && r.stops.isNotEmpty,
      orElse: () => widget.availableRoutes.first,
    );
    _selectedStop = _selectedRoute.stops.isNotEmpty ? _selectedRoute.stops.first : null;
  }

  @override
  void dispose() {
    _reasonCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Padding(
      padding: EdgeInsets.fromLTRB(20, 20, 20, 20 + bottomInset),
      child: SingleChildScrollView(
        child: Form(
          key: _formKey,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Request Route / Stop Change',
                style: GoogleFonts.inter(
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                  color: TransportTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Requests are reviewed by the Transport Office before updating your assigned route.',
                style: GoogleFonts.inter(
                  fontSize: 12,
                  color: TransportTheme.textSecondary,
                ),
              ),
              const SizedBox(height: 16),
              DropdownButtonFormField<AvailableRouteOption>(
                initialValue: _selectedRoute,
                decoration: const InputDecoration(
                  labelText: 'Requested Route',
                  border: OutlineInputBorder(),
                ),
                items: widget.availableRoutes
                    .map(
                      (r) => DropdownMenuItem(
                        value: r,
                        child: Text(
                          '${r.routeName} (${r.busNumber})',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) {
                  if (val == null) return;
                  setState(() {
                    _selectedRoute = val;
                    _selectedStop = val.stops.isNotEmpty ? val.stops.first : null;
                  });
                },
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AvailableRouteStopOption>(
                initialValue: _selectedStop,
                decoration: const InputDecoration(
                  labelText: 'Requested Stop',
                  border: OutlineInputBorder(),
                ),
                items: _selectedRoute.stops
                    .map(
                      (s) => DropdownMenuItem(
                        value: s,
                        child: Text(
                          '${s.stopName}${s.scheduledTime != null ? ' (${s.scheduledTime})' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    )
                    .toList(),
                onChanged: (val) => setState(() => _selectedStop = val),
                validator: (v) => v == null ? 'Please select a stop' : null,
              ),
              const SizedBox(height: 12),
              InkWell(
                onTap: () async {
                  final picked = await showDatePicker(
                    context: context,
                    initialDate: _effectiveDate,
                    firstDate: DateTime.now(),
                    lastDate: DateTime.now().add(const Duration(days: 180)),
                  );
                  if (picked != null) {
                    setState(() => _effectiveDate = picked);
                  }
                },
                child: InputDecorator(
                  decoration: const InputDecoration(
                    labelText: 'Effective From Date',
                    border: OutlineInputBorder(),
                    suffixIcon: Icon(Icons.calendar_today_rounded, size: 18),
                  ),
                  child: Text(
                    DateFormatter.formatDate(_effectiveDate),
                    style: GoogleFonts.inter(fontSize: 14),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _reasonCtrl,
                decoration: const InputDecoration(
                  labelText: 'Reason *',
                  hintText: 'e.g. Shifted residence or temporary pickup change',
                  border: OutlineInputBorder(),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Reason is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Additional Information (optional)',
                  border: OutlineInputBorder(),
                ),
              ),
              const SizedBox(height: 18),
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: _submitting
                      ? null
                      : () async {
                          if (!_formKey.currentState!.validate() || _selectedStop == null) return;
                          setState(() => _submitting = true);
                          try {
                            await widget.onSubmit(
                              requestedRouteId: _selectedRoute.id,
                              requestedStopId: _selectedStop!.id,
                              requestedDropStopId: _selectedStop!.id,
                              effectiveFrom: DateFormat('yyyy-MM-dd').format(_effectiveDate),
                              reason: _reasonCtrl.text.trim(),
                              notes: _notesCtrl.text.trim().isEmpty
                                  ? null
                                  : _notesCtrl.text.trim(),
                            );
                            if (context.mounted) Navigator.pop(context);
                          } catch (e) {
                            if (context.mounted) {
                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(content: Text('$e'), backgroundColor: TransportTheme.red),
                              );
                            }
                          } finally {
                            if (mounted) setState(() => _submitting = false);
                          }
                        },
                  style: ElevatedButton.styleFrom(
                    backgroundColor: TransportTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                  child: _submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                        )
                      : Text(
                          'Submit Request for Approval',
                          style: GoogleFonts.inter(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
