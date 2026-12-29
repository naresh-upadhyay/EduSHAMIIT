import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import '../../../utils/date_formatter.dart';
import '../../calendar/models/calendar_models.dart';
import '../../calendar/providers/calendar_provider.dart';
import '../../calendar/widgets/dialogs/create_edit_schedule_dialog.dart';
import '../models/live_class_models.dart';
import '../providers/live_class_management_provider.dart';

/// Unified Start / Edit Live Class Dialog that directly reuses the
/// Calendar screen's tabbed CreateEditScheduleDialog architecture.
class StartNewClassDialog extends ConsumerWidget {
  final MyClassItem? editingItem;
  final ScheduleModel? initialSchedule;

  const StartNewClassDialog({
    super.key,
    this.editingItem,
    this.initialSchedule,
  });

  /// Opens the unified Calendar-style popup for creating a new live class
  /// or editing an existing [item] row with full Calendar synchronization.
  static Future<void> show(
    BuildContext context,
    WidgetRef ref, {
    MyClassItem? item,
  }) async {
    final calendarNotifier = ref.read(calendarProvider.notifier);
    final liveClassNotifier = ref.read(liveClassManagementProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);

    // Ensure calendars/resources are loaded even if user navigated straight to Live Class Management
    if (ref.read(calendarProvider).calendars.isEmpty) {
      await Future.wait([
        calendarNotifier.fetchCalendars(),
        calendarNotifier.fetchResources(),
      ]);
    }
    final calendarState = ref.read(calendarProvider);

    ScheduleModel? editSchedule;
    String? resolvedScheduleId = item?.scheduleId;

    if (item != null) {
      if (resolvedScheduleId != null && resolvedScheduleId.isNotEmpty) {
        editSchedule =
            await calendarNotifier.fetchScheduleDetails(resolvedScheduleId);
      }

      // Fallback lookup in already-loaded calendar schedules (e.g. matching link)
      if (editSchedule == null && calendarState.schedules.isNotEmpty) {
        final match = calendarState.schedules.where((s) {
          if (resolvedScheduleId != null &&
              resolvedScheduleId.isNotEmpty &&
              s.id == resolvedScheduleId) {
            return true;
          }
          if (item.meetingLink.isNotEmpty &&
              s.virtualMeetingUrl == item.meetingLink) {
            return true;
          }
          return false;
        }).firstOrNull;
        if (match != null) {
          resolvedScheduleId = match.id;
          editSchedule = match;
        }
      }

      editSchedule ??= _buildFallbackSchedule(item, calendarState.calendars);
    }

    if (!context.mounted) return;

    await showDialog(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => CreateEditScheduleDialog(
        initialSchedule: editSchedule,
        defaultScheduleType: 'Class',
        defaultDateTime: editSchedule?.startTime ?? DateTime.now(),
        calendars: calendarState.calendars,
        resources: calendarState.resources,
        isLiveClass: true,
        onSave: (payload,
            {recurrenceScope = 'entire_series', targetInstanceDate}) {
          return _handleSave(
            payload: payload,
            recurrenceScope: recurrenceScope,
            targetInstanceDate: targetInstanceDate,
            item: item,
            resolvedScheduleId: resolvedScheduleId,
            calendarNotifier: calendarNotifier,
            liveClassNotifier: liveClassNotifier,
            messenger: messenger,
          );
        },
      ),
    );
  }

  static Future<void> _handleSave({
    required Map<String, dynamic> payload,
    required String recurrenceScope,
    String? targetInstanceDate,
    MyClassItem? item,
    String? resolvedScheduleId,
    required CalendarNotifier calendarNotifier,
    required LiveClassNotifier liveClassNotifier,
    required ScaffoldMessengerState messenger,
  }) async {
    try {
      if (item == null) {
        // CREATE flow: Calendar (schedules) is the Single Source of Truth;
        // backend create_schedule automatically syncs the 1-to-1 live session.
        final schedRes = await calendarNotifier.createSchedule(payload);
        if (schedRes['success'] != true) {
          messenger.showSnackBar(
            SnackBar(
              backgroundColor: Colors.redAccent,
              content: Text(
                'Could not schedule class: ${_formatScheduleError(schedRes['error'])}',
              ),
            ),
          );
          return;
        }

        liveClassNotifier.setMyClassesPage(1);
        await Future.wait([
          liveClassNotifier.refreshJoinConduct(),
          liveClassNotifier.refreshMyClasses(),
        ]);

        messenger.showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF10B981),
            content: Text(
              'Live Class scheduled on Calendar and synced!',
            ),
          ),
        );
      } else {
        // EDIT flow: update linked calendar schedule (or create if legacy) -> update live class
        String? scheduleId = resolvedScheduleId;
        if (scheduleId != null && scheduleId.isNotEmpty) {
          final schedRes = await calendarNotifier.updateSchedule(
            scheduleId,
            payload,
            recurrenceScope: recurrenceScope,
            targetInstanceDate: targetInstanceDate,
          );
          if (schedRes['success'] != true) {
            final errStr = schedRes['error']?.toString() ?? '';
            if (errStr.toLowerCase().contains('not found')) {
              final createdRes = await calendarNotifier.createSchedule(payload);
              if (createdRes['success'] == true && createdRes['data'] is Map) {
                scheduleId = createdRes['data']['id']?.toString();
              } else {
                scheduleId = null;
              }
            } else {
              messenger.showSnackBar(
                SnackBar(
                  backgroundColor: Colors.redAccent,
                  content: Text(
                    'Could not update schedule: ${_formatScheduleError(schedRes['error'])}',
                  ),
                ),
              );
              return;
            }
          }
        } else {
          final createdRes = await calendarNotifier.createSchedule(payload);
          if (createdRes['success'] == true && createdRes['data'] is Map) {
            scheduleId = createdRes['data']['id']?.toString();
          }
        }

        final liveClassPayload = _buildLiveClassPayload(
          payload,
          scheduleId: scheduleId,
          isEdit: true,
        );

        final updated =
            await liveClassNotifier.updateMyClass(item.id, liveClassPayload);
        await liveClassNotifier.refreshJoinConduct();

        messenger.showSnackBar(
          SnackBar(
            backgroundColor:
                updated ? const Color(0xFF10B981) : Colors.redAccent,
            content: Text(
              updated
                  ? 'Live Class updated and synchronized with Calendar!'
                  : 'Failed to update live class. Please try again.',
            ),
          ),
        );
      }
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          backgroundColor: Colors.redAccent,
          content: Text('Error saving live class: $e'),
        ),
      );
    }
  }

  static String _formatScheduleError(dynamic errorData) {
    if (errorData is Map && errorData['code'] == 'SCHEDULE_CONFLICT') {
      final conflicts = errorData['conflicts'] as List?;
      if (conflicts != null && conflicts.isNotEmpty) {
        return 'Schedule conflict detected with ${conflicts.length} existing event(s).';
      }
      return 'Schedule conflict detected for the selected time or resource.';
    }
    return errorData?.toString() ?? 'Unknown error';
  }

  static Map<String, dynamic> _buildLiveClassPayload(
    Map<String, dynamic> payload, {
    String? scheduleId,
    required bool isEdit,
  }) {
    String? classId;
    String? sectionId;
    String? subjectId;
    String? classSectionStr;
    String? subjectStr;

    if (payload['target_class_sections'] is List &&
        (payload['target_class_sections'] as List).isNotEmpty) {
      final firstTarget = (payload['target_class_sections'] as List).first
          as Map<String, dynamic>;
      classId = firstTarget['class_id']?.toString();
      sectionId = firstTarget['section_id']?.toString();
      subjectId = firstTarget['subject_id']?.toString();
      classSectionStr = firstTarget['display_name']?.toString() ??
          '${firstTarget['class_name']} - ${firstTarget['section_name']}';
      subjectStr = firstTarget['subject_name']?.toString();
    }

    int durationMin = 45;
    if (payload['end_time'] != null && payload['start_time'] != null) {
      try {
        final diff = DateTime.parse(payload['end_time'])
            .difference(DateTime.parse(payload['start_time']))
            .inMinutes;
        if (diff > 0) durationMin = diff;
      } catch (_) {}
    }

    final result = <String, dynamic>{
      'title': payload['title'],
      'description': payload['description'],
      if (scheduleId != null && scheduleId.isNotEmpty)
        'schedule_id': scheduleId,
      if (classId != null && classId.isNotEmpty) 'class_id': classId,
      if (sectionId != null && sectionId.isNotEmpty) 'section_id': sectionId,
      if (subjectId != null && subjectId.isNotEmpty) 'subject_id': subjectId,
      if (classSectionStr != null && classSectionStr.isNotEmpty)
        'class_section': classSectionStr,
      if (subjectStr != null && subjectStr.isNotEmpty) 'subject': subjectStr,
      'scheduled_at': payload['start_time'],
      'duration_minutes': durationMin,
      'meeting_duration': durationMin,
      if (payload['virtual_meeting_url'] != null)
        'virtual_meeting_url': payload['virtual_meeting_url'],
      if (payload['virtual_meeting_url'] != null)
        'meeting_link': payload['virtual_meeting_url'],
      'target_roles': payload['target_roles'],
      'target_class_sections': payload['target_class_sections'],
      'target_user_ids': payload['target_user_ids'],
      'visibility': payload['visibility'],
    };

    if (!isEdit) {
      result.addAll({
        'platform': 'In-App',
        'status': 'scheduled',
        'recording_enabled': true,
        'waiting_room_enabled': false,
        'allow_student_share': false,
        'allow_student_mic': true,
        'allow_student_cam': true,
        'allow_chat': true,
        'allow_reactions': true,
      });
    }

    return result;
  }

  static ScheduleModel _buildFallbackSchedule(
    MyClassItem item,
    List<CalendarModel> calendars,
  ) {
    DateTime startLocal = DateFormatter.wallNowInConfig();
    DateTime? startUtc;

    if (item.scheduledAt != null && item.scheduledAt!.isNotEmpty) {
      final parsed = DateTime.tryParse(item.scheduledAt!);
      if (parsed != null) {
        final hasOffset = item.scheduledAt!.endsWith('Z') ||
            RegExp(r'[+-]\d{2}:?\d{2}$').hasMatch(item.scheduledAt!);
        if (hasOffset || parsed.isUtc) {
          startUtc = parsed.toUtc();
          startLocal = DateFormatter.toConfigWallClock(startUtc) ?? parsed.toLocal();
        } else {
          startLocal = parsed;
        }
      }
    } else {
      try {
        startLocal = DateFormat('EEE, dd MMM yyyy hh:mm a')
            .parse('${item.scheduledDateStr.trim()} ${item.startTime.trim()}');
      } catch (_) {}
    }

    final duration = item.durationMinutes > 0 ? item.durationMinutes : 45;
    final endLocal = startLocal.add(Duration(minutes: duration));

    startUtc ??= DateTime.utc(
      startLocal.year,
      startLocal.month,
      startLocal.day,
      startLocal.hour,
      startLocal.minute,
    ).subtract(DateFormatter.timezoneOffset);
    final endUtc = startUtc.add(Duration(minutes: duration));

    final hasCohort = (item.classId != null && item.classId!.isNotEmpty) ||
        (item.sectionId != null && item.sectionId!.isNotEmpty);

    return ScheduleModel(
      id: item.scheduleId ?? '',
      instituteId: '',
      calendarId: calendars.isNotEmpty ? calendars.first.id : '',
      title: item.topic,
      description: item.description,
      scheduleType: 'Class',
      category: 'General',
      color: const Color(0xFF2563EB),
      status: item.status.toLowerCase(),
      startTime: startLocal,
      endTime: endLocal,
      startTimeUtc: startUtc,
      endTimeUtc: endUtc,
      timezone: DateFormatter.canonicalTimezone,
      virtualMeetingUrl: item.meetingLink,
      virtualMeetingProvider: 'edushamiit',
      targetClassSections: hasCohort
          ? [
              {
                'class_id': item.classId,
                'section_id': item.sectionId,
                'subject_id': item.subjectId,
                'subject_name': item.subjectName,
                'display_name': item.classSection,
              }
            ]
          : const [],
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final calendarState = ref.watch(calendarProvider);
    final calendarNotifier = ref.read(calendarProvider.notifier);
    final liveClassNotifier = ref.read(liveClassManagementProvider.notifier);
    final messenger = ScaffoldMessenger.of(context);
    final resolvedScheduleId = editingItem?.scheduleId ??
        (initialSchedule != null && initialSchedule!.id.isNotEmpty
            ? initialSchedule!.id
            : null);

    return CreateEditScheduleDialog(
      initialSchedule: initialSchedule,
      defaultScheduleType: 'Class',
      defaultDateTime: initialSchedule?.startTime ?? DateTime.now(),
      calendars: calendarState.calendars,
      resources: calendarState.resources,
      isLiveClass: true,
      onSave: (payload,
          {recurrenceScope = 'entire_series', targetInstanceDate}) {
        return _handleSave(
          payload: payload,
          recurrenceScope: recurrenceScope,
          targetInstanceDate: targetInstanceDate,
          item: editingItem,
          resolvedScheduleId: resolvedScheduleId,
          calendarNotifier: calendarNotifier,
          liveClassNotifier: liveClassNotifier,
          messenger: messenger,
        );
      },
    );
  }
}
