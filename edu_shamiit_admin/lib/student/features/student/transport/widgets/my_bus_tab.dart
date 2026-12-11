import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'transport_header_and_tabs.dart';

class StudentMyBusTab extends StatelessWidget {
  final StudentMyBusData myBusData;
  final VoidCallback onBusOnMap;
  final VoidCallback onViewFullRoute;
  final Future<BusPassData> Function() onFetchBusPass;
  final VoidCallback onContactOffice;

  const StudentMyBusTab({
    super.key,
    required this.myBusData,
    required this.onBusOnMap,
    required this.onViewFullRoute,
    required this.onFetchBusPass,
    required this.onContactOffice,
  });

  @override
  Widget build(BuildContext context) {
    final overview = myBusData.overview;
    final vehicle = myBusData.vehicleDetails ?? overview?.vehicle;
    final driver = myBusData.driverDetails ?? overview?.driver;
    final route = overview?.route;
    final stops = overview?.stops ?? const <TransportStopItem>[];
    final stopCard = overview?.myStopCard;
    final attendant = myBusData.attendantDetails;

    final busLabel = (vehicle?.busNumber ?? '').isNotEmpty
        ? vehicle!.busNumber
        : 'Assigned Bus';
    final isActive = (overview?.activeTrip?.status == 'in_progress' ||
        overview?.activeTrip?.status == 'paused' ||
        (overview?.assignment?.status ?? 'active') == 'active');

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 14, 16, 28),
      children: [
        // My Institute Bus Card (matches Visual Ref 2 right)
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
                width: MediaQuery.sizeOf(context).width < 360 ? 88 : 112,
                height: 76,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [Color(0xFFFEF3C7), Color(0xFFFDE68A)],
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.directions_bus_filled_rounded,
                        size: 40, color: Color(0xFFD97706)),
                    if ((vehicle?.registrationNo ?? '').isNotEmpty)
                      Text(
                        vehicle!.registrationNo,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: const Color(0xFF92400E),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'My Institute Bus',
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w700,
                        color: TransportTheme.textPrimary,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      busLabel,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: TransportTheme.textPrimary,
                      ),
                    ),
                    Text(
                      'Route: ${route?.routeName ?? '--'}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 12.5,
                        color: TransportTheme.textSecondary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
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
                        if ((overview?.assignment?.seatNo ?? '').trim().isNotEmpty)
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                            decoration: BoxDecoration(
                              color: TransportTheme.primarySoft,
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              (overview?.assignment?.seatNo ?? '').trim().toLowerCase().startsWith('seat')
                                  ? (overview?.assignment?.seatNo ?? '').trim()
                                  : 'Seat ${(overview?.assignment?.seatNo ?? '').trim()}',
                              style: GoogleFonts.inter(
                                fontSize: 11,
                                fontWeight: FontWeight.w700,
                                color: TransportTheme.primary,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        const SizedBox(height: 12),

        // 4 Quick Action Buttons
        Row(
          children: [
            Expanded(
              child: _QuickTile(
                icon: Icons.phone_outlined,
                label: 'Contact Driver',
                enabled: driver != null && driver.phone.trim().isNotEmpty,
                onTap: () {
                  if (driver != null && driver.phone.trim().isNotEmpty) {
                    launchUrl(Uri.parse('tel:${driver.phone}'));
                  }
                },
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _QuickTile(
                icon: Icons.headset_mic_outlined,
                label: 'Contact\nTransport',
                onTap: onContactOffice,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _QuickTile(
                icon: Icons.location_on_outlined,
                label: 'Bus on Map',
                onTap: onBusOnMap,
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: _QuickTile(
                icon: Icons.qr_code_2_rounded,
                label: 'Bus Pass (QR)',
                onTap: () => _openBusPassDialog(context),
              ),
            ),
          ],
        ),

        const SizedBox(height: 14),

        // Route & Stops Card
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Route & Stops',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: GoogleFonts.inter(
                        fontSize: 15.5,
                        fontWeight: FontWeight.w800,
                        color: TransportTheme.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Flexible(
                    child: InkWell(
                      onTap: onViewFullRoute,
                      child: Text(
                        'View Full Route >',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: GoogleFonts.inter(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w700,
                          color: TransportTheme.primary,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ...List.generate(stops.length, (i) {
                final s = stops[i];
                final isFirst = i == 0;
                final isLast = i == stops.length - 1;
                return Container(
                  margin: const EdgeInsets.only(bottom: 6),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: s.isMyStop ? TransportTheme.primarySoft : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        s.isCompleted
                            ? Icons.check_circle_rounded
                            : (s.isMyStop
                                ? Icons.directions_bus_rounded
                                : (isLast ? Icons.school_rounded : Icons.radio_button_unchecked)),
                        size: 20,
                        color: s.isCompleted
                            ? TransportTheme.green
                            : (s.isMyStop
                                ? TransportTheme.primary
                                : TransportTheme.textSecondary),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        flex: 3,
                        child: Text(
                          isFirst
                              ? '${s.stopName} (Departure)'
                              : (isLast
                                  ? '${s.stopName} (Arrival)'
                                  : (s.isMyStop ? '${s.stopName} (My Stop)' : s.stopName)),
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: s.isMyStop || isFirst || isLast
                                ? FontWeight.w700
                                : FontWeight.w500,
                            color: s.isMyStop
                                ? TransportTheme.primary
                                : TransportTheme.textPrimary,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        flex: 2,
                        child: Text(
                          s.isMyStop && overview?.eta.etaMyStopMinutes != null
                              ? '${s.scheduledTime ?? '--'} (ETA)'
                              : (s.scheduledTime ?? '--'),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.end,
                          style: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: s.isMyStop ? FontWeight.w700 : FontWeight.w600,
                            color: s.isMyStop
                                ? TransportTheme.primary
                                : TransportTheme.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                );
              }),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Trip Information Card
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
                'Trip Information',
                style: GoogleFonts.inter(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: TransportTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _TripTimeBox(
                      topIcon: Icons.schedule_rounded,
                      topLabel: 'Pickup Time',
                      topValue: stopCard?.pickupTime ?? '--',
                      bottomIcon: Icons.flag_outlined,
                      bottomLabel: 'Route Start',
                      bottomValue: route?.startTime.isNotEmpty == true ? route!.startTime : '--',
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _TripTimeBox(
                      topIcon: Icons.school_outlined,
                      topLabel: 'Arrival (Institute)',
                      topValue: route?.endTime.isNotEmpty == true ? route!.endTime : '--',
                      bottomIcon: Icons.home_outlined,
                      bottomLabel: 'Drop Stop',
                      bottomValue: stopCard?.dropTime ?? '--',
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Vehicle, Driver & Attendant Details Card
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
                'Driver & Vehicle Details',
                style: GoogleFonts.inter(
                  fontSize: 15.5,
                  fontWeight: FontWeight.w800,
                  color: TransportTheme.textPrimary,
                ),
              ),
              const SizedBox(height: 12),
              if (driver != null && driver.name.isNotEmpty)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    backgroundColor: TransportTheme.primarySoft,
                    child: Icon(Icons.person_rounded, color: TransportTheme.primary),
                  ),
                  title: Text(
                    driver.name,
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    [
                      if (driver.licenseNo.isNotEmpty) 'Lic: ${driver.licenseNo}',
                      if (driver.experienceYears > 0) '${driver.experienceYears} yrs exp',
                    ].join(' • '),
                    style: GoogleFonts.inter(fontSize: 12, color: TransportTheme.textSecondary),
                  ),
                  trailing: driver.phone.trim().isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.call_rounded, color: TransportTheme.green),
                          onPressed: () => launchUrl(Uri.parse('tel:${driver.phone}')),
                        )
                      : null,
                ),
              if (attendant.assigned) ...[
                const Divider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const CircleAvatar(
                    backgroundColor: TransportTheme.amberSoft,
                    child: Icon(Icons.badge_outlined, color: TransportTheme.amber),
                  ),
                  title: Text(
                    attendant.name,
                    style: GoogleFonts.inter(fontWeight: FontWeight.w700, fontSize: 14),
                  ),
                  subtitle: Text(
                    'Bus Attendant',
                    style: GoogleFonts.inter(fontSize: 12, color: TransportTheme.textSecondary),
                  ),
                  trailing: attendant.phone.trim().isNotEmpty
                      ? IconButton(
                          icon: const Icon(Icons.call_rounded, color: TransportTheme.green),
                          onPressed: () => launchUrl(Uri.parse('tel:${attendant.phone}')),
                        )
                      : null,
                ),
              ],
              const Divider(),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _DetailChip(
                    label: 'Capacity',
                    value: '${vehicle?.seatingCapacity ?? 40} seats',
                  ),
                  if ((vehicle?.makeModel ?? '').isNotEmpty)
                    _DetailChip(label: 'Model', value: vehicle!.makeModel),
                  if ((vehicle?.fuelType ?? '').isNotEmpty)
                    _DetailChip(label: 'Fuel', value: vehicle!.fuelType),
                  if ((vehicle?.permitNo ?? '').isNotEmpty)
                    _DetailChip(label: 'Permit', value: vehicle!.permitNo),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _openBusPassDialog(BuildContext context) async {
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => FutureBuilder<BusPassData>(
        future: onFetchBusPass(),
        builder: (ctx, snap) {
          if (snap.connectionState == ConnectionState.waiting) {
            return const Dialog(
              child: Padding(
                padding: EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: TransportTheme.primary),
                    SizedBox(height: 12),
                    Text('Generating Verified Digital Bus Pass...'),
                  ],
                ),
              ),
            );
          }
          if (snap.hasError || !snap.hasData) {
            return AlertDialog(
              title: const Text('Bus Pass Unavailable'),
              content: Text('${snap.error ?? 'Unable to generate bus pass.'}'),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Close'),
                ),
              ],
            );
          }
          final pass = snap.data!;
          return Dialog(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          pass.instituteName,
                          style: GoogleFonts.inter(
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                            color: TransportTheme.primary,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: TransportTheme.greenSoft,
                            borderRadius: BorderRadius.circular(20),
                          ),
                          child: Text(
                            pass.status.toUpperCase(),
                            style: GoogleFonts.inter(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: TransportTheme.green,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      pass.studentName,
                      style: GoogleFonts.inter(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: TransportTheme.textPrimary,
                      ),
                    ),
                    Text(
                      '${pass.className.trim().toLowerCase().startsWith('class') ? pass.className.trim() : 'Class ${pass.className.trim()}'}${pass.rollNumber.isNotEmpty ? ' • Roll ${pass.rollNumber}' : ''}',
                      style: GoogleFonts.inter(fontSize: 12, color: TransportTheme.textSecondary),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: TransportTheme.border),
                      ),
                      child: QrImageView(
                        data: pass.qrToken,
                        version: QrVersions.auto,
                        size: 180,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SelectableText(
                      pass.passCode,
                      style: GoogleFonts.inter(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.8,
                        color: TransportTheme.primary,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: const Color(0xFFF8FAFC),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Column(
                        children: [
                          _PassRow(label: 'Route', value: '${pass.routeName} (${pass.busNumber})'),
                          _PassRow(label: 'Pickup Stop', value: '${pass.pickupStopName} • ${pass.pickupTime}'),
                          _PassRow(label: 'Drop Stop', value: '${pass.dropStopName} • ${pass.dropTime}'),
                          if ((pass.seatNo ?? '').isNotEmpty)
                            _PassRow(label: 'Seat No', value: pass.seatNo!),
                          if (pass.expiresAt != null)
                            _PassRow(
                              label: 'Valid Until',
                              value: DateFormatter.formatDateTime(pass.expiresAt!),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    SizedBox(
                      width: double.infinity,
                      child: ElevatedButton(
                        onPressed: () => Navigator.pop(ctx),
                        style: ElevatedButton.styleFrom(
                          backgroundColor: TransportTheme.primary,
                          foregroundColor: Colors.white,
                          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                        ),
                        child: const Text('Close'),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _QuickTile extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool enabled;

  const _QuickTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.enabled = true,
  });

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(14),
      child: Opacity(
        opacity: enabled ? 1.0 : 0.45,
        child: Container(
          constraints: const BoxConstraints(minHeight: 86),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: TransportTheme.border),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: TransportTheme.primarySoft,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: TransportTheme.primary, size: 18),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                textAlign: TextAlign.center,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: GoogleFonts.inter(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w700,
                  color: TransportTheme.textPrimary,
                  height: 1.15,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _TripTimeBox extends StatelessWidget {
  final IconData topIcon;
  final String topLabel;
  final String topValue;
  final IconData bottomIcon;
  final String bottomLabel;
  final String bottomValue;

  const _TripTimeBox({
    required this.topIcon,
    required this.topLabel,
    required this.topValue,
    required this.bottomIcon,
    required this.bottomLabel,
    required this.bottomValue,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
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
              Icon(topIcon, size: 16, color: TransportTheme.textSecondary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  topLabel,
                  style: GoogleFonts.inter(fontSize: 11, color: TransportTheme.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            topValue,
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Icon(bottomIcon, size: 16, color: TransportTheme.primary),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  bottomLabel,
                  style: GoogleFonts.inter(fontSize: 11, color: TransportTheme.textSecondary),
                ),
              ),
            ],
          ),
          const SizedBox(height: 2),
          Text(
            bottomValue,
            style: GoogleFonts.inter(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
        ],
      ),
    );
  }
}

class _DetailChip extends StatelessWidget {
  final String label;
  final String value;

  const _DetailChip({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: const Color(0xFFF8FAFC),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: TransportTheme.border),
      ),
      child: Text(
        '$label: $value',
        style: GoogleFonts.inter(
          fontSize: 11.5,
          fontWeight: FontWeight.w600,
          color: TransportTheme.textPrimary,
        ),
      ),
    );
  }
}

class _PassRow extends StatelessWidget {
  final String label;
  final String value;

  const _PassRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 82,
            child: Text(
              label,
              style: GoogleFonts.inter(
                fontSize: 11.5,
                color: TransportTheme.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          Expanded(
            child: Text(
              value,
              style: GoogleFonts.inter(
                fontSize: 12,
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
