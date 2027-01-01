library edu_shamiit_core;

// Config
export 'config/app_config.dart';
export 'config/app_config_host.dart';

// Constants
export 'constants/app_fonts.dart';
export 'constants/app_gradients.dart';
export 'constants/student_colors.dart';
export 'constants/teacher_colors.dart';

// Theme
export 'theme/responsive_dialog_padding.dart';
export 'theme/student_theme.dart';
export 'theme/teacher_theme.dart';
export 'theme/app_scroll_behavior.dart';

// Models
export 'models/document_model.dart';
export 'models/student_models.dart';
export 'models/teacher_models.dart';

// Services
export 'services/api_service.dart';
export 'services/supabase_service.dart';
export 'services/cache_service.dart';
export 'services/websocket_service.dart';
export 'services/realtime_event_service.dart';
export 'services/biometric_service.dart';
export 'services/tts_service.dart';
export 'services/notification_service.dart';
export 'services/lookup_event_bus.dart';
export 'services/system_lookup_service.dart';
export 'services/screen_share_service.dart';
export 'services/tenant_domain_service.dart';

// Providers
export 'providers/settings_provider.dart';
export 'providers/role_provider.dart';
export 'providers/permission_provider.dart';
export 'providers/api_provider.dart';
export 'providers/cache_provider.dart';
export 'providers/auth_provider.dart';
export 'providers/profile_provider.dart' hide DocumentModel;
export 'providers/teacher_profile_provider.dart';
export 'providers/system_config_provider.dart';
export 'providers/public_website_config.dart';
export 'providers/user_appearance_provider.dart';
export 'providers/support_session_provider.dart';

// Utils
export 'utils/responsive.dart';
export 'utils/validators.dart';
export 'utils/date_formatter.dart';
export 'utils/math_formatter.dart';
export 'utils/l10n.dart';
export 'utils/download_helper.dart';
export 'utils/osm_routing_helper.dart';
export 'utils/page_visibility_service.dart';

// Widgets
export 'widgets/permission_gate.dart';
export 'widgets/ai_fab.dart';
export 'widgets/calendar_picker.dart';
export 'widgets/responsive_content.dart';
export 'widgets/in_app_notification_overlay.dart';
export 'widgets/image_preview_dialog.dart';
export 'widgets/public_footer.dart';
export 'widgets/public_drawer.dart';
export 'widgets/public_brand_widgets.dart';
export 'widgets/bulk_data_transfer_dialog.dart';
export 'widgets/desktop_viewport_scale.dart';
export 'widgets/deferred_screen.dart';
export 'widgets/global_search_palette.dart';
export 'widgets/shamiit_route_link.dart';
export 'widgets/top_bar_controls.dart';
export 'widgets/support_session_banner.dart';
export 'widgets/pagination/app_pagination_bar.dart';
export 'widgets/charts/app_donut_chart.dart';
export 'widgets/app_gradient_switch.dart';
export 'widgets/login_method_selector.dart';

// Shared Auth Screens
export 'screens/auth/auth_controls.dart';
export 'screens/auth/login_screen.dart';
export 'screens/auth/unauthorized_role_screen.dart';
export 'screens/auth/not_found_screen.dart';
export 'screens/auth/forgot_password_screen.dart';
export 'screens/auth/otp_verification_screen.dart';
export 'screens/auth/reset_password_screen.dart';
export 'screens/auth/password_reset_success_screen.dart';
export 'screens/auth/contact_us_screen.dart';
export 'screens/auth/home_screen.dart';
export 'screens/auth/modules_screen.dart';
export 'screens/auth/privacy_policy_screen.dart';
export 'screens/auth/terms_conditions_screen.dart';
export 'screens/auth/get_started_screen.dart';
export 'screens/auth/faq_screen.dart';
export 'screens/auth/user_guides_screen.dart';
export 'screens/auth/help_center_screen.dart';
export 'screens/auth/careers_screen.dart';
export 'screens/auth/job_details_screen.dart';

// Shared Calendar Module
export 'screens/calendar/universal_calendar_screen.dart';
export 'screens/calendar/models/calendar_models.dart';
export 'screens/calendar/providers/calendar_provider.dart';

// Shared Notices & Circulars Module
export 'screens/notices/universal_notices_screen.dart';
export 'screens/notices/models/notice_models.dart';
export 'screens/notices/providers/notice_provider.dart';
export 'screens/notices/services/notice_api_service.dart';
export 'screens/notices/message_queue/message_queue_screen.dart';
export 'screens/notices/message_queue/models/message_queue_models.dart';
export 'screens/notices/message_queue/providers/message_queue_provider.dart';
export 'screens/notices/message_queue/services/message_queue_api_service.dart';

// Shared Lookup Management Module
export 'screens/lookups/lookup_management_screen.dart';
export 'screens/lookups/models/lookup_models.dart';
export 'screens/lookups/providers/lookup_provider.dart';
export 'screens/lookups/services/lookup_api_service.dart';

// Shared Academic Class Management Module
export 'screens/classes/class_management_screen.dart';
export 'screens/classes/models/class_models.dart';
export 'screens/classes/providers/class_provider.dart';
export 'screens/classes/services/class_api_service.dart';

// Shared Attendance Management Module
export 'screens/attendance/attendance_management_screen.dart';
export 'screens/attendance/models/attendance_models.dart';
export 'screens/attendance/providers/attendance_provider.dart';
export 'screens/attendance/services/attendance_api_service.dart';
export 'screens/attendance/widgets/daily_attendance_tab.dart';
export 'screens/attendance/widgets/staff_attendance_tab.dart';
export 'screens/attendance/widgets/leave_permissions_tab.dart';
export 'screens/attendance/widgets/bulk_operations_tab.dart';
export 'screens/attendance/widgets/attendance_insights_tab.dart';
export 'screens/attendance/widgets/attendance_settings_tab.dart';
export 'screens/attendance/widgets/drawers/student_attendance_drawer.dart';
export 'screens/attendance/widgets/dialogs/attendance_override_dialog.dart';
export 'screens/attendance/widgets/dialogs/attendance_confirmation_dialog.dart';

// Shared Library Management Module
export 'screens/library/library_management_screen.dart';
export 'screens/library/models/book_models.dart';
export 'screens/library/providers/book_provider.dart';
export 'screens/library/services/library_api_service.dart';
export 'screens/library/widgets/book_header_bar.dart';
export 'screens/library/widgets/book_kpi_cards.dart';
export 'screens/library/widgets/book_filter_bar.dart';
export 'screens/library/widgets/book_table.dart';
export 'screens/library/widgets/book_details_drawer.dart';
export 'screens/library/widgets/dialogs/add_edit_book_dialog.dart';
export 'screens/library/widgets/dialogs/add_copy_dialog.dart';
export 'screens/library/widgets/dialogs/barcode_qr_dialog.dart';
export 'screens/library/widgets/dialogs/import_books_dialog.dart';
export 'screens/library/widgets/dialogs/scan_book_dialog.dart';
export 'screens/library/widgets/dialogs/advanced_filter_dialog.dart';
export 'screens/library/widgets/dialogs/bulk_operations_dialog.dart';

// URL & Navigation Sync
export 'utils/tab_url_sync.dart';
export 'utils/nav_helper.dart';
export 'utils/notification_nav_helper.dart';
export 'utils/oauth_callback_store.dart';

// Messaging & AI Chat
export 'screens/messaging/messaging_screen.dart';
export 'screens/ai_chat/ai_chat_screen.dart';

// Documents
export 'screens/documents/documents_screen.dart';

// Profile
export 'screens/profile/my_profile_screen.dart';

// Exams Module
export 'screens/exams/exams_management_screen.dart';
export 'screens/exams/screens/create_exam_screen.dart';
export 'screens/exams/screens/question_bank_screen.dart';
export 'screens/exams/screens/assign_exam_screen.dart';
export 'screens/exams/screens/exam_analytics_screen.dart';
export 'screens/exams/screens/exam_paper_builder_screen.dart';
export 'screens/exams/screens/exam_prestart_screen.dart';
export 'screens/exams/screens/manual_evaluation_screen.dart';
export 'screens/exams/screens/publish_result_screen.dart';
export 'screens/exams/screens/take_exam_screen.dart';
export 'screens/exams/screens/live_monitoring_screen.dart';
export 'screens/exams/screens/exam_review_ecosystem_screen.dart';

// Live Classes
export 'screens/live_classes/live_class_management_screen.dart';
export 'screens/live_classes/meeting_room_screen.dart';
export 'screens/live_classes/utils/live_class_theme.dart';
export 'screens/live_classes/utils/meeting_link_helper.dart';

// Hostel Module
export 'screens/hostel/hostel_management_screen.dart';

// Campus Module
export 'screens/campus/campus_management_screen.dart';
export 'screens/campus/models/campus_models.dart';
export 'screens/campus/models/space_booking_models.dart';
export 'screens/campus/providers/campus_provider.dart';

// Visitors Module
export 'screens/visitors/visitors_management_screen.dart';

// Work Management Module
export 'screens/work_management/work_management_screen.dart';

// Inventory Module
export 'screens/inventory/inventory_management_screen.dart';

// Payment / Finance Module
export 'screens/payment_management/student_fee_management_screen.dart';
export 'screens/payment_management/staff_salary_management_screen.dart';
export 'screens/payment_management/models/student_fee_models.dart';
export 'screens/payment_management/models/staff_salary_models.dart';
export 'screens/payment_management/providers/student_fee_provider.dart';
export 'screens/payment_management/providers/staff_salary_provider.dart';
export 'screens/payment_management/services/payment_management_api_service.dart';
export 'screens/payment_management/services/payment_lookup_helper.dart';

// Calls & Overlay
export 'services/call_service.dart';
export 'widgets/call_notification_overlay.dart';

// Universal Searchable Dropdowns & Common Date Range Dialog
export 'widgets/dropdowns/dropdowns.dart';
export 'screens/library/widgets/dialogs/premium_date_range_dialog.dart';

// Leaderboard & XP Platform Module
export 'screens/leaderboard_xp/models/leaderboard_xp_models.dart';
export 'screens/leaderboard_xp/services/leaderboard_xp_api_service.dart';
export 'screens/leaderboard_xp/providers/leaderboard_xp_provider.dart';
export 'screens/leaderboard_xp/leaderboard_xp_screen.dart';

// Results & Assessment Platform Module
export 'screens/results_assessment/models/ra_models.dart';
export 'screens/results_assessment/services/ra_api_service.dart';
export 'screens/results_assessment/providers/ra_provider.dart';
export 'screens/results_assessment/results_assessment_screen.dart';
export 'screens/results_assessment/widgets/ra_portal_view.dart';

// Enterprise Learning Management System (LMS)
export 'screens/lms/services/lms_api_service.dart';
export 'screens/lms/widgets/lms_palette.dart';
export 'screens/lms/screens/lms_home_screen.dart';
export 'screens/lms/screens/lms_course_detail_screen.dart';
export 'screens/lms/screens/lms_teacher_studio_screen.dart';
export 'screens/lms/studio/lms_course_editor_screen.dart';
export 'screens/lms/studio/lms_reports_hub_view.dart';
export 'screens/lms/studio/lms_content_library_view.dart';
export 'screens/lms/studio/lms_content_health_view.dart';
export 'screens/lms/studio/lms_question_bank_view.dart';
export 'screens/lms/studio/lms_paper_builder_view.dart';
export 'screens/lms/studio/lms_content_hub_container.dart';

// Enterprise Public Contact Us & Contact Management
export 'screens/contact_management/models/contact_models.dart';
export 'screens/contact_management/services/contact_api_service.dart';
export 'screens/contact_management/widgets/contact_reply_composer.dart';
export 'screens/contact_management/widgets/contact_management_subtabs.dart';

// Live Chat + Public AI Assistant + Human Support System
export 'widgets/public_support_shell.dart';
export 'widgets/public_website_studio.dart';
export 'screens/live_chat/models/live_chat_models.dart';
export 'screens/live_chat/services/live_chat_api_service.dart';
export 'screens/live_chat/services/live_chat_ring_service.dart';
export 'screens/live_chat/widgets/live_chat_ring_overlay.dart';
export 'screens/live_chat/widgets/live_chat_enterprise_grid.dart';
export 'screens/live_chat/widgets/live_chat_auto_assignment_subtab.dart';
export 'screens/live_chat/widgets/live_chat_reports_subtab.dart';
export 'screens/live_chat/widgets/public_support_chat_widget.dart';
export 'screens/live_chat/widgets/live_chat_admin_subtabs.dart';
export 'screens/live_chat/widgets/chat_rich_text.dart';
export 'screens/live_chat/live_chat_support_screen.dart';

// Shared Alerts & Notifications Module
export 'screens/alerts/alerts_notifications_screen.dart';

// Shared Web & File Helpers
export 'utils/admin_web_helper.dart';
export 'utils/file_download_helper.dart';

// Shared Platform & Grid Design System
export 'widgets/common_grid.dart';
export 'widgets/resizable_data_table.dart';
export 'widgets/resizable_table.dart';
export 'widgets/platform_widgets.dart';
export 'widgets/approval_inbox_view.dart';

// Shared Multi-Portal Auth / Onboarding & Operations Screens
export 'screens/auth/institute_activation_screen.dart';
export 'screens/shared_admin/infra/infra_monitor_screen.dart';
export 'screens/shared_admin/quick_access/announcements_screen.dart';
export 'screens/shared_admin/quick_access/apis_screen.dart';
export 'screens/shared_admin/quick_access/audit_log_screen.dart';
export 'screens/shared_admin/quick_access/module_toggle_screen.dart';
export 'screens/shared_admin/quick_access/vault_secrets_screen.dart';
export 'screens/shared_admin/roles/admin_roles_screen.dart';
export 'screens/shared_admin/roles/rbac_matrix_editor.dart';
export 'screens/shared_admin/roles/rbac_draft_diff_and_tools.dart';
export 'screens/shared_admin/institutes/institutes_screen.dart';
export 'screens/shared_admin/institutes/institute_onboarding_wizard_dialog.dart';
export 'screens/shared_admin/users/users_screen.dart';
export 'screens/shared_admin/tabs/support_tab.dart';

// Multi-Tenant Institute Public Website + Advanced Website CMS + 7-Step Admissions
export 'institute_website/institute_website_models.dart';
export 'institute_website/institute_website_provider.dart';
export 'institute_website/institute_website_shell.dart';
export 'institute_website/institute_section_renderer.dart';
export 'institute_website/institute_home_screen.dart';
export 'institute_website/institute_about_screens.dart';
export 'institute_website/institute_academics_screens.dart';
export 'institute_website/institute_admissions_screens.dart';
export 'institute_website/institute_campus_life_screens.dart';
export 'institute_website/institute_birthday_screen.dart';
export 'institute_website/institute_announcements_screens.dart';
export 'institute_website/institute_achievements_screens.dart';
export 'institute_website/institute_facilities_screens.dart';
export 'institute_website/institute_news_contact_screens.dart';
export 'institute_website/institute_admission_journey.dart';
export 'institute_website/institute_website_cms_screen.dart';
export 'institute_website/cms/cms_repository.dart';
export 'institute_website/cms/cms_shared_widgets.dart';
export 'institute_website/cms/cms_dashboard_screen.dart';
export 'institute_website/cms/cms_pages_screen.dart';
export 'institute_website/cms/cms_page_editor_builder_screen.dart';
export 'institute_website/cms/cms_content_management_screen.dart';
export 'institute_website/cms/cms_news_events_announcements_screen.dart';
export 'institute_website/cms/cms_news_events_achievements_screen.dart';
export 'institute_website/cms/cms_media_library_screen.dart';
export 'institute_website/cms/cms_navigation_screen.dart';
export 'institute_website/cms/cms_theme_branding_screen.dart';
export 'institute_website/cms/cms_forms_enquiries_screen.dart';
export 'institute_website/cms/cms_page_seo_studio.dart';
export 'institute_website/cms/cms_seo_analytics_screen.dart';
export 'institute_website/cms/cms_settings_screen.dart';
