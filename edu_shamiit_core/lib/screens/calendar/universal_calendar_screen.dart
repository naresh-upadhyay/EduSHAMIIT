import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:edu_shamiit_core/utils/responsive.dart';
import '../../../services/api_service.dart';
import '../../../providers/permission_provider.dart';
import '../../../utils/date_formatter.dart';
import 'models/calendar_models.dart';
import 'providers/calendar_provider.dart';
import 'widgets/calendar_header.dart';
import 'widgets/calendar_filter_bar.dart';
import 'widgets/calendar_legend_bar.dart';
import 'widgets/calendar_right_panel.dart';
import 'widgets/views/calendar_week_view.dart';
import 'widgets/views/calendar_day_view.dart';
import 'widgets/views/calendar_month_view.dart';
import 'widgets/views/calendar_agenda_view.dart';
import 'widgets/views/calendar_timeline_view.dart';
import 'widgets/dialogs/create_edit_schedule_dialog.dart';
import 'widgets/dialogs/event_detail_dialog.dart';
import 'widgets/dialogs/quick_event_create_popover.dart';
import 'widgets/dialogs/conflict_warning_dialog.dart';
import 'widgets/dialogs/recurrence_scope_dialog.dart';
import 'widgets/dialogs/add_calendar_dialog.dart';

class UniversalCalendarScreen extends ConsumerStatefulWidget {
  const UniversalCalendarScreen({super.key});

  @override
  ConsumerState<UniversalCalendarScreen> createState() => _UniversalCalendarScreenState();
}

class _UniversalCalendarScreenState extends ConsumerState<UniversalCalendarScreen> {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  String? _lastDeepLinkedEventId;

  String? _readDeepLinkEventId() {
    try {
      final qp = GoRouterState.of(context).uri.queryParameters;
      return (qp['event_id'] ?? qp['schedule_id'])?.trim();
    } catch (_) {
      return (Uri.base.queryParameters['event_id'] ??
              Uri.base.queryParameters['schedule_id'])
          ?.trim();
    }
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      await ref.read(calendarProvider.notifier).loadAll();
      if (mounted) _checkDeepLinkedEvent();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final eventId = _readDeepLinkEventId();
    if (eventId != null &&
        eventId.isNotEmpty &&
        eventId != _lastDeepLinkedEventId) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _checkDeepLinkedEvent();
      });
    }
  }

  Future<void> _checkDeepLinkedEvent() async {
    String? eventId;
    try {
      final qp = GoRouterState.of(context).uri.queryParameters;
      eventId = qp['event_id'] ?? qp['schedule_id'];
    } catch (_) {
      eventId = Uri.base.queryParameters['event_id'] ?? Uri.base.queryParameters['schedule_id'];
    }
    if (eventId == null || eventId.trim().isEmpty || eventId == _lastDeepLinkedEventId) {
      return;
    }
    _lastDeepLinkedEventId = eventId.trim();
    final st = ref.read(calendarProvider);
    ScheduleModel? target = st.rawSchedules
        .where((s) => s.id == _lastDeepLinkedEventId)
        .firstOrNull;
    if (target == null) {
      final endpoints = ApiService.isPlatformMode
          ? [
              '/schedules/$_lastDeepLinkedEventId',
              '/platform/calendar/$_lastDeepLinkedEventId',
            ]
          : ['/schedules/$_lastDeepLinkedEventId'];
      for (final endpoint in endpoints) {
        try {
          final res = await ApiService().get(endpoint, useCache: false);
          final raw = res['data'];
          if (raw is Map<String, dynamic>) {
            target = ScheduleModel.fromJson(raw);
            break;
          }
        } catch (_) {}
      }
    }
    if (!mounted) return;
    if (target != null) {
      await ref.read(calendarProvider.notifier).focusSchedule(target);
      if (mounted) _openEventDetailPopup(target);
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Calendar event not found or may have been removed.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  bool _canCreateCal() {
    final rbac = UnifiedRbacAccessor.read(ref);
    return rbac.isPlatformMode
        ? rbac.canCreate('platform.calendar.screen.main')
        : rbac.canCreate('calendar.screen.main');
  }

  bool _canUpdateCal() {
    final rbac = UnifiedRbacAccessor.read(ref);
    return rbac.isPlatformMode
        ? rbac.canUpdate('platform.calendar.screen.main')
        : rbac.canUpdate('calendar.screen.main');
  }

  bool _canDeleteCal() {
    final rbac = UnifiedRbacAccessor.read(ref);
    return rbac.isPlatformMode
        ? rbac.canDelete('platform.calendar.screen.main')
        : rbac.canDelete('calendar.screen.main');
  }

  // Open Full Create Schedule Modal
  void _openCreateScheduleModal({String? scheduleType, DateTime? dateTime, int? hour, ScheduleModel? editSchedule}) {
    if (editSchedule == null && !_canCreateCal()) return;
    if (editSchedule != null && !_canUpdateCal()) return;
    final state = ref.read(calendarProvider);
    final notifier = ref.read(calendarProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) {
        return CreateEditScheduleDialog(
          initialSchedule: editSchedule,
          defaultScheduleType: scheduleType,
          defaultDateTime: dateTime ?? state.selectedDate,
          defaultHour: hour,
          calendars: state.calendars,
          resources: state.resources,
          onSave: (payload, {recurrenceScope = 'entire_series', targetInstanceDate}) async {
            if (editSchedule != null) {
              final res = await notifier.updateSchedule(
                editSchedule.id,
                payload,
                recurrenceScope: recurrenceScope,
                targetInstanceDate: targetInstanceDate,
              );
              if (!mounted) return res;
              if (res['success'] == true) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Schedule updated successfully')),
                );
                return res;
              } else {
                final err = res['error'] ?? 'Failed to update schedule';
                _handleConflictError(err, onRetryOverride: () async {
                  final forcePayload = Map<String, dynamic>.from(payload)
                    ..['force_override'] = true;
                  final retry = await notifier.updateSchedule(
                    editSchedule.id,
                    forcePayload,
                    recurrenceScope: recurrenceScope,
                    targetInstanceDate: targetInstanceDate,
                  );
                  if (retry['success'] == true && mounted) {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Schedule updated with override')),
                    );
                  }
                });
                return {
                  'success': false,
                  'error': err,
                  'silent': err is Map && err['code'] == 'SCHEDULE_CONFLICT',
                };
              }
            } else {
              final res = await notifier.createSchedule(payload);
              if (!mounted) return res;
              if (res['success'] == true) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Schedule created successfully')),
                );
                return res;
              } else {
                final err = res['error'] ?? 'Failed to create schedule';
                _handleConflictError(err, onRetryOverride: () async {
                  final forcePayload = Map<String, dynamic>.from(payload)
                    ..['force_override'] = true;
                  final retry = await notifier.createSchedule(forcePayload);
                  if (retry['success'] == true && mounted) {
                    messenger.showSnackBar(
                      const SnackBar(content: Text('Schedule created with override')),
                    );
                  }
                });
                return {
                  'success': false,
                  'error': err,
                  'silent': err is Map && err['code'] == 'SCHEDULE_CONFLICT',
                };
              }
            }
          },
        );
      },
    );
  }

  // Handle Smart Conflict Warning Dialog
  void _handleConflictError(
    dynamic errorData, {
    Future<void> Function()? onRetryOverride,
  }) {
    if (!mounted) return;
    final messenger = ScaffoldMessenger.of(context);

    if (errorData is Map && errorData['code'] == 'SCHEDULE_CONFLICT') {
      final conflicts = errorData['conflicts'] as List<dynamic>? ?? [];
      showDialog(
        context: context,
        builder: (ctx) {
          return ConflictWarningDialog(
            conflicts: conflicts,
            onContinueAnyway: () async {
              if (onRetryOverride != null) {
                await onRetryOverride();
                if (mounted && Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
              } else if (mounted) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Override applied.')),
                );
              }
            },
            onFindAvailableTime: () {
              if (mounted) {
                messenger.showSnackBar(
                  const SnackBar(content: Text('Finding next available open time slot...')),
                );
              }
            },
          );
        },
      );
    } else {
      final msg = errorData is Map
          ? (errorData['message'] ?? errorData['detail'] ?? errorData.toString())
              .toString()
          : errorData.toString().replaceFirst('Exception: ', '');
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: const Color(0xFFEF4444),
          content: Text(msg.isNotEmpty ? msg : 'Unable to save schedule.'),
        ),
      );
    }
  }

  // Open Rich Event Detail Popup
  void _openEventDetailPopup(ScheduleModel schedule) {
    final notifier = ref.read(calendarProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    showDialog(
      context: context,
      builder: (ctx) {
        return EventDetailDialog(
          schedule: schedule,
          onEdit: () {
            if (_canUpdateCal()) {
              _openCreateScheduleModal(editSchedule: schedule);
            }
          },
          onDuplicate: () async {
            if (!_canCreateCal()) return;
            await notifier.duplicateSchedule(schedule.id);
            if (!mounted) return;
            messenger.showSnackBar(
              const SnackBar(content: Text('Schedule duplicated successfully')),
            );
          },
          onDelete: () {
            if (_canDeleteCal()) {
              _handleDeleteSchedule(schedule);
            }
          },
          onCancel: (reason, scope, instanceDate) async {
            final ok = await notifier.cancelSchedule(
              schedule.id,
              reason: reason,
              recurrenceScope: scope,
              targetInstanceDate: instanceDate,
            );
            if (!mounted) return;
            if (ok) {
              messenger.showSnackBar(
                const SnackBar(content: Text('Schedule cancelled successfully.')),
              );
            } else {
              messenger.showSnackBar(
                const SnackBar(content: Text('Failed to cancel schedule or permission denied.')),
              );
            }
          },
          onRSVP: (status, reason) async {
            final notifier = ref.read(calendarProvider.notifier);
            final messenger = ScaffoldMessenger.of(context);
            final ok = await notifier.submitRSVP(schedule.id, status, declineReason: reason);
            if (!mounted) return;
            if (ok) {
              messenger.showSnackBar(
                SnackBar(content: Text('RSVP saved as ${status.toUpperCase()}.')),
              );
            }
          },
          onAddComment: (commentText) async {
            final notifier = ref.read(calendarProvider.notifier);
            await notifier.addComment(schedule.id, commentText);
          },
        );
      },
    );
  }

  // Handle Delete with Recurrence Scope
  void _handleDeleteSchedule(ScheduleModel schedule) {
    final notifier = ref.read(calendarProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    if (schedule.isRecurring || schedule.recurringParentId != null || schedule.id.contains('_inst_')) {
      showDialog(
        context: context,
        builder: (ctx) {
          return RecurrenceScopeDialog(
            actionTitle: 'Delete Recurring Schedule',
            onScopeSelected: (scope) async {
              final instanceDate = schedule.id.contains('_inst_')
                  ? schedule.id.split('_inst_')[1]
                  : DateFormatter.formatIsoDate(schedule.startTime);
              await notifier.deleteSchedule(
                schedule.id,
                recurrenceScope: scope,
                targetInstanceDate: instanceDate,
              );
              if (!mounted) return;
              messenger.showSnackBar(
                const SnackBar(content: Text('Recurring schedule updated.')),
              );
            },
          );
        },
      );
    } else {
      showDialog(
        context: context,
        builder: (ctx) {
          final isDark = Theme.of(ctx).brightness == Brightness.dark;
          return AlertDialog(
            backgroundColor: isDark ? const Color(0xFF1E293B) : Colors.white,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            title: Text(
              'Delete Schedule?',
              style: TextStyle(fontWeight: FontWeight.w800, color: isDark ? Colors.white : const Color(0xFF0F172A)),
            ),
            content: Text(
              'Are you sure you want to delete "${schedule.title}"? You can restore recently deleted schedules.',
              style: TextStyle(fontSize: 13, color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF475569)),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text('Cancel', style: TextStyle(color: isDark ? const Color(0xFFCBD5E1) : const Color(0xFF64748B))),
              ),
              ElevatedButton(
                onPressed: () async {
                  Navigator.pop(ctx);
                  await notifier.deleteSchedule(schedule.id);
                  if (!mounted) return;
                  messenger.showSnackBar(
                    const SnackBar(content: Text('Schedule deleted successfully.')),
                  );
                },
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFEF4444), foregroundColor: Colors.white),
                child: const Text('Delete'),
              ),
            ],
          );
        },
      );
    }
  }

  // Handle Click on Empty Calendar Slot -> Quick Event Create Popover
  void _onSlotClick(DateTime dateTime, int hour) {
    if (!_canCreateCal()) return;
    final notifier = ref.read(calendarProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final primaryColor = Theme.of(context).primaryColor;
    final primaryHex = '#${primaryColor.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

    showDialog(
      context: context,
      builder: (ctx) {
        return QuickEventCreatePopover(
          selectedDate: dateTime,
          hour: hour,
          onSave: (title, type, start, end) async {
            final payload = {
              'title': title,
              'schedule_type': type,
              'start_time': start.toIso8601String(),
              'end_time': end.toIso8601String(),
              'timezone': DateFormatter.canonicalTimezone,
              'category': 'General',
              'color': primaryHex,
            };
            final res = await notifier.createSchedule(payload);
            if (!mounted) return res;
            if (res['success'] == true) {
              messenger.showSnackBar(
                const SnackBar(content: Text('Schedule created.')),
              );
              return res;
            }
            final err = res['error'] ?? 'Could not create schedule';
            _handleConflictError(err);
            return {
              'success': false,
              'error': err is Map
                  ? (err['message'] ?? 'Schedule conflict detected').toString()
                  : err.toString().replaceFirst('Exception: ', ''),
            };
          },
          onMoreOptions: () {
            _openCreateScheduleModal(dateTime: dateTime, hour: hour);
          },
        );
      },
    );
  }

  // Open Add Custom Calendar Dialog
  void _openAddCalendarDialog() {
    if (!_canCreateCal()) return;
    final notifier = ref.read(calendarProvider.notifier);
    final existingNames =
        ref.read(calendarProvider).calendars.map((c) => c.name).toList();
    final messenger = ScaffoldMessenger.of(context);

    showDialog(
      context: context,
      builder: (ctx) {
        return AddCalendarDialog(
          existingNames: existingNames,
          onSave: (name, color, type) async {
            final res = await notifier.createCalendarWithResult(name, color, type);
            if (!mounted) return;
            if (res['success'] == true) {
              messenger.showSnackBar(
                SnackBar(content: Text("Calendar '$name' created.")),
              );
            } else {
              messenger.showSnackBar(
                SnackBar(
                  content: Text(
                    res['error']?.toString() ?? 'Could not create calendar.',
                  ),
                  backgroundColor: Colors.redAccent,
                ),
              );
            }
          },
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(calendarProvider);
    final isDesktop = Responsive.isDesktop(context);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      key: _scaffoldKey,
      backgroundColor: isDark ? const Color(0xFF0F172A) : const Color(0xFFF8FAFC),
      endDrawer: !isDesktop
          ? Drawer(
              width: 320,
              child: SafeArea(
                child: CalendarRightPanelWidget(
                  onSelectSchedule: (schedule) {
                    Navigator.of(context).pop();
                    _openEventDetailPopup(schedule);
                  },
                  onOpenCreate: () {
                    Navigator.of(context).pop();
                    _openCreateScheduleModal();
                  },
                  onClose: () => Navigator.of(context).pop(),
                ),
              ),
            )
          : null,
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Work Area (Header + Filter Bar + Active View + Legend)
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Top Header
                CalendarHeaderWidget(
                  onCreateSchedule: () => _openCreateScheduleModal(),
                  onSelectScheduleType: (type) => _openCreateScheduleModal(scheduleType: type),
                  onToggleRightPanel: () {
                    if (isDesktop) {
                      ref.read(calendarProvider.notifier).toggleRightPanel();
                    } else {
                      _scaffoldKey.currentState?.openEndDrawer();
                    }
                  },
                ),

                // Calendar Filter Pills Bar
                CalendarFilterBarWidget(
                  onAddCalendar: _openAddCalendarDialog,
                ),

                // Dynamic Calendar View Stage
                Expanded(
                  child: _buildActiveView(state),
                ),

                // Bottom Legend Bar
                const CalendarLegendBarWidget(),
              ],
            ),
          ),

          // Right Intelligence Panel (Desktop)
          if (isDesktop && state.isRightPanelOpen)
            CalendarRightPanelWidget(
              onSelectSchedule: (schedule) => _openEventDetailPopup(schedule),
              onOpenCreate: () => _openCreateScheduleModal(),
              onClose: () => ref.read(calendarProvider.notifier).toggleRightPanel(),
            ),
        ],
      ),
    );
  }

  Widget _buildActiveView(CalendarState state) {
    switch (state.viewMode) {
      case CalendarViewMode.day:
        return CalendarDayView(
          selectedDate: state.selectedDate,
          schedules: state.schedules,
          onEventTap: _openEventDetailPopup,
          onSlotTap: _onSlotClick,
        );
      case CalendarViewMode.threeDay:
      case CalendarViewMode.week:
        return CalendarWeekViewWidget(
          selectedDate: state.selectedDate,
          schedules: state.schedules,
          onEventTap: _openEventDetailPopup,
          onSlotTap: _onSlotClick,
        );
      case CalendarViewMode.month:
        return CalendarMonthView(
          selectedDate: state.selectedDate,
          schedules: state.schedules,
          onEventTap: _openEventDetailPopup,
          onSlotTap: _onSlotClick,
        );
      case CalendarViewMode.agenda:
      case CalendarViewMode.year:
        return CalendarAgendaView(
          selectedDate: state.selectedDate,
          schedules: state.schedules,
          onEventTap: _openEventDetailPopup,
        );
      case CalendarViewMode.timeline:
        return CalendarTimelineView(
          selectedDate: state.selectedDate,
          schedules: state.schedules,
          resources: state.resources,
          onEventTap: _openEventDetailPopup,
        );
    }
  }
}
