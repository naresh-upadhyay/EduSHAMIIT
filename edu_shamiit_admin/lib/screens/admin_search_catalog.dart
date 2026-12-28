import 'package:edu_shamiit_core/edu_shamiit_core.dart';
import 'package:flutter/material.dart';

/// Complete navigation & settings catalog for the EduSHAMIIT Admin ERP Portal (`Ctrl+K`).
List<GlobalSearchEntry> buildAdminSearchCatalog() {
  return const [
    // 1. EXECUTIVE HUB
    GlobalSearchEntry(
      id: 'adm_dashboard',
      title: 'Dashboard',
      breadcrumb: 'Executive Hub → Dashboard',
      route: '/admin/dashboard',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.dashboard_rounded,
      keywords: 'overview kpi metrics stats home summary',
    ),
    GlobalSearchEntry(
      id: 'adm_work_board',
      title: 'Work Management — Board',
      breadcrumb: 'Executive Hub → Work Management → Board',
      route: '/admin/work?tab=0',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.layers_rounded,
      keywords: 'tasks jira sprint board kanban work',
    ),
    GlobalSearchEntry(
      id: 'adm_work_list',
      title: 'Work Management — List & Sprints',
      breadcrumb: 'Executive Hub → Work Management → List',
      route: '/admin/work?tab=1',
      kind: 'Tab',
      category: 'Screens & Tabs',
      icon: Icons.format_list_bulleted_rounded,
      keywords: 'tasks backlog sprints list',
    ),
    GlobalSearchEntry(
      id: 'adm_calendar',
      title: 'Calendar & Schedules',
      breadcrumb: 'Executive Hub → Calendar & Schedules',
      route: '/admin/calendar',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.calendar_month_rounded,
      keywords: 'events holidays timetable schedules',
    ),
    GlobalSearchEntry(
      id: 'adm_messaging',
      title: 'Messages',
      breadcrumb: 'Executive Hub → Messages',
      route: '/admin/messaging',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.chat_bubble_outline_rounded,
      keywords: 'chat direct inbox messaging',
    ),
    GlobalSearchEntry(
      id: 'adm_ai_chat',
      title: 'AI Chat Assistant',
      breadcrumb: 'Executive Hub → AI Chat',
      route: '/admin/ai-chat',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.smart_toy_outlined,
      keywords: 'ai copilot assistant help analytics',
    ),
    GlobalSearchEntry(
      id: 'adm_documents',
      title: 'My Documents',
      breadcrumb: 'Executive Hub → My Documents',
      route: '/admin/documents',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.folder_shared_outlined,
      keywords: 'files vault uploads certificates',
    ),
    GlobalSearchEntry(
      id: 'adm_alerts',
      title: 'Alerts & Notifications',
      breadcrumb: 'Executive Hub → Alerts & Notifications',
      route: '/admin/alerts-notifications',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.notifications_active_outlined,
      keywords: 'alerts bell warnings notifications',
    ),
    GlobalSearchEntry(
      id: 'adm_approvals',
      title: 'My Approvals',
      breadcrumb: 'Executive Hub → My Approvals',
      route: '/admin/approvals',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.approval_rounded,
      keywords: 'approvals pending inbox leave notices vouchers policies review',
    ),
    GlobalSearchEntry(
      id: 'adm_emergency',
      title: 'Emergency SOS Center',
      breadcrumb: 'Executive Hub → Emergency SOS Center',
      route: '/admin/emergency',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.shield_outlined,
      keywords: 'sos emergency crisis safety',
    ),
    GlobalSearchEntry(
      id: 'adm_profile',
      title: 'My Profile, Zoom & Preferences',
      breadcrumb: 'Account → My Profile → Appearance & Preferences',
      route: '/admin/my-profile',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.person_outline_rounded,
      keywords: 'profile theme dark light color zoom 75% 100% scrollbar 2fa password',
    ),

    // 2. ACADEMIC & CAMPUS
    GlobalSearchEntry(
      id: 'adm_classes',
      title: 'Classes & Facilities',
      breadcrumb: 'Academic & Campus → Classes & Facilities',
      route: '/admin/classes',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.meeting_room_outlined,
      keywords: 'classes sections subjects timetable classrooms',
    ),
    GlobalSearchEntry(
      id: 'adm_attendance',
      title: 'Attendance Hub',
      breadcrumb: 'Academic & Campus → Attendance Hub',
      route: '/admin/attendance',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.checklist_rounded,
      keywords: 'daily attendance leave corrections staff attendance',
    ),
    GlobalSearchEntry(
      id: 'adm_live_classes',
      title: 'Live Class Management',
      breadcrumb: 'Academic & Campus → Live Class Management',
      route: '/admin/live-classes',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.video_camera_front_rounded,
      keywords: 'live video stream recordings whiteboard',
    ),
    GlobalSearchEntry(
      id: 'adm_library',
      title: 'Library Management',
      breadcrumb: 'Academic & Campus → Library Management',
      route: '/admin/library',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.local_library_outlined,
      keywords: 'books catalog issue return members fines',
    ),
    GlobalSearchEntry(
      id: 'adm_hostel',
      title: 'Hostel Management',
      breadcrumb: 'Academic & Campus → Hostel Management',
      route: '/admin/hostel',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.apartment_rounded,
      keywords: 'dormitory rooms beds mess warden',
    ),
    GlobalSearchEntry(
      id: 'adm_visitors',
      title: 'Visitors Management',
      breadcrumb: 'Academic & Campus → Visitors Management',
      route: '/admin/visitors',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.groups_rounded,
      keywords: 'gate pass security check-in visitors',
    ),
    GlobalSearchEntry(
      id: 'adm_inventory',
      title: 'Inventory Management',
      breadcrumb: 'Academic & Campus → Inventory Management',
      route: '/admin/inventory',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.inventory_2_rounded,
      keywords: 'stock assets purchase vendors lab equipment',
    ),
    GlobalSearchEntry(
      id: 'adm_campus',
      title: 'Campus Management',
      breadcrumb: 'Academic & Campus → Campus Management',
      route: '/admin/campus',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.domain_rounded,
      keywords: 'buildings floors rooms spaces maintenance iot devices safety',
    ),
    GlobalSearchEntry(
      id: 'adm_lms',
      title: 'LMS Management',
      breadcrumb: 'Academic & Campus → LMS Management',
      route: '/admin/lms',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.auto_stories_rounded,
      keywords: 'courses modules content library question bank paper builder',
    ),
    GlobalSearchEntry(
      id: 'adm_exams',
      title: 'Exams Management',
      breadcrumb: 'Academic & Campus → Exams Management',
      route: '/admin/exams',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.quiz_outlined,
      keywords: 'online exams proctoring schedule review grading',
    ),
    GlobalSearchEntry(
      id: 'adm_results',
      title: 'Results & Assessment',
      breadcrumb: 'Academic & Campus → Results & Assessment',
      route: '/admin/results-assessment',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.fact_check_rounded,
      keywords: 'grades report cards gpa marks evaluation',
    ),
    GlobalSearchEntry(
      id: 'adm_xp',
      title: 'Leaderboard & XP',
      breadcrumb: 'Academic & Campus → Leaderboard & XP',
      route: '/admin/leaderboard-xp',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.emoji_events_rounded,
      keywords: 'gamification badges xp rewards goals',
    ),

    // 3. TRANSPORTATION & FLEET
    GlobalSearchEntry(
      id: 'adm_vehicle_live',
      title: 'Live Tracking Dashboard',
      breadcrumb: 'Transportation & Fleet → Live Tracking Dashboard',
      route: '/admin/vehicle-dashboard',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.insights_rounded,
      keywords: 'gps tracking buses live telemetry map',
    ),
    GlobalSearchEntry(
      id: 'adm_fleet',
      title: 'Fleet Management',
      breadcrumb: 'Transportation & Fleet → Fleet Management',
      route: '/admin/fleet',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.directions_bus_rounded,
      keywords: 'vehicles fuel maintenance buses',
    ),
    GlobalSearchEntry(
      id: 'adm_drivers',
      title: 'Driver Management',
      breadcrumb: 'Transportation & Fleet → Driver Management',
      route: '/admin/driver-management',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.person_outline_rounded,
      keywords: 'drivers licenses shifts schedules',
    ),
    GlobalSearchEntry(
      id: 'adm_routes',
      title: 'Route Management',
      breadcrumb: 'Transportation & Fleet → Route Management',
      route: '/admin/route-management',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.map_outlined,
      keywords: 'stops geofencing bus routes trips',
    ),

    // 4. HR & ROLES
    GlobalSearchEntry(
      id: 'adm_users',
      title: 'User Management',
      breadcrumb: 'HR & Roles → User Management',
      route: '/admin/users',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.manage_accounts_rounded,
      keywords: 'students teachers parents staff bulk import users',
    ),
    GlobalSearchEntry(
      id: 'adm_hr_overview',
      title: 'HR Suite — Overview',
      breadcrumb: 'HR & Roles → HR Suite → Overview',
      route: '/admin/hr/overview',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.badge_outlined,
      keywords: 'hr workforce employees directories',
    ),
    GlobalSearchEntry(
      id: 'adm_hr_onboarding',
      title: 'HR Onboarding & Recruitment',
      breadcrumb: 'HR & Roles → HR Suite → Onboarding',
      route: '/admin/hr/onboarding',
      kind: 'Sub-tab',
      category: 'Screens & Tabs',
      icon: Icons.how_to_reg_rounded,
      keywords: 'onboarding recruitment candidates stages',
    ),
    GlobalSearchEntry(
      id: 'adm_hr_training',
      title: 'HR Training & Compliance',
      breadcrumb: 'HR & Roles → HR Suite → Training',
      route: '/admin/hr/training',
      kind: 'Sub-tab',
      category: 'Screens & Tabs',
      icon: Icons.school_rounded,
      keywords: 'training certifications staff',
    ),
    GlobalSearchEntry(
      id: 'adm_hr_policies',
      title: 'HR Policies & Documents',
      breadcrumb: 'HR & Roles → HR Suite → Policies',
      route: '/admin/hr/policies',
      kind: 'Sub-tab',
      category: 'Screens & Tabs',
      icon: Icons.policy_outlined,
      keywords: 'policies handbook agreements',
    ),
    GlobalSearchEntry(
      id: 'adm_roles',
      title: 'Roles & Permissions',
      breadcrumb: 'HR & Roles → Roles & Permissions',
      route: '/admin/roles',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.admin_panel_settings_outlined,
      keywords: 'rbac permissions matrix roles hierarchy',
    ),

    // 5. FINANCE & OPERATIONS
    GlobalSearchEntry(
      id: 'adm_fees',
      title: 'Student Fee Management',
      breadcrumb: 'Finance & Operations → Student Fee Management',
      route: '/admin/student-fees',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.receipt_long_rounded,
      keywords: 'fees invoices receipts concessions billing upi',
    ),
    GlobalSearchEntry(
      id: 'adm_salary',
      title: 'Staff Salary Management',
      breadcrumb: 'Finance & Operations → Staff Salary Management',
      route: '/admin/staff-salary',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.payments_outlined,
      keywords: 'payroll payslips advances increments salary',
    ),
    GlobalSearchEntry(
      id: 'adm_finance',
      title: 'Financial Suite',
      breadcrumb: 'Finance & Operations → Financial Suite',
      route: '/admin/finance',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.account_balance_wallet_outlined,
      keywords: 'ledger accounting expenses revenue payouts',
    ),
    GlobalSearchEntry(
      id: 'adm_announcements',
      title: 'Announcements & Notices',
      breadcrumb: 'Finance & Operations → Announcements',
      route: '/admin/announcements',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.campaign_outlined,
      keywords: 'notices circulars sms email whatsapp message queue',
    ),
    GlobalSearchEntry(
      id: 'adm_live_chat',
      title: 'Live Chat & AI Support',
      breadcrumb: 'Finance & Operations → Live Chat & AI Support',
      route: '/admin/live-chat',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.forum_outlined,
      keywords: 'support chat visitors concierge tickets',
    ),
    GlobalSearchEntry(
      id: 'adm_contact_queries',
      title: 'Contact Management',
      breadcrumb: 'Finance & Operations → Contact Management',
      route: '/admin/contact-queries',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.contact_mail_outlined,
      keywords: 'inquiries leads tickets contact queries sla',
    ),

    // 6 & 7. SECURITY & SYSTEM
    GlobalSearchEntry(
      id: 'adm_audit',
      title: 'Security Audit Logs',
      breadcrumb: 'Security & Compliance → Security Audit Logs',
      route: '/admin/audit-log',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.lock_outline,
      keywords: 'audit trail forensic activity logs',
    ),
    GlobalSearchEntry(
      id: 'adm_config',
      title: 'System Config',
      breadcrumb: 'System Administration → System Config',
      route: '/admin/config',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.settings_outlined,
      keywords: 'branding theme smtp payment gateway integrations backup retention',
    ),
    GlobalSearchEntry(
      id: 'adm_website_cms',
      title: 'Website CMS Dashboard',
      breadcrumb: 'System Administration → Website CMS',
      route: '/admin/website',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.web_outlined,
      keywords: 'cms website public portal dashboard traffic enquiries',
    ),
    GlobalSearchEntry(
      id: 'adm_website_pages',
      title: 'Website CMS — Pages',
      breadcrumb: 'System Administration → Website CMS → Pages',
      route: '/admin/website/pages',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.article_outlined,
      keywords: 'cms pages landing home about admissions seo',
    ),
    GlobalSearchEntry(
      id: 'adm_website_builder',
      title: 'Website CMS — Page Builder',
      breadcrumb: 'System Administration → Website CMS → Page Builder',
      route: '/admin/website/builder',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.view_quilt_outlined,
      keywords: 'visual builder sections drag drop layout hero gallery',
    ),
    GlobalSearchEntry(
      id: 'adm_website_content',
      title: 'Website CMS — Content Management',
      breadcrumb: 'System Administration → Website CMS → Content Management',
      route: '/admin/website/content',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.newspaper_rounded,
      keywords: 'news events announcements testimonials policies faqs programmes',
    ),
    GlobalSearchEntry(
      id: 'adm_website_media',
      title: 'Website CMS — Media Library',
      breadcrumb: 'System Administration → Website CMS → Media Library',
      route: '/admin/website/media',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.perm_media_outlined,
      keywords: 'images videos documents folders uploads assets',
    ),
    GlobalSearchEntry(
      id: 'adm_website_navigation',
      title: 'Website CMS — Navigation & Menus',
      breadcrumb: 'System Administration → Website CMS → Navigation & Menus',
      route: '/admin/website/navigation',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.menu_open_rounded,
      keywords: 'header footer menu links submenus navigation',
    ),
    GlobalSearchEntry(
      id: 'adm_website_theme',
      title: 'Website CMS — Theme & Branding',
      breadcrumb: 'System Administration → Website CMS → Theme & Branding',
      route: '/admin/website/theme',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.palette_outlined,
      keywords: 'logo colors fonts typography branding presets css',
    ),
    GlobalSearchEntry(
      id: 'adm_website_forms',
      title: 'Website CMS — Forms & Enquiries',
      breadcrumb: 'System Administration → Website CMS → Forms & Enquiries',
      route: '/admin/website/forms',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.dynamic_form_outlined,
      keywords: 'form builder fields conditional logic enquiries crm',
    ),
    GlobalSearchEntry(
      id: 'adm_website_seo',
      title: 'Website CMS — SEO & Analytics',
      breadcrumb: 'System Administration → Website CMS → SEO & Analytics',
      route: '/admin/website/seo',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.analytics_outlined,
      keywords: 'seo audit redirects keywords sitemap ga4 search console',
    ),
    GlobalSearchEntry(
      id: 'adm_website_settings',
      title: 'Website CMS — Settings',
      breadcrumb: 'System Administration → Website CMS → Settings',
      route: '/admin/website/settings',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.tune_rounded,
      keywords: 'cms integrations webhooks workflow approvals permissions audit logs',
    ),
    GlobalSearchEntry(
      id: 'adm_lookups',
      title: 'Lookup Management',
      breadcrumb: 'System Administration → Lookup Management',
      route: '/admin/lookups',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.tune_rounded,
      keywords: 'academic year classes dropdown values lookups config',
    ),
    GlobalSearchEntry(
      id: 'adm_insights',
      title: 'AI Smart Insights',
      breadcrumb: 'System Administration → AI Smart Insights',
      route: '/admin/insights',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.lightbulb_outline,
      keywords: 'predictions analytics dropout insights',
    ),
  ];
}

Future<List<GlobalSearchEntry>> queryAdminLiveSearch(String query) async {
  final res = await ApiService().get(
    '/admin/institutes/global-search',
    query: {'q': query},
    useCache: false,
  );
  final rawList = res['data'];
  if (rawList is! List) return const [];
  final out = <GlobalSearchEntry>[];
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final title = (raw['title'] ?? '').toString();
    final route = (raw['route'] ?? '/admin/dashboard').toString();
    if (title.isEmpty) continue;
    final type = (raw['type'] ?? 'record').toString();
    final subtitle = (raw['subtitle'] ?? '').toString();
    final badge = (raw['badge'] ?? type.toUpperCase()).toString();
    IconData icon = Icons.dataset_rounded;
    switch (type) {
      case 'user':
        icon = Icons.person_outline_rounded;
        break;
      case 'work':
        icon = Icons.task_alt_rounded;
        break;
      case 'course':
        icon = Icons.auto_stories_rounded;
        break;
      case 'notice':
        icon = Icons.campaign_rounded;
        break;
      case 'ticket':
        icon = Icons.support_agent_rounded;
        break;
      case 'institute':
        icon = Icons.apartment_rounded;
        break;
      case 'system':
        icon = Icons.history_rounded;
        break;
    }
    out.add(
      GlobalSearchEntry(
        id: 'adm_live_${type}_${raw['id'] ?? title}',
        title: title,
        breadcrumb: subtitle.isNotEmpty ? subtitle : route,
        route: route,
        kind: badge,
        category: 'Live Records',
        icon: icon,
        isLiveEntity: true,
      ),
    );
  }
  return out;
}

List<GlobalSearchEntry> buildStudentSearchCatalog() {
  return const [
    GlobalSearchEntry(
      id: 'stu_dash',
      title: 'Student Dashboard',
      breadcrumb: 'Portal → Dashboard',
      route: '/student/dashboard',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.dashboard_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_lms',
      title: 'LMS (Learning)',
      breadcrumb: 'Portal → Courses & Learning',
      route: '/student/lms',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.auto_stories_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_cal',
      title: 'Calendar & Timetable',
      breadcrumb: 'Portal → Calendar',
      route: '/student/calendar',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.calendar_month_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_res',
      title: 'Results & Grades',
      breadcrumb: 'Portal → Results',
      route: '/student/results',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.bar_chart_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_hw',
      title: 'Work Assignments',
      breadcrumb: 'Portal → Work Assignments',
      route: '/student/homework',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.assignment_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_att',
      title: 'Attendance',
      breadcrumb: 'Portal → Attendance',
      route: '/student/attendance',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.fact_check_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_exams',
      title: 'Exams',
      breadcrumb: 'Portal → Online & Offline Exams',
      route: '/student/exams',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.quiz_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_fees',
      title: 'Fees & Payments',
      breadcrumb: 'Portal → Fees',
      route: '/student/fees',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.payment_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_notices',
      title: 'Notices & Circulars',
      breadcrumb: 'Portal → Notices',
      route: '/student/notices',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.campaign_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_lib',
      title: 'Library',
      breadcrumb: 'Portal → Library',
      route: '/student/library',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.local_library_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_trans',
      title: 'Transport & Live Bus',
      breadcrumb: 'Portal → Transport',
      route: '/student/transport',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.directions_bus_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_xp',
      title: 'Leaderboard & XP',
      breadcrumb: 'Portal → Leaderboard & XP',
      route: '/student/achievements',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.emoji_events_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_live',
      title: 'Live Classes',
      breadcrumb: 'Portal → Live Classes',
      route: '/student/live-classes',
      kind: 'Screen',
      category: 'Screens & Tabs',
      icon: Icons.videocam_rounded,
    ),
    GlobalSearchEntry(
      id: 'stu_profile',
      title: 'My Profile, Zoom & Theme',
      breadcrumb: 'Account → Profile & Preferences',
      route: '/student/profile',
      kind: 'Setting',
      category: 'Settings',
      icon: Icons.person_outline_rounded,
      keywords: 'profile zoom 75% 100% theme dark light scrollbar',
    ),
  ];
}

Future<List<GlobalSearchEntry>> queryStudentLiveSearch(String query) async {
  final res = await ApiService().get(
    '/shared/global-search',
    query: {'q': query},
    useCache: false,
  );
  final rawList = res['data'];
  if (rawList is! List) return const [];
  final out = <GlobalSearchEntry>[];
  for (final raw in rawList) {
    if (raw is! Map) continue;
    final title = (raw['title'] ?? '').toString();
    final route = (raw['route'] ?? '/student/dashboard').toString();
    if (title.isEmpty) continue;
    final type = (raw['type'] ?? 'record').toString();
    final subtitle = (raw['subtitle'] ?? '').toString();
    final badge = (raw['badge'] ?? type.toUpperCase()).toString();
    out.add(
      GlobalSearchEntry(
        id: 'stu_live_${type}_${raw['id'] ?? title}',
        title: title,
        breadcrumb: subtitle.isNotEmpty ? subtitle : route,
        route: route,
        kind: badge,
        category: 'Live Records',
        icon: type == 'notice' ? Icons.campaign_rounded : Icons.auto_stories_rounded,
        isLiveEntity: true,
      ),
    );
  }
  return out;
}
