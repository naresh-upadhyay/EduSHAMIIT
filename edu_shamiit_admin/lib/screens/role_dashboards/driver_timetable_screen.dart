import 'package:edu_shamiit_core/widgets/dropdowns/dropdowns.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/providers/auth_provider.dart';
import 'package:edu_shamiit_core/services/api_service.dart';
import 'package:edu_shamiit_admin/core/file_download_helper.dart';
import 'package:intl/intl.dart';

class DriverTimetableScreen extends ConsumerStatefulWidget {
  const DriverTimetableScreen({super.key});

  @override
  ConsumerState<DriverTimetableScreen> createState() =>
      _DriverTimetableScreenState();
}

class _DriverTimetableScreenState extends ConsumerState<DriverTimetableScreen> {
  DateTime _selectedDate = DateTime.now();
  String _activeViewMode = "Day"; // "Day", "Week", "Month"
  String _selectedRouteFilter = "All Routes";
  bool _isLoading = true;
  String? _errorMessage;

  Map<String, dynamic> _scheduleData = {};
  List<dynamic> _trips = [];
  List<dynamic> _reminders = [];
  List<String> _availableRoutes = ["All Routes"];

  @override
  void initState() {
    super.initState();
    _fetchTimetableData();
  }

  Future<void> _fetchTimetableData() async {
    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });
    try {
      final formattedDate = DateFormat('yyyy-MM-dd').format(_selectedDate);
      final routeParam = _selectedRouteFilter == "All Routes"
          ? ""
          : "&route_filter=${Uri.encodeComponent(_selectedRouteFilter)}";
      final res = await ApiService().get(
          '/transport/driver/timetable?schedule_date=$formattedDate$routeParam&view_mode=$_activeViewMode',
          useCache: false);
      if (!mounted) return;
      if (res['success'] == true && res['data'] != null) {
        final data = res['data'];
        final routesFromApi = List<String>.from(data['available_routes'] ?? []);
        final mergedRoutes = <String>{"All Routes", ...routesFromApi};
        setState(() {
          _scheduleData = Map<String, dynamic>.from(data['schedule'] ?? {});
          _trips = List<dynamic>.from(data['trips'] ?? []);
          _reminders = List<dynamic>.from(data['reminders'] ?? []);
          _availableRoutes = mergedRoutes.toList();
          if (!_availableRoutes.contains(_selectedRouteFilter)) {
            _selectedRouteFilter = "All Routes";
          }
          _isLoading = false;
        });
      } else {
        setState(() {
          _scheduleData = {};
          _trips = [];
          _reminders = [];
          _isLoading = false;
          _errorMessage = res['detail']?.toString() ?? 'Could not load driver timetable.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _scheduleData = {};
        _trips = [];
        _reminders = [];
        _isLoading = false;
        _errorMessage = 'Failed to fetch timetable: $e';
      });
    }
  }

  String _csvEsc(dynamic val) {
    final s = '${val ?? ''}'.replaceAll('"', '""');
    return '"$s"';
  }

  void _exportScheduleCSV() {
    try {
      final buffer = StringBuffer();
      buffer.writeln('Date,${DateFormat('yyyy-MM-dd').format(_selectedDate)}');
      buffer.writeln('Route Code,Route Name,Duty Type,Trip Title,Time Window,Status,Stops,Students');
      for (final t in _trips) {
        buffer.writeln([
          _csvEsc(t['route_code']),
          _csvEsc(t['route_name']),
          _csvEsc(t['duty_type']),
          _csvEsc(t['trip_title']),
          _csvEsc(t['time_window']),
          _csvEsc(t['status']),
          t['total_stops'] ?? 0,
          t['total_students'] ?? 0,
        ].join(','));
      }
      final dateTag = DateFormat('yyyyMMdd').format(_selectedDate);
      downloadFile(buffer.toString(), 'driver_schedule_$dateTag.csv');

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
              "Schedule for ${DateFormat('dd MMM yyyy').format(_selectedDate)} exported to CSV!"),
          backgroundColor: const Color(0xFF10B981),
        ),
      );
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text("CSV export failed: $e"), backgroundColor: Colors.red),
      );
    }
  }

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _selectedDate,
      firstDate: DateTime(2024, 1, 1),
      lastDate: DateTime(2028, 12, 31),
    );
    if (picked != null && picked != _selectedDate) {
      setState(() => _selectedDate = picked);
      _fetchTimetableData();
    }
  }

  void _showRoutesDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.alt_route, color: Theme.of(context).colorScheme.primary),
            const SizedBox(width: 8),
            Text(
                "Assigned Routes (${DateFormat('dd MMM yyyy').format(_selectedDate)})"),
          ],
        ),
        content: SizedBox(
          width: 500,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: _trips.map((t) {
              return ListTile(
                leading: CircleAvatar(
                  backgroundColor: const Color(0xFFEEF2FF),
                  child: Text(
                      t['route_code'].toString().replaceAll('Route ', ''),
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontWeight: FontWeight.bold,
                          fontSize: 11)),
                ),
                title: Text("${t['route_code']} - ${t['route_name']}",
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text("${t['duty_type']} • ${t['time_window']}"),
                trailing: Chip(
                  label: Text("${t['total_stops']} Stops",
                      style:
                          const TextStyle(fontSize: 10, color: Colors.white)),
                  backgroundColor: Theme.of(context).colorScheme.primary,
                ),
              );
            }).toList(),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("Close")),
        ],
      ),
    );
  }

  void _showStopsDialog() {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.pin_drop_outlined, color: Theme.of(context).colorScheme.primary),
            SizedBox(width: 8),
            Text("All Route Stops List"),
          ],
        ),
        content: SizedBox(
          width: 550,
          height: 380,
          child: ListView.builder(
            itemCount: _trips.length,
            itemBuilder: (context, index) {
              final trip = _trips[index];
              final stops = trip['stops'] as List<dynamic>? ?? [];
              return ExpansionTile(
                title: Text("${trip['route_code']} (${stops.length} Stops)",
                    style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text(trip['route_name']),
                children: stops.map<Widget>((s) {
                  return ListTile(
                    dense: true,
                    leading: const Icon(Icons.location_on_outlined,
                        size: 18, color: Color(0xFF64748B)),
                    title:
                        Text(s['stop_name'].toString().replaceAll('\n', ' ')),
                    trailing: Text(s['stop_time'] ?? '',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 11)),
                  );
                }).toList(),
              );
            },
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("Close")),
        ],
      ),
    );
  }

  void _showHistoryDialog() {
    final completedTrips = _trips
        .where((t) => (t['status'] ?? '').toString().toLowerCase() == 'completed')
        .toList();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            Icon(Icons.history, color: Theme.of(context).colorScheme.primary),
            SizedBox(width: 8),
            Text("Completed Trip History"),
          ],
        ),
        content: SizedBox(
          width: 450,
          child: completedTrips.isEmpty
              ? const Padding(
                  padding: EdgeInsets.symmetric(vertical: 16),
                  child: Text("No completed trips for the selected date."),
                )
              : Column(
                  mainAxisSize: MainAxisSize.min,
                  children: completedTrips.map((t) {
                    return ListTile(
                      leading: const Icon(Icons.check_circle, color: Color(0xFF10B981)),
                      title: Text("${t['route_code'] ?? ''} - ${t['route_name'] ?? 'Route'}"),
                      subtitle: Text("${t['duty_type'] ?? ''} • ${t['time_window'] ?? ''}"),
                    );
                  }).toList(),
                ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(ctx), child: const Text("Close")),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF8FAFC),
      body: SingleChildScrollView(
        padding: const EdgeInsets.all(24.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _buildTopHeader(),
            const SizedBox(height: 20),
            _buildMetricsRow(),
            const SizedBox(height: 24),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Left Column: Today's Schedule Cards List / Week View / Month View
                Expanded(
                  flex: 7,
                  child: _activeViewMode == "Week"
                      ? _buildWeekViewSchedule()
                      : _activeViewMode == "Month"
                          ? _buildMonthViewSchedule()
                          : _buildScheduleList(),
                ),
                const SizedBox(width: 20),
                // Right Column: Calendar, Summary, Quick Actions & Reminders
                Expanded(
                  flex: 3,
                  child: _buildRightSidebar(),
                ),
              ],
            )
          ],
        ),
      ),
    );
  }

  // ─── TOP HEADER BAR ────────────────────────────────────────────────────────
  Widget _buildTopHeader() {
    final authState = ref.watch(authProvider);
    final user = authState.userData ?? {};
    final fullName = user['full_name'] ?? 'Ramesh Kumar';
    final avatarUrl = user['avatar_url'];

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "Timetable",
                  style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.bold,
                      color: Color(0xFF0F172A)),
                ),
                SizedBox(height: 4),
                Text(
                  "View your daily schedule and all assigned routes",
                  style: TextStyle(fontSize: 13, color: Color(0xFF64748B)),
                ),
              ],
            ),
            Row(
              children: [
                IconButton(
                  icon: const Icon(Icons.notifications_outlined,
                      color: Color(0xFF64748B)),
                  onPressed: () {},
                ),
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.chat_bubble_outline,
                      color: Color(0xFF64748B)),
                  onPressed: () {},
                ),
                const SizedBox(width: 16),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: Row(
                    children: [
                      CircleAvatar(
                        radius: 16,
                        backgroundColor: Theme.of(context).colorScheme.primary,
                        backgroundImage:
                            avatarUrl != null ? NetworkImage(avatarUrl) : null,
                        child: avatarUrl == null
                            ? Text(fullName.isNotEmpty ? fullName[0] : 'R',
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.bold))
                            : null,
                      ),
                      const SizedBox(width: 8),
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(fullName,
                              style: const TextStyle(
                                  fontSize: 13,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A))),
                          const Text("Driver • UP16 ET 1234",
                              style: TextStyle(
                                  fontSize: 10, color: Color(0xFF64748B))),
                        ],
                      )
                    ],
                  ),
                )
              ],
            )
          ],
        ),
        const SizedBox(height: 16),
        // Filter Controls Row
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Row(
              children: [
                // Date Navigator Button
                GestureDetector(
                  onTap: _pickDate,
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFFE2E8F0)),
                    ),
                    child: Row(
                      children: [
                        Icon(Icons.calendar_today,
                            size: 14, color: Theme.of(context).colorScheme.primary),
                        const SizedBox(width: 8),
                        Text(
                          DateFormat('dd MMM yyyy, EEEE').format(_selectedDate),
                          style: const TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Color(0xFF1E293B)),
                        ),
                        const SizedBox(width: 12),
                        InkWell(
                          onTap: () {
                            setState(() => _selectedDate = _selectedDate
                                .subtract(const Duration(days: 1)));
                            _fetchTimetableData();
                          },
                          child: const Icon(Icons.chevron_left,
                              size: 18, color: Color(0xFF64748B)),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () {
                            setState(() => _selectedDate =
                                _selectedDate.add(const Duration(days: 1)));
                            _fetchTimetableData();
                          },
                          child: const Icon(Icons.chevron_right,
                              size: 18, color: Color(0xFF64748B)),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton(
                  onPressed: () {
                    setState(() => _selectedDate = DateTime.now());
                    _fetchTimetableData();
                  },
                  style: OutlinedButton.styleFrom(
                    backgroundColor: Colors.white,
                    side: const BorderSide(color: Color(0xFFE2E8F0)),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(8)),
                  ),
                  child: Text("Today",
                      style: TextStyle(
                          color: Theme.of(context).colorScheme.primary,
                          fontSize: 13,
                          fontWeight: FontWeight.w600)),
                ),
                const SizedBox(width: 16),
                // View Mode Toggle Segment
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF1F5F9),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: ["Day", "Week", "Month"].map((mode) {
                      final isActive = _activeViewMode == mode;
                      return GestureDetector(
                        onTap: () {
                          setState(() => _activeViewMode = mode);
                          _fetchTimetableData();
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 14, vertical: 6),
                          decoration: BoxDecoration(
                            color: isActive
                                ? Theme.of(context).colorScheme.primary
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            mode,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: isActive
                                  ? Colors.white
                                  : const Color(0xFF64748B),
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const SizedBox(width: 16),
                // Route Dropdown Filter
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: const Color(0xFFE2E8F0)),
                  ),
                  child: DropdownButtonHideUnderline(
                    child: AppSearchableDropdown<String>.fromMenuItems(
                      value: _selectedRouteFilter,
                      icon: const Icon(Icons.keyboard_arrow_down,
                          size: 18, color: Color(0xFF64748B)),
                      items: _availableRoutes.map((r) {
                        return DropdownMenuItem(
                            value: r,
                            child: Text(r,
                                style: const TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500)));
                      }).toList(),
                      onChanged: (val) {
                        setState(
                            () => _selectedRouteFilter = val ?? "All Routes");
                        _fetchTimetableData();
                      },
                    ),
                  ),
                )
              ],
            ),
            ElevatedButton.icon(
              onPressed: _exportScheduleCSV,
              icon: const Icon(Icons.file_download_outlined, size: 16),
              label: const Text("Export Schedule",
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Theme.of(context).colorScheme.primary,
                elevation: 0,
                side: BorderSide(color: Theme.of(context).colorScheme.primary),
                padding:
                    const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(8)),
              ),
            )
          ],
        )
      ],
    );
  }

  // ─── 5 METRICS KPI ROW (DYNAMIC FROM DB QUERY RESULT) ──────────────────────
  Widget _buildMetricsRow() {
    final metrics = [
      {
        "icon": Icons.alt_route_rounded,
        "color": Theme.of(context).colorScheme.primary,
        "val": "${_scheduleData['routes_assigned'] ?? 0}",
        "label": "Routes Assigned"
      },
      {
        "icon": Icons.directions_bus_rounded,
        "color": const Color(0xFF0EA5E9),
        "val": "${_scheduleData['total_trips'] ?? 0}",
        "label": "Trips / Duties"
      },
      {
        "icon": Icons.location_on_rounded,
        "color": const Color(0xFF10B981),
        "val": "${_scheduleData['total_stops'] ?? 0}",
        "label": "Stops"
      },
      {
        "icon": Icons.people_alt_rounded,
        "color": const Color(0xFF8B5CF6),
        "val": "${_scheduleData['total_students'] ?? 0}",
        "label": "Students"
      },
      {
        "icon": Icons.access_time_filled_rounded,
        "color": const Color(0xFFF59E0B),
        "val": "${_scheduleData['total_duty_time'] ?? '0h 0m'}",
        "label": "Total Duty Time"
      },
    ];

    return Row(
      children: metrics.map((m) {
        return Expanded(
          child: Container(
            margin: const EdgeInsets.only(right: 12),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFFE2E8F0)),
              boxShadow: const [
                BoxShadow(
                    color: Color(0x05000000),
                    blurRadius: 4,
                    offset: Offset(0, 2))
              ],
            ),
            child: Row(
              children: [
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: (m['color'] as Color).withValues(alpha: 0.1),
                    shape: BoxShape.circle,
                  ),
                  child: Icon(m['icon'] as IconData,
                      color: m['color'] as Color, size: 20),
                ),
                const SizedBox(width: 12),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(m['val'] as String,
                        style: const TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A))),
                    Text(m['label'] as String,
                        style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFF64748B),
                            fontWeight: FontWeight.w500)),
                  ],
                )
              ],
            ),
          ),
        );
      }).toList(),
    );
  }

  // ─── SCHEDULE LIST (DAY VIEW) ──────────────────────────────────────────────
  Widget _buildScheduleList() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              "Schedule for ${DateFormat('dd MMM yyyy, EEEE').format(_selectedDate)}",
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A)),
            ),
            Text(
              "${_trips.length} Trips Found",
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF64748B)),
            )
          ],
        ),
        const SizedBox(height: 12),
        if (_isLoading)
          const Center(
              child: Padding(
                  padding: EdgeInsets.all(40),
                  child: CircularProgressIndicator()))
        else if (_errorMessage != null)
          Container(
            padding: const EdgeInsets.all(24),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFFCA5A5)),
            ),
            child: Column(
              children: [
                const Icon(Icons.error_outline, size: 36, color: Color(0xFFEF4444)),
                const SizedBox(height: 8),
                Text(_errorMessage!, style: const TextStyle(color: Color(0xFF64748B))),
                const SizedBox(height: 12),
                ElevatedButton(onPressed: _fetchTimetableData, child: const Text('Retry')),
              ],
            ),
          )
        else if (_trips.isEmpty)
          Container(
            padding: const EdgeInsets.all(30),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFE2E8F0)),
            ),
            child: const Center(
              child: Column(
                children: [
                  Icon(Icons.event_busy, size: 36, color: Color(0xFF94A3B8)),
                  SizedBox(height: 8),
                  Text("No trips scheduled for this date",
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          color: Color(0xFF64748B))),
                ],
              ),
            ),
          )
        else
          ..._trips.map((trip) => _buildTripCard(trip)),
      ],
    );
  }

  Widget _buildWeekViewSchedule() {
    // Calculate 7 days of the week starting from Monday of selectedDate
    final firstDayOfWeek =
        _selectedDate.subtract(Duration(days: _selectedDate.weekday - 1));
    final weekDays =
        List.generate(7, (i) => firstDayOfWeek.add(Duration(days: i)));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          "Weekly Schedule (${DateFormat('dd MMM').format(weekDays.first)} - ${DateFormat('dd MMM yyyy').format(weekDays.last)})",
          style: const TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: Color(0xFF0F172A)),
        ),
        const SizedBox(height: 12),
        ...weekDays.map((day) {
          final isSelectedDay = day.year == _selectedDate.year &&
              day.month == _selectedDate.month &&
              day.day == _selectedDate.day;
          final isSunday = (day.weekday == 7);
          final dayName = DateFormat('EEEE, dd MMM').format(day);

          return GestureDetector(
            onTap: () {
              setState(() => _selectedDate = day);
              _fetchTimetableData();
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: isSelectedDay ? const Color(0xFFEEF2FF) : Colors.white,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                    color: isSelectedDay
                        ? Theme.of(context).colorScheme.primary
                        : const Color(0xFFE2E8F0),
                    width: isSelectedDay ? 2 : 1),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 140,
                    child: Text(
                      dayName,
                      style: TextStyle(
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                          color: isSelectedDay
                              ? Theme.of(context).colorScheme.primary
                              : const Color(0xFF0F172A)),
                    ),
                  ),
                  Expanded(
                    child: isSunday
                        ? const Text("Weekend Off - No Duty",
                            style: TextStyle(
                                fontSize: 11,
                                color: Color(0xFF94A3B8),
                                fontStyle: FontStyle.italic))
                        : isSelectedDay
                            ? (_trips.isEmpty
                                ? const Text("No trips scheduled on this day",
                                    style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)))
                                : Wrap(
                                    spacing: 8,
                                    children: _trips.map((t) {
                                      return Chip(
                                        label: Text(
                                            "${t['route_code']} (${t['time_window']})",
                                            style: const TextStyle(fontSize: 10)),
                                        backgroundColor: Theme.of(context).colorScheme.primary,
                                        labelStyle: const TextStyle(color: Colors.white),
                                      );
                                    }).toList(),
                                  ))
                            : const Text("Tap day to load schedule",
                                style: TextStyle(
                                    fontSize: 11,
                                    color: Color(0xFF94A3B8),
                                    fontStyle: FontStyle.italic)),
                  )
                ],
              ),
            ),
          );
        }),
      ],
    );
  }

  Widget _buildMonthViewSchedule() {
    final daysInMonth =
        DateUtils.getDaysInMonth(_selectedDate.year, _selectedDate.month);
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
              "Monthly Overview (${DateFormat('MMMM yyyy').format(_selectedDate)})",
              style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A))),
          const SizedBox(height: 16),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7, childAspectRatio: 1.2),
            itemCount: daysInMonth,
            itemBuilder: (ctx, idx) {
              final dNum = idx + 1;
              final iterDate =
                  DateTime(_selectedDate.year, _selectedDate.month, dNum);
              final isTarget = dNum == _selectedDate.day;
              final isSun = (iterDate.weekday == 7);

              return GestureDetector(
                onTap: () {
                  setState(() => _selectedDate = iterDate);
                  _fetchTimetableData();
                },
                child: Container(
                  margin: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: isTarget
                        ? Theme.of(context).colorScheme.primary
                        : const Color(0xFFF8FAFC),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                        color: isTarget
                            ? Theme.of(context).colorScheme.primary
                            : const Color(0xFFE2E8F0)),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Text("$dNum",
                          style: TextStyle(
                              fontWeight: FontWeight.bold,
                              fontSize: 12,
                              color: isTarget
                                  ? Colors.white
                                  : const Color(0xFF0F172A))),
                      const SizedBox(height: 2),
                      Text(isSun ? "Off" : "${_trips.length} Duties",
                          style: TextStyle(
                              fontSize: 8,
                              color: isTarget
                                  ? Colors.white70
                                  : const Color(0xFF64748B))),
                    ],
                  ),
                ),
              );
            },
          )
        ],
      ),
    );
  }

  Widget _buildTripCard(Map<String, dynamic> trip) {
    final badgeColorStr = trip['badge_color'] ?? 'purple';
    Color themeColor;
    Color lightBg;
    switch (badgeColorStr) {
      case 'blue':
        themeColor = Theme.of(context).colorScheme.primary;
        lightBg = const Color(0xFFEFF6FF);
        break;
      case 'green':
        themeColor = const Color(0xFF059669);
        lightBg = const Color(0xFFECFDF5);
        break;
      case 'orange':
        themeColor = const Color(0xFFEA580C);
        lightBg = const Color(0xFFFFF7ED);
        break;
      default:
        themeColor = Theme.of(context).colorScheme.primary;
        lightBg = const Color(0xFFEEF2FF);
    }

    final stops = trip['stops'] as List<dynamic>? ?? [];

    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
        boxShadow: const [
          BoxShadow(
              color: Color(0x05000000), blurRadius: 6, offset: Offset(0, 2))
        ],
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Left Pill Header Badge
          Container(
            width: 170,
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: lightBg,
              borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(14),
                  bottomLeft: Radius.circular(14)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: themeColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    trip['route_code'] ?? '',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.w900),
                  ),
                ),
                const SizedBox(height: 8),
                Text(trip['route_name'] ?? '',
                    style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF0F172A))),
                Text(trip['duty_type'] ?? '',
                    style: const TextStyle(
                        fontSize: 11, color: Color(0xFF64748B))),
                const SizedBox(height: 12),
                Text(trip['time_window'] ?? '',
                    style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF334155))),
                const SizedBox(height: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: trip['status'] == 'Ongoing'
                        ? const Color(0xFFD1FAE5)
                        : const Color(0xFFDBEAFE),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    trip['status'] ?? 'Upcoming',
                    style: TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                      color: trip['status'] == 'Ongoing'
                          ? const Color(0xFF065F46)
                          : const Color(0xFF1E40AF),
                    ),
                  ),
                )
              ],
            ),
          ),
          // Right Content: Trip Stepper
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        trip['trip_title'] ?? '',
                        style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w900,
                            color: Color(0xFF0F172A)),
                      ),
                      Row(
                        children: [
                          Text(
                            "${trip['total_stops'] ?? stops.length} Stops      ${trip['total_students'] ?? 0} Students",
                            style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: Color(0xFF64748B)),
                          ),
                          const SizedBox(width: 10),
                          TextButton.icon(
                            onPressed: () => context.go('/driver/dashboard'),
                            icon: const Icon(Icons.play_circle_outline, size: 15),
                            label: const Text('Open Console', style: TextStyle(fontSize: 11, fontWeight: FontWeight.bold)),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  // Horizontal Stepper Line
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: List.generate(stops.length, (index) {
                        final stop = stops[index];
                        final isStart = stop['is_start'] == true;
                        final isEnd = stop['is_end'] == true;
                        final isLast = index == stops.length - 1;

                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Column(
                              children: [
                                // Time
                                Text(stop['stop_time'] ?? '',
                                    style: const TextStyle(
                                        fontSize: 10,
                                        fontWeight: FontWeight.bold,
                                        color: Color(0xFF1E293B))),
                                const SizedBox(height: 6),
                                // Stop Node Icon
                                isStart
                                    ? Container(
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 6, vertical: 2),
                                        decoration: BoxDecoration(
                                            color: const Color(0xFF10B981),
                                            borderRadius:
                                                BorderRadius.circular(4)),
                                        child: const Text("Start",
                                            style: TextStyle(
                                                color: Colors.white,
                                                fontSize: 8,
                                                fontWeight: FontWeight.bold)),
                                      )
                                    : isEnd
                                        ? const Icon(Icons.location_on,
                                            color: Colors.redAccent, size: 18)
                                        : Container(
                                            width: 10,
                                            height: 10,
                                            decoration: BoxDecoration(
                                                color: themeColor,
                                                shape: BoxShape.circle),
                                          ),
                                const SizedBox(height: 6),
                                // Stop Name
                                SizedBox(
                                  width: 95,
                                  child: Text(
                                    stop['stop_name'] ?? '',
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                        fontSize: 9,
                                        fontWeight: FontWeight.w600,
                                        color: Color(0xFF475569)),
                                  ),
                                ),
                                const SizedBox(height: 4),
                                // Student count
                                Text(
                                  (stop['student_count'] ?? 0) > 0
                                      ? "${stop['student_count']} Students"
                                      : "-",
                                  style: const TextStyle(
                                      fontSize: 9, color: Color(0xFF94A3B8)),
                                ),
                              ],
                            ),
                            if (!isLast)
                              Container(
                                width: 30,
                                height: 2,
                                margin: const EdgeInsets.only(top: 22),
                                color: themeColor.withValues(alpha: 0.3),
                              ),
                          ],
                        );
                      }),
                    ),
                  )
                ],
              ),
            ),
          )
        ],
      ),
    );
  }

  // ─── RIGHT SIDEBAR ────────────────────────────────────────────────────────
  Widget _buildRightSidebar() {
    return Column(
      children: [
        _buildCalendarCard(),
        const SizedBox(height: 16),
        _buildSummaryCard(),
        const SizedBox(height: 16),
        _buildQuickActionsGrid(),
        const SizedBox(height: 16),
        _buildRemindersCard(),
      ],
    );
  }

  Widget _buildCalendarCard() {
    final daysInMonth =
        DateUtils.getDaysInMonth(_selectedDate.year, _selectedDate.month);
    final firstWeekday =
        DateTime(_selectedDate.year, _selectedDate.month, 1).weekday % 7;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              IconButton(
                icon: const Icon(Icons.chevron_left,
                    size: 20, color: Color(0xFF64748B)),
                onPressed: () {
                  setState(() => _selectedDate =
                      DateTime(_selectedDate.year, _selectedDate.month - 1, 1));
                  _fetchTimetableData();
                },
              ),
              Text(
                DateFormat('MMMM yyyy').format(_selectedDate),
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A)),
              ),
              IconButton(
                icon: const Icon(Icons.chevron_right,
                    size: 20, color: Color(0xFF64748B)),
                onPressed: () {
                  setState(() => _selectedDate =
                      DateTime(_selectedDate.year, _selectedDate.month + 1, 1));
                  _fetchTimetableData();
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children:
                ["Sun", "Mon", "Tue", "Wed", "Thu", "Fri", "Sat"].map((d) {
              return SizedBox(
                width: 28,
                child: Text(d,
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Color(0xFF94A3B8))),
              );
            }).toList(),
          ),
          const SizedBox(height: 8),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 7, mainAxisSpacing: 4, crossAxisSpacing: 4),
            itemCount: daysInMonth + firstWeekday,
            itemBuilder: (ctx, idx) {
              if (idx < firstWeekday) {
                return const SizedBox.shrink();
              }
              final dayNum = idx - firstWeekday + 1;
              final isSelected = dayNum == _selectedDate.day;

              return GestureDetector(
                onTap: () {
                  setState(() => _selectedDate = DateTime(
                      _selectedDate.year, _selectedDate.month, dayNum));
                  _fetchTimetableData();
                },
                child: Container(
                  width: 28,
                  height: 28,
                  decoration: BoxDecoration(
                    color: isSelected
                        ? Theme.of(context).colorScheme.primary
                        : Colors.transparent,
                    shape: BoxShape.circle,
                  ),
                  child: Center(
                    child: Text(
                      "$dayNum",
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight:
                            isSelected ? FontWeight.bold : FontWeight.normal,
                        color:
                            isSelected ? Colors.white : const Color(0xFF334155),
                      ),
                    ),
                  ),
                ),
              );
            },
          )
        ],
      ),
    );
  }

  Widget _buildSummaryCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Schedule Summary",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          _buildSummaryRow(Colors.green, "Completed",
              "${_scheduleData['completed_trips'] ?? 0}"),
          _buildSummaryRow(Colors.blue, "Upcoming",
              "${_scheduleData['upcoming_trips'] ?? 0}"),
          _buildSummaryRow(Colors.orange, "Pending",
              "${_scheduleData['pending_trips'] ?? 0}"),
          _buildSummaryRow(
              Colors.red, "Skipped", "${_scheduleData['skipped_trips'] ?? 0}"),
        ],
      ),
    );
  }

  Widget _buildSummaryRow(Color dotColor, String label, String val) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4.0),
      child: Row(
        children: [
          Container(
              width: 8,
              height: 8,
              decoration:
                  BoxDecoration(color: dotColor, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Text(label,
              style: const TextStyle(fontSize: 12, color: Color(0xFF475569))),
          const Spacer(),
          Text(val,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A))),
        ],
      ),
    );
  }

  Widget _buildQuickActionsGrid() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Quick Actions",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          GridView.count(
            crossAxisCount: 2,
            shrinkWrap: true,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            childAspectRatio: 1.5,
            physics: const NeverScrollableScrollPhysics(),
            children: [
              _buildActionBtn(Icons.alt_route, "View Routes", "All Assigned",
                  _showRoutesDialog),
              _buildActionBtn(Icons.pin_drop_outlined, "View Stops",
                  "All Stops List", _showStopsDialog),
              _buildActionBtn(Icons.history, "Route History", "Past Schedules",
                  _showHistoryDialog),
              _buildActionBtn(Icons.file_download_outlined, "Export Schedule",
                  "CSV / Excel", _exportScheduleCSV),
            ],
          )
        ],
      ),
    );
  }

  Widget _buildActionBtn(
      IconData icon, String title, String sub, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.all(8),
        decoration: BoxDecoration(
          color: const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: const Color(0xFFE2E8F0)),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: Theme.of(context).colorScheme.primary, size: 18),
            const SizedBox(height: 4),
            Text(title,
                style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.bold,
                    color: Color(0xFF0F172A))),
            Text(sub,
                style: const TextStyle(fontSize: 8, color: Color(0xFF94A3B8))),
          ],
        ),
      ),
    );
  }

  Widget _buildRemindersCard() {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE2E8F0)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text("Upcoming Reminders",
              style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Color(0xFF0F172A))),
          const SizedBox(height: 12),
          if (_reminders.isEmpty)
            const Text("No pending reminders",
                style: TextStyle(fontSize: 11, color: Color(0xFF94A3B8)))
          else
            ..._reminders.map((r) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 10.0),
                child: Row(
                  children: [
                    Icon(Icons.access_time,
                        size: 16, color: Theme.of(context).colorScheme.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text("${r['route_code']} - ${r['trip_title']}",
                              style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  color: Color(0xFF0F172A))),
                          Text(r['starts_in'] ?? '',
                              style: const TextStyle(
                                  fontSize: 10, color: Color(0xFF64748B))),
                        ],
                      ),
                    )
                  ],
                ),
              );
            }),
          Center(
            child: TextButton(
              onPressed: () {},
              child: Text("View All Reminders",
                  style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.bold,
                      color: Theme.of(context).colorScheme.primary)),
            ),
          )
        ],
      ),
    );
  }
}
