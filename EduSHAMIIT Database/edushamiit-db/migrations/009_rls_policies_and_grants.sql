-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Row Level Security (696), Policies (1291), Storage Policies & Role Grants

BEGIN;

ALTER TABLE public.academic_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.academic_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.academic_sections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.academic_subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agreement_acceptances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.agreement_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_chat_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_feedback ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_insights ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_predictions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_provider_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_recommendations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_tool_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ai_usage_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_gateway_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.api_request_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.app_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_correction_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_daily_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_period_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.attendance_staff_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.backup_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.blocked_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broadcast_analytics_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broadcast_destinations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broadcast_health_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broadcast_platform_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.broadcast_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.building_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.building_floors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.building_inspections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.buildings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bulk_operation_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bulk_operation_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bulk_operation_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bulk_operation_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.bulk_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.calendar_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.calendar_resources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.calendars ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.call_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_access_delegations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_access_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_access_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_energy_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_device_user_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_daily_aggregates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_meters ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_optimizations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_energy_tariffs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_facilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_iot_gateways ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_utility_bills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campus_utility_readings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.campuses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.candidate_reentry_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.candidate_time_adjustments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_subject_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.class_teacher_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_channel_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_delivery_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_delivery_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_message_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_message_queue ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_queue_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_rate_limit_windows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.communication_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.compliance_certificates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_assignment_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_automation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_department_mappings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_enquiry_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_enquiry_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_page_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_queries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_rate_limits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_saved_views ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_sla_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.contact_tracking_otps ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.content_distributions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.course_chapters ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.course_topics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.courses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_access_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_breach_incidents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_deletion_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.data_retention_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_automation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_capabilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_commands ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_diagnostic_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_diagnostic_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_group_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_group_operation_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_group_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_health_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_health_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_profile_deployments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_protocol_mappings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_recovery_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_scene_actions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_scene_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_scenes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_schedule_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_schedule_timeline_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_telemetry ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_type_capabilities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.device_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_favorites ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_folders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_recent_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.document_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_performance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_training ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.driver_violations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.drivers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.emergency_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.emergency_contacts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.employee_onboarding ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_audit_dashboard_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_audit_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_audit_retention_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_data_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_data_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_import_export_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_mapping_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.enterprise_scheduled_exports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.event_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_announcement_recipients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_grading_details ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_grading_schemes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_incidents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_instructions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_marks_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_monitoring_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_paper_blueprints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_paper_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_prestart_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_question_issue_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_sections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_student_grants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exam_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.exams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.fees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_budgets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.finance_manual_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.floor_plan_assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.floor_plan_markers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.gps_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.grading_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.group_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.groups ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.homework ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.homework_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_admissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_allocation_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_asset_audits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_beds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_billing_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_buildings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_campuses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaint_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaint_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaint_feedback ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaint_sla_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaint_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_complaints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_concessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_fee_ledger ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_fee_plan_heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_fee_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_floors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_gate_passes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_guest_room_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_invoice_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_leave_outing_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_leave_outing_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_leave_outing_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_maintenance_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_mess_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_mess_dietary_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_mess_menus ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_mess_rebates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_movement_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_night_attendance_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_night_attendance_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_penalties ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_refund_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_room_equipment ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_security_deposits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_staff_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_staff_assignment_areas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_staff_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_staff_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_staff_leaves ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_student_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_student_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_student_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_student_fee_heads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hostel_visitors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_document_access ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_document_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_document_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_document_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_document_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policy_acknowledgements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policy_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policy_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policy_audience ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_policy_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_activity ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_certificates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_feedback ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_learning_path_courses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_learning_paths ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_materials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_programs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.hr_training_skill_gaps ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.infra_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.infra_institute_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.infra_servers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.infra_services ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_payment_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institution_xp_wallets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_goods_receipts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_purchase_order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_purchase_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_sales_order_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_sales_orders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_stock_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_stock_movements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_stores ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_suppliers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.invigilator_actions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_certificates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_control_log ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_device_states ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_discovered_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_gateway_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_integration_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_integrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_protocols ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_scheduled_actions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.iot_webhooks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.it_support_ticket_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.it_support_ticket_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.it_support_tickets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.knowledge_base ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_balances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.leave_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_book_copies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_book_interactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_book_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_books ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_borrows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_circulation_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_digital_access_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_digital_files ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_fine_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_fines ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_member_audits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_reading_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_request_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_request_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_request_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.library_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_broadcasts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_agent_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_assignment_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_automation_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_automation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_chat_visitors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_attendance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_breakout_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_breakout_rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_chapters ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_chats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_connection_segments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_guest_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_guest_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_guest_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_likes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_poll_responses ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_polls ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_question_votes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_questions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_ratings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_recent_codes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_recording_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_recording_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_recording_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_recordings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_resources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_class_whiteboards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.live_classes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_certificates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_content_health_issues ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_content_issue_reports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_course_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_course_resource_links ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_course_resources ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_course_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_discussion_reactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_discussions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_health_validation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_resource_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_student_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_studio_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lms_teacher_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_device_assignment_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.location_device_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lookup_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lookup_usage_registry ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lookup_values ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance_parts_consumed ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.maintenance_vendors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.module_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.module_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.modules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notice_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notice_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notice_recipients ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notice_registrations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.onboarding_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.onboarding_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.onboarding_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.onboarding_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.password_resets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bank_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_custom_parsers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_device_credentials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_device_heartbeats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_monitored_apps ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_bridge_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_candidate_matches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_intents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_manual_reviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_notification_duplicates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_notification_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_notification_processing_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_reconciliation_matches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_reconciliation_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_sync_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payment_unmatched_transactions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.permission_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_admin_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_ai_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_ai_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_announcements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_backup_policies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_calendar_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_calendar_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_calendars ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_compliance_reminders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_compliance_ropa ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_compliance_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_compliance_subprocessors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_login_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_lookup_keys ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_lookup_values ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_message_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_message_threads ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_notification_deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_notification_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_notifications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_retention_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_role_change_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_role_permission_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_role_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_setting_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_system_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_system_health ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_ticket_internal_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_user_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_user_permission_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_user_institute_scopes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_users ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_vault_secrets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_vault_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_boards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_checklists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_sprints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_work_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_bank ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_bank_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_bank_import_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_bank_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.question_bank_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_approval_actions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_assessment_type_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_document_job_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_document_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_evaluator_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_generated_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_mark_change_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_moderation_workflows ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_module_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_notification_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_publication_batches ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_remedial_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_remedial_programs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_report_template_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_report_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_revaluation_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_role_scopes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_student_marks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_student_result_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_student_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_template_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_template_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_template_reusable_blocks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_template_theme_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_template_themes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.ra_weightage_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_permission_catalog ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_role_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_role_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rbac_user_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recipient_xp_wallets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_applications ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_candidate_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_candidates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_interview_feedback ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_interview_panel ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_interviews ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_jobs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_offers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.recruitment_stage_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.resource_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.room_equipment ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.rooms ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.safety_drills ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.safety_incidents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.safety_inspections ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.salary ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.salary_advances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_event_types ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_recurrence ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_reminders ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedule_revisions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_admin_invitations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_agreements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_backup_archives ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_backup_schedules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_bank_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_domains ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_feature_overrides ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_integration_connectors ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_mail_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_payment_configs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_storage_usage ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_subscriptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_upi_accounts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_usage_metrics ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_webhook_deliveries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institute_webhook_endpoints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.institutes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.section_subject_teachers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_automation_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_device_heartbeats ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_devices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_rule_executions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_sims ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sms_gateway_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_booking_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_booking_blackout_dates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_booking_recurring_series ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_booking_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_booking_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.space_bookings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_action_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_blockers ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_daily_capacities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_member_availability ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_member_capacities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_entries ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_entry_votes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_feedback ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospective_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_retrospectives ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_team_capacities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sprint_workload_reassignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_salary_advances ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_salary_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.staff_salary_structures ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_achievements ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_class_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_concessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_penalties ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_refunds ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_schedule_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_schedule_runs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_fee_structures ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_learning_bookmarks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_learning_notes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_resource_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_study_plan_tasks ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_study_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_subject_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_topic_practice_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_topic_progress ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_transport ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_transport_alert_preferences ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_transport_availability ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_transport_change_requests ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.student_trip_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_assistant_conversations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_assistant_messages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.study_materials ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subjects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_features ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_invoices ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_payments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_plan_features ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.subscription_plans ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_access_approvals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_permission_definitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_session_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_session_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.support_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.system_configurations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.timetable ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transport_route_stops ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.transport_routes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.trip_stop_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_active_sessions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vault_secret_metadata ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vault_secret_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_fuel_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_insurance_fitness ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_live_alerts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_location_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_maintenance ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicle_trips ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.vehicles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_access_attempts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_access_events ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_access_locations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_appointments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_documents ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_gate_passes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_profiles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_restrictions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.visitor_visits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_assets ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_audit_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_exports ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_objects ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_operations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_pages ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_permissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_shares ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.whiteboard_versions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_board_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_boards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_homework_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_activity_logs ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_assignees ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_attachments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_checklists ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_dependencies ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_item_labels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_items ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_saved_views ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_sprint_daily_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_sprints ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_team_activities ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.work_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_appeals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_approval_records ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_competition_participants ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_competition_submissions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_competition_team_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_competition_teams ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_competitions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goal_assignments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goal_comments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goal_key_results ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goal_milestones ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goal_progress_updates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_goals ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_leaderboard_snapshots ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_levels ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_module_settings ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_reward_redemptions ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_rewards ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_rules ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.xp_transactions ENABLE ROW LEVEL SECURITY;

CREATE POLICY "Public can view enabled provider configs" ON public.ai_provider_configs FOR SELECT USING ((is_enabled = true));

CREATE POLICY "Tenant Isolation Policy" ON public.achievements USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.ai_chat_history USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.blocked_users USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.courses USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.documents USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.events USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.exams USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.group_members USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.homework USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.library_books USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_attendance USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_chats USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_likes USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_participants USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_ratings USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_class_recordings USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.live_classes USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.notices USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.salary_advances USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.institute_payment_configs USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.student_transport USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.study_materials USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.subjects USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Tenant Isolation Policy" ON public.timetable USING (((institute_id IS NULL) OR (institute_id = public.get_user_institute_id(auth.uid()))));

CREATE POLICY "Users View Own Audit Logs" ON public.audit_logs FOR SELECT USING (((user_id = auth.uid()) OR (public.get_user_institute_id(auth.uid()) = institute_id)));

CREATE POLICY apply_leave ON public.leave_applications FOR INSERT WITH CHECK ((auth.uid() = applicant_id));

CREATE POLICY auth_read_agreement_versions ON public.agreement_versions FOR SELECT TO authenticated USING (true);

CREATE POLICY auth_read_rbac_catalog ON public.rbac_permission_catalog FOR SELECT TO authenticated USING (true);

CREATE POLICY auth_read_institute_agreements ON public.institute_agreements FOR SELECT TO authenticated USING ((status = 'active'::text));

CREATE POLICY insert_library_requests ON public.library_requests FOR INSERT WITH CHECK ((auth.uid() = student_id));

CREATE POLICY insert_own_salary_advances ON public.salary_advances FOR INSERT WITH CHECK ((auth.uid() = teacher_id));

CREATE POLICY manage_grading ON public.grading_policies USING (((auth.uid() = teacher_id) AND (EXISTS ( SELECT 1
   FROM public.profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'teacher_admin'::text])))))));

CREATE POLICY manage_materials ON public.study_materials USING ((auth.uid() = teacher_id));

CREATE POLICY onboarding_tenant_isolation_docs ON public.onboarding_documents USING ((institute_id = (current_setting('app.current_institute_id'::text, true))::uuid));

CREATE POLICY onboarding_tenant_isolation_emp ON public.employee_onboarding USING ((institute_id = (current_setting('app.current_institute_id'::text, true))::uuid));

CREATE POLICY onboarding_tenant_isolation_tasks ON public.onboarding_tasks USING ((institute_id = (current_setting('app.current_institute_id'::text, true))::uuid));

CREATE POLICY own_ai_attachments ON public.ai_attachments TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));

CREATE POLICY own_ai_chats ON public.ai_chat_history FOR SELECT USING ((auth.uid() = user_id));

CREATE POLICY own_ai_conversations ON public.ai_conversations TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));

CREATE POLICY own_ai_feedback ON public.ai_feedback TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));

CREATE POLICY own_ai_tool_executions ON public.ai_tool_executions TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));

CREATE POLICY own_ai_usage_logs ON public.ai_usage_logs TO authenticated USING ((auth.uid() = user_id)) WITH CHECK ((auth.uid() = user_id));

CREATE POLICY own_attendance ON public.attendance FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY own_fees ON public.fees FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY own_leave ON public.leave_applications FOR SELECT USING ((auth.uid() = applicant_id));

CREATE POLICY own_library_borrows ON public.library_borrows FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY own_library_requests ON public.library_requests FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY own_notifications ON public.notifications FOR SELECT USING ((auth.uid() = user_id));

CREATE POLICY own_profile_update ON public.profiles FOR UPDATE USING ((auth.uid() = id));

CREATE POLICY own_profile_view ON public.profiles FOR SELECT USING ((auth.uid() = id));

CREATE POLICY own_read_calendar_members ON public.calendar_members FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_event_registrations ON public.event_registrations FOR SELECT TO authenticated USING (((student_id = auth.uid()) OR (created_by = auth.uid()) OR (institute_id = public.get_user_institute_id())));

CREATE POLICY own_read_exam_sessions ON public.exam_sessions FOR SELECT TO authenticated USING (((student_id = auth.uid()) OR (institute_id = public.get_user_institute_id())));

CREATE POLICY own_read_live_class_breakout_participants ON public.live_class_breakout_participants FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_live_class_recent_codes ON public.live_class_recent_codes FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_payments ON public.payments FOR SELECT TO authenticated USING ((student_id = auth.uid()));

CREATE POLICY own_read_schedule_comments ON public.schedule_comments FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_schedule_participants ON public.schedule_participants FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_schedule_reminders ON public.schedule_reminders FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_sprint_retrospective_entry_votes ON public.sprint_retrospective_entry_votes FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_sprint_retrospective_feedback ON public.sprint_retrospective_feedback FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_sprint_retrospective_participants ON public.sprint_retrospective_participants FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_student_achievements ON public.student_achievements FOR SELECT TO authenticated USING (((student_id = auth.uid()) OR (institute_id = public.get_user_institute_id())));

CREATE POLICY own_read_user_documents ON public.user_documents FOR SELECT TO authenticated USING (((owner_id = auth.uid()) OR (shared_with_id = auth.uid())));

CREATE POLICY own_read_work_board_members ON public.work_board_members FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_work_homework_submissions ON public.work_homework_submissions FOR SELECT TO authenticated USING ((student_id = auth.uid()));

CREATE POLICY own_read_work_item_assignees ON public.work_item_assignees FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_read_work_item_comments ON public.work_item_comments FOR SELECT TO authenticated USING ((user_id = auth.uid()));

CREATE POLICY own_results ON public.results FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY own_rw_user_settings ON public.user_settings TO authenticated USING ((user_id = auth.uid())) WITH CHECK ((user_id = auth.uid()));

CREATE POLICY own_salary ON public.salary FOR SELECT USING ((auth.uid() = teacher_id));

CREATE POLICY own_salary_advances ON public.salary_advances FOR SELECT USING ((auth.uid() = teacher_id));

CREATE POLICY own_xp_transactions ON public.xp_transactions FOR SELECT USING ((auth.uid() = student_id));

CREATE POLICY participant_read_call_sessions ON public.call_sessions FOR SELECT TO authenticated USING (((caller_id = auth.uid()) OR (callee_id = auth.uid()) OR (created_by = auth.uid())));

CREATE POLICY public_read_subscription_plans ON public.subscription_plans FOR SELECT TO authenticated, anon USING (true);

CREATE POLICY request_library_borrow ON public.library_borrows FOR INSERT WITH CHECK ((auth.uid() = student_id));

CREATE POLICY institute_isolation_ai_chat ON public.ai_chat_history USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_attendance ON public.attendance USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_candidate_reentry_requests ON public.candidate_reentry_requests USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_candidate_time_adjustments ON public.candidate_time_adjustments USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_exam_announcement_recipients ON public.exam_announcement_recipients USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_exam_announcements ON public.exam_announcements USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_exam_incidents ON public.exam_incidents USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_exam_monitoring_sessions ON public.exam_monitoring_sessions USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_fees ON public.fees USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_homework ON public.homework USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_invigilator_actions ON public.invigilator_actions USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_library_requests ON public.library_requests USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_messages ON public.messages USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_notifications ON public.notifications USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_profiles ON public.profiles USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_results ON public.results USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY institute_isolation_xp_transactions ON public.xp_transactions USING ((institute_id = ( SELECT profiles.institute_id
   FROM public.profiles
  WHERE (profiles.id = auth.uid()))));

CREATE POLICY send_messages ON public.messages FOR INSERT WITH CHECK ((auth.uid() = sender_id));

CREATE POLICY service_role_all_achievements ON public.achievements TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_app_roles ON public.app_roles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_calendars ON public.calendars TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_courses ON public.courses TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_drivers ON public.drivers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_emergency_alerts ON public.emergency_alerts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_events ON public.events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_exam_questions ON public.exam_questions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_exams ON public.exams TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_finance_budgets ON public.finance_budgets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_finance_manual ON public.finance_manual_entries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_homework ON public.homework TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_infra_alerts ON public.infra_alerts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_infra_institute_metrics ON public.infra_institute_metrics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_infra_servers ON public.infra_servers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_infra_services ON public.infra_services TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_library_books ON public.library_books TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_live_chat_conversations ON public.live_chat_conversations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_live_chat_messages ON public.live_chat_messages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_live_classes ON public.live_classes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_notices ON public.notices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_calendar_comments ON public.platform_calendar_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_calendars ON public.platform_calendars TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_user_documents ON public.platform_user_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_work_boards ON public.platform_work_boards TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_work_checklists ON public.platform_work_checklists TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_work_sprints ON public.platform_work_sprints TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_work_team_members ON public.platform_work_team_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_platform_work_teams ON public.platform_work_teams TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_recruitment_applications ON public.recruitment_applications TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_recruitment_candidates ON public.recruitment_candidates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_recruitment_interviews ON public.recruitment_interviews TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_recruitment_jobs ON public.recruitment_jobs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_recruitment_offers ON public.recruitment_offers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_schedules ON public.schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_institute_mail_subscriptions ON public.institute_mail_subscriptions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_study_materials ON public.study_materials TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_subjects ON public.subjects TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_timetable ON public.timetable TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_all_vehicle_trips ON public.vehicle_trips TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_api_gateway_configs ON public.api_gateway_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_api_request_logs ON public.api_request_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_password_resets ON public.password_resets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_user_active_sessions ON public.user_active_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_vault_secret_metadata ON public.vault_secret_metadata TO service_role USING (true) WITH CHECK (true);

CREATE POLICY service_role_only_vault_secret_versions ON public.vault_secret_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_academic_classes ON public.academic_classes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_academic_rooms ON public.academic_rooms TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_academic_sections ON public.academic_sections TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_academic_subjects ON public.academic_subjects TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_agreement_acceptances ON public.agreement_acceptances TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_agreement_versions ON public.agreement_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_attachments ON public.ai_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_conversations ON public.ai_conversations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_feedback ON public.ai_feedback TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_insights ON public.ai_insights TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_predictions ON public.ai_predictions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_recommendations ON public.ai_recommendations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_tool_executions ON public.ai_tool_executions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ai_usage_logs ON public.ai_usage_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_audit_logs ON public.attendance_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_correction_requests ON public.attendance_correction_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_daily_records ON public.attendance_daily_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_period_records ON public.attendance_period_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_settings ON public.attendance_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_attendance_staff_records ON public.attendance_staff_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_audit_logs ON public.audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_broadcast_analytics_snapshots ON public.broadcast_analytics_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_broadcast_destinations ON public.broadcast_destinations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_broadcast_health_snapshots ON public.broadcast_health_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_broadcast_platform_accounts ON public.broadcast_platform_accounts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_broadcast_settings ON public.broadcast_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_building_documents ON public.building_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_building_floors ON public.building_floors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_building_inspections ON public.building_inspections TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_buildings ON public.buildings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_bulk_operation_audit_logs ON public.bulk_operation_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_bulk_operation_devices ON public.bulk_operation_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_bulk_operation_schedules ON public.bulk_operation_schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_bulk_operation_templates ON public.bulk_operation_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_bulk_operations ON public.bulk_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_calendar_members ON public.calendar_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_calendar_resources ON public.calendar_resources TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_call_sessions ON public.call_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_access_delegations ON public.campus_device_access_delegations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_access_policies ON public.campus_device_access_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_access_requests ON public.campus_device_access_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_audit_logs ON public.campus_device_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_energy_metrics ON public.campus_device_energy_metrics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_role_permissions ON public.campus_device_role_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_device_user_access ON public.campus_device_user_access TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_daily_aggregates ON public.campus_energy_daily_aggregates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_meters ON public.campus_energy_meters TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_optimizations ON public.campus_energy_optimizations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_policies ON public.campus_energy_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_reports ON public.campus_energy_reports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_energy_tariffs ON public.campus_energy_tariffs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_facilities ON public.campus_facilities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_iot_gateways ON public.campus_iot_gateways TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_utility_bills ON public.campus_utility_bills TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campus_utility_readings ON public.campus_utility_readings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_campuses ON public.campuses TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_categories ON public.categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_class_subject_assignments ON public.class_subject_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_class_teacher_assignments ON public.class_teacher_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_channel_configs ON public.communication_channel_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_delivery_events ON public.communication_delivery_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_delivery_rules ON public.communication_delivery_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_message_attempts ON public.communication_message_attempts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_message_queue ON public.communication_message_queue TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_queue_batches ON public.communication_queue_batches TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_rate_limit_windows ON public.communication_rate_limit_windows TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_schedules ON public.communication_schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_communication_templates ON public.communication_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_compliance_certificates ON public.compliance_certificates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_assignment_history ON public.contact_assignment_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_automation_rules ON public.contact_automation_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_department_mappings ON public.contact_department_mappings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_enquiry_attachments ON public.contact_enquiry_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_enquiry_messages ON public.contact_enquiry_messages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_page_configs ON public.contact_page_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_queries ON public.contact_queries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_rate_limits ON public.contact_rate_limits TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_saved_views ON public.contact_saved_views TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_sla_policies ON public.contact_sla_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_contact_tracking_otps ON public.contact_tracking_otps TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_content_distributions ON public.content_distributions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_course_chapters ON public.course_chapters TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_course_topics ON public.course_topics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_data_access_requests ON public.data_access_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_data_deletion_requests ON public.data_deletion_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_alerts ON public.device_alerts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_automation_rules ON public.device_automation_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_capabilities ON public.device_capabilities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_categories ON public.device_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_commands ON public.device_commands TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_diagnostic_results ON public.device_diagnostic_results TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_diagnostic_sessions ON public.device_diagnostic_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_group_audit_logs ON public.device_group_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_group_members ON public.device_group_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_group_operation_results ON public.device_group_operation_results TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_group_operations ON public.device_group_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_groups ON public.device_groups TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_health_rules ON public.device_health_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_health_snapshots ON public.device_health_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_profile_deployments ON public.device_profile_deployments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_profiles ON public.device_profiles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_protocol_mappings ON public.device_protocol_mappings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_recovery_operations ON public.device_recovery_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_scene_actions ON public.device_scene_actions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_scene_executions ON public.device_scene_executions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_scenes ON public.device_scenes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_schedule_executions ON public.device_schedule_executions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_schedule_timeline_events ON public.device_schedule_timeline_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_schedules ON public.device_schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_telemetry ON public.device_telemetry TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_type_capabilities ON public.device_type_capabilities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_device_types ON public.device_types TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_devices ON public.devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_activity_logs ON public.document_activity_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_approvals ON public.document_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_favorites ON public.document_favorites TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_folders ON public.document_folders TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_recent_activity ON public.document_recent_activity TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_requests ON public.document_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_shares ON public.document_shares TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_document_versions ON public.document_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_driver_documents ON public.driver_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_driver_performance ON public.driver_performance TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_driver_training ON public.driver_training TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_driver_violations ON public.driver_violations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_emergency_contacts ON public.emergency_contacts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_employee_onboarding ON public.employee_onboarding TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_audit_dashboard_metrics ON public.enterprise_audit_dashboard_metrics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_audit_logs ON public.enterprise_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_audit_reports ON public.enterprise_audit_reports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_audit_retention_policies ON public.enterprise_audit_retention_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_data_operations ON public.enterprise_data_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_data_templates ON public.enterprise_data_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_import_export_metrics ON public.enterprise_import_export_metrics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_mapping_profiles ON public.enterprise_mapping_profiles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_enterprise_scheduled_exports ON public.enterprise_scheduled_exports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_event_registrations ON public.event_registrations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_activity_logs ON public.exam_activity_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_grading_details ON public.exam_grading_details TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_grading_schemes ON public.exam_grading_schemes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_instructions ON public.exam_instructions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_marks_entries ON public.exam_marks_entries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_paper_blueprints ON public.exam_paper_blueprints TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_paper_versions ON public.exam_paper_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_prestart_sessions ON public.exam_prestart_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_question_issue_reports ON public.exam_question_issue_reports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_sections ON public.exam_sections TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_sessions ON public.exam_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_exam_student_grants ON public.exam_student_grants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_floor_plan_assets ON public.floor_plan_assets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_floor_plan_markers ON public.floor_plan_markers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_gps_devices ON public.gps_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_groups ON public.groups TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_admissions ON public.hostel_admissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_allocation_events ON public.hostel_allocation_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_allocations ON public.hostel_allocations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_asset_audits ON public.hostel_asset_audits TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_beds ON public.hostel_beds TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_billing_schedules ON public.hostel_billing_schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_buildings ON public.hostel_buildings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_campuses ON public.hostel_campuses TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaint_assignments ON public.hostel_complaint_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaint_comments ON public.hostel_complaint_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaint_feedback ON public.hostel_complaint_feedback TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaint_sla_rules ON public.hostel_complaint_sla_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaint_status_history ON public.hostel_complaint_status_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_complaints ON public.hostel_complaints TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_concessions ON public.hostel_concessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_fee_ledger ON public.hostel_fee_ledger TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_fee_plan_heads ON public.hostel_fee_plan_heads TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_fee_plans ON public.hostel_fee_plans TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_floors ON public.hostel_floors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_gate_passes ON public.hostel_gate_passes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_guest_room_bookings ON public.hostel_guest_room_bookings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_invoice_items ON public.hostel_invoice_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_invoices ON public.hostel_invoices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_leave_outing_approvals ON public.hostel_leave_outing_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_leave_outing_requests ON public.hostel_leave_outing_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_leave_outing_settings ON public.hostel_leave_outing_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_maintenance_tickets ON public.hostel_maintenance_tickets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_mess_attendance ON public.hostel_mess_attendance TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_mess_dietary_profiles ON public.hostel_mess_dietary_profiles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_mess_menus ON public.hostel_mess_menus TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_mess_rebates ON public.hostel_mess_rebates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_movement_logs ON public.hostel_movement_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_night_attendance_records ON public.hostel_night_attendance_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_night_attendance_sessions ON public.hostel_night_attendance_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_payments ON public.hostel_payments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_penalties ON public.hostel_penalties TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_refund_requests ON public.hostel_refund_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_room_equipment ON public.hostel_room_equipment TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_rooms ON public.hostel_rooms TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_security_deposits ON public.hostel_security_deposits TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_staff_activities ON public.hostel_staff_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_staff_assignment_areas ON public.hostel_staff_assignment_areas TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_staff_assignments ON public.hostel_staff_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_staff_documents ON public.hostel_staff_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_staff_leaves ON public.hostel_staff_leaves TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_student_accounts ON public.hostel_student_accounts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_student_activities ON public.hostel_student_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_student_documents ON public.hostel_student_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_student_fee_heads ON public.hostel_student_fee_heads TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hostel_visitors ON public.hostel_visitors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_document_access ON public.hr_document_access TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_document_activity ON public.hr_document_activity TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_document_categories ON public.hr_document_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_document_templates ON public.hr_document_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_document_versions ON public.hr_document_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_documents ON public.hr_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policies ON public.hr_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policy_acknowledgements ON public.hr_policy_acknowledgements TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policy_approvals ON public.hr_policy_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policy_attachments ON public.hr_policy_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policy_audience ON public.hr_policy_audience TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_policy_versions ON public.hr_policy_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_activity ON public.hr_training_activity TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_attendance ON public.hr_training_attendance TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_categories ON public.hr_training_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_certificates ON public.hr_training_certificates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_enrollments ON public.hr_training_enrollments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_feedback ON public.hr_training_feedback TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_learning_path_courses ON public.hr_training_learning_path_courses TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_learning_paths ON public.hr_training_learning_paths TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_materials ON public.hr_training_materials TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_programs ON public.hr_training_programs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_sessions ON public.hr_training_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_hr_training_skill_gaps ON public.hr_training_skill_gaps TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institution_payment_settings ON public.institution_payment_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institution_xp_wallets ON public.institution_xp_wallets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_goods_receipts ON public.inventory_goods_receipts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_items ON public.inventory_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_purchase_order_items ON public.inventory_purchase_order_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_purchase_orders ON public.inventory_purchase_orders TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_sales_order_items ON public.inventory_sales_order_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_sales_orders ON public.inventory_sales_orders TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_stock_balances ON public.inventory_stock_balances TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_stock_movements ON public.inventory_stock_movements TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_stores ON public.inventory_stores TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_inventory_suppliers ON public.inventory_suppliers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_certificates ON public.iot_certificates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_control_log ON public.iot_control_log TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_device_states ON public.iot_device_states TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_devices ON public.iot_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_discovered_devices ON public.iot_discovered_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_gateway_operations ON public.iot_gateway_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_integration_logs ON public.iot_integration_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_integrations ON public.iot_integrations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_protocols ON public.iot_protocols TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_scheduled_actions ON public.iot_scheduled_actions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_iot_webhooks ON public.iot_webhooks TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_it_support_ticket_attachments ON public.it_support_ticket_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_it_support_ticket_messages ON public.it_support_ticket_messages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_it_support_tickets ON public.it_support_tickets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_knowledge_base ON public.knowledge_base TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_leave_audit_logs ON public.leave_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_leave_balances ON public.leave_balances TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_leave_types ON public.leave_types TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_book_copies ON public.library_book_copies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_book_interactions ON public.library_book_interactions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_book_reviews ON public.library_book_reviews TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_books ON public.library_books TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_circulation_activities ON public.library_circulation_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_digital_access_permissions ON public.library_digital_access_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_digital_files ON public.library_digital_files TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_fine_payments ON public.library_fine_payments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_fines ON public.library_fines TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_member_audits ON public.library_member_audits TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_members ON public.library_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_reading_progress ON public.library_reading_progress TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_request_attachments ON public.library_request_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_request_comments ON public.library_request_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_library_request_status_history ON public.library_request_status_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_broadcasts ON public.live_broadcasts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_agent_profiles ON public.live_chat_agent_profiles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_assignment_history ON public.live_chat_assignment_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_attachments ON public.live_chat_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_automation_logs ON public.live_chat_automation_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_automation_rules ON public.live_chat_automation_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_configs ON public.live_chat_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_team_members ON public.live_chat_team_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_teams ON public.live_chat_teams TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_chat_visitors ON public.live_chat_visitors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_attendance ON public.live_class_attendance TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_breakout_participants ON public.live_class_breakout_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_breakout_rooms ON public.live_class_breakout_rooms TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_chapters ON public.live_class_chapters TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_chats ON public.live_class_chats TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_comments ON public.live_class_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_connection_segments ON public.live_class_connection_segments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_guest_invitations ON public.live_class_guest_invitations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_guest_participants ON public.live_class_guest_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_guest_requests ON public.live_class_guest_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_likes ON public.live_class_likes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_notes ON public.live_class_notes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_participants ON public.live_class_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_poll_responses ON public.live_class_poll_responses TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_polls ON public.live_class_polls TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_question_votes ON public.live_class_question_votes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_questions ON public.live_class_questions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_ratings ON public.live_class_ratings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_recent_codes ON public.live_class_recent_codes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_recording_events ON public.live_class_recording_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_recording_settings ON public.live_class_recording_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_recording_shares ON public.live_class_recording_shares TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_recordings ON public.live_class_recordings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_resources ON public.live_class_resources TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_settings ON public.live_class_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_live_class_whiteboards ON public.live_class_whiteboards TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_certificates ON public.lms_certificates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_content_health_issues ON public.lms_content_health_issues TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_content_issue_reports ON public.lms_content_issue_reports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_course_enrollments ON public.lms_course_enrollments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_course_resource_links ON public.lms_course_resource_links TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_course_resources ON public.lms_course_resources TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_course_versions ON public.lms_course_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_discussion_reactions ON public.lms_discussion_reactions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_discussions ON public.lms_discussions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_health_validation_rules ON public.lms_health_validation_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_resource_versions ON public.lms_resource_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_student_preferences ON public.lms_student_preferences TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_studio_settings ON public.lms_studio_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lms_teacher_assignments ON public.lms_teacher_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_location_device_assignment_history ON public.location_device_assignment_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_location_device_assignments ON public.location_device_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lookup_keys ON public.lookup_keys TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lookup_usage_registry ON public.lookup_usage_registry TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_lookup_values ON public.lookup_values TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_maintenance_parts_consumed ON public.maintenance_parts_consumed TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_maintenance_plans ON public.maintenance_plans TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_maintenance_requests ON public.maintenance_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_maintenance_status_history ON public.maintenance_status_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_maintenance_vendors ON public.maintenance_vendors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_module_categories ON public.module_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_module_requests ON public.module_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_modules ON public.modules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_notice_audit_logs ON public.notice_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_notice_categories ON public.notice_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_notice_recipients ON public.notice_recipients TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_notice_registrations ON public.notice_registrations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_onboarding_activities ON public.onboarding_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_onboarding_templates ON public.onboarding_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_audit_logs ON public.payment_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bank_transactions ON public.payment_bank_transactions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_custom_parsers ON public.payment_bridge_custom_parsers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_device_credentials ON public.payment_bridge_device_credentials TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_device_heartbeats ON public.payment_bridge_device_heartbeats TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_devices ON public.payment_bridge_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_monitored_apps ON public.payment_bridge_monitored_apps TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_bridge_settings ON public.payment_bridge_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_candidate_matches ON public.payment_candidate_matches TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_intents ON public.payment_intents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_manual_reviews ON public.payment_manual_reviews TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_notification_duplicates ON public.payment_notification_duplicates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_notification_events ON public.payment_notification_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_notification_processing_logs ON public.payment_notification_processing_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_reconciliation_matches ON public.payment_reconciliation_matches TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_reconciliation_runs ON public.payment_reconciliation_runs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_refunds ON public.payment_refunds TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_sync_logs ON public.payment_sync_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_transactions ON public.payment_transactions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payment_unmatched_transactions ON public.payment_unmatched_transactions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_payments ON public.payments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_permission_requests ON public.permission_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_compliance_reminders ON public.platform_compliance_reminders TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_compliance_ropa ON public.platform_compliance_ropa TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_compliance_settings ON public.platform_compliance_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_compliance_subprocessors ON public.platform_compliance_subprocessors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_retention_executions ON public.platform_retention_executions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_role_permission_drafts ON public.platform_role_permission_drafts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_role_versions ON public.platform_role_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_platform_user_permission_overrides ON public.platform_user_permission_overrides TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_question_bank ON public.question_bank TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_question_bank_history ON public.question_bank_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_question_bank_import_jobs ON public.question_bank_import_jobs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_question_bank_usage ON public.question_bank_usage TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_question_bank_versions ON public.question_bank_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_approval_actions ON public.ra_approval_actions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_assessment_type_configs ON public.ra_assessment_type_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_assessments ON public.ra_assessments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_document_job_items ON public.ra_document_job_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_document_jobs ON public.ra_document_jobs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_evaluator_assignments ON public.ra_evaluator_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_generated_documents ON public.ra_generated_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_mark_change_history ON public.ra_mark_change_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_moderation_workflows ON public.ra_moderation_workflows TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_module_settings ON public.ra_module_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_notification_rules ON public.ra_notification_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_publication_batches ON public.ra_publication_batches TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_remedial_assignments ON public.ra_remedial_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_remedial_programs ON public.ra_remedial_programs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_report_template_versions ON public.ra_report_template_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_report_templates ON public.ra_report_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_revaluation_requests ON public.ra_revaluation_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_role_scopes ON public.ra_role_scopes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_student_marks ON public.ra_student_marks TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_student_result_versions ON public.ra_student_result_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_student_results ON public.ra_student_results TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_template_approvals ON public.ra_template_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_template_assignments ON public.ra_template_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_template_reusable_blocks ON public.ra_template_reusable_blocks TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_template_theme_versions ON public.ra_template_theme_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_template_themes ON public.ra_template_themes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_ra_weightage_rules ON public.ra_weightage_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recipient_xp_wallets ON public.recipient_xp_wallets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_activities ON public.recruitment_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_assessments ON public.recruitment_assessments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_candidate_documents ON public.recruitment_candidate_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_interview_feedback ON public.recruitment_interview_feedback TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_interview_panel ON public.recruitment_interview_panel TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_notes ON public.recruitment_notes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_recruitment_stage_history ON public.recruitment_stage_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_resource_bookings ON public.resource_bookings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_room_assignments ON public.room_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_room_equipment ON public.room_equipment TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_rooms ON public.rooms TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_safety_drills ON public.safety_drills TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_safety_incidents ON public.safety_incidents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_safety_inspections ON public.safety_inspections TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_attachments ON public.schedule_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_comments ON public.schedule_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_event_types ON public.schedule_event_types TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_participants ON public.schedule_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_recurrence ON public.schedule_recurrence TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_reminders ON public.schedule_reminders TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_schedule_revisions ON public.schedule_revisions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_agreements ON public.institute_agreements TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_backup_archives ON public.institute_backup_archives TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_backup_schedules ON public.institute_backup_schedules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_bank_accounts ON public.institute_bank_accounts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_domains ON public.institute_domains TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_integration_connectors ON public.institute_integration_connectors TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_payment_configs ON public.institute_payment_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_storage_usage ON public.institute_storage_usage TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_subscriptions ON public.institute_subscriptions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_upi_accounts ON public.institute_upi_accounts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_usage_metrics ON public.institute_usage_metrics TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_webhook_deliveries ON public.institute_webhook_deliveries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institute_webhook_endpoints ON public.institute_webhook_endpoints TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_institutes ON public.institutes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_section_subject_teachers ON public.section_subject_teachers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_automation_rules ON public.sms_gateway_automation_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_device_heartbeats ON public.sms_gateway_device_heartbeats TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_devices ON public.sms_gateway_devices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_events ON public.sms_gateway_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_messages ON public.sms_gateway_messages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_rule_executions ON public.sms_gateway_rule_executions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_settings ON public.sms_gateway_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_sims ON public.sms_gateway_sims TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sms_gateway_templates ON public.sms_gateway_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_booking_approvals ON public.space_booking_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_booking_blackout_dates ON public.space_booking_blackout_dates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_booking_recurring_series ON public.space_booking_recurring_series TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_booking_settings ON public.space_booking_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_booking_status_history ON public.space_booking_status_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_space_bookings ON public.space_bookings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_action_items ON public.sprint_action_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_blockers ON public.sprint_blockers TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_daily_capacities ON public.sprint_daily_capacities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_member_availability ON public.sprint_member_availability TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_member_capacities ON public.sprint_member_capacities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_members ON public.sprint_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_comments ON public.sprint_retrospective_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_entries ON public.sprint_retrospective_entries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_entry_votes ON public.sprint_retrospective_entry_votes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_feedback ON public.sprint_retrospective_feedback TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_history ON public.sprint_retrospective_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_participants ON public.sprint_retrospective_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospective_templates ON public.sprint_retrospective_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_retrospectives ON public.sprint_retrospectives TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_team_capacities ON public.sprint_team_capacities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_sprint_workload_reassignments ON public.sprint_workload_reassignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_staff_salary_advances ON public.staff_salary_advances TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_staff_salary_payouts ON public.staff_salary_payouts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_staff_salary_structures ON public.staff_salary_structures TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_achievements ON public.student_achievements TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_class_assignments ON public.student_class_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_audit_logs ON public.student_fee_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_concessions ON public.student_fee_concessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_invoices ON public.student_fee_invoices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_payments ON public.student_fee_payments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_penalties ON public.student_fee_penalties TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_refunds ON public.student_fee_refunds TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_schedule_rules ON public.student_fee_schedule_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_schedule_runs ON public.student_fee_schedule_runs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_fee_structures ON public.student_fee_structures TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_learning_bookmarks ON public.student_learning_bookmarks TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_learning_notes ON public.student_learning_notes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_resource_progress ON public.student_resource_progress TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_study_plan_tasks ON public.student_study_plan_tasks TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_study_plans ON public.student_study_plans TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_subject_enrollments ON public.student_subject_enrollments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_topic_practice_attempts ON public.student_topic_practice_attempts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_topic_progress ON public.student_topic_progress TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_transport_alert_preferences ON public.student_transport_alert_preferences TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_transport_availability ON public.student_transport_availability TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_transport_change_requests ON public.student_transport_change_requests TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_student_trip_logs ON public.student_trip_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_study_assistant_conversations ON public.study_assistant_conversations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_study_assistant_messages ON public.study_assistant_messages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_study_materials ON public.study_materials TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_subscription_invoices ON public.subscription_invoices TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_subscription_payments ON public.subscription_payments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_subscription_plans ON public.subscription_plans TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_system_configurations ON public.system_configurations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_transport_route_stops ON public.transport_route_stops TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_transport_routes ON public.transport_routes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_trip_stop_logs ON public.trip_stop_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_user_documents ON public.user_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_user_settings ON public.user_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_categories ON public.vehicle_categories TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_documents ON public.vehicle_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_fuel_logs ON public.vehicle_fuel_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_insurance_fitness ON public.vehicle_insurance_fitness TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_live_alerts ON public.vehicle_live_alerts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_location_logs ON public.vehicle_location_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicle_maintenance ON public.vehicle_maintenance TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_vehicles ON public.vehicles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_access_attempts ON public.visitor_access_attempts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_access_events ON public.visitor_access_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_access_locations ON public.visitor_access_locations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_activity_logs ON public.visitor_activity_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_appointments ON public.visitor_appointments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_documents ON public.visitor_documents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_gate_passes ON public.visitor_gate_passes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_profiles ON public.visitor_profiles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_restrictions ON public.visitor_restrictions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_visitor_visits ON public.visitor_visits TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_assets ON public.whiteboard_assets TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_audit_logs ON public.whiteboard_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_exports ON public.whiteboard_exports TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_objects ON public.whiteboard_objects TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_operations ON public.whiteboard_operations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_pages ON public.whiteboard_pages TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_permissions ON public.whiteboard_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_shares ON public.whiteboard_shares TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_snapshots ON public.whiteboard_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_whiteboard_versions ON public.whiteboard_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_board_members ON public.work_board_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_boards ON public.work_boards TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_homework_submissions ON public.work_homework_submissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_activity_logs ON public.work_item_activity_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_assignees ON public.work_item_assignees TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_attachments ON public.work_item_attachments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_checklists ON public.work_item_checklists TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_comments ON public.work_item_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_dependencies ON public.work_item_dependencies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_item_labels ON public.work_item_labels TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_items ON public.work_items TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_saved_views ON public.work_saved_views TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_sprint_daily_snapshots ON public.work_sprint_daily_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_sprints ON public.work_sprints TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_team_activities ON public.work_team_activities TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_team_members ON public.work_team_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_work_teams ON public.work_teams TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_appeals ON public.xp_appeals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_approval_records ON public.xp_approval_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_competition_participants ON public.xp_competition_participants TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_competition_submissions ON public.xp_competition_submissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_competition_team_members ON public.xp_competition_team_members TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_competition_teams ON public.xp_competition_teams TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_competitions ON public.xp_competitions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goal_assignments ON public.xp_goal_assignments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goal_comments ON public.xp_goal_comments TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goal_key_results ON public.xp_goal_key_results TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goal_milestones ON public.xp_goal_milestones TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goal_progress_updates ON public.xp_goal_progress_updates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_goals ON public.xp_goals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_leaderboard_snapshots ON public.xp_leaderboard_snapshots TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_levels ON public.xp_levels TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_module_settings ON public.xp_module_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_reward_redemptions ON public.xp_reward_redemptions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_rewards ON public.xp_rewards TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_full_xp_rules ON public.xp_rules TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_api_gateway_configs ON public.api_gateway_configs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_api_request_logs ON public.api_request_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_backup_records ON public.backup_records TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_data_breach_incidents ON public.data_breach_incidents TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_data_retention_policies ON public.data_retention_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_admin_sessions ON public.platform_admin_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_ai_conversations ON public.platform_ai_conversations USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_ai_messages ON public.platform_ai_messages USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_announcements ON public.platform_announcements USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_audit_logs ON public.platform_audit_logs TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_backup_policies ON public.platform_backup_policies TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_calendar_events ON public.platform_calendar_events USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_login_history ON public.platform_login_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_lookup_keys ON public.platform_lookup_keys TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_lookup_values ON public.platform_lookup_values TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_message_participants ON public.platform_message_participants USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_message_threads ON public.platform_message_threads USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_messages ON public.platform_messages USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_notification_deliveries ON public.platform_notification_deliveries TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_notification_templates ON public.platform_notification_templates TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_notifications ON public.platform_notifications TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_permissions ON public.platform_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_role_change_history ON public.platform_role_change_history TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_role_permissions ON public.platform_role_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_roles ON public.platform_roles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_setting_versions ON public.platform_setting_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_settings ON public.platform_settings TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_system_alerts ON public.platform_system_alerts TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_system_health ON public.platform_system_health TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_ticket_internal_notes ON public.platform_ticket_internal_notes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_user_roles ON public.platform_user_roles TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_user_institute_scopes ON public.platform_user_institute_scopes TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_users ON public.platform_users TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_platform_vault_secrets ON public.platform_vault_secrets USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_vault_versions ON public.platform_vault_versions USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_work_comments ON public.platform_work_comments USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_platform_work_items ON public.platform_work_items USING ((auth.role() = 'service_role'::text)) WITH CHECK ((auth.role() = 'service_role'::text));

CREATE POLICY sr_only_institute_admin_invitations ON public.institute_admin_invitations TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_institute_feature_overrides ON public.institute_feature_overrides TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_subscription_events ON public.subscription_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_subscription_features ON public.subscription_features TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_subscription_plan_features ON public.subscription_plan_features TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_support_access_approvals ON public.support_access_approvals TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_support_permission_definitions ON public.support_permission_definitions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_support_session_events ON public.support_session_events TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_support_session_permissions ON public.support_session_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_only_support_sessions ON public.support_sessions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_rbac_catalog ON public.rbac_permission_catalog TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_rbac_role_perms ON public.rbac_role_permissions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_rbac_role_versions ON public.rbac_role_versions TO service_role USING (true) WITH CHECK (true);

CREATE POLICY sr_rbac_user_overrides ON public.rbac_user_overrides TO service_role USING (true) WITH CHECK (true);

CREATE POLICY staff_iso_question_bank ON public.question_bank TO authenticated USING (((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (lower(COALESCE(p.role, ''::text)) <> ALL (ARRAY['student'::text, 'parent'::text]))))))) WITH CHECK (((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (lower(COALESCE(p.role, ''::text)) <> ALL (ARRAY['student'::text, 'parent'::text])))))));

CREATE POLICY students_insert_notice_registrations ON public.notice_registrations FOR INSERT WITH CHECK (((auth.uid() = student_id) OR true));

CREATE POLICY submit_homework ON public.homework_submissions FOR INSERT WITH CHECK ((auth.uid() = student_id));

CREATE POLICY tenant_iso_app_roles ON public.app_roles FOR SELECT TO authenticated USING (((institute_id IS NULL) OR (institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))));

CREATE POLICY tenant_iso_campus_iot_gateways ON public.campus_iot_gateways TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_course_chapters ON public.course_chapters TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_course_topics ON public.course_topics TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_device_diagnostic_results ON public.device_diagnostic_results TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.devices d
  WHERE ((d.id = device_diagnostic_results.device_id) AND (d.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.devices d
  WHERE ((d.id = device_diagnostic_results.device_id) AND (d.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_device_diagnostic_sessions ON public.device_diagnostic_sessions TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_device_health_rules ON public.device_health_rules TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_device_health_snapshots ON public.device_health_snapshots TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_device_recovery_operations ON public.device_recovery_operations TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_employee_onboarding ON public.employee_onboarding TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_infra_alerts ON public.infra_alerts TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_infra_institute_metrics ON public.infra_institute_metrics TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_iot_certificates ON public.iot_certificates TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_discovered_devices ON public.iot_discovered_devices TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_gateway_operations ON public.iot_gateway_operations TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_integration_logs ON public.iot_integration_logs TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_integrations ON public.iot_integrations TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_protocols ON public.iot_protocols TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_iot_webhooks ON public.iot_webhooks TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_it_support_ticket_attachments ON public.it_support_ticket_attachments TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.it_support_tickets t
  WHERE ((t.id = it_support_ticket_attachments.ticket_id) AND (t.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.it_support_tickets t
  WHERE ((t.id = it_support_ticket_attachments.ticket_id) AND (t.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_it_support_ticket_messages ON public.it_support_ticket_messages TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.it_support_tickets t
  WHERE ((t.id = it_support_ticket_messages.ticket_id) AND (t.institute_id = ( SELECT p.institute_id
           FROM public.profiles p
          WHERE (p.id = auth.uid())
         LIMIT 1))))));

CREATE POLICY tenant_iso_it_support_tickets ON public.it_support_tickets TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_library_books ON public.library_books TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_attendance ON public.live_class_attendance TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_breakout_rooms ON public.live_class_breakout_rooms TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_chapters ON public.live_class_chapters TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_chats ON public.live_class_chats TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_comments ON public.live_class_comments TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_connection_segments ON public.live_class_connection_segments TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.live_classes lc
  WHERE ((lc.id = live_class_connection_segments.session_id) AND (lc.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.live_classes lc
  WHERE ((lc.id = live_class_connection_segments.session_id) AND (lc.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_live_class_likes ON public.live_class_likes TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_notes ON public.live_class_notes TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_participants ON public.live_class_participants TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_poll_responses ON public.live_class_poll_responses TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.live_classes lc
  WHERE ((lc.id = live_class_poll_responses.session_id) AND (lc.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.live_classes lc
  WHERE ((lc.id = live_class_poll_responses.session_id) AND (lc.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_live_class_polls ON public.live_class_polls TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_question_votes ON public.live_class_question_votes TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.live_class_questions lq
  WHERE ((lq.id = live_class_question_votes.question_id) AND (lq.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.live_class_questions lq
  WHERE ((lq.id = live_class_question_votes.question_id) AND (lq.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_live_class_questions ON public.live_class_questions TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_ratings ON public.live_class_ratings TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_recordings ON public.live_class_recordings TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_resources ON public.live_class_resources TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_settings ON public.live_class_settings TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_live_class_whiteboards ON public.live_class_whiteboards TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_lookup_keys ON public.lookup_keys TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_lookup_values ON public.lookup_values TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_maintenance_parts_consumed ON public.maintenance_parts_consumed TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_maintenance_plans ON public.maintenance_plans TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_maintenance_requests ON public.maintenance_requests TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_maintenance_status_history ON public.maintenance_status_history TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_maintenance_vendors ON public.maintenance_vendors TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_notice_registrations ON public.notice_registrations TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_activities ON public.recruitment_activities TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_applications ON public.recruitment_applications TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_recruitment_assessments ON public.recruitment_assessments TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_candidate_documents ON public.recruitment_candidate_documents TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_candidates ON public.recruitment_candidates TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_recruitment_interview_feedback ON public.recruitment_interview_feedback TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_interview_panel ON public.recruitment_interview_panel TO authenticated USING ((EXISTS ( SELECT 1
   FROM public.recruitment_interviews ri
  WHERE ((ri.id = recruitment_interview_panel.interview_id) AND (ri.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))))))) WITH CHECK ((EXISTS ( SELECT 1
   FROM public.recruitment_interviews ri
  WHERE ((ri.id = recruitment_interview_panel.interview_id) AND (ri.institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))))));

CREATE POLICY tenant_iso_recruitment_interviews ON public.recruitment_interviews TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_recruitment_jobs ON public.recruitment_jobs TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_recruitment_notes ON public.recruitment_notes TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_recruitment_offers ON public.recruitment_offers TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_recruitment_stage_history ON public.recruitment_stage_history TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_institute_backup_archives ON public.institute_backup_archives TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_institute_backup_schedules ON public.institute_backup_schedules TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_institute_integration_connectors ON public.institute_integration_connectors TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_institute_mail_subscriptions ON public.institute_mail_subscriptions TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1))) WITH CHECK ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_iso_institute_webhook_deliveries ON public.institute_webhook_deliveries TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_institute_webhook_endpoints ON public.institute_webhook_endpoints TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_student_topic_progress ON public.student_topic_progress TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_study_materials ON public.study_materials TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_vehicle_maintenance ON public.vehicle_maintenance TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_vehicles ON public.vehicles TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_assets ON public.whiteboard_assets TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_audit_logs ON public.whiteboard_audit_logs TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_exports ON public.whiteboard_exports TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_objects ON public.whiteboard_objects TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_operations ON public.whiteboard_operations TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_pages ON public.whiteboard_pages TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_permissions ON public.whiteboard_permissions TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_shares ON public.whiteboard_shares TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_snapshots ON public.whiteboard_snapshots TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_iso_whiteboard_versions ON public.whiteboard_versions TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid())))) WITH CHECK ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_read_academic_classes ON public.academic_classes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_academic_rooms ON public.academic_rooms FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_academic_sections ON public.academic_sections FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_academic_subjects ON public.academic_subjects FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_achievements ON public.achievements FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_agreement_acceptances ON public.agreement_acceptances FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_ai_insights ON public.ai_insights FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ai_predictions ON public.ai_predictions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ai_recommendations ON public.ai_recommendations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_audit_logs ON public.attendance_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_correction_requests ON public.attendance_correction_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_daily_records ON public.attendance_daily_records FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_period_records ON public.attendance_period_records FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_settings ON public.attendance_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_attendance_staff_records ON public.attendance_staff_records FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_audit_logs ON public.audit_logs FOR SELECT TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_read_broadcast_platform_accounts ON public.broadcast_platform_accounts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_broadcast_settings ON public.broadcast_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_building_documents ON public.building_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_building_floors ON public.building_floors FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_building_inspections ON public.building_inspections FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_buildings ON public.buildings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_bulk_operation_audit_logs ON public.bulk_operation_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_bulk_operation_schedules ON public.bulk_operation_schedules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_bulk_operation_templates ON public.bulk_operation_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_bulk_operations ON public.bulk_operations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_calendar_resources ON public.calendar_resources FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_calendars ON public.calendars FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_campus_device_energy_metrics ON public.campus_device_energy_metrics FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_daily_aggregates ON public.campus_energy_daily_aggregates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_meters ON public.campus_energy_meters FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_optimizations ON public.campus_energy_optimizations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_policies ON public.campus_energy_policies FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_reports ON public.campus_energy_reports FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_energy_tariffs ON public.campus_energy_tariffs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_facilities ON public.campus_facilities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_utility_bills ON public.campus_utility_bills FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campus_utility_readings ON public.campus_utility_readings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_campuses ON public.campuses FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_categories ON public.categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_class_subject_assignments ON public.class_subject_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_class_teacher_assignments ON public.class_teacher_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_delivery_events ON public.communication_delivery_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_delivery_rules ON public.communication_delivery_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_message_attempts ON public.communication_message_attempts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_message_queue ON public.communication_message_queue FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_queue_batches ON public.communication_queue_batches FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_rate_limit_windows ON public.communication_rate_limit_windows FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_schedules ON public.communication_schedules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_communication_templates ON public.communication_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_compliance_certificates ON public.compliance_certificates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_assignment_history ON public.contact_assignment_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_automation_rules ON public.contact_automation_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_department_mappings ON public.contact_department_mappings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_enquiry_attachments ON public.contact_enquiry_attachments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_enquiry_messages ON public.contact_enquiry_messages FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_page_configs ON public.contact_page_configs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_queries ON public.contact_queries FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_saved_views ON public.contact_saved_views FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_contact_sla_policies ON public.contact_sla_policies FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_content_distributions ON public.content_distributions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_courses ON public.courses FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_data_access_requests ON public.data_access_requests FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_data_deletion_requests ON public.data_deletion_requests FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_device_alerts ON public.device_alerts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_automation_rules ON public.device_automation_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_capabilities ON public.device_capabilities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_categories ON public.device_categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_commands ON public.device_commands FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_group_audit_logs ON public.device_group_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_group_operations ON public.device_group_operations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_groups ON public.device_groups FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_profile_deployments ON public.device_profile_deployments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_profiles ON public.device_profiles FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_protocol_mappings ON public.device_protocol_mappings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_scene_executions ON public.device_scene_executions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_scenes ON public.device_scenes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_schedule_executions ON public.device_schedule_executions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_schedules ON public.device_schedules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_telemetry ON public.device_telemetry FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_device_types ON public.device_types FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_devices ON public.devices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_document_activity_logs ON public.document_activity_logs FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_approvals ON public.document_approvals FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_favorites ON public.document_favorites FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_folders ON public.document_folders FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_recent_activity ON public.document_recent_activity FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_requests ON public.document_requests FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_document_shares ON public.document_shares FOR SELECT TO authenticated USING ((institute_id = (public.get_user_institute_id())::text));

CREATE POLICY tenant_read_driver_documents ON public.driver_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_driver_performance ON public.driver_performance FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_driver_training ON public.driver_training FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_driver_violations ON public.driver_violations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_drivers ON public.drivers FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_emergency_alerts ON public.emergency_alerts FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_emergency_contacts ON public.emergency_contacts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_audit_dashboard_metrics ON public.enterprise_audit_dashboard_metrics FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_audit_reports ON public.enterprise_audit_reports FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_audit_retention_policies ON public.enterprise_audit_retention_policies FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_data_operations ON public.enterprise_data_operations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_data_templates ON public.enterprise_data_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_import_export_metrics ON public.enterprise_import_export_metrics FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_mapping_profiles ON public.enterprise_mapping_profiles FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_enterprise_scheduled_exports ON public.enterprise_scheduled_exports FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_events ON public.events FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_exam_activity_logs ON public.exam_activity_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_grading_details ON public.exam_grading_details FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_grading_schemes ON public.exam_grading_schemes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_instructions ON public.exam_instructions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_marks_entries ON public.exam_marks_entries FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_paper_blueprints ON public.exam_paper_blueprints FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_paper_versions ON public.exam_paper_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_prestart_sessions ON public.exam_prestart_sessions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_question_issue_reports ON public.exam_question_issue_reports FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_questions ON public.exam_questions FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_exam_sections ON public.exam_sections FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exam_student_grants ON public.exam_student_grants FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_exams ON public.exams FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_floor_plan_assets ON public.floor_plan_assets FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_floor_plan_markers ON public.floor_plan_markers FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_gps_devices ON public.gps_devices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_groups ON public.groups FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_homework ON public.homework FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_hostel_admissions ON public.hostel_admissions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_allocation_events ON public.hostel_allocation_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_allocations ON public.hostel_allocations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_asset_audits ON public.hostel_asset_audits FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_beds ON public.hostel_beds FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_billing_schedules ON public.hostel_billing_schedules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_buildings ON public.hostel_buildings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_campuses ON public.hostel_campuses FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaint_assignments ON public.hostel_complaint_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaint_comments ON public.hostel_complaint_comments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaint_feedback ON public.hostel_complaint_feedback FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaint_sla_rules ON public.hostel_complaint_sla_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaint_status_history ON public.hostel_complaint_status_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_complaints ON public.hostel_complaints FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_concessions ON public.hostel_concessions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_fee_ledger ON public.hostel_fee_ledger FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_fee_plans ON public.hostel_fee_plans FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_floors ON public.hostel_floors FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_gate_passes ON public.hostel_gate_passes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_guest_room_bookings ON public.hostel_guest_room_bookings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_invoices ON public.hostel_invoices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_leave_outing_approvals ON public.hostel_leave_outing_approvals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_leave_outing_requests ON public.hostel_leave_outing_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_leave_outing_settings ON public.hostel_leave_outing_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_maintenance_tickets ON public.hostel_maintenance_tickets FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_mess_attendance ON public.hostel_mess_attendance FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_mess_dietary_profiles ON public.hostel_mess_dietary_profiles FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_mess_menus ON public.hostel_mess_menus FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_mess_rebates ON public.hostel_mess_rebates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_movement_logs ON public.hostel_movement_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_night_attendance_records ON public.hostel_night_attendance_records FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_night_attendance_sessions ON public.hostel_night_attendance_sessions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_payments ON public.hostel_payments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_penalties ON public.hostel_penalties FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_refund_requests ON public.hostel_refund_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_room_equipment ON public.hostel_room_equipment FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_rooms ON public.hostel_rooms FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_security_deposits ON public.hostel_security_deposits FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_staff_activities ON public.hostel_staff_activities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_staff_assignments ON public.hostel_staff_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_staff_documents ON public.hostel_staff_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_staff_leaves ON public.hostel_staff_leaves FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_student_accounts ON public.hostel_student_accounts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_student_activities ON public.hostel_student_activities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_student_documents ON public.hostel_student_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_student_fee_heads ON public.hostel_student_fee_heads FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hostel_visitors ON public.hostel_visitors FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_document_access ON public.hr_document_access FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_document_activity ON public.hr_document_activity FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_document_categories ON public.hr_document_categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_document_templates ON public.hr_document_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_document_versions ON public.hr_document_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_documents ON public.hr_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policies ON public.hr_policies FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policy_acknowledgements ON public.hr_policy_acknowledgements FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policy_approvals ON public.hr_policy_approvals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policy_attachments ON public.hr_policy_attachments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policy_audience ON public.hr_policy_audience FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_policy_versions ON public.hr_policy_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_activity ON public.hr_training_activity FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_attendance ON public.hr_training_attendance FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_categories ON public.hr_training_categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_certificates ON public.hr_training_certificates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_enrollments ON public.hr_training_enrollments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_feedback ON public.hr_training_feedback FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_learning_paths ON public.hr_training_learning_paths FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_materials ON public.hr_training_materials FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_programs ON public.hr_training_programs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_sessions ON public.hr_training_sessions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_hr_training_skill_gaps ON public.hr_training_skill_gaps FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_institution_payment_settings ON public.institution_payment_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_institution_xp_wallets ON public.institution_xp_wallets FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_goods_receipts ON public.inventory_goods_receipts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_items ON public.inventory_items FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_purchase_order_items ON public.inventory_purchase_order_items FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_purchase_orders ON public.inventory_purchase_orders FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_sales_order_items ON public.inventory_sales_order_items FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_sales_orders ON public.inventory_sales_orders FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_stock_balances ON public.inventory_stock_balances FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_stock_movements ON public.inventory_stock_movements FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_stores ON public.inventory_stores FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_inventory_suppliers ON public.inventory_suppliers FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_iot_control_log ON public.iot_control_log FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_iot_device_states ON public.iot_device_states FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_iot_devices ON public.iot_devices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_iot_scheduled_actions ON public.iot_scheduled_actions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_knowledge_base ON public.knowledge_base FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_leave_audit_logs ON public.leave_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_leave_balances ON public.leave_balances FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_leave_types ON public.leave_types FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_book_copies ON public.library_book_copies FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_book_interactions ON public.library_book_interactions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_book_reviews ON public.library_book_reviews FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_books ON public.library_books FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_library_circulation_activities ON public.library_circulation_activities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_digital_access_permissions ON public.library_digital_access_permissions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_digital_files ON public.library_digital_files FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_fine_payments ON public.library_fine_payments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_fines ON public.library_fines FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_member_audits ON public.library_member_audits FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_members ON public.library_members FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_reading_progress ON public.library_reading_progress FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_request_attachments ON public.library_request_attachments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_request_comments ON public.library_request_comments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_library_request_status_history ON public.library_request_status_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_broadcasts ON public.live_broadcasts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_agent_profiles ON public.live_chat_agent_profiles FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_assignment_history ON public.live_chat_assignment_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_attachments ON public.live_chat_attachments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_automation_logs ON public.live_chat_automation_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_automation_rules ON public.live_chat_automation_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_configs ON public.live_chat_configs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_conversations ON public.live_chat_conversations FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_live_chat_messages ON public.live_chat_messages FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_live_chat_teams ON public.live_chat_teams FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_chat_visitors ON public.live_chat_visitors FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_guest_invitations ON public.live_class_guest_invitations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_guest_participants ON public.live_class_guest_participants FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_guest_requests ON public.live_class_guest_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_recording_events ON public.live_class_recording_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_recording_settings ON public.live_class_recording_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_class_recording_shares ON public.live_class_recording_shares FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_live_classes ON public.live_classes FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_lms_certificates ON public.lms_certificates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_content_health_issues ON public.lms_content_health_issues FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_content_issue_reports ON public.lms_content_issue_reports FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_course_enrollments ON public.lms_course_enrollments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_course_resource_links ON public.lms_course_resource_links FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_course_resources ON public.lms_course_resources FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_course_versions ON public.lms_course_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_discussion_reactions ON public.lms_discussion_reactions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_discussions ON public.lms_discussions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_health_validation_rules ON public.lms_health_validation_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_resource_versions ON public.lms_resource_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_student_preferences ON public.lms_student_preferences FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_studio_settings ON public.lms_studio_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lms_teacher_assignments ON public.lms_teacher_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_location_device_assignment_history ON public.location_device_assignment_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_location_device_assignments ON public.location_device_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_lookup_usage_registry ON public.lookup_usage_registry FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_module_requests ON public.module_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_notice_audit_logs ON public.notice_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_notice_categories ON public.notice_categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_notice_recipients ON public.notice_recipients FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_notices ON public.notices FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_onboarding_activities ON public.onboarding_activities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_onboarding_templates ON public.onboarding_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_audit_logs ON public.payment_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_bank_transactions ON public.payment_bank_transactions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_bridge_custom_parsers ON public.payment_bridge_custom_parsers FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_bridge_devices ON public.payment_bridge_devices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_bridge_monitored_apps ON public.payment_bridge_monitored_apps FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_bridge_settings ON public.payment_bridge_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_candidate_matches ON public.payment_candidate_matches FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_intents ON public.payment_intents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_manual_reviews ON public.payment_manual_reviews FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_notification_events ON public.payment_notification_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_reconciliation_runs ON public.payment_reconciliation_runs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_refunds ON public.payment_refunds FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_sync_logs ON public.payment_sync_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_transactions ON public.payment_transactions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_payment_unmatched_transactions ON public.payment_unmatched_transactions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_permission_requests ON public.permission_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_question_bank_history ON public.question_bank_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_question_bank_import_jobs ON public.question_bank_import_jobs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_question_bank_usage ON public.question_bank_usage FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_question_bank_versions ON public.question_bank_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_approval_actions ON public.ra_approval_actions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_assessment_type_configs ON public.ra_assessment_type_configs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_assessments ON public.ra_assessments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_document_job_items ON public.ra_document_job_items FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_document_jobs ON public.ra_document_jobs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_evaluator_assignments ON public.ra_evaluator_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_generated_documents ON public.ra_generated_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_mark_change_history ON public.ra_mark_change_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_moderation_workflows ON public.ra_moderation_workflows FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_module_settings ON public.ra_module_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_notification_rules ON public.ra_notification_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_publication_batches ON public.ra_publication_batches FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_remedial_assignments ON public.ra_remedial_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_remedial_programs ON public.ra_remedial_programs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_report_template_versions ON public.ra_report_template_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_report_templates ON public.ra_report_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_revaluation_requests ON public.ra_revaluation_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_role_scopes ON public.ra_role_scopes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_student_marks ON public.ra_student_marks FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_student_result_versions ON public.ra_student_result_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_student_results ON public.ra_student_results FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_template_approvals ON public.ra_template_approvals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_template_assignments ON public.ra_template_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_template_reusable_blocks ON public.ra_template_reusable_blocks FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_template_theme_versions ON public.ra_template_theme_versions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_template_themes ON public.ra_template_themes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_ra_weightage_rules ON public.ra_weightage_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_recipient_xp_wallets ON public.recipient_xp_wallets FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_room_assignments ON public.room_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_room_equipment ON public.room_equipment FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_rooms ON public.rooms FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_safety_drills ON public.safety_drills FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_safety_incidents ON public.safety_incidents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_safety_inspections ON public.safety_inspections FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_schedule_event_types ON public.schedule_event_types FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_schedules ON public.schedules FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_institute_domains ON public.institute_domains FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_institute_payment_configs ON public.institute_payment_configs FOR SELECT TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_read_institute_storage_usage ON public.institute_storage_usage FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_institute_subscriptions ON public.institute_subscriptions FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_institute_usage_metrics ON public.institute_usage_metrics FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_institutes ON public.institutes FOR SELECT TO authenticated USING ((id = public.get_user_institute_id()));

CREATE POLICY tenant_read_section_subject_teachers ON public.section_subject_teachers FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_automation_rules ON public.sms_gateway_automation_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_device_heartbeats ON public.sms_gateway_device_heartbeats FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_events ON public.sms_gateway_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_messages ON public.sms_gateway_messages FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_rule_executions ON public.sms_gateway_rule_executions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_settings ON public.sms_gateway_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_sims ON public.sms_gateway_sims FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sms_gateway_templates ON public.sms_gateway_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_booking_approvals ON public.space_booking_approvals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_booking_blackout_dates ON public.space_booking_blackout_dates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_booking_recurring_series ON public.space_booking_recurring_series FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_booking_settings ON public.space_booking_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_booking_status_history ON public.space_booking_status_history FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_space_bookings ON public.space_bookings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_blockers ON public.sprint_blockers FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_daily_capacities ON public.sprint_daily_capacities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_member_availability ON public.sprint_member_availability FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_member_capacities ON public.sprint_member_capacities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_members ON public.sprint_members FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_retrospective_comments ON public.sprint_retrospective_comments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_retrospective_templates ON public.sprint_retrospective_templates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_retrospectives ON public.sprint_retrospectives FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_team_capacities ON public.sprint_team_capacities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_sprint_workload_reassignments ON public.sprint_workload_reassignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_staff_salary_advances ON public.staff_salary_advances FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_class_assignments ON public.student_class_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_audit_logs ON public.student_fee_audit_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_concessions ON public.student_fee_concessions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_invoices ON public.student_fee_invoices FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_payments ON public.student_fee_payments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_penalties ON public.student_fee_penalties FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_refunds ON public.student_fee_refunds FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_schedule_rules ON public.student_fee_schedule_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_schedule_runs ON public.student_fee_schedule_runs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_fee_structures ON public.student_fee_structures FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_learning_bookmarks ON public.student_learning_bookmarks FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_learning_notes ON public.student_learning_notes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_resource_progress ON public.student_resource_progress FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_study_plan_tasks ON public.student_study_plan_tasks FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_study_plans ON public.student_study_plans FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_subject_enrollments ON public.student_subject_enrollments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_topic_practice_attempts ON public.student_topic_practice_attempts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_transport_alert_preferences ON public.student_transport_alert_preferences FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_transport_availability ON public.student_transport_availability FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_transport_change_requests ON public.student_transport_change_requests FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_student_trip_logs ON public.student_trip_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_study_assistant_conversations ON public.study_assistant_conversations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_study_assistant_messages ON public.study_assistant_messages FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_study_materials ON public.study_materials FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_subjects ON public.subjects FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_subscription_invoices ON public.subscription_invoices FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_subscription_payments ON public.subscription_payments FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_system_configurations ON public.system_configurations FOR SELECT TO authenticated USING ((institute_id = COALESCE(public.fn_current_institute_id(), public.get_user_institute_id(auth.uid()))));

CREATE POLICY tenant_read_timetable ON public.timetable FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_transport_route_stops ON public.transport_route_stops FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_transport_routes ON public.transport_routes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_trip_stop_logs ON public.trip_stop_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_categories ON public.vehicle_categories FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_documents ON public.vehicle_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_fuel_logs ON public.vehicle_fuel_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_insurance_fitness ON public.vehicle_insurance_fitness FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_live_alerts ON public.vehicle_live_alerts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_location_logs ON public.vehicle_location_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_vehicle_trips ON public.vehicle_trips FOR SELECT TO authenticated USING ((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)));

CREATE POLICY tenant_read_visitor_access_attempts ON public.visitor_access_attempts FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_access_events ON public.visitor_access_events FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_access_locations ON public.visitor_access_locations FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_activity_logs ON public.visitor_activity_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_appointments ON public.visitor_appointments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_documents ON public.visitor_documents FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_gate_passes ON public.visitor_gate_passes FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_profiles ON public.visitor_profiles FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_restrictions ON public.visitor_restrictions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_visitor_visits ON public.visitor_visits FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_boards ON public.work_boards FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_item_activity_logs ON public.work_item_activity_logs FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_items ON public.work_items FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_saved_views ON public.work_saved_views FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_sprints ON public.work_sprints FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_team_activities ON public.work_team_activities FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_team_members ON public.work_team_members FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_work_teams ON public.work_teams FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_appeals ON public.xp_appeals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_approval_records ON public.xp_approval_records FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_competition_participants ON public.xp_competition_participants FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_competition_submissions ON public.xp_competition_submissions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_competition_teams ON public.xp_competition_teams FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_competitions ON public.xp_competitions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goal_assignments ON public.xp_goal_assignments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goal_comments ON public.xp_goal_comments FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goal_key_results ON public.xp_goal_key_results FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goal_milestones ON public.xp_goal_milestones FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goal_progress_updates ON public.xp_goal_progress_updates FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_goals ON public.xp_goals FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_leaderboard_snapshots ON public.xp_leaderboard_snapshots FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_levels ON public.xp_levels FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_module_settings ON public.xp_module_settings FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_reward_redemptions ON public.xp_reward_redemptions FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_rewards ON public.xp_rewards FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_read_xp_rules ON public.xp_rules FOR SELECT TO authenticated USING ((institute_id = public.get_user_institute_id()));

CREATE POLICY tenant_staff_access_attendance ON public.attendance TO authenticated USING (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text]))))))) WITH CHECK (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text])))))));

CREATE POLICY tenant_staff_access_exam_submissions ON public.exam_submissions TO authenticated USING (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text]))))))) WITH CHECK (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text])))))));

CREATE POLICY tenant_staff_access_homework_submissions ON public.homework_submissions TO authenticated USING (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text]))))))) WITH CHECK (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text])))))));

CREATE POLICY tenant_staff_access_leave_applications ON public.leave_applications TO authenticated USING (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text]))))))) WITH CHECK (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text])))))));

CREATE POLICY tenant_staff_access_results ON public.results TO authenticated USING (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text]))))))) WITH CHECK (((institute_id = ( SELECT p.institute_id
   FROM public.profiles p
  WHERE (p.id = auth.uid())
 LIMIT 1)) AND (EXISTS ( SELECT 1
   FROM public.profiles p
  WHERE ((p.id = auth.uid()) AND (p.role = ANY (ARRAY['teacher'::text, 'admin'::text, 'student_admin'::text, 'teacher_admin'::text, 'principal'::text, 'director'::text])))))));

CREATE POLICY update_own_library_borrow ON public.library_borrows FOR UPDATE USING ((auth.uid() = student_id));

CREATE POLICY update_own_salary_advances ON public.salary_advances FOR UPDATE USING ((auth.uid() = teacher_id));

CREATE POLICY view_messages ON public.messages FOR SELECT USING (((auth.uid() = sender_id) OR (auth.uid() = receiver_id) OR ((group_id IS NOT NULL) AND (EXISTS ( SELECT 1
   FROM public.group_members gm
  WHERE ((gm.group_id = messages.group_id) AND (gm.member_id = auth.uid())))))));

CREATE POLICY view_own_submissions ON public.homework_submissions FOR SELECT USING ((auth.uid() = student_id));

-- Storage Object Policies
DO $$
BEGIN
    IF to_regclass('storage.objects') IS NOT NULL THEN
        DROP POLICY IF EXISTS "Public Access for AI Chat Attachments" ON storage.objects;
        CREATE POLICY "Public Access for AI Chat Attachments" ON storage.objects FOR SELECT TO public USING ((bucket_id = 'ai-chat-attachments'::text));
        DROP POLICY IF EXISTS "Public Read Access to recordings" ON storage.objects;
        CREATE POLICY "Public Read Access to recordings" ON storage.objects FOR SELECT TO public USING ((bucket_id = 'live-class-recordings'::text));
        DROP POLICY IF EXISTS "Teacher Insert Access to recordings" ON storage.objects;
        CREATE POLICY "Teacher Insert Access to recordings" ON storage.objects FOR INSERT TO authenticated WITH CHECK (((bucket_id = 'live-class-recordings'::text) AND (EXISTS ( SELECT 1
   FROM profiles
  WHERE ((profiles.id = auth.uid()) AND (profiles.role = 'teacher'::text))))));
    END IF;
END $$;

-- Supabase Role Privileges (Hardened Baseline)
GRANT USAGE ON SCHEMA public TO postgres, authenticated, service_role, supabase_admin;
GRANT ALL ON ALL TABLES IN SCHEMA public TO postgres, service_role, supabase_admin;
GRANT ALL ON ALL SEQUENCES IN SCHEMA public TO postgres, service_role, supabase_admin;
GRANT ALL ON ALL FUNCTIONS IN SCHEMA public TO postgres, service_role, supabase_admin;
GRANT SELECT ON ALL TABLES IN SCHEMA public TO authenticated;
GRANT USAGE, SELECT ON ALL SEQUENCES IN SCHEMA public TO authenticated;
REVOKE ALL ON ALL TABLES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL SEQUENCES IN SCHEMA public FROM anon;
REVOKE ALL ON ALL FUNCTIONS IN SCHEMA public FROM PUBLIC, anon, authenticated;
COMMIT;
