import 'package:flutter/material.dart';
import 'package:google_fonts/google_fonts.dart';
import 'package:edu_shamiit_core/models/student_models.dart';
import 'package:edu_shamiit_core/utils/date_formatter.dart';
import 'transport_header_and_tabs.dart';
import 'package:edu_shamiit_core/widgets/app_gradient_switch.dart';

class StudentAlertsTab extends StatelessWidget {
  final StudentTransportAlertsData alertsData;
  final String selectedCategory;
  final TransportAlertPreferences preferences;
  final ValueChanged<String> onSelectCategory;
  final VoidCallback onMarkAllRead;
  final Future<void> Function(TransportAlertItem item) onTapAlert;
  final Future<void> Function(TransportAlertPreferences updated) onSavePreferences;

  const StudentAlertsTab({
    super.key,
    required this.alertsData,
    required this.selectedCategory,
    required this.preferences,
    required this.onSelectCategory,
    required this.onMarkAllRead,
    required this.onTapAlert,
    required this.onSavePreferences,
  });

  static const _filters = [
    ('all', 'All'),
    ('trip_updates', 'Trip Updates'),
    ('delays', 'Delays'),
    ('route_changes', 'Route Changes'),
    ('other', 'Other'),
  ];

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        // Filter Chips Bar
        Container(
          color: Colors.white,
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
          child: Row(
            children: [
              Expanded(
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: _filters.map((f) {
                      final active = selectedCategory == f.$1;
                      return Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: ChoiceChip(
                          label: Text(f.$2),
                          selected: active,
                          onSelected: (_) => onSelectCategory(f.$1),
                          selectedColor: TransportTheme.primary,
                          backgroundColor: const Color(0xFFF8FAFC),
                          labelStyle: GoogleFonts.inter(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: active ? Colors.white : TransportTheme.textPrimary,
                          ),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(10),
                            side: BorderSide(
                              color: active ? TransportTheme.primary : TransportTheme.border,
                            ),
                          ),
                        ),
                      );
                    }).toList(),
                  ),
                ),
              ),
              if (alertsData.unreadCount > 0)
                TextButton(
                  onPressed: onMarkAllRead,
                  child: Text(
                    'Mark read',
                    style: GoogleFonts.inter(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: TransportTheme.primary,
                    ),
                  ),
                ),
            ],
          ),
        ),

        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
            children: [
              if (alertsData.items.isEmpty)
                Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: TransportTheme.border),
                  ),
                  child: Column(
                    children: [
                      const Icon(Icons.notifications_off_outlined,
                          size: 38, color: TransportTheme.textSecondary),
                      const SizedBox(height: 8),
                      Text(
                        'No transport alerts in this category yet',
                        style: GoogleFonts.inter(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                )
              else
                ...alertsData.items.map(
                  (item) => _AlertNotificationCard(
                    item: item,
                    onTap: () => onTapAlert(item),
                  ),
                ),

              const SizedBox(height: 8),

              // Alert Preferences Card (matches Visual Ref 1 right bottom)
              InkWell(
                onTap: () => _openPreferencesSheet(context),
                borderRadius: BorderRadius.circular(16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: TransportTheme.border),
                  ),
                  child: Row(
                    children: [
                      const CircleAvatar(
                        radius: 20,
                        backgroundColor: TransportTheme.primarySoft,
                        child: Icon(Icons.notifications_active_outlined,
                            color: TransportTheme.primary, size: 20),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Alert Preferences',
                              style: GoogleFonts.inter(
                                fontSize: 14.5,
                                fontWeight: FontWeight.w800,
                                color: TransportTheme.textPrimary,
                              ),
                            ),
                            Text(
                              'Choose which bus notifications you want to receive.',
                              style: GoogleFonts.inter(
                                fontSize: 12,
                                color: TransportTheme.textSecondary,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Icon(Icons.chevron_right_rounded,
                          color: TransportTheme.textSecondary),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  void _openPreferencesSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => _AlertPreferencesSheet(
        initial: preferences,
        onSave: onSavePreferences,
      ),
    );
  }
}

class _AlertNotificationCard extends StatelessWidget {
  final TransportAlertItem item;
  final VoidCallback onTap;

  const _AlertNotificationCard({required this.item, required this.onTap});

  @override
  Widget build(BuildContext context) {
    Color bg = Colors.white;
    Color iconBg = TransportTheme.primarySoft;
    Color iconFg = TransportTheme.primary;
    IconData icon = Icons.info_outline_rounded;

    if (item.category == 'emergency' || item.severity == 'critical') {
      bg = const Color(0xFFFEF2F2);
      iconBg = TransportTheme.redSoft;
      iconFg = TransportTheme.red;
      icon = Icons.emergency_rounded;
    } else if (item.category == 'delays') {
      iconBg = TransportTheme.amberSoft;
      iconFg = TransportTheme.amber;
      icon = Icons.warning_amber_rounded;
    } else if (item.category == 'route_changes') {
      iconBg = TransportTheme.primarySoft;
      iconFg = TransportTheme.primary;
      icon = Icons.compare_arrows_rounded;
    } else if (item.title.toLowerCase().contains('arriving') ||
        item.title.toLowerCase().contains('completed')) {
      bg = const Color(0xFFECFDF5);
      iconBg = TransportTheme.greenSoft;
      iconFg = TransportTheme.green;
      icon = item.title.toLowerCase().contains('completed')
          ? Icons.check_circle_outline_rounded
          : Icons.directions_bus_rounded;
    }

    final timeLabel = item.createdAt != null
        ? DateFormatter.formatShortDateTime(item.createdAt!)
        : '';

    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(16),
      child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: !item.isRead
                ? TransportTheme.primary.withValues(alpha: 0.35)
                : TransportTheme.border,
          ),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: iconBg,
              child: Icon(icon, color: iconFg, size: 20),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 8,
                    runSpacing: 2,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (!item.isRead)
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 6),
                              decoration: const BoxDecoration(
                                color: TransportTheme.primary,
                                shape: BoxShape.circle,
                              ),
                            ),
                          Flexible(
                            child: Text(
                              item.title,
                              style: GoogleFonts.inter(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: TransportTheme.textPrimary,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        timeLabel,
                        style: GoogleFonts.inter(
                          fontSize: 11,
                          color: TransportTheme.textSecondary,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.message,
                    style: GoogleFonts.inter(
                      fontSize: 12.5,
                      color: TransportTheme.textPrimary.withValues(alpha: 0.85),
                      height: 1.35,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 4),
            const Icon(Icons.chevron_right_rounded, color: TransportTheme.textSecondary),
          ],
        ),
      ),
    );
  }
}

class _AlertPreferencesSheet extends StatefulWidget {
  final TransportAlertPreferences initial;
  final Future<void> Function(TransportAlertPreferences updated) onSave;

  const _AlertPreferencesSheet({
    required this.initial,
    required this.onSave,
  });

  @override
  State<_AlertPreferencesSheet> createState() => _AlertPreferencesSheetState();
}

class _AlertPreferencesSheetState extends State<_AlertPreferencesSheet> {
  late bool _tripUpdates;
  late bool _delays;
  late bool _routeChanges;
  late int _leadMins;
  late bool _muteNonCritical;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _tripUpdates = widget.initial.tripUpdates;
    _delays = widget.initial.delays;
    _routeChanges = widget.initial.routeChanges;
    _leadMins = widget.initial.arrivalReminderMinutes;
    _muteNonCritical = widget.initial.muteNonCritical;
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 20, 24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Bus Alert Preferences',
            style: GoogleFonts.inter(
              fontSize: 17,
              fontWeight: FontWeight.w800,
              color: TransportTheme.textPrimary,
            ),
          ),
          const SizedBox(height: 12),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Trip Start / Stop / End Updates'),
            value: _tripUpdates,
            onChanged: (v) => setState(() => _tripUpdates = v),
          ),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Bus Delay Alerts'),
            value: _delays,
            onChanged: (v) => setState(() => _delays = v),
          ),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Route & Stop Change Updates'),
            value: _routeChanges,
            onChanged: (v) => setState(() => _routeChanges = v),
          ),
          AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Mute Non-Critical Updates'),
            value: _muteNonCritical,
            onChanged: (v) => setState(() => _muteNonCritical = v),
          ),
          const AppGradientSwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text('Emergency & Safety Alerts'),
            subtitle: Text('Mandatory safety notifications cannot be disabled'),
            value: true,
            onChanged: null,
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              const Expanded(child: Text('Arrival Reminder Lead Time')),
              DropdownButton<int>(
                value: [5, 10, 15, 20].contains(_leadMins) ? _leadMins : 10,
                items: const [5, 10, 15, 20]
                    .map((m) => DropdownMenuItem(value: m, child: Text('$m min')))
                    .toList(),
                onChanged: (v) {
                  if (v != null) setState(() => _leadMins = v);
                },
              ),
            ],
          ),
          const SizedBox(height: 14),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: _saving
                  ? null
                  : () async {
                      setState(() => _saving = true);
                      try {
                        await widget.onSave(
                          TransportAlertPreferences(
                            tripUpdates: _tripUpdates,
                            delays: _delays,
                            routeChanges: _routeChanges,
                            arrivalReminderMinutes: _leadMins,
                            muteNonCritical: _muteNonCritical,
                            emergencyAlerts: true,
                          ),
                        );
                        if (context.mounted) Navigator.pop(context);
                      } finally {
                        if (mounted) setState(() => _saving = false);
                      }
                    },
              style: ElevatedButton.styleFrom(
                backgroundColor: TransportTheme.primary,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 13),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
              ),
              child: const Text('Save Preferences'),
            ),
          ),
        ],
      ),
    );
  }
}
