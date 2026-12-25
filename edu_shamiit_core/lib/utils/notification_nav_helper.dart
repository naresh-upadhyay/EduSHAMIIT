import 'dart:convert';

/// Central notification deep-link resolver for all SHAMIIT portals
/// (`/platform/*`, `/admin/*`, `/student/*`, `/teacher/*`, `/driver/*`).
///
/// Ensures tapping any notification from the Top Bar Bell Popover, the
/// Full Alerts & Notifications Center, or the real-time Toast Overlay
/// routes the user directly to the exact target entity/tab/screen.
class NotificationDeepLinkResolver {
  const NotificationDeepLinkResolver._();

  static String? _cleanId(dynamic v) {
    if (v == null) return null;
    final s = v.toString().trim();
    if (s.isEmpty || s.toLowerCase() == 'null' || s.toLowerCase() == 'none') {
      return null;
    }
    return s;
  }

  static Map<String, dynamic> _parseMeta(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) {
      return raw.map((k, v) => MapEntry(k.toString(), v));
    }
    if (raw is String && raw.trim().startsWith('{')) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          return decoded.map((k, v) => MapEntry(k.toString(), v));
        }
      } catch (_) {}
    }
    return const {};
  }

  /// Normalizes a [portalPrefix] to `/platform`, `/admin`, `/student`, `/teacher`, or `/driver`.
  static String normalizePortal(String raw) {
    final p = raw.trim().toLowerCase();
    if (p.startsWith('/platform') || p == 'platform') return '/platform';
    if (p.startsWith('/student') || p == 'student' || p == 'parent') {
      return '/student';
    }
    if (p.startsWith('/teacher') || p == 'teacher') return '/teacher';
    if (p.startsWith('/driver') || p == 'driver') return '/driver';
    return '/admin';
  }

  /// Resolves the best navigation route for a notification map or structured fields.
  static String resolve({
    String? actionUrl,
    String? referenceType,
    String? referenceId,
    String? type,
    String? category,
    dynamic metadata,
    String portalPrefix = '/admin',
  }) {
    final portal = normalizePortal(portalPrefix);
    final meta = _parseMeta(metadata);
    final ref = _cleanId(referenceId) ?? _cleanId(meta['entity_id']);
    final explicit = _cleanId(actionUrl) ?? _cleanId(meta['action_url']);
    final refType = (referenceType ?? '').trim().toLowerCase();
    final nType = (type ?? '').trim().toLowerCase();
    final cat = (category ?? '').trim().toLowerCase();
    final tab = _cleanId(meta['tab']);

    if (explicit != null && explicit.startsWith('/')) {
      return _adaptRouteToPortal(explicit, portal);
    }

    // 1. Platform / Partner Workspace
    if (portal == '/platform') {
      if (_matches(refType, nType, const [
        'platform_work_item',
        'platform_work_comment',
        'work_item',
        'work_assigned',
        'work_updated',
        'work_comment',
        'work_approval',
      ])) {
        return ref != null
            ? '/platform/work/board?item_id=$ref'
            : '/platform/work/board';
      }
      if (_matches(refType, nType, const [
        'platform_calendar_event',
        'platform_calendar_rsvp',
        'schedule',
        'calendar_event',
        'calendar_schedule',
        'calendar_invite',
        'calendar_rsvp',
        'calendar_comment',
      ])) {
        return ref != null
            ? '/platform/calendar?event_id=$ref'
            : '/platform/calendar';
      }
      if (_matches(refType, nType, const [
        'platform_message_thread',
        'platform_message',
        'message',
        'direct_message',
        'group_message',
      ])) {
        return ref != null
            ? '/platform/messages?chat_id=$ref'
            : '/platform/messages';
      }
      if (_matches(refType, nType, const ['live_chat', 'live_chat_conversation'])) {
        return ref != null
            ? '/platform/live-chat?conv_id=$ref'
            : '/platform/live-chat';
      }
      if (_matches(refType, nType, const ['it_support_ticket', 'ticket', 'support_ticket'])) {
        return ref != null
            ? '/platform/tickets?ticket_id=$ref'
            : '/platform/tickets';
      }
      if (_matches(refType, nType, const ['support_session', 'support_access_approval'])) {
        return ref != null
            ? '/platform/support-sessions/$ref'
            : '/platform/support-sessions';
      }
      if (_matches(refType, nType, const [
        'contact_query',
        'website_enquiry',
        'project_enquiry',
        'inquiry',
      ])) {
        return ref != null
            ? '/platform/contact-queries?query_id=$ref'
            : '/platform/contact-queries';
      }
      if (_matches(refType, nType, const ['website_meeting_booking', 'meeting_booking'])) {
        return '/platform/meetings';
      }
      if (_matches(refType, nType, const ['shop_order'])) {
        return '/platform/store?tab=orders';
      }
      if (_matches(refType, nType, const [
        'institute',
        'partner',
        'partner_onboarded',
        'partner_status_updated',
      ])) {
        return ref != null
            ? '/platform/institutes/$ref'
            : '/platform/institutes';
      }
      if (_matches(refType, nType, const ['platform_announcement', 'announcement', 'notice']) ||
          cat == 'announcement') {
        return '/platform/announcements';
      }
      if (_matches(refType, nType, const ['leave_application', 'leave', 'leave_request', 'leave_decision'])) {
        return ref != null
            ? '/platform/hr/attendance?tab=2&leave_id=$ref'
            : '/platform/hr/attendance?tab=2';
      }
      if (_matches(refType, nType, const ['hr_policy', 'hr_document', 'hr_acknowledgement']) ||
          cat == 'hr') {
        return ref != null
            ? '/platform/hr/policies?policy_id=$ref'
            : '/platform/hr/policies';
      }
      if (_matches(refType, nType, const ['document_approval', 'user_document'])) {
        return ref != null
            ? '/platform/documents?doc_id=$ref'
            : '/platform/documents';
      }
      if (_matches(refType, nType, const ['recruitment', 'candidate', 'interview', 'interview_scheduled', 'job_application'])) {
        return '/platform/hr/recruitment';
      }
      if (_matches(refType, nType, const ['space_booking', 'booking'])) {
        return '/platform/offices?tab=2';
      }
      if (_matches(refType, nType, const ['maintenance_request', 'maintenance_status', 'maintenance_assigned'])) {
        return '/platform/offices?tab=3';
      }
      return '/platform/notifications';
    }

    // 2. Student / Parent Portal
    if (portal == '/student') {
      if (_matches(refType, nType, const [
            'transport',
            'route',
            'trip',
            'stop',
            'vehicle_live_alert',
            'bus_stoppage',
            'trip_updates',
            'delays',
          ]) ||
          const {'transport', 'trip_updates', 'delays', 'route_changes', 'emergency'}
              .contains(cat)) {
        return ref != null
            ? '/student/transport?trip_id=$ref'
            : '/student/transport';
      }
      if (_matches(refType, nType, const [
            'student_fee_invoice',
            'payment_intent',
            'fee',
            'fee_pending',
            'fee_overdue',
            'payment_received',
          ]) ||
          cat == 'payments' ||
          cat == 'fee') {
        return ref != null
            ? '/student/fees?invoice_id=$ref'
            : '/student/fees';
      }
      if (_matches(refType, nType, const ['group_message', 'direct_message', 'message'])) {
        return ref != null
            ? '/student/messaging?chat_id=$ref'
            : '/student/messaging';
      }
      if (_matches(refType, nType, const ['work_item', 'homework', 'assignment', 'work_assigned'])) {
        return ref != null ? '/student/work?item_id=$ref' : '/student/work';
      }
      if (_matches(refType, nType, const ['exam_proctoring'])) {
        return ref != null ? '/student/live-exam/$ref' : '/student/exams';
      }
      if (_matches(refType, nType, const ['exam', 'exam_result', 'exam_submission', 'result_published']) ||
          cat == 'examinations') {
        return ref != null
            ? '/student/exams/result/$ref'
            : '/student/results';
      }
      if (_matches(refType, nType, const [
        'leave_application',
        'hostel_leave_outing_request',
        'leave_decision',
        'hostel_outing',
      ])) {
        return ref != null
            ? '/student/leave-application?id=$ref'
            : '/student/leave-application';
      }
      if (_matches(refType, nType, const ['notice', 'announcement', 'platform_announcement']) ||
          cat == 'announcement' ||
          cat == 'notice') {
        return ref != null
            ? '/student/notices?notice_id=$ref'
            : '/student/notices';
      }
      if (_matches(refType, nType, const ['schedule', 'calendar_event', 'calendar_schedule', 'calendar_invite'])) {
        return ref != null
            ? '/student/calendar?event_id=$ref'
            : '/student/calendar';
      }
      if (_matches(refType, nType, const ['library_request', 'book_loan'])) {
        return '/student/library';
      }
      return '/student/alerts-notifications';
    }

    // 3. Teacher Portal
    if (portal == '/teacher') {
      if (_matches(refType, nType, const ['group_message', 'direct_message', 'message'])) {
        return ref != null
            ? '/teacher/messaging?chat_id=$ref'
            : '/teacher/messaging';
      }
      if (_matches(refType, nType, const ['work_item', 'homework', 'work_assigned', 'work_comment'])) {
        return ref != null ? '/teacher/work?item_id=$ref' : '/teacher/work';
      }
      if (_matches(refType, nType, const ['schedule', 'calendar_event', 'calendar_schedule', 'calendar_invite'])) {
        return ref != null
            ? '/teacher/calendar?event_id=$ref'
            : '/teacher/calendar';
      }
      if (_matches(refType, nType, const ['notice', 'announcement']) ||
          cat == 'announcement' ||
          cat == 'notice') {
        return '/teacher/notices';
      }
      return '/teacher/notifications';
    }

    // 4. Institute / ERP Admin Portal (default)
    if (_matches(refType, nType, const ['group_message', 'direct_message', 'message'])) {
      return ref != null
          ? '/admin/messaging?chat_id=$ref'
          : '/admin/messaging';
    }
    if (_matches(refType, nType, const ['live_chat', 'live_chat_conversation'])) {
      return ref != null
          ? '/admin/live-chat?conv_id=$ref'
          : '/admin/live-chat';
    }
    if (_matches(refType, nType, const [
      'work_item',
      'work_item_comment',
      'work_approval',
      'work_assigned',
      'work_updated',
      'work_comment',
      'homework',
    ])) {
      return ref != null ? '/admin/work?item_id=$ref' : '/admin/work';
    }
    if (_matches(refType, nType, const [
      'schedule',
      'calendar_event',
      'schedule_participant',
      'calendar_schedule',
      'calendar_invite',
      'calendar_rsvp',
      'calendar_comment',
    ])) {
      return ref != null
          ? '/admin/calendar?event_id=$ref'
          : '/admin/calendar';
    }
    if (_matches(refType, nType, const ['leave_application', 'leave', 'leave_request', 'leave_decision'])) {
      return ref != null
          ? '/admin/attendance?tab=2&leave_id=$ref'
          : '/admin/attendance?tab=2';
    }
    if (_matches(refType, nType, const ['document_approval', 'user_document'])) {
      return ref != null
          ? '/admin/documents?doc_id=$ref'
          : '/admin/documents';
    }
    if (_matches(refType, nType, const ['hr_document', 'hr_policy', 'hr_acknowledgement']) ||
        cat == 'hr') {
      return ref != null
          ? '/admin/hr/policies?policy_id=$ref'
          : '/admin/hr/policies';
    }
    if (_matches(refType, nType, const ['recruitment', 'candidate', 'interview', 'interview_scheduled', 'onboarding'])) {
      return ref != null
          ? '/admin/hr/recruitment?id=$ref'
          : '/admin/hr/recruitment';
    }
    if (_matches(refType, nType, const ['space_booking', 'booking'])) {
      return ref != null
          ? '/admin/space-booking?booking_id=$ref'
          : '/admin/space-booking';
    }
    if (_matches(refType, nType, const ['maintenance_request', 'maintenance_status', 'maintenance_assigned'])) {
      return ref != null
          ? '/admin/maintenance?request_id=$ref'
          : '/admin/maintenance';
    }
    if (_matches(refType, nType, const ['hostel_leave_outing_request', 'hostel_complaint', 'hostel_refund'])) {
      return tab != null ? '/admin/hostel?tab=$tab' : '/admin/hostel';
    }
    if (_matches(refType, nType, const ['library_request', 'book_loan'])) {
      return '/admin/library';
    }
    if (_matches(refType, nType, const ['transport', 'route', 'trip', 'vehicle_live_alert']) ||
        const {'transport', 'trip_updates', 'delays', 'route_changes'}.contains(cat)) {
      return ref != null
          ? '/admin/vehicle-dashboard?trip_id=$ref'
          : '/admin/vehicle-dashboard';
    }
    if (_matches(refType, nType, const ['notice', 'announcement', 'notice_approval']) ||
        cat == 'announcement' ||
        cat == 'notice') {
      return ref != null
          ? '/admin/notices?notice_id=$ref'
          : '/admin/notices';
    }
    if (_matches(refType, nType, const [
          'student_fee_invoice',
          'payment_intent',
          'fee',
          'voucher',
          'budget',
          'fee_pending',
          'fee_overdue',
          'payment_received',
          'payment_verification',
          'voucher_approval',
        ]) ||
        cat == 'payments' ||
        cat == 'finance') {
      final params = <String>[];
      if (tab != null) params.add('tab=$tab');
      if (ref != null) params.add('id=$ref');
      return '/admin/fees${params.isEmpty ? '' : '?${params.join('&')}'}';
    }
    if (_matches(refType, nType, const ['it_support_ticket', 'ticket', 'support_ticket'])) {
      return ref != null ? '/admin/tickets?ticket_id=$ref' : '/admin/tickets';
    }
    if (_matches(refType, nType, const ['contact_query', 'website_enquiry', 'contact_enquiry'])) {
      return ref != null
          ? '/admin/parent-requests?query_id=$ref'
          : '/admin/parent-requests';
    }
    return '/admin/alerts-notifications';
  }

  /// Convenience helper accepting a raw JSON notification/alert map.
  static String resolveFromMap(
    Map<String, dynamic> notif, {
    String portalPrefix = '/admin',
  }) {
    return resolve(
      actionUrl: notif['action_url']?.toString(),
      referenceType: notif['reference_type']?.toString(),
      referenceId: notif['reference_id']?.toString(),
      type: notif['type']?.toString(),
      category: notif['category']?.toString(),
      metadata: notif['metadata'],
      portalPrefix: portalPrefix,
    );
  }

  static bool _matches(String a, String b, List<String> candidates) {
    return candidates.contains(a) || candidates.contains(b);
  }

  static String _adaptRouteToPortal(String url, String portal) {
    if (url.startsWith(portal)) return url;
    final uri = Uri.tryParse(url);
    if (uri == null) return url;
    final path = uri.path;
    final query = uri.hasQuery ? '?${uri.query}' : '';

    if (portal == '/platform') {
      if (path == '/admin/work') return '/platform/work/board$query';
      if (path == '/admin/calendar') return '/platform/calendar$query';
      if (path == '/admin/messaging') return '/platform/messages$query';
      if (path == '/admin/live-chat') return '/platform/live-chat$query';
      if (path == '/admin/notices') return '/platform/announcements';
      if (path == '/admin/tickets') return '/platform/tickets$query';
      if (path == '/admin/parent-requests') return '/platform/contact-queries$query';
      if (path == '/admin/documents') return '/platform/documents$query';
      if (path == '/admin/hr/policies') return '/platform/hr/policies$query';
      if (path == '/admin/hr/recruitment') return '/platform/hr/recruitment$query';
      if (path == '/admin/attendance') return '/platform/hr/attendance$query';
      if (path == '/admin/space-booking') return '/platform/offices?tab=2';
      if (path == '/admin/maintenance') return '/platform/offices?tab=3';
      if (path == '/admin/alerts-notifications') return '/platform/notifications';
    } else if (portal == '/student') {
      if (path.startsWith('/admin/work')) return '/student/work$query';
      if (path.startsWith('/admin/calendar')) return '/student/calendar$query';
      if (path.startsWith('/admin/messaging')) return '/student/messaging$query';
      if (path.startsWith('/admin/notices')) return '/student/notices$query';
      if (path.startsWith('/admin/fees')) return '/student/fees$query';
      if (path.startsWith('/admin/vehicle-dashboard')) return '/student/transport$query';
      if (path.startsWith('/admin/alerts-notifications')) return '/student/alerts-notifications';
    } else if (portal == '/admin') {
      if (path == '/platform/work/board') return '/admin/work$query';
      if (path == '/platform/calendar') return '/admin/calendar$query';
      if (path == '/platform/messages') return '/admin/messaging$query';
      if (path == '/platform/tickets') return '/admin/tickets$query';
      if (path == '/platform/announcements') return '/admin/notices$query';
      if (path == '/platform/notifications') return '/admin/alerts-notifications';
    }
    return url;
  }
}
