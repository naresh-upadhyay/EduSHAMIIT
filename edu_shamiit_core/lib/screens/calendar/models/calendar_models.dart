import 'package:flutter/material.dart';
import '../../../utils/date_formatter.dart';

/// Supported Calendar View Modes
enum CalendarViewMode {
  day,
  threeDay,
  week,
  month,
  year,
  agenda,
  timeline,
}

extension CalendarViewModeExt on CalendarViewMode {
  String get label {
    switch (this) {
      case CalendarViewMode.day:
        return 'Day';
      case CalendarViewMode.threeDay:
        return '3 Day';
      case CalendarViewMode.week:
        return 'Week';
      case CalendarViewMode.month:
        return 'Month';
      case CalendarViewMode.year:
        return 'Year';
      case CalendarViewMode.agenda:
        return 'Agenda';
      case CalendarViewMode.timeline:
        return 'Timeline';
    }
  }
}

/// Calendar Container Entity
class CalendarModel {
  final String id;
  final String instituteId;
  final String name;
  final String? description;
  final Color color;
  final String type; // personal, academic, transport, hr, department, institute_events, custom
  final bool isSystem;
  final bool isDefault;
  final bool isArchived;
  final String? ownerId;
  final String visibility;
  final String userPermission;
  final int eventCount;
  final bool isSelected;

  CalendarModel({
    required this.id,
    required this.instituteId,
    required this.name,
    this.description,
    this.color = const Color(0xFF4F46E5),
    this.type = 'custom',
    this.isSystem = false,
    this.isDefault = false,
    this.isArchived = false,
    this.ownerId,
    this.visibility = 'shared',
    this.userPermission = 'view_details',
    this.eventCount = 0,
    this.isSelected = true,
  });

  /// A calendar is deletable ONLY if it is a custom calendar AND has 0 active assigned schedules.
  bool get isDeletable => !isSystem && !isDefault;

  factory CalendarModel.fromJson(Map<String, dynamic> json) {
    Color parsedColor = const Color(0xFF4F46E5);
    if (json['color'] != null) {
      try {
        final hex = json['color'].toString().replaceAll('#', '');
        parsedColor = Color(int.parse('FF$hex', radix: 16));
      } catch (_) {}
    }

    return CalendarModel(
      id: json['id']?.toString() ?? '',
      instituteId: json['institute_id']?.toString() ?? '',
      name: json['name']?.toString() ?? 'Calendar',
      description: json['description']?.toString(),
      color: parsedColor,
      type: json['type']?.toString() ?? 'custom',
      isSystem: json['is_system'] == true,
      isDefault: json['is_default'] == true,
      isArchived: json['is_archived'] == true,
      ownerId: json['owner_id']?.toString(),
      visibility: json['visibility']?.toString() ?? 'shared',
      userPermission: json['user_permission']?.toString() ?? 'view_details',
      eventCount: (json['event_count'] as num?)?.toInt() ?? 0,
      isSelected: true,
    );
  }

  CalendarModel copyWith({
    String? name,
    String? description,
    Color? color,
    String? type,
    bool? isSystem,
    bool? isDefault,
    bool? isArchived,
    String? ownerId,
    String? visibility,
    String? userPermission,
    int? eventCount,
    bool? isSelected,
  }) {
    return CalendarModel(
      id: id,
      instituteId: instituteId,
      name: name ?? this.name,
      description: description ?? this.description,
      color: color ?? this.color,
      type: type ?? this.type,
      isSystem: isSystem ?? this.isSystem,
      isDefault: isDefault ?? this.isDefault,
      isArchived: isArchived ?? this.isArchived,
      ownerId: ownerId ?? this.ownerId,
      visibility: visibility ?? this.visibility,
      userPermission: userPermission ?? this.userPermission,
      eventCount: eventCount ?? this.eventCount,
      isSelected: isSelected ?? this.isSelected,
    );
  }
}

/// Universal Schedule Entity
class ScheduleModel {
  final String id;
  final String instituteId;
  final String calendarId;
  final String title;
  final String? description;
  final String scheduleType; // Meeting, Class, Exam, Task, Reminder, Training, Trip, etc.
  final String category;
  final Color color;
  final String priority; // low, normal, high, urgent
  final String status; // scheduled, confirmed, pending, in_progress, completed, cancelled
  final String approvalStatus; // not_required, pending, approved, rejected
  final DateTime startTime;
  final DateTime endTime;
  final bool isAllDay;
  final String timezone;
  final String? locationName;
  final String? locationAddress;
  final String? building;
  final String? room;
  final String? landmark;
  final double? latitude;
  final double? longitude;
  final String? virtualMeetingUrl;
  final String? virtualMeetingProvider;
  final String? recurringParentId;
  final String? organizerId;
  final String? organizerMasterUserId;
  final String? organizerAuthUserId;
  final String? organizerEmail;
  final String? organizerName;
  final String? organizerAvatar;
  final String? createdBy;
  final List<String> targetUserIds;
  final String visibility;
  final bool isRecurring;
  final RecurrenceRuleModel? recurrenceRule;
  final List<ScheduleParticipantModel> participants;
  final List<ScheduleResourceBookingModel> resources;
  final List<ScheduleReminderModel> reminders;
  final List<ScheduleCommentModel> comments;
  final String? cancellationReason;
  final String? routeId;
  final String? routeName;
  final String? routeCode;
  final String? routeStartTime;
  final String? routeEndTime;
  final String? busNumber;
  final String? driverName;
  final String? tripId;
  final String? tripStatus;
  final List<String> targetRoles;
  final List<String> targetClasses;
  final List<Map<String, dynamic>> targetClassSections;

  final DateTime? startTimeUtc;
  final DateTime? endTimeUtc;

  ScheduleModel({
    required this.id,
    required this.instituteId,
    required this.calendarId,
    required this.title,
    this.description,
    this.scheduleType = 'Meeting',
    this.category = 'General',
    this.color = const Color(0xFF4F46E5),
    this.priority = 'normal',
    this.status = 'scheduled',
    this.approvalStatus = 'not_required',
    required this.startTime,
    required this.endTime,
    this.startTimeUtc,
    this.endTimeUtc,
    this.isAllDay = false,
    this.timezone = 'Asia/Kolkata',
    this.locationName,
    this.locationAddress,
    this.building,
    this.room,
    this.landmark,
    this.latitude,
    this.longitude,
    this.virtualMeetingUrl,
    this.virtualMeetingProvider,
    this.recurringParentId,
    this.organizerId,
    this.organizerMasterUserId,
    this.organizerAuthUserId,
    this.organizerEmail,
    this.organizerName,
    this.organizerAvatar,
    this.createdBy,
    this.targetUserIds = const [],
    this.visibility = 'shared',
    this.isRecurring = false,
    this.recurrenceRule,
    this.participants = const [],
    this.resources = const [],
    this.reminders = const [],
    this.comments = const [],
    this.cancellationReason,
    this.routeId,
    this.routeName,
    this.routeCode,
    this.routeStartTime,
    this.routeEndTime,
    this.busNumber,
    this.driverName,
    this.tripId,
    this.tripStatus,
    this.targetRoles = const [],
    this.targetClasses = const [],
    this.targetClassSections = const [],
  });

  factory ScheduleModel.fromJson(Map<String, dynamic> json) {
    Color parsedColor = const Color(0xFF4F46E5);
    if (json['color'] != null) {
      try {
        final hex = json['color'].toString().replaceAll('#', '');
        parsedColor = Color(int.parse('FF$hex', radix: 16));
      } catch (_) {}
    }

    DateTime start = DateFormatter.wallNowInConfig();
    DateTime end = start.add(const Duration(hours: 1));
    DateTime? startUtc;
    DateTime? endUtc;
    (DateTime, DateTime?) parseScheduleField(dynamic rawVal, DateTime fallback) {
      if (rawVal == null) return (fallback, null);
      if (rawVal is DateTime) {
        final utc = rawVal.isUtc ? rawVal : rawVal.toUtc();
        return (DateFormatter.toConfigWallClock(utc) ?? rawVal, utc);
      }
      final str = rawVal.toString().trim();
      final parsed = DateTime.tryParse(str);
      if (parsed == null) return (fallback, null);
      final hasExplicitTz = parsed.isUtc ||
          str.endsWith('Z') ||
          str.endsWith('z') ||
          str.contains('+') ||
          RegExp(r'T.*-\d{2}').hasMatch(str);
      if (hasExplicitTz) {
        final utc = parsed.toUtc();
        return (DateFormatter.toConfigWallClock(utc) ?? parsed, utc);
      }
      final wall = DateTime(
        parsed.year,
        parsed.month,
        parsed.day,
        parsed.hour,
        parsed.minute,
        parsed.second,
        parsed.millisecond,
        parsed.microsecond,
      );
      final derivedUtc = DateTime.utc(
        wall.year,
        wall.month,
        wall.day,
        wall.hour,
        wall.minute,
        wall.second,
        wall.millisecond,
        wall.microsecond,
      ).subtract(DateFormatter.timezoneOffset);
      return (wall, derivedUtc);
    }

    if (json['start_time'] != null) {
      final (wall, utc) = parseScheduleField(json['start_time'], start);
      start = wall;
      startUtc = utc;
    }
    if (json['start_time_utc'] != null) {
      startUtc = DateFormatter.parseUtc(json['start_time_utc']) ?? startUtc;
    }
    if (json['end_time'] != null) {
      final (wall, utc) = parseScheduleField(json['end_time'], start.add(const Duration(hours: 1)));
      end = wall;
      endUtc = utc;
    }
    if (json['end_time_utc'] != null) {
      endUtc = DateFormatter.parseUtc(json['end_time_utc']) ?? endUtc;
    }

    RecurrenceRuleModel? recRule;
    if (json['recurrence'] is Map<String, dynamic>) {
      recRule = RecurrenceRuleModel.fromJson(json['recurrence']);
    } else if (json['frequency'] != null) {
      recRule = RecurrenceRuleModel.fromJson(json);
    }

    List<ScheduleParticipantModel> partList = [];
    if (json['participants'] is List) {
      partList = (json['participants'] as List)
          .whereType<Map>()
          .map((p) => ScheduleParticipantModel.fromJson(Map<String, dynamic>.from(p)))
          .toList();
    }
    if (json['rsvps'] is List) {
      final existingUserIds = partList
          .map((p) => p.userId?.trim().toLowerCase())
          .whereType<String>()
          .where((id) => id.isNotEmpty)
          .toSet();
      for (final raw in (json['rsvps'] as List).whereType<Map>()) {
        final rMap = Map<String, dynamic>.from(raw);
        final rUid = rMap['user_id']?.toString().trim().toLowerCase();
        if (rUid != null && rUid.isNotEmpty && !existingUserIds.contains(rUid)) {
          existingUserIds.add(rUid);
          partList.add(ScheduleParticipantModel.fromJson(rMap));
        }
      }
    }

    List<ScheduleResourceBookingModel> resList = [];
    if (json['booked_resources'] is List) {
      resList = (json['booked_resources'] as List)
          .whereType<Map<String, dynamic>>()
          .map((r) => ScheduleResourceBookingModel.fromJson(r))
          .toList();
    } else if (json['resources'] is List) {
      resList = (json['resources'] as List)
          .whereType<Map<String, dynamic>>()
          .map((r) => ScheduleResourceBookingModel.fromJson(r))
          .toList();
    }

    List<ScheduleReminderModel> remList = [];
    if (json['reminders'] is List) {
      remList = (json['reminders'] as List)
          .whereType<Map<String, dynamic>>()
          .map((r) => ScheduleReminderModel.fromJson(r))
          .toList();
    }

    List<ScheduleCommentModel> commList = [];
    if (json['comments'] is List) {
      commList = (json['comments'] as List)
          .whereType<Map<String, dynamic>>()
          .map((c) => ScheduleCommentModel.fromJson(c))
          .toList();
    }

    return ScheduleModel(
      id: json['id']?.toString() ?? '',
      instituteId: json['institute_id']?.toString() ?? '',
      calendarId: json['calendar_id']?.toString() ?? '',
      title: json['title']?.toString() ?? 'Untitled Schedule',
      description: json['description']?.toString(),
      scheduleType: json['schedule_type']?.toString() ?? 'Event',
      category: json['category']?.toString() ?? 'General',
      color: parsedColor,
      priority: json['priority']?.toString() ?? 'normal',
      status: json['status']?.toString() ?? 'scheduled',
      approvalStatus: json['approval_status']?.toString() ?? 'not_required',
      startTime: start,
      endTime: end,
      startTimeUtc: startUtc,
      endTimeUtc: endUtc,
      isAllDay: json['is_all_day'] == true,
      timezone: json['timezone']?.toString() ?? DateFormatter.canonicalTimezone,
      locationName: json['location_name']?.toString() ?? json['room']?.toString(),
      locationAddress: json['location_address']?.toString(),
      building: json['building']?.toString(),
      room: json['room']?.toString(),
      landmark: json['landmark']?.toString(),
      latitude: (json['latitude'] as num?)?.toDouble(),
      longitude: (json['longitude'] as num?)?.toDouble(),
      virtualMeetingUrl: json['virtual_meeting_url']?.toString(),
      virtualMeetingProvider: json['virtual_meeting_provider']?.toString(),
      recurringParentId: json['recurring_parent_id']?.toString(),
      organizerId: json['organizer_id']?.toString(),
      organizerMasterUserId: json['organizer_master_user_id']?.toString(),
      organizerAuthUserId: json['organizer_auth_user_id']?.toString(),
      organizerEmail: json['organizer_email']?.toString(),
      organizerName: json['organizer_name']?.toString(),
      organizerAvatar: json['organizer_avatar']?.toString(),
      createdBy: json['created_by']?.toString(),
      targetUserIds: (json['target_user_ids'] as List?)
              ?.map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty)
              .toList() ??
          const [],
      visibility: json['visibility']?.toString() ?? 'shared',
      isRecurring: json['is_recurring'] == true || recRule != null,
      recurrenceRule: recRule,
      participants: partList,
      resources: resList,
      reminders: remList,
      comments: commList,
      cancellationReason: json['cancellation_reason']?.toString(),
      routeId: json['route_id']?.toString(),
      routeName: json['route_name']?.toString(),
      routeCode: json['route_code']?.toString(),
      routeStartTime: json['route_start_time']?.toString(),
      routeEndTime: json['route_end_time']?.toString(),
      busNumber: json['bus_number']?.toString() ?? json['registration_no']?.toString(),
      driverName: json['driver_name']?.toString(),
      tripId: json['trip_id']?.toString(),
      tripStatus: json['trip_status']?.toString(),
      targetRoles: (json['target_roles'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      targetClasses: (json['target_classes'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      targetClassSections: (json['target_class_sections'] as List?)?.whereType<Map>().map((e) => Map<String, dynamic>.from(e)).toList() ?? const [],
    );
  }

  ScheduleModel copyWith({
    String? id,
    String? instituteId,
    String? calendarId,
    String? title,
    String? description,
    String? scheduleType,
    String? category,
    Color? color,
    String? priority,
    String? status,
    String? approvalStatus,
    DateTime? startTime,
    DateTime? endTime,
    DateTime? startTimeUtc,
    DateTime? endTimeUtc,
    bool? isAllDay,
    String? timezone,
    String? locationName,
    String? locationAddress,
    String? building,
    String? room,
    String? landmark,
    double? latitude,
    double? longitude,
    String? virtualMeetingUrl,
    String? virtualMeetingProvider,
    String? recurringParentId,
    String? organizerId,
    String? organizerMasterUserId,
    String? organizerAuthUserId,
    String? organizerEmail,
    String? organizerName,
    String? organizerAvatar,
    String? createdBy,
    List<String>? targetUserIds,
    String? visibility,
    bool? isRecurring,
    RecurrenceRuleModel? recurrenceRule,
    List<ScheduleParticipantModel>? participants,
    List<ScheduleResourceBookingModel>? resources,
    List<ScheduleReminderModel>? reminders,
    List<ScheduleCommentModel>? comments,
    String? cancellationReason,
    String? routeId,
    String? routeName,
    String? routeCode,
    String? routeStartTime,
    String? routeEndTime,
    String? busNumber,
    String? driverName,
    String? tripId,
    String? tripStatus,
    List<String>? targetRoles,
    List<String>? targetClasses,
    List<Map<String, dynamic>>? targetClassSections,
  }) {
    return ScheduleModel(
      id: id ?? this.id,
      instituteId: instituteId ?? this.instituteId,
      calendarId: calendarId ?? this.calendarId,
      title: title ?? this.title,
      description: description ?? this.description,
      scheduleType: scheduleType ?? this.scheduleType,
      category: category ?? this.category,
      color: color ?? this.color,
      priority: priority ?? this.priority,
      status: status ?? this.status,
      approvalStatus: approvalStatus ?? this.approvalStatus,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      startTimeUtc: startTimeUtc ?? this.startTimeUtc,
      endTimeUtc: endTimeUtc ?? this.endTimeUtc,
      isAllDay: isAllDay ?? this.isAllDay,
      timezone: timezone ?? this.timezone,
      locationName: locationName ?? this.locationName,
      locationAddress: locationAddress ?? this.locationAddress,
      building: building ?? this.building,
      room: room ?? this.room,
      landmark: landmark ?? this.landmark,
      latitude: latitude ?? this.latitude,
      longitude: longitude ?? this.longitude,
      virtualMeetingUrl: virtualMeetingUrl ?? this.virtualMeetingUrl,
      virtualMeetingProvider: virtualMeetingProvider ?? this.virtualMeetingProvider,
      recurringParentId: recurringParentId ?? this.recurringParentId,
      organizerId: organizerId ?? this.organizerId,
      organizerMasterUserId: organizerMasterUserId ?? this.organizerMasterUserId,
      organizerAuthUserId: organizerAuthUserId ?? this.organizerAuthUserId,
      organizerEmail: organizerEmail ?? this.organizerEmail,
      organizerName: organizerName ?? this.organizerName,
      organizerAvatar: organizerAvatar ?? this.organizerAvatar,
      createdBy: createdBy ?? this.createdBy,
      targetUserIds: targetUserIds ?? this.targetUserIds,
      visibility: visibility ?? this.visibility,
      isRecurring: isRecurring ?? this.isRecurring,
      recurrenceRule: recurrenceRule ?? this.recurrenceRule,
      participants: participants ?? this.participants,
      resources: resources ?? this.resources,
      reminders: reminders ?? this.reminders,
      comments: comments ?? this.comments,
      cancellationReason: cancellationReason ?? this.cancellationReason,
      routeId: routeId ?? this.routeId,
      routeName: routeName ?? this.routeName,
      routeCode: routeCode ?? this.routeCode,
      routeStartTime: routeStartTime ?? this.routeStartTime,
      routeEndTime: routeEndTime ?? this.routeEndTime,
      busNumber: busNumber ?? this.busNumber,
      driverName: driverName ?? this.driverName,
      tripId: tripId ?? this.tripId,
      tripStatus: tripStatus ?? this.tripStatus,
      targetRoles: targetRoles ?? this.targetRoles,
      targetClasses: targetClasses ?? this.targetClasses,
      targetClassSections: targetClassSections ?? this.targetClassSections,
    );
  }

  /// Extracts all lowercase identity IDs, email, and name for multi-ID matching.
  static ({Set<String> ids, String email, String name}) extractUserIdentity(
    Map<String, dynamic>? user, {
    Map<String, dynamic>? extraUser,
  }) {
    final ids = <String>{};
    String email = '';
    String name = '';
    for (final src in [user, extraUser]) {
      if (src == null) continue;
      for (final key in const [
        'id',
        'user_id',
        'auth_user_id',
        'master_user_id',
        'platform_user_id',
      ]) {
        final v = src[key]?.toString().trim().toLowerCase() ?? '';
        if (v.isNotEmpty && v != 'null' && v != 'none') ids.add(v);
      }
      if (email.isEmpty) {
        final em = src['email']?.toString().trim().toLowerCase() ?? '';
        if (em.isNotEmpty) email = em;
      }
      if (name.isEmpty) {
        final nm = (src['full_name'] ?? src['name'])?.toString().trim().toLowerCase() ?? '';
        if (nm.isNotEmpty) name = nm;
      }
    }
    return (ids: ids, email: email, name: name);
  }

  /// Returns true if this schedule is assigned to / organized by / targeting [user].
  bool isAssignedToUser(
    Map<String, dynamic>? user, {
    Map<String, dynamic>? extraUser,
    bool includeVisibilityAll = false,
  }) {
    final ident = extractUserIdentity(user, extraUser: extraUser);
    if (ident.ids.isEmpty && ident.email.isEmpty) {
      return participants.isNotEmpty;
    }
    for (final orgId in [
      organizerId,
      organizerMasterUserId,
      organizerAuthUserId,
      createdBy,
    ]) {
      final norm = orgId?.trim().toLowerCase() ?? '';
      if (norm.isNotEmpty && ident.ids.contains(norm)) return true;
    }
    if (ident.email.isNotEmpty &&
        (organizerEmail?.trim().toLowerCase() ?? '') == ident.email) {
      return true;
    }
    if (targetUserIds.any((tid) => ident.ids.contains(tid.trim().toLowerCase()))) {
      return true;
    }
    if (participants.any((p) => p.matchesUser(user, extraUser: extraUser))) {
      return true;
    }
    if (includeVisibilityAll && visibility == 'institution_wide') {
      return true;
    }
    return false;
  }
}

/// Recurrence Rule Model
class RecurrenceRuleModel {
  final String id;
  final String frequency; // daily, weekly, monthly, yearly, custom
  final int interval;
  final List<String> daysOfWeek;
  final int? dayOfMonth;
  final int? monthOfYear;
  final String endType; // never, after_count, until_date
  final int? endCount;
  final DateTime? endDate;
  final List<String> exceptions;

  RecurrenceRuleModel({
    required this.id,
    required this.frequency,
    this.interval = 1,
    this.daysOfWeek = const [],
    this.dayOfMonth,
    this.monthOfYear,
    this.endType = 'never',
    this.endCount,
    this.endDate,
    this.exceptions = const [],
  });

  factory RecurrenceRuleModel.fromJson(Map<String, dynamic> json) {
    DateTime? parsedEnd;
    if (json['end_date'] != null) {
      parsedEnd = DateTime.tryParse(json['end_date'].toString());
    }

    List<String> days = [];
    if (json['days_of_week'] is List) {
      days = (json['days_of_week'] as List).map((e) => e.toString()).toList();
    }

    List<String> exc = [];
    if (json['exceptions'] is List) {
      exc = (json['exceptions'] as List).map((e) => e.toString()).toList();
    }

    return RecurrenceRuleModel(
      id: json['id']?.toString() ?? '',
      frequency: json['frequency']?.toString() ?? 'none',
      interval: (json['interval'] as num?)?.toInt() ?? 1,
      daysOfWeek: days,
      dayOfMonth: (json['day_of_month'] as num?)?.toInt(),
      monthOfYear: (json['month_of_year'] as num?)?.toInt(),
      endType: json['end_type']?.toString() ?? 'never',
      endCount: (json['end_count'] as num?)?.toInt(),
      endDate: parsedEnd,
      exceptions: exc,
    );
  }
}

/// Participant Assignment Entity
class ScheduleParticipantModel {
  final String id;
  final String? userId;
  final String? masterUserId;
  final String? authUserId;
  final String? fullName;
  final String? role;
  final String? targetRole;
  final String? targetClass;
  final String? targetSection;
  final String? classId;
  final String? sectionId;
  final String? targetSubjectId;
  final String? targetSubject;
  final String? email;
  final String? avatarUrl;
  final String participantType; // individual, role, department, class_section
  final String participationRole; // required, optional, fyi
  final String permission; // can_view, can_edit, can_invite, can_manage
  final String rsvpStatus; // pending, accepted, declined, tentative
  final String? declineReason;

  ScheduleParticipantModel({
    required this.id,
    this.userId,
    this.masterUserId,
    this.authUserId,
    this.fullName,
    this.role,
    this.targetRole,
    this.targetClass,
    this.targetSection,
    this.classId,
    this.sectionId,
    this.targetSubjectId,
    this.targetSubject,
    this.email,
    this.avatarUrl,
    this.participantType = 'individual',
    this.participationRole = 'required',
    this.permission = 'can_view',
    this.rsvpStatus = 'pending',
    this.declineReason,
  });

  factory ScheduleParticipantModel.fromJson(Map<String, dynamic> json) {
    return ScheduleParticipantModel(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString(),
      masterUserId: json['master_user_id']?.toString(),
      authUserId: json['auth_user_id']?.toString(),
      fullName: json['full_name']?.toString() ?? json['user_name']?.toString() ?? json['name']?.toString(),
      role: json['role']?.toString(),
      targetRole: json['target_role']?.toString(),
      targetClass: json['target_class']?.toString(),
      targetSection: json['target_section']?.toString(),
      classId: json['class_id']?.toString(),
      sectionId: json['section_id']?.toString(),
      targetSubjectId: json['target_subject_id']?.toString(),
      targetSubject: json['target_subject']?.toString(),
      email: json['email']?.toString(),
      avatarUrl: json['avatar_url']?.toString(),
      participantType: json['participant_type']?.toString() ?? 'individual',
      participationRole: json['participation_role']?.toString() ?? 'required',
      permission: json['permission']?.toString() ?? 'can_view',
      rsvpStatus: (json['rsvp_status'] ?? json['status'])?.toString() ?? 'pending',
      declineReason: json['decline_reason']?.toString(),
    );
  }

  bool matchesUser(
    Map<String, dynamic>? user, {
    Map<String, dynamic>? extraUser,
  }) {
    final ident = ScheduleModel.extractUserIdentity(user, extraUser: extraUser);
    for (final pid in [userId, masterUserId, authUserId]) {
      final norm = pid?.trim().toLowerCase() ?? '';
      if (norm.isNotEmpty && ident.ids.contains(norm)) return true;
    }
    final pEmail = email?.trim().toLowerCase() ?? '';
    if (ident.email.isNotEmpty && pEmail == ident.email) return true;
    final pName = fullName?.trim().toLowerCase() ?? '';
    if (ident.ids.isEmpty &&
        ident.name.isNotEmpty &&
        pName.isNotEmpty &&
        pName == ident.name) {
      return true;
    }
    return false;
  }
}

/// Resource Booking Model
class ScheduleResourceBookingModel {
  final String id;
  final String resourceId;
  final String resourceName;
  final String resourceType;
  final String? roomNumber;
  final String status;

  ScheduleResourceBookingModel({
    required this.id,
    required this.resourceId,
    required this.resourceName,
    required this.resourceType,
    this.roomNumber,
    this.status = 'confirmed',
  });

  factory ScheduleResourceBookingModel.fromJson(Map<String, dynamic> json) {
    return ScheduleResourceBookingModel(
      id: json['id']?.toString() ?? '',
      resourceId: json['resource_id']?.toString() ?? '',
      resourceName: json['resource_name']?.toString() ?? json['name']?.toString() ?? 'Resource',
      resourceType: json['resource_type']?.toString() ?? json['type']?.toString() ?? 'facility',
      roomNumber: json['room_number']?.toString(),
      status: json['status']?.toString() ?? 'confirmed',
    );
  }
}

/// Bookable Resource Entity
class CalendarResourceModel {
  final String id;
  final String name;
  final String code;
  final String type; // classroom, lab, auditorium, bus, vehicle, meeting_room, projector
  final int capacity;
  final String? building;
  final String? roomNumber;
  final bool isExclusive;
  final bool isAvailable;

  CalendarResourceModel({
    required this.id,
    required this.name,
    required this.code,
    required this.type,
    this.capacity = 1,
    this.building,
    this.roomNumber,
    this.isExclusive = true,
    this.isAvailable = true,
  });

  factory CalendarResourceModel.fromJson(Map<String, dynamic> json) {
    return CalendarResourceModel(
      id: json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? '',
      code: json['code']?.toString() ?? '',
      type: json['type']?.toString() ?? 'classroom',
      capacity: (json['capacity'] as num?)?.toInt() ?? 1,
      building: json['building']?.toString(),
      roomNumber: json['room_number']?.toString(),
      isExclusive: json['is_exclusive'] != false,
      isAvailable: true,
    );
  }
}

/// Schedule Reminder Model
class ScheduleReminderModel {
  final String id;
  final int minutesBefore;
  final String channel;

  ScheduleReminderModel({
    required this.id,
    required this.minutesBefore,
    this.channel = 'in_app',
  });

  factory ScheduleReminderModel.fromJson(Map<String, dynamic> json) {
    return ScheduleReminderModel(
      id: json['id']?.toString() ?? '',
      minutesBefore: (json['minutes_before'] as num?)?.toInt() ?? 15,
      channel: json['channel']?.toString() ?? 'in_app',
    );
  }
}

/// Schedule Comment Model
class ScheduleCommentModel {
  final String id;
  final String userId;
  final String fullName;
  final String? avatarUrl;
  final String? role;
  final String commentText;
  final DateTime createdAt;

  ScheduleCommentModel({
    required this.id,
    required this.userId,
    required this.fullName,
    this.avatarUrl,
    this.role,
    required this.commentText,
    required this.createdAt,
  });

  factory ScheduleCommentModel.fromJson(Map<String, dynamic> json) {
    return ScheduleCommentModel(
      id: json['id']?.toString() ?? '',
      userId: json['user_id']?.toString() ?? '',
      fullName: json['full_name']?.toString() ?? 'User',
      avatarUrl: json['avatar_url']?.toString(),
      role: json['role']?.toString(),
      commentText: json['comment_text']?.toString() ?? '',
      createdAt: DateTime.tryParse(json['created_at']?.toString() ?? '') ?? DateTime.now(),
    );
  }
}

/// Dashboard Intelligence Summary
class CalendarSummaryModel {
  final int todayCount;
  final int weekCount;
  final Map<String, int> categories;
  final List<ScheduleModel> assignedToMe;
  final List<ScheduleModel> pendingInvitations;
  final String timezone;

  CalendarSummaryModel({
    this.todayCount = 0,
    this.weekCount = 0,
    this.categories = const {},
    this.assignedToMe = const [],
    this.pendingInvitations = const [],
    this.timezone = 'Asia/Kolkata (IST)',
  });

  factory CalendarSummaryModel.fromJson(Map<String, dynamic> json) {
    Map<String, int> cats = {};
    if (json['categories'] is Map) {
      json['categories'].forEach((k, v) {
        cats[k.toString()] = (v as num?)?.toInt() ?? 0;
      });
    }

    List<ScheduleModel> assigned = [];
    if (json['assigned_to_me'] is List) {
      assigned = (json['assigned_to_me'] as List)
          .whereType<Map<String, dynamic>>()
          .map((s) => ScheduleModel.fromJson(s))
          .toList();
    }

    List<ScheduleModel> pending = [];
    if (json['pending_invitations'] is List) {
      pending = (json['pending_invitations'] as List)
          .whereType<Map<String, dynamic>>()
          .map((s) => ScheduleModel.fromJson(s))
          .toList();
    }

    return CalendarSummaryModel(
      todayCount: (json['today_count'] as num?)?.toInt() ?? 0,
      weekCount: (json['week_count'] as num?)?.toInt() ?? 0,
      categories: cats,
      assignedToMe: assigned,
      pendingInvitations: pending,
      timezone: json['timezone']?.toString() ?? 'Asia/Kolkata (IST)',
    );
  }
}
