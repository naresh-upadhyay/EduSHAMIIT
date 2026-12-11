-- ============================================================================
-- EduSHAMIIT Consolidated Baseline Migration
-- ============================================================================
SET statement_timeout = 0;
SET lock_timeout = 0;
SET client_encoding = 'UTF8';
SET standard_conforming_strings = on;
SET check_function_bodies = false;
SET search_path TO public, auth, extensions, storage;

-- Constraints (929), Foreign Keys (2362), Indexes (1457)

BEGIN;

ALTER TABLE ONLY public.academic_classes
    ADD CONSTRAINT academic_classes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.academic_rooms
    ADD CONSTRAINT academic_rooms_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.academic_subjects
    ADD CONSTRAINT academic_subjects_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.achievements
    ADD CONSTRAINT achievements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.agreement_acceptances
    ADD CONSTRAINT agreement_acceptances_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.agreement_acceptances
    ADD CONSTRAINT agreement_acceptances_institute_id_version_id_key UNIQUE (institute_id, version_id);

ALTER TABLE ONLY public.agreement_versions
    ADD CONSTRAINT agreement_versions_agreement_id_version_number_key UNIQUE (agreement_id, version_number);

ALTER TABLE ONLY public.agreement_versions
    ADD CONSTRAINT agreement_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_attachments
    ADD CONSTRAINT ai_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_feedback
    ADD CONSTRAINT ai_feedback_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_insights
    ADD CONSTRAINT ai_insights_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_predictions
    ADD CONSTRAINT ai_predictions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_provider_configs
    ADD CONSTRAINT ai_provider_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_recommendations
    ADD CONSTRAINT ai_recommendations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_tool_executions
    ADD CONSTRAINT ai_tool_executions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ai_usage_logs
    ADD CONSTRAINT ai_usage_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.api_gateway_configs
    ADD CONSTRAINT api_gateway_configs_pkey PRIMARY KEY (path_prefix);

ALTER TABLE ONLY public.api_request_logs
    ADD CONSTRAINT api_request_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_audit_logs
    ADD CONSTRAINT attendance_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_settings
    ADD CONSTRAINT attendance_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_settings
    ADD CONSTRAINT attendance_settings_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.backup_records
    ADD CONSTRAINT backup_records_backup_code_key UNIQUE (backup_code);

ALTER TABLE ONLY public.backup_records
    ADD CONSTRAINT backup_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_uniq UNIQUE (blocker_id, blocked_id);

ALTER TABLE ONLY public.broadcast_analytics_snapshots
    ADD CONSTRAINT broadcast_analytics_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.broadcast_destinations
    ADD CONSTRAINT broadcast_destinations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.broadcast_health_snapshots
    ADD CONSTRAINT broadcast_health_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.broadcast_platform_accounts
    ADD CONSTRAINT broadcast_platform_accounts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.broadcast_settings
    ADD CONSTRAINT broadcast_settings_legacy_inst_num_key UNIQUE (legacy_inst_num);

ALTER TABLE ONLY public.broadcast_settings
    ADD CONSTRAINT broadcast_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.building_documents
    ADD CONSTRAINT building_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.building_inspections
    ADD CONSTRAINT building_inspections_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.bulk_operation_audit_logs
    ADD CONSTRAINT bulk_operation_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.bulk_operation_devices
    ADD CONSTRAINT bulk_operation_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.bulk_operation_schedules
    ADD CONSTRAINT bulk_operation_schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.bulk_operation_templates
    ADD CONSTRAINT bulk_operation_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.bulk_operations
    ADD CONSTRAINT bulk_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.calendar_members
    ADD CONSTRAINT calendar_members_calendar_id_user_id_key UNIQUE (calendar_id, user_id);

ALTER TABLE ONLY public.calendar_members
    ADD CONSTRAINT calendar_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.calendar_resources
    ADD CONSTRAINT calendar_resources_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.calendars
    ADD CONSTRAINT calendars_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_access_delegations
    ADD CONSTRAINT campus_device_access_delegations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_access_policies
    ADD CONSTRAINT campus_device_access_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_access_policies
    ADD CONSTRAINT campus_device_access_policies_policy_code_key UNIQUE (policy_code);

ALTER TABLE ONLY public.campus_device_access_policies
    ADD CONSTRAINT campus_device_access_policies_policy_name_key UNIQUE (policy_name);

ALTER TABLE ONLY public.campus_device_access_requests
    ADD CONSTRAINT campus_device_access_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_audit_logs
    ADD CONSTRAINT campus_device_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_energy_metrics
    ADD CONSTRAINT campus_device_energy_metrics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_role_permissions
    ADD CONSTRAINT campus_device_role_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_role_permissions
    ADD CONSTRAINT campus_device_role_permissions_role_id_resource_key UNIQUE (role_id, resource);

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_user_id_key UNIQUE (user_id);

ALTER TABLE ONLY public.campus_energy_daily_aggregates
    ADD CONSTRAINT campus_energy_daily_aggregates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_energy_meters
    ADD CONSTRAINT campus_energy_meters_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_energy_optimizations
    ADD CONSTRAINT campus_energy_optimizations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_energy_policies
    ADD CONSTRAINT campus_energy_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_energy_reports
    ADD CONSTRAINT campus_energy_reports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_energy_tariffs
    ADD CONSTRAINT campus_energy_tariffs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_facilities
    ADD CONSTRAINT campus_facilities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT campus_iot_gateways_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_utility_bills
    ADD CONSTRAINT campus_utility_bills_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campus_utility_readings
    ADD CONSTRAINT campus_utility_readings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.class_subject_assignments
    ADD CONSTRAINT class_subject_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.class_teacher_assignments
    ADD CONSTRAINT class_teacher_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_channel_configs
    ADD CONSTRAINT communication_channel_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_delivery_events
    ADD CONSTRAINT communication_delivery_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_delivery_rules
    ADD CONSTRAINT communication_delivery_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_message_attempts
    ADD CONSTRAINT communication_message_attempts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_queue_code_key UNIQUE (queue_code);

ALTER TABLE ONLY public.communication_queue_batches
    ADD CONSTRAINT communication_queue_batches_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_rate_limit_windows
    ADD CONSTRAINT communication_rate_limit_windows_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT communication_schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.communication_templates
    ADD CONSTRAINT communication_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.compliance_certificates
    ADD CONSTRAINT compliance_certificates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_automation_rules
    ADD CONSTRAINT contact_automation_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT contact_department_mappings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_enquiry_attachments
    ADD CONSTRAINT contact_enquiry_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_page_configs
    ADD CONSTRAINT contact_page_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_rate_limits
    ADD CONSTRAINT contact_rate_limits_pkey PRIMARY KEY (identifier_key);

ALTER TABLE ONLY public.contact_saved_views
    ADD CONSTRAINT contact_saved_views_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.contact_tracking_otps
    ADD CONSTRAINT contact_tracking_otps_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.content_distributions
    ADD CONSTRAINT content_distributions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.data_access_requests
    ADD CONSTRAINT data_access_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.data_access_requests
    ADD CONSTRAINT data_access_requests_request_code_key UNIQUE (request_code);

ALTER TABLE ONLY public.data_breach_incidents
    ADD CONSTRAINT data_breach_incidents_incident_code_key UNIQUE (incident_code);

ALTER TABLE ONLY public.data_breach_incidents
    ADD CONSTRAINT data_breach_incidents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.data_deletion_requests
    ADD CONSTRAINT data_deletion_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.data_deletion_requests
    ADD CONSTRAINT data_deletion_requests_request_code_key UNIQUE (request_code);

ALTER TABLE ONLY public.data_retention_policies
    ADD CONSTRAINT data_retention_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.data_retention_policies
    ADD CONSTRAINT data_retention_policies_policy_code_key UNIQUE (policy_code);

ALTER TABLE ONLY public.device_alerts
    ADD CONSTRAINT device_alerts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_automation_rules
    ADD CONSTRAINT device_automation_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_capabilities
    ADD CONSTRAINT device_capabilities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_categories
    ADD CONSTRAINT device_categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_commands
    ADD CONSTRAINT device_commands_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_diagnostic_results
    ADD CONSTRAINT device_diagnostic_results_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_diagnostic_sessions
    ADD CONSTRAINT device_diagnostic_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_group_audit_logs
    ADD CONSTRAINT device_group_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_group_members
    ADD CONSTRAINT device_group_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_group_operation_results
    ADD CONSTRAINT device_group_operation_results_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_group_operations
    ADD CONSTRAINT device_group_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_health_rules
    ADD CONSTRAINT device_health_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_health_snapshots
    ADD CONSTRAINT device_health_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_profile_deployments
    ADD CONSTRAINT device_profile_deployments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_profiles
    ADD CONSTRAINT device_profiles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_protocol_mappings
    ADD CONSTRAINT device_protocol_mappings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_recovery_operations
    ADD CONSTRAINT device_recovery_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_scene_actions
    ADD CONSTRAINT device_scene_actions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_scene_executions
    ADD CONSTRAINT device_scene_executions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_scenes
    ADD CONSTRAINT device_scenes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_schedule_executions
    ADD CONSTRAINT device_schedule_executions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_schedule_timeline_events
    ADD CONSTRAINT device_schedule_timeline_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_schedules
    ADD CONSTRAINT device_schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_telemetry
    ADD CONSTRAINT device_telemetry_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_type_capabilities
    ADD CONSTRAINT device_type_capabilities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.device_types
    ADD CONSTRAINT device_types_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_activity_logs
    ADD CONSTRAINT document_activity_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_approvals
    ADD CONSTRAINT document_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_favorites
    ADD CONSTRAINT document_favorites_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_folders
    ADD CONSTRAINT document_folders_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_recent_activity
    ADD CONSTRAINT document_recent_activity_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_requests
    ADD CONSTRAINT document_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_shares
    ADD CONSTRAINT document_shares_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.driver_documents
    ADD CONSTRAINT driver_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_driver_id_key UNIQUE (driver_id);

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.driver_training
    ADD CONSTRAINT driver_training_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.driver_violations
    ADD CONSTRAINT driver_violations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_profile_id_key UNIQUE (profile_id);

ALTER TABLE ONLY public.emergency_alerts
    ADD CONSTRAINT emergency_alerts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.emergency_contacts
    ADD CONSTRAINT emergency_contacts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_audit_dashboard_metrics
    ADD CONSTRAINT enterprise_audit_dashboard_metrics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_audit_logs
    ADD CONSTRAINT enterprise_audit_logs_event_id_key UNIQUE (event_id);

ALTER TABLE ONLY public.enterprise_audit_logs
    ADD CONSTRAINT enterprise_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_audit_reports
    ADD CONSTRAINT enterprise_audit_reports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_audit_retention_policies
    ADD CONSTRAINT enterprise_audit_retention_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_data_operations
    ADD CONSTRAINT enterprise_data_operations_operation_id_key UNIQUE (operation_id);

ALTER TABLE ONLY public.enterprise_data_operations
    ADD CONSTRAINT enterprise_data_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_data_templates
    ADD CONSTRAINT enterprise_data_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_import_export_metrics
    ADD CONSTRAINT enterprise_import_export_metrics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_import_export_metrics
    ADD CONSTRAINT enterprise_import_export_metrics_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.enterprise_mapping_profiles
    ADD CONSTRAINT enterprise_mapping_profiles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.enterprise_scheduled_exports
    ADD CONSTRAINT enterprise_scheduled_exports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_institute_id_event_id_student_id_key UNIQUE (institute_id, event_id, student_id);

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_activity_logs
    ADD CONSTRAINT exam_activity_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_announcement_id_candidate_id_key UNIQUE (announcement_id, candidate_id);

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_announcements
    ADD CONSTRAINT exam_announcements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_grading_details
    ADD CONSTRAINT exam_grading_details_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_grading_schemes
    ADD CONSTRAINT exam_grading_schemes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_instructions
    ADD CONSTRAINT exam_instructions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_exam_id_key UNIQUE (exam_id);

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_paper_blueprints
    ADD CONSTRAINT exam_paper_blueprints_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_paper_versions
    ADD CONSTRAINT exam_paper_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_prestart_sessions
    ADD CONSTRAINT exam_prestart_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_sections
    ADD CONSTRAINT exam_sections_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.fees
    ADD CONSTRAINT fees_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.finance_budgets
    ADD CONSTRAINT finance_budgets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.finance_manual_entries
    ADD CONSTRAINT finance_manual_entries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_device_id_key UNIQUE (device_id);

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_group_id_member_id_key UNIQUE (group_id, member_id);

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.groups
    ADD CONSTRAINT groups_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_billing_schedules
    ADD CONSTRAINT hostel_billing_schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_campuses
    ADD CONSTRAINT hostel_campuses_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaint_assignments
    ADD CONSTRAINT hostel_complaint_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaint_comments
    ADD CONSTRAINT hostel_complaint_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaint_feedback
    ADD CONSTRAINT hostel_complaint_feedback_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaint_sla_rules
    ADD CONSTRAINT hostel_complaint_sla_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaint_status_history
    ADD CONSTRAINT hostel_complaint_status_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_concessions
    ADD CONSTRAINT hostel_concessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_fee_ledger
    ADD CONSTRAINT hostel_fee_ledger_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_fee_plan_heads
    ADD CONSTRAINT hostel_fee_plan_heads_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_gate_passes
    ADD CONSTRAINT hostel_gate_passes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_invoice_items
    ADD CONSTRAINT hostel_invoice_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_leave_outing_approvals
    ADD CONSTRAINT hostel_leave_outing_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_leave_outing_settings
    ADD CONSTRAINT hostel_leave_outing_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_mess_attendance
    ADD CONSTRAINT hostel_mess_attendance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_mess_dietary_profiles
    ADD CONSTRAINT hostel_mess_dietary_profiles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_mess_menus
    ADD CONSTRAINT hostel_mess_menus_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_mess_rebates
    ADD CONSTRAINT hostel_mess_rebates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_night_attendance_sessions
    ADD CONSTRAINT hostel_night_attendance_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_penalties
    ADD CONSTRAINT hostel_penalties_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_security_deposits
    ADD CONSTRAINT hostel_security_deposits_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_staff_activities
    ADD CONSTRAINT hostel_staff_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_staff_assignment_areas
    ADD CONSTRAINT hostel_staff_assignment_areas_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_student_accounts
    ADD CONSTRAINT hostel_student_accounts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_student_activities
    ADD CONSTRAINT hostel_student_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_student_fee_heads
    ADD CONSTRAINT hostel_student_fee_heads_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hostel_visitors
    ADD CONSTRAINT hostel_visitors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_document_access
    ADD CONSTRAINT hr_document_access_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_document_activity
    ADD CONSTRAINT hr_document_activity_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_document_categories
    ADD CONSTRAINT hr_document_categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT hr_document_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_document_versions
    ADD CONSTRAINT hr_document_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policy_acknowledgements
    ADD CONSTRAINT hr_policy_acknowledgements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policy_approvals
    ADD CONSTRAINT hr_policy_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policy_attachments
    ADD CONSTRAINT hr_policy_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policy_audience
    ADD CONSTRAINT hr_policy_audience_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_policy_versions
    ADD CONSTRAINT hr_policy_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_activity
    ADD CONSTRAINT hr_training_activity_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_attendance
    ADD CONSTRAINT hr_training_attendance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_categories
    ADD CONSTRAINT hr_training_categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_certificates
    ADD CONSTRAINT hr_training_certificates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_enrollments
    ADD CONSTRAINT hr_training_enrollments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_feedback
    ADD CONSTRAINT hr_training_feedback_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_learning_path_courses
    ADD CONSTRAINT hr_training_learning_path_courses_pkey PRIMARY KEY (learning_path_id, program_id);

ALTER TABLE ONLY public.hr_training_learning_paths
    ADD CONSTRAINT hr_training_learning_paths_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_materials
    ADD CONSTRAINT hr_training_materials_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_programs
    ADD CONSTRAINT hr_training_programs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_sessions
    ADD CONSTRAINT hr_training_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.hr_training_skill_gaps
    ADD CONSTRAINT hr_training_skill_gaps_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.infra_alerts
    ADD CONSTRAINT infra_alerts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.infra_institute_metrics
    ADD CONSTRAINT infra_institute_metrics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.infra_servers
    ADD CONSTRAINT infra_servers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.infra_services
    ADD CONSTRAINT infra_services_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institution_payment_settings
    ADD CONSTRAINT institution_payment_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institution_xp_wallets
    ADD CONSTRAINT institution_xp_wallets_pkey PRIMARY KEY (institute_id);

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_items
    ADD CONSTRAINT inventory_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_purchase_order_items
    ADD CONSTRAINT inventory_purchase_order_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_sales_order_items
    ADD CONSTRAINT inventory_sales_order_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT inventory_sales_orders_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_stock_balances
    ADD CONSTRAINT inventory_stock_balances_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_stores
    ADD CONSTRAINT inventory_stores_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.inventory_suppliers
    ADD CONSTRAINT inventory_suppliers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_certificates
    ADD CONSTRAINT iot_certificates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_control_log
    ADD CONSTRAINT iot_control_log_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_device_states
    ADD CONSTRAINT iot_device_states_pkey PRIMARY KEY (device_id);

ALTER TABLE ONLY public.iot_devices
    ADD CONSTRAINT iot_devices_device_id_key UNIQUE (device_id);

ALTER TABLE ONLY public.iot_devices
    ADD CONSTRAINT iot_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_discovered_devices
    ADD CONSTRAINT iot_discovered_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_gateway_operations
    ADD CONSTRAINT iot_gateway_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_integration_logs
    ADD CONSTRAINT iot_integration_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_integrations
    ADD CONSTRAINT iot_integrations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_protocols
    ADD CONSTRAINT iot_protocols_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_scheduled_actions
    ADD CONSTRAINT iot_scheduled_actions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.iot_webhooks
    ADD CONSTRAINT iot_webhooks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.it_support_ticket_attachments
    ADD CONSTRAINT it_support_ticket_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.it_support_ticket_messages
    ADD CONSTRAINT it_support_ticket_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_ticket_code_key UNIQUE (ticket_code);

ALTER TABLE ONLY public.knowledge_base
    ADD CONSTRAINT knowledge_base_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.leave_audit_logs
    ADD CONSTRAINT leave_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.leave_balances
    ADD CONSTRAINT leave_balances_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.leave_types
    ADD CONSTRAINT leave_types_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_book_interactions
    ADD CONSTRAINT library_book_interactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_book_reviews
    ADD CONSTRAINT library_book_reviews_book_id_user_id_key UNIQUE (book_id, user_id);

ALTER TABLE ONLY public.library_book_reviews
    ADD CONSTRAINT library_book_reviews_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_perm_book_user_inst_key UNIQUE (book_id, user_id, institute_id);

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_digital_files
    ADD CONSTRAINT library_digital_files_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_fines
    ADD CONSTRAINT library_fines_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_member_audits
    ADD CONSTRAINT library_member_audits_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_reading_progress
    ADD CONSTRAINT library_reading_progress_book_id_user_id_media_type_key UNIQUE (book_id, user_id, media_type);

ALTER TABLE ONLY public.library_reading_progress
    ADD CONSTRAINT library_reading_progress_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_request_attachments
    ADD CONSTRAINT library_request_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_request_comments
    ADD CONSTRAINT library_request_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_request_status_history
    ADD CONSTRAINT library_request_status_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_broadcasts
    ADD CONSTRAINT live_broadcasts_broadcast_code_key UNIQUE (broadcast_code);

ALTER TABLE ONLY public.live_broadcasts
    ADD CONSTRAINT live_broadcasts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_agent_profiles
    ADD CONSTRAINT live_chat_agent_profiles_pkey PRIMARY KEY (profile_id);

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_attachments
    ADD CONSTRAINT live_chat_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_automation_logs
    ADD CONSTRAINT live_chat_automation_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_automation_rules
    ADD CONSTRAINT live_chat_automation_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_configs
    ADD CONSTRAINT live_chat_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_reference_number_key UNIQUE (reference_number);

ALTER TABLE ONLY public.live_chat_messages
    ADD CONSTRAINT live_chat_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_team_members
    ADD CONSTRAINT live_chat_team_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_teams
    ADD CONSTRAINT live_chat_teams_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_visitors
    ADD CONSTRAINT live_chat_visitors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_chat_visitors
    ADD CONSTRAINT live_chat_visitors_session_token_key UNIQUE (session_token);

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_breakout_participants
    ADD CONSTRAINT live_class_breakout_participants_breakout_room_id_user_id_key UNIQUE (breakout_room_id, user_id);

ALTER TABLE ONLY public.live_class_breakout_participants
    ADD CONSTRAINT live_class_breakout_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_breakout_rooms
    ADD CONSTRAINT live_class_breakout_rooms_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_chapters
    ADD CONSTRAINT live_class_chapters_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_connection_segments
    ADD CONSTRAINT live_class_connection_segments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_guest_invitations
    ADD CONSTRAINT live_class_guest_invitations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_guest_participants
    ADD CONSTRAINT live_class_guest_participants_guest_reference_key UNIQUE (guest_reference);

ALTER TABLE ONLY public.live_class_guest_participants
    ADD CONSTRAINT live_class_guest_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_guest_requests
    ADD CONSTRAINT live_class_guest_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_pkey PRIMARY KEY (live_class_id, user_id);

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_live_class_id_user_id_key UNIQUE (live_class_id, user_id);

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_poll_responses
    ADD CONSTRAINT live_class_poll_responses_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_polls
    ADD CONSTRAINT live_class_polls_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_question_votes
    ADD CONSTRAINT live_class_question_votes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_questions
    ADD CONSTRAINT live_class_questions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_pkey PRIMARY KEY (live_class_id, user_id);

ALTER TABLE ONLY public.live_class_recent_codes
    ADD CONSTRAINT live_class_recent_codes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_recording_events
    ADD CONSTRAINT live_class_recording_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_recording_settings
    ADD CONSTRAINT live_class_recording_settings_pkey PRIMARY KEY (institute_id);

ALTER TABLE ONLY public.live_class_recording_shares
    ADD CONSTRAINT live_class_recording_shares_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_resources
    ADD CONSTRAINT live_class_resources_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_settings
    ADD CONSTRAINT live_class_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_class_settings
    ADD CONSTRAINT live_class_settings_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_certificate_number_key UNIQUE (certificate_number);

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_verification_token_key UNIQUE (verification_token);

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_institute_id_issue_key_key UNIQUE (institute_id, issue_key);

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_course_id_student_id_key UNIQUE (course_id, student_id);

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_course_versions
    ADD CONSTRAINT lms_course_versions_course_id_version_number_key UNIQUE (course_id, version_number);

ALTER TABLE ONLY public.lms_course_versions
    ADD CONSTRAINT lms_course_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_discussion_reactions
    ADD CONSTRAINT lms_discussion_reactions_discussion_id_user_id_reaction_typ_key UNIQUE (discussion_id, user_id, reaction_type);

ALTER TABLE ONLY public.lms_discussion_reactions
    ADD CONSTRAINT lms_discussion_reactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_health_validation_rules
    ADD CONSTRAINT lms_health_validation_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_health_validation_rules
    ADD CONSTRAINT lms_health_validation_rules_institute_id_rule_code_key UNIQUE (institute_id, rule_code);

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_resource_id_version_number_key UNIQUE (resource_id, version_number);

ALTER TABLE ONLY public.lms_student_preferences
    ADD CONSTRAINT lms_student_preferences_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lms_student_preferences
    ADD CONSTRAINT lms_student_preferences_institute_id_student_id_key UNIQUE (institute_id, student_id);

ALTER TABLE ONLY public.lms_studio_settings
    ADD CONSTRAINT lms_studio_settings_pkey PRIMARY KEY (institute_id);

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lookup_keys
    ADD CONSTRAINT lookup_keys_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lookup_usage_registry
    ADD CONSTRAINT lookup_usage_registry_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.maintenance_parts_consumed
    ADD CONSTRAINT maintenance_parts_consumed_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.maintenance_status_history
    ADD CONSTRAINT maintenance_status_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.maintenance_vendors
    ADD CONSTRAINT maintenance_vendors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.module_categories
    ADD CONSTRAINT module_categories_pkey PRIMARY KEY (name);

ALTER TABLE ONLY public.module_requests
    ADD CONSTRAINT module_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.modules
    ADD CONSTRAINT modules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notice_audit_logs
    ADD CONSTRAINT notice_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notice_categories
    ADD CONSTRAINT notice_categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notice_recipients
    ADD CONSTRAINT notice_recipients_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_institute_id_notice_id_student_id_key UNIQUE (institute_id, notice_id, student_id);

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.onboarding_activities
    ADD CONSTRAINT onboarding_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.onboarding_documents
    ADD CONSTRAINT onboarding_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.onboarding_tasks
    ADD CONSTRAINT onboarding_tasks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.onboarding_templates
    ADD CONSTRAINT onboarding_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.password_resets
    ADD CONSTRAINT password_resets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_audit_logs
    ADD CONSTRAINT payment_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bank_transactions
    ADD CONSTRAINT payment_bank_transactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_custom_parsers
    ADD CONSTRAINT payment_bridge_custom_parsers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_device_credentials
    ADD CONSTRAINT payment_bridge_device_credentials_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_device_heartbeats
    ADD CONSTRAINT payment_bridge_device_heartbeats_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_devices
    ADD CONSTRAINT payment_bridge_devices_device_id_key UNIQUE (device_id);

ALTER TABLE ONLY public.payment_bridge_devices
    ADD CONSTRAINT payment_bridge_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_monitored_apps
    ADD CONSTRAINT payment_bridge_monitored_apps_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_settings
    ADD CONSTRAINT payment_bridge_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_bridge_settings
    ADD CONSTRAINT payment_bridge_settings_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.payment_candidate_matches
    ADD CONSTRAINT payment_candidate_matches_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_intents
    ADD CONSTRAINT payment_intents_intent_reference_key UNIQUE (intent_reference);

ALTER TABLE ONLY public.payment_intents
    ADD CONSTRAINT payment_intents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_notification_duplicates
    ADD CONSTRAINT payment_notification_duplicates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_event_uuid_key UNIQUE (event_uuid);

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_notification_processing_logs
    ADD CONSTRAINT payment_notification_processing_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_reconciliation_matches
    ADD CONSTRAINT payment_reconciliation_matches_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_reconciliation_runs
    ADD CONSTRAINT payment_reconciliation_runs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_refund_reference_key UNIQUE (refund_reference);

ALTER TABLE ONLY public.payment_sync_logs
    ADD CONSTRAINT payment_sync_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payment_unmatched_transactions
    ADD CONSTRAINT payment_unmatched_transactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.permission_requests
    ADD CONSTRAINT permission_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_admin_sessions
    ADD CONSTRAINT platform_admin_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_admin_sessions
    ADD CONSTRAINT platform_admin_sessions_token_jti_key UNIQUE (token_jti);

ALTER TABLE ONLY public.platform_ai_conversations
    ADD CONSTRAINT platform_ai_conversations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_ai_messages
    ADD CONSTRAINT platform_ai_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_announcements
    ADD CONSTRAINT platform_announcements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_audit_logs
    ADD CONSTRAINT platform_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_backup_policies
    ADD CONSTRAINT platform_backup_policies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_backup_policies
    ADD CONSTRAINT platform_backup_policies_policy_name_key UNIQUE (policy_name);

ALTER TABLE ONLY public.platform_calendar_comments
    ADD CONSTRAINT platform_calendar_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_calendars
    ADD CONSTRAINT platform_calendars_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_compliance_reminders
    ADD CONSTRAINT platform_compliance_reminders_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_compliance_ropa
    ADD CONSTRAINT platform_compliance_ropa_activity_code_key UNIQUE (activity_code);

ALTER TABLE ONLY public.platform_compliance_ropa
    ADD CONSTRAINT platform_compliance_ropa_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_compliance_settings
    ADD CONSTRAINT platform_compliance_settings_pkey PRIMARY KEY (setting_key);

ALTER TABLE ONLY public.platform_compliance_subprocessors
    ADD CONSTRAINT platform_compliance_subprocessors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_login_history
    ADD CONSTRAINT platform_login_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_lookup_keys
    ADD CONSTRAINT platform_lookup_keys_key_code_key UNIQUE (key_code);

ALTER TABLE ONLY public.platform_lookup_keys
    ADD CONSTRAINT platform_lookup_keys_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_lookup_values
    ADD CONSTRAINT platform_lookup_values_lookup_key_id_value_code_key UNIQUE (lookup_key_id, value_code);

ALTER TABLE ONLY public.platform_lookup_values
    ADD CONSTRAINT platform_lookup_values_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_message_participants
    ADD CONSTRAINT platform_message_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_message_participants
    ADD CONSTRAINT platform_message_participants_thread_id_platform_user_id_key UNIQUE (thread_id, platform_user_id);

ALTER TABLE ONLY public.platform_message_threads
    ADD CONSTRAINT platform_message_threads_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_messages
    ADD CONSTRAINT platform_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_notification_deliveries
    ADD CONSTRAINT platform_notification_deliveries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_notification_templates
    ADD CONSTRAINT platform_notification_templates_code_key UNIQUE (code);

ALTER TABLE ONLY public.platform_notification_templates
    ADD CONSTRAINT platform_notification_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_notifications
    ADD CONSTRAINT platform_notifications_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_permissions
    ADD CONSTRAINT platform_permissions_permission_key_key UNIQUE (permission_key);

ALTER TABLE ONLY public.platform_permissions
    ADD CONSTRAINT platform_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_retention_executions
    ADD CONSTRAINT platform_retention_executions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_role_change_history
    ADD CONSTRAINT platform_role_change_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_role_permission_drafts
    ADD CONSTRAINT platform_role_permission_drafts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_role_permission_drafts
    ADD CONSTRAINT platform_role_permission_drafts_role_id_permission_key_key UNIQUE (role_id, permission_key);

ALTER TABLE ONLY public.platform_role_permissions
    ADD CONSTRAINT platform_role_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_role_permissions
    ADD CONSTRAINT platform_role_permissions_role_id_permission_key_key UNIQUE (role_id, permission_key);

ALTER TABLE ONLY public.platform_role_versions
    ADD CONSTRAINT platform_role_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_roles
    ADD CONSTRAINT platform_roles_code_key UNIQUE (code);

ALTER TABLE ONLY public.platform_roles
    ADD CONSTRAINT platform_roles_name_key UNIQUE (name);

ALTER TABLE ONLY public.platform_roles
    ADD CONSTRAINT platform_roles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_setting_versions
    ADD CONSTRAINT platform_setting_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_settings
    ADD CONSTRAINT platform_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_settings
    ADD CONSTRAINT platform_settings_setting_key_key UNIQUE (setting_key);

ALTER TABLE ONLY public.platform_system_alerts
    ADD CONSTRAINT platform_system_alerts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_system_health
    ADD CONSTRAINT platform_system_health_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_ticket_internal_notes
    ADD CONSTRAINT platform_ticket_internal_notes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_user_documents
    ADD CONSTRAINT platform_user_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_user_permission_overrides
    ADD CONSTRAINT platform_user_permission_overrides_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_user_permission_overrides
    ADD CONSTRAINT platform_user_permission_overrides_user_id_permission_key_key UNIQUE (user_id, permission_key);

ALTER TABLE ONLY public.platform_user_roles
    ADD CONSTRAINT platform_user_roles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_user_roles
    ADD CONSTRAINT platform_user_roles_platform_user_id_role_id_key UNIQUE (platform_user_id, role_id);

ALTER TABLE ONLY public.platform_user_institute_scopes
    ADD CONSTRAINT platform_user_institute_scopes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_user_institute_scopes
    ADD CONSTRAINT platform_user_inst_scopes_user_inst_key UNIQUE (platform_user_id, institute_id);

ALTER TABLE ONLY public.platform_users
    ADD CONSTRAINT platform_users_email_key UNIQUE (email);

ALTER TABLE ONLY public.platform_users
    ADD CONSTRAINT platform_users_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_vault_secrets
    ADD CONSTRAINT platform_vault_secrets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_vault_secrets
    ADD CONSTRAINT platform_vault_secrets_secret_name_key UNIQUE (secret_name);

ALTER TABLE ONLY public.platform_vault_versions
    ADD CONSTRAINT platform_vault_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_vault_versions
    ADD CONSTRAINT platform_vault_versions_secret_id_version_key UNIQUE (secret_id, version);

ALTER TABLE ONLY public.platform_work_boards
    ADD CONSTRAINT platform_work_boards_code_key UNIQUE (code);

ALTER TABLE ONLY public.platform_work_boards
    ADD CONSTRAINT platform_work_boards_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_work_checklists
    ADD CONSTRAINT platform_work_checklists_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_work_comments
    ADD CONSTRAINT platform_work_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_item_code_key UNIQUE (item_code);

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_work_sprints
    ADD CONSTRAINT platform_work_sprints_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.platform_work_team_members
    ADD CONSTRAINT platform_work_team_members_pkey PRIMARY KEY (team_id, platform_user_id);

ALTER TABLE ONLY public.platform_work_teams
    ADD CONSTRAINT platform_work_teams_name_key UNIQUE (name);

ALTER TABLE ONLY public.platform_work_teams
    ADD CONSTRAINT platform_work_teams_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_institute_id_user_id_key UNIQUE (institute_id, user_id);

ALTER TABLE ONLY public.question_bank_history
    ADD CONSTRAINT question_bank_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.question_bank_import_jobs
    ADD CONSTRAINT question_bank_import_jobs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.question_bank_usage
    ADD CONSTRAINT question_bank_usage_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.question_bank_versions
    ADD CONSTRAINT question_bank_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_approval_actions
    ADD CONSTRAINT ra_approval_actions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_institute_id_type_code_key UNIQUE (institute_id, type_code);

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_document_jobs
    ADD CONSTRAINT ra_document_jobs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_assessment_id_evaluator_id_key UNIQUE (assessment_id, evaluator_id);

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_moderation_workflows
    ADD CONSTRAINT ra_moderation_workflows_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_moderation_workflows
    ADD CONSTRAINT ra_moderation_workflows_institute_id_workflow_name_key UNIQUE (institute_id, workflow_name);

ALTER TABLE ONLY public.ra_module_settings
    ADD CONSTRAINT ra_module_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_module_settings
    ADD CONSTRAINT ra_module_settings_institute_id_academic_year_key UNIQUE (institute_id, academic_year);

ALTER TABLE ONLY public.ra_notification_rules
    ADD CONSTRAINT ra_notification_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_notification_rules
    ADD CONSTRAINT ra_notification_rules_institute_id_event_trigger_key UNIQUE (institute_id, event_trigger);

ALTER TABLE ONLY public.ra_publication_batches
    ADD CONSTRAINT ra_publication_batches_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_publication_batches
    ADD CONSTRAINT ra_publication_batches_institute_id_publication_code_key UNIQUE (institute_id, publication_code);

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_program_id_student_id_subject_name_key UNIQUE (program_id, student_id, subject_name);

ALTER TABLE ONLY public.ra_remedial_programs
    ADD CONSTRAINT ra_remedial_programs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_report_template_versions
    ADD CONSTRAINT ra_report_template_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_report_template_versions
    ADD CONSTRAINT ra_report_template_versions_template_id_version_no_key UNIQUE (template_id, version_no);

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_institute_id_request_no_key UNIQUE (institute_id, request_no);

ALTER TABLE ONLY public.ra_role_scopes
    ADD CONSTRAINT ra_role_scopes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_role_scopes
    ADD CONSTRAINT ra_role_scopes_institute_id_role_name_key UNIQUE (institute_id, role_name);

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_assessment_id_student_id_key UNIQUE (assessment_id, student_id);

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_result_id_version_no_key UNIQUE (result_id, version_no);

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_inst_student_year_term_key UNIQUE (institute_id, student_id, academic_year, term_code, assessment_type_code);

ALTER TABLE ONLY public.ra_template_approvals
    ADD CONSTRAINT ra_template_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_template_reusable_blocks
    ADD CONSTRAINT ra_template_reusable_blocks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_template_theme_versions
    ADD CONSTRAINT ra_template_theme_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_template_theme_versions
    ADD CONSTRAINT ra_template_theme_versions_theme_id_version_no_key UNIQUE (theme_id, version_no);

ALTER TABLE ONLY public.ra_template_themes
    ADD CONSTRAINT ra_template_themes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.ra_weightage_rules
    ADD CONSTRAINT ra_weightage_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rbac_permission_catalog
    ADD CONSTRAINT rbac_permission_catalog_permission_key_key UNIQUE (permission_key);

ALTER TABLE ONLY public.rbac_permission_catalog
    ADD CONSTRAINT rbac_permission_catalog_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rbac_role_permissions
    ADD CONSTRAINT rbac_role_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rbac_role_permissions
    ADD CONSTRAINT rbac_role_permissions_role_id_permission_key_is_draft_key UNIQUE (role_id, permission_key, is_draft);

ALTER TABLE ONLY public.rbac_role_versions
    ADD CONSTRAINT rbac_role_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_user_id_permission_key_key UNIQUE (user_id, permission_key);

ALTER TABLE ONLY public.recipient_xp_wallets
    ADD CONSTRAINT recipient_xp_wallets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recipient_xp_wallets
    ADD CONSTRAINT recipient_xp_wallets_institute_id_recipient_id_key UNIQUE (institute_id, recipient_id);

ALTER TABLE ONLY public.recruitment_activities
    ADD CONSTRAINT recruitment_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_applications
    ADD CONSTRAINT recruitment_applications_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_assessments
    ADD CONSTRAINT recruitment_assessments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_candidate_documents
    ADD CONSTRAINT recruitment_candidate_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_candidates
    ADD CONSTRAINT recruitment_candidates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_interview_feedback
    ADD CONSTRAINT recruitment_interview_feedback_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_interview_panel
    ADD CONSTRAINT recruitment_interview_panel_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT recruitment_jobs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_notes
    ADD CONSTRAINT recruitment_notes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.recruitment_stage_history
    ADD CONSTRAINT recruitment_stage_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.resource_bookings
    ADD CONSTRAINT resource_bookings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.room_assignments
    ADD CONSTRAINT room_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.safety_drills
    ADD CONSTRAINT safety_drills_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_institute_teacher_month_str_key UNIQUE (institute_id, teacher_id, month_str);

ALTER TABLE ONLY public.schedule_attachments
    ADD CONSTRAINT schedule_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_comments
    ADD CONSTRAINT schedule_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_event_types
    ADD CONSTRAINT schedule_event_types_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_participants
    ADD CONSTRAINT schedule_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_recurrence
    ADD CONSTRAINT schedule_recurrence_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_reminders
    ADD CONSTRAINT schedule_reminders_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedule_revisions
    ADD CONSTRAINT schedule_revisions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_admin_invitations
    ADD CONSTRAINT institute_admin_invitations_invitation_token_hash_key UNIQUE (invitation_token_hash);

ALTER TABLE ONLY public.institute_admin_invitations
    ADD CONSTRAINT institute_admin_invitations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_agreements
    ADD CONSTRAINT institute_agreements_code_key UNIQUE (code);

ALTER TABLE ONLY public.institute_agreements
    ADD CONSTRAINT institute_agreements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_backup_code_key UNIQUE (backup_code);

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_backup_schedules
    ADD CONSTRAINT institute_backup_schedules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_backup_schedules
    ADD CONSTRAINT institute_backup_schedules_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.institute_bank_accounts
    ADD CONSTRAINT institute_bank_accounts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_domains
    ADD CONSTRAINT institute_domains_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_feature_overrides
    ADD CONSTRAINT institute_feature_overrides_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_feature_overrides
    ADD CONSTRAINT institute_feature_overrides_institute_id_feature_key_key UNIQUE (institute_id, feature_key);

ALTER TABLE ONLY public.institute_integration_connectors
    ADD CONSTRAINT institute_integration_connectors_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_mail_subscriptions
    ADD CONSTRAINT institute_mail_subscriptions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_mail_subscriptions
    ADD CONSTRAINT institute_mail_subscriptions_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.institute_payment_configs
    ADD CONSTRAINT institute_payment_configs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_payment_configs
    ADD CONSTRAINT institute_payment_configs_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.institute_storage_usage
    ADD CONSTRAINT institute_storage_usage_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_storage_usage
    ADD CONSTRAINT institute_storage_usage_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.institute_subscriptions
    ADD CONSTRAINT institute_subscriptions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_subscriptions
    ADD CONSTRAINT institute_subscriptions_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.institute_upi_accounts
    ADD CONSTRAINT institute_upi_accounts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_usage_metrics
    ADD CONSTRAINT institute_usage_metrics_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_usage_metrics
    ADD CONSTRAINT institute_usage_metrics_institute_id_metric_date_key UNIQUE (institute_id, metric_date);

ALTER TABLE ONLY public.institute_webhook_deliveries
    ADD CONSTRAINT institute_webhook_deliveries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institute_webhook_endpoints
    ADD CONSTRAINT institute_webhook_endpoints_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.institutes
    ADD CONSTRAINT institutes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_automation_rules
    ADD CONSTRAINT sms_gateway_automation_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_device_heartbeats
    ADD CONSTRAINT sms_gateway_device_heartbeats_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_devices
    ADD CONSTRAINT sms_gateway_devices_device_id_key UNIQUE (device_id);

ALTER TABLE ONLY public.sms_gateway_devices
    ADD CONSTRAINT sms_gateway_devices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_events
    ADD CONSTRAINT sms_gateway_events_event_uuid_key UNIQUE (event_uuid);

ALTER TABLE ONLY public.sms_gateway_events
    ADD CONSTRAINT sms_gateway_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_messages
    ADD CONSTRAINT sms_gateway_messages_message_uuid_key UNIQUE (message_uuid);

ALTER TABLE ONLY public.sms_gateway_messages
    ADD CONSTRAINT sms_gateway_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_rule_executions
    ADD CONSTRAINT sms_gateway_rule_executions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_settings
    ADD CONSTRAINT sms_gateway_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_sims
    ADD CONSTRAINT sms_gateway_sims_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sms_gateway_templates
    ADD CONSTRAINT sms_gateway_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_booking_approvals
    ADD CONSTRAINT space_booking_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_booking_blackout_dates
    ADD CONSTRAINT space_booking_blackout_dates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_booking_recurring_series
    ADD CONSTRAINT space_booking_recurring_series_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_booking_settings
    ADD CONSTRAINT space_booking_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_booking_settings
    ADD CONSTRAINT space_booking_settings_institute_id_key UNIQUE (institute_id);

ALTER TABLE ONLY public.space_booking_status_history
    ADD CONSTRAINT space_booking_status_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_daily_capacities
    ADD CONSTRAINT sprint_daily_capacities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_member_availability
    ADD CONSTRAINT sprint_member_availability_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT sprint_member_capacities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_members
    ADD CONSTRAINT sprint_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_comments
    ADD CONSTRAINT sprint_retrospective_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_entries
    ADD CONSTRAINT sprint_retrospective_entries_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_entry_votes
    ADD CONSTRAINT sprint_retrospective_entry_votes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_feedback
    ADD CONSTRAINT sprint_retrospective_feedback_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_history
    ADD CONSTRAINT sprint_retrospective_history_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_participants
    ADD CONSTRAINT sprint_retrospective_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospective_templates
    ADD CONSTRAINT sprint_retrospective_templates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_retrospectives
    ADD CONSTRAINT sprint_retrospectives_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_team_capacities
    ADD CONSTRAINT sprint_team_capacities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.staff_salary_advances
    ADD CONSTRAINT staff_salary_advances_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.staff_salary_payouts
    ADD CONSTRAINT staff_salary_payouts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.staff_salary_structures
    ADD CONSTRAINT staff_salary_structures_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_institute_id_student_id_achievement_id_key UNIQUE (institute_id, student_id, achievement_id);

ALTER TABLE ONLY public.student_class_assignments
    ADD CONSTRAINT student_class_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_audit_logs
    ADD CONSTRAINT student_fee_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_concessions
    ADD CONSTRAINT student_fee_concessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_payment_token_key UNIQUE (payment_token);

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_penalties
    ADD CONSTRAINT student_fee_penalties_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_schedule_rules
    ADD CONSTRAINT student_fee_schedule_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_schedule_runs
    ADD CONSTRAINT student_fee_schedule_runs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_fee_structures
    ADD CONSTRAINT student_fee_structures_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_resource_progress
    ADD CONSTRAINT student_resource_progress_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_student_id_topic_id_key UNIQUE (student_id, topic_id);

ALTER TABLE ONLY public.student_transport_alert_preferences
    ADD CONSTRAINT student_transport_alert_preferences_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_transport_alert_preferences
    ADD CONSTRAINT student_transport_alert_preferences_institute_id_user_id_key UNIQUE (institute_id, user_id);

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_avail_inst_student_svc_key UNIQUE (institute_id, student_id, service_date, trip_type);

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_institute_student_key UNIQUE (institute_id, student_id);

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.study_assistant_messages
    ADD CONSTRAINT study_assistant_messages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subjects
    ADD CONSTRAINT subjects_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subscription_events
    ADD CONSTRAINT subscription_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subscription_features
    ADD CONSTRAINT subscription_features_pkey PRIMARY KEY (feature_key);

ALTER TABLE ONLY public.subscription_invoices
    ADD CONSTRAINT subscription_invoices_invoice_number_key UNIQUE (invoice_number);

ALTER TABLE ONLY public.subscription_invoices
    ADD CONSTRAINT subscription_invoices_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subscription_payments
    ADD CONSTRAINT subscription_payments_idempotency_key_key UNIQUE (idempotency_key);

ALTER TABLE ONLY public.subscription_payments
    ADD CONSTRAINT subscription_payments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subscription_plan_features
    ADD CONSTRAINT subscription_plan_features_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.subscription_plan_features
    ADD CONSTRAINT subscription_plan_features_plan_id_feature_key_key UNIQUE (plan_id, feature_key);

ALTER TABLE ONLY public.subscription_plans
    ADD CONSTRAINT subscription_plans_code_key UNIQUE (code);

ALTER TABLE ONLY public.subscription_plans
    ADD CONSTRAINT subscription_plans_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.support_access_approvals
    ADD CONSTRAINT support_access_approvals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.support_access_approvals
    ADD CONSTRAINT support_access_approvals_session_id_key UNIQUE (session_id);

ALTER TABLE ONLY public.support_permission_definitions
    ADD CONSTRAINT support_permission_definitions_pkey PRIMARY KEY (permission_key);

ALTER TABLE ONLY public.support_session_events
    ADD CONSTRAINT support_session_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.support_session_permissions
    ADD CONSTRAINT support_session_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.support_session_permissions
    ADD CONSTRAINT support_session_permissions_session_id_permission_key_key UNIQUE (session_id, permission_key);

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_session_code_key UNIQUE (session_code);

ALTER TABLE ONLY public.system_configurations
    ADD CONSTRAINT system_configurations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.transport_route_stops
    ADD CONSTRAINT transport_route_stops_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_institute_id_route_code_key UNIQUE (institute_id, route_code);

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT uq_attendance_daily_student_date UNIQUE (institute_id, student_id, attendance_date);

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT uq_attendance_staff_employee_date UNIQUE (institute_id, employee_id, attendance_date);

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT uq_booking_ref_per_institute UNIQUE (institute_id, booking_ref);

ALTER TABLE ONLY public.campus_energy_daily_aggregates
    ADD CONSTRAINT uq_campus_energy_daily UNIQUE (institute_id, metric_date);

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT uq_campus_gateways_institute_code UNIQUE (institute_id, gateway_code);

ALTER TABLE ONLY public.campus_energy_meters
    ADD CONSTRAINT uq_campus_meter_code UNIQUE (institute_id, meter_code);

ALTER TABLE ONLY public.communication_queue_batches
    ADD CONSTRAINT uq_comm_batch_code UNIQUE (institute_id, batch_code);

ALTER TABLE ONLY public.communication_delivery_rules
    ADD CONSTRAINT uq_comm_delivery_rule UNIQUE (institute_id, message_type, channel);

ALTER TABLE ONLY public.communication_rate_limit_windows
    ADD CONSTRAINT uq_comm_rate_window UNIQUE (institute_id, channel, message_type, window_key);

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT uq_comm_schedule_code UNIQUE (institute_id, schedule_code);

ALTER TABLE ONLY public.communication_templates
    ADD CONSTRAINT uq_comm_template_code UNIQUE (institute_id, template_code, channel);

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT uq_contact_dept_cat_institute UNIQUE (institute_id, category_code, department_code);

ALTER TABLE ONLY public.contact_page_configs
    ADD CONSTRAINT uq_contact_page_configs_institute UNIQUE (institute_id);

ALTER TABLE ONLY public.device_profiles
    ADD CONSTRAINT uq_dev_profile_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.device_type_capabilities
    ADD CONSTRAINT uq_dev_type_cap UNIQUE (device_type_id, capability_id);

ALTER TABLE ONLY public.device_capabilities
    ADD CONSTRAINT uq_device_cap_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.device_categories
    ADD CONSTRAINT uq_device_cat_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.campus_device_energy_metrics
    ADD CONSTRAINT uq_device_energy_metric UNIQUE (institute_id, device_name, metric_date);

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT uq_device_group_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT uq_device_primary_location UNIQUE (device_id, is_primary);

ALTER TABLE ONLY public.device_scenes
    ADD CONSTRAINT uq_device_scene_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.device_types
    ADD CONSTRAINT uq_device_type_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT uq_devices_institute_code UNIQUE (institute_id, device_code);

ALTER TABLE ONLY public.device_diagnostic_sessions
    ADD CONSTRAINT uq_diagnostic_sessions_institute_code UNIQUE (institute_id, session_code);

ALTER TABLE ONLY public.document_favorites
    ADD CONSTRAINT uq_document_favorite UNIQUE (user_id, document_id);

ALTER TABLE ONLY public.document_recent_activity
    ADD CONSTRAINT uq_document_recent UNIQUE (user_id, document_id);

ALTER TABLE ONLY public.campus_energy_policies
    ADD CONSTRAINT uq_energy_policy_institute UNIQUE (institute_id);

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT uq_exam_student_grants UNIQUE (exam_id, student_id);

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT uq_floor_plan_device_marker UNIQUE (floor_plan_id, device_id);

ALTER TABLE ONLY public.device_group_members
    ADD CONSTRAINT uq_group_device UNIQUE (group_id, device_id);

ALTER TABLE ONLY public.device_health_rules
    ADD CONSTRAINT uq_health_rules_institute_code UNIQUE (institute_id, rule_code);

ALTER TABLE ONLY public.device_health_snapshots
    ADD CONSTRAINT uq_health_snapshots_date UNIQUE (institute_id, snapshot_date);

ALTER TABLE ONLY public.hostel_mess_dietary_profiles
    ADD CONSTRAINT uq_hostel_dietary_student UNIQUE (student_id);

ALTER TABLE ONLY public.hostel_leave_outing_settings
    ADD CONSTRAINT uq_hostel_leave_settings_institute UNIQUE (institute_id);

ALTER TABLE ONLY public.hr_document_categories
    ADD CONSTRAINT uq_hr_cat_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.hr_document_versions
    ADD CONSTRAINT uq_hr_doc_version UNIQUE (document_id, version_number);

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT uq_hr_policy_institute_code UNIQUE (institute_id, policy_code);

ALTER TABLE ONLY public.hr_policy_versions
    ADD CONSTRAINT uq_hr_policy_version UNIQUE (policy_id, version_number);

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT uq_hr_template_institute_code UNIQUE (institute_id, template_code);

ALTER TABLE ONLY public.hr_training_categories
    ADD CONSTRAINT uq_hr_training_category UNIQUE (institute_id, code);

ALTER TABLE ONLY public.hr_training_certificates
    ADD CONSTRAINT uq_hr_training_cert_num UNIQUE (institute_id, certificate_number);

ALTER TABLE ONLY public.hr_training_enrollments
    ADD CONSTRAINT uq_hr_training_enrollment UNIQUE (program_id, employee_id);

ALTER TABLE ONLY public.hr_training_programs
    ADD CONSTRAINT uq_hr_training_program_code UNIQUE (institute_id, program_code);

ALTER TABLE ONLY public.hr_training_attendance
    ADD CONSTRAINT uq_hr_training_session_attendance UNIQUE (session_id, employee_id);

ALTER TABLE ONLY public.institution_payment_settings
    ADD CONSTRAINT uq_institution_payment_settings_institute UNIQUE (institute_id);

ALTER TABLE ONLY public.inventory_stock_balances
    ADD CONSTRAINT uq_inventory_balance_item_store UNIQUE (institute_id, item_id, store_id);

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT uq_inventory_grn_number UNIQUE (institute_id, grn_number);

ALTER TABLE ONLY public.inventory_items
    ADD CONSTRAINT uq_inventory_item_sku UNIQUE (institute_id, sku);

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT uq_inventory_movement_number UNIQUE (institute_id, movement_number);

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT uq_inventory_po_number UNIQUE (institute_id, po_number);

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT uq_inventory_so_number UNIQUE (institute_id, so_number);

ALTER TABLE ONLY public.inventory_stores
    ADD CONSTRAINT uq_inventory_store_code UNIQUE (institute_id, store_code);

ALTER TABLE ONLY public.inventory_suppliers
    ADD CONSTRAINT uq_inventory_supplier_code UNIQUE (institute_id, supplier_code);

ALTER TABLE ONLY public.live_chat_automation_logs
    ADD CONSTRAINT uq_lc_auto_exec_key UNIQUE (conversation_id, execution_key);

ALTER TABLE ONLY public.live_chat_configs
    ADD CONSTRAINT uq_lc_configs_institute UNIQUE (institute_id);

ALTER TABLE ONLY public.live_chat_team_members
    ADD CONSTRAINT uq_lc_team_member UNIQUE (team_id, profile_id);

ALTER TABLE ONLY public.live_chat_teams
    ADD CONSTRAINT uq_lc_team_institute_name UNIQUE (institute_id, team_name);

ALTER TABLE ONLY public.leave_types
    ADD CONSTRAINT uq_leave_type_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.lookup_usage_registry
    ADD CONSTRAINT uq_lookup_usage UNIQUE (institute_id, lookup_key_id, lookup_value_id, module_name, table_name);

ALTER TABLE ONLY public.notice_recipients
    ADD CONSTRAINT uq_notice_recipient UNIQUE (notice_id, user_id);

ALTER TABLE ONLY public.payment_bank_transactions
    ADD CONSTRAINT uq_pb_bank_tx UNIQUE (institute_id, utr_number, amount_paise);

ALTER TABLE ONLY public.payment_candidate_matches
    ADD CONSTRAINT uq_pb_candidate_match UNIQUE (notification_event_id, payment_intent_id);

ALTER TABLE ONLY public.payment_bridge_custom_parsers
    ADD CONSTRAINT uq_pb_custom_parsers_pkg UNIQUE (institute_id, package_name);

ALTER TABLE ONLY public.payment_bridge_monitored_apps
    ADD CONSTRAINT uq_pb_monitored_apps_pkg UNIQUE (institute_id, package_name);

ALTER TABLE ONLY public.hr_policy_acknowledgements
    ADD CONSTRAINT uq_policy_version_user_ack UNIQUE (policy_id, version_number, user_id);

ALTER TABLE ONLY public.live_class_poll_responses
    ADD CONSTRAINT uq_poll_user_response UNIQUE (poll_id, user_id);

ALTER TABLE ONLY public.exam_prestart_sessions
    ADD CONSTRAINT uq_prestart_exam_student UNIQUE (exam_id, student_id);

ALTER TABLE ONLY public.live_class_question_votes
    ADD CONSTRAINT uq_question_user_vote UNIQUE (question_id, user_id);

ALTER TABLE ONLY public.recruitment_applications
    ADD CONSTRAINT uq_recruitment_application_per_candidate_job UNIQUE (institute_id, candidate_id, job_id);

ALTER TABLE ONLY public.recruitment_candidates
    ADD CONSTRAINT uq_recruitment_candidates_code UNIQUE (institute_id, candidate_code);

ALTER TABLE ONLY public.recruitment_interview_feedback
    ADD CONSTRAINT uq_recruitment_feedback_per_interviewer UNIQUE (interview_id, interviewer_id);

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT uq_recruitment_jobs_code UNIQUE (institute_id, job_code);

ALTER TABLE ONLY public.recruitment_interview_panel
    ADD CONSTRAINT uq_recruitment_panel_member UNIQUE (interview_id, interviewer_id);

ALTER TABLE ONLY public.notice_categories
    ADD CONSTRAINT uq_institute_category_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.institute_integration_connectors
    ADD CONSTRAINT uq_institute_integration_connector UNIQUE (institute_id, connector_code);

ALTER TABLE ONLY public.institute_upi_accounts
    ADD CONSTRAINT uq_institute_upi_vpa UNIQUE (institute_id, vpa);

ALTER TABLE ONLY public.sms_gateway_settings
    ADD CONSTRAINT uq_sms_settings_institute_device UNIQUE (institute_id, device_id);

ALTER TABLE ONLY public.sms_gateway_sims
    ADD CONSTRAINT uq_sms_sim_device_sub UNIQUE (device_id, subscription_id);

ALTER TABLE ONLY public.sprint_daily_capacities
    ADD CONSTRAINT uq_sprint_daily_capacity UNIQUE (sprint_id, team_name, full_date);

ALTER TABLE ONLY public.sprint_members
    ADD CONSTRAINT uq_sprint_member UNIQUE (sprint_id, user_id);

ALTER TABLE ONLY public.sprint_retrospectives
    ADD CONSTRAINT uq_sprint_retro UNIQUE (sprint_id);

ALTER TABLE ONLY public.sprint_retrospective_entry_votes
    ADD CONSTRAINT uq_sprint_retro_entry_vote UNIQUE (entry_id, user_id);

ALTER TABLE ONLY public.sprint_retrospective_participants
    ADD CONSTRAINT uq_sprint_retro_participant UNIQUE (retrospective_id, user_id);

ALTER TABLE ONLY public.sprint_team_capacities
    ADD CONSTRAINT uq_sprint_team_capacity UNIQUE (sprint_id, team_name);

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT uq_sprint_team_member_cap UNIQUE (sprint_id, team_id, user_id);

ALTER TABLE ONLY public.staff_salary_payouts
    ADD CONSTRAINT uq_staff_salary_month UNIQUE (institute_id, staff_id, month_str);

ALTER TABLE ONLY public.staff_salary_structures
    ADD CONSTRAINT uq_staff_salary_struct UNIQUE (institute_id, staff_id);

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT uq_student_trip_logs_trip_student UNIQUE (trip_id, student_id);

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT uq_trip_stop_logs_trip_stop UNIQUE (trip_id, stop_id);

ALTER TABLE ONLY public.leave_balances
    ADD CONSTRAINT uq_user_leave_balance UNIQUE (institute_id, user_id, leave_type_id, academic_year);

ALTER TABLE ONLY public.live_class_recent_codes
    ADD CONSTRAINT uq_user_meeting_code UNIQUE (user_id, meeting_code);

ALTER TABLE ONLY public.campus_utility_bills
    ADD CONSTRAINT uq_utility_bill_number UNIQUE (institute_id, bill_number);

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT uq_wb_operation UNIQUE (whiteboard_id, operation_id);

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT uq_wb_page_object UNIQUE (page_id, object_id);

ALTER TABLE ONLY public.work_board_members
    ADD CONSTRAINT uq_work_board_members UNIQUE (board_id, user_id);

ALTER TABLE ONLY public.work_boards
    ADD CONSTRAINT uq_work_boards_institute_code UNIQUE (institute_id, code);

ALTER TABLE ONLY public.work_homework_submissions
    ADD CONSTRAINT uq_work_homework_submission UNIQUE (work_item_id, student_id);

ALTER TABLE ONLY public.work_item_assignees
    ADD CONSTRAINT uq_work_item_assignees UNIQUE (work_item_id, user_id, role_type);

ALTER TABLE ONLY public.work_item_dependencies
    ADD CONSTRAINT uq_work_item_dependency UNIQUE (work_item_id, depends_on_item_id, dependency_type);

ALTER TABLE ONLY public.work_item_labels
    ADD CONSTRAINT uq_work_item_labels UNIQUE (work_item_id, label);

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT uq_work_items_institute_item_number UNIQUE (institute_id, item_number);

ALTER TABLE ONLY public.work_sprint_daily_snapshots
    ADD CONSTRAINT uq_work_sprint_daily UNIQUE (sprint_id, snapshot_date);

ALTER TABLE ONLY public.work_teams
    ADD CONSTRAINT uq_work_team UNIQUE (institute_id, name);

ALTER TABLE ONLY public.work_team_members
    ADD CONSTRAINT uq_work_team_member UNIQUE (team_id, user_id);

ALTER TABLE ONLY public.user_active_sessions
    ADD CONSTRAINT user_active_sessions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_user_id_key UNIQUE (user_id);

ALTER TABLE ONLY public.vault_secret_metadata
    ADD CONSTRAINT vault_secret_metadata_pkey PRIMARY KEY (secret_id);

ALTER TABLE ONLY public.vault_secret_versions
    ADD CONSTRAINT vault_secret_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_categories
    ADD CONSTRAINT vehicle_categories_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_documents
    ADD CONSTRAINT vehicle_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_fuel_logs
    ADD CONSTRAINT vehicle_fuel_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_insurance_fitness
    ADD CONSTRAINT vehicle_insurance_fitness_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_live_alerts
    ADD CONSTRAINT vehicle_live_alerts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_location_logs
    ADD CONSTRAINT vehicle_location_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_maintenance
    ADD CONSTRAINT vehicle_maintenance_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicle_trips
    ADD CONSTRAINT vehicle_trips_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_institute_id_vehicle_no_key UNIQUE (institute_id, vehicle_no);

ALTER TABLE ONLY public.visitor_access_attempts
    ADD CONSTRAINT visitor_access_attempts_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_access_events
    ADD CONSTRAINT visitor_access_events_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_access_locations
    ADD CONSTRAINT visitor_access_locations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_activity_logs
    ADD CONSTRAINT visitor_activity_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_documents
    ADD CONSTRAINT visitor_documents_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_gate_passes
    ADD CONSTRAINT visitor_gate_passes_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_profiles
    ADD CONSTRAINT visitor_profiles_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_assets
    ADD CONSTRAINT whiteboard_assets_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_audit_logs
    ADD CONSTRAINT whiteboard_audit_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_exports
    ADD CONSTRAINT whiteboard_exports_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT whiteboard_objects_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT whiteboard_operations_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_pages
    ADD CONSTRAINT whiteboard_pages_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_permissions
    ADD CONSTRAINT whiteboard_permissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_shares
    ADD CONSTRAINT whiteboard_shares_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_shares
    ADD CONSTRAINT whiteboard_shares_share_token_key UNIQUE (share_token);

ALTER TABLE ONLY public.whiteboard_snapshots
    ADD CONSTRAINT whiteboard_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.whiteboard_versions
    ADD CONSTRAINT whiteboard_versions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_board_members
    ADD CONSTRAINT work_board_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_boards
    ADD CONSTRAINT work_boards_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_homework_submissions
    ADD CONSTRAINT work_homework_submissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_activity_logs
    ADD CONSTRAINT work_item_activity_logs_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_assignees
    ADD CONSTRAINT work_item_assignees_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_attachments
    ADD CONSTRAINT work_item_attachments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_checklists
    ADD CONSTRAINT work_item_checklists_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_comments
    ADD CONSTRAINT work_item_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_dependencies
    ADD CONSTRAINT work_item_dependencies_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_item_labels
    ADD CONSTRAINT work_item_labels_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_saved_views
    ADD CONSTRAINT work_saved_views_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_sprint_daily_snapshots
    ADD CONSTRAINT work_sprint_daily_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_sprints
    ADD CONSTRAINT work_sprints_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_team_activities
    ADD CONSTRAINT work_team_activities_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_team_members
    ADD CONSTRAINT work_team_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.work_teams
    ADD CONSTRAINT work_teams_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_appeals
    ADD CONSTRAINT xp_appeals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_approval_records
    ADD CONSTRAINT xp_approval_records_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_competition_team_members
    ADD CONSTRAINT xp_competition_team_members_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_competition_team_members
    ADD CONSTRAINT xp_competition_team_members_team_id_participant_id_key UNIQUE (team_id, participant_id);

ALTER TABLE ONLY public.xp_competition_teams
    ADD CONSTRAINT xp_competition_teams_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_competitions
    ADD CONSTRAINT xp_competitions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goal_assignments
    ADD CONSTRAINT xp_goal_assignments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goal_comments
    ADD CONSTRAINT xp_goal_comments_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goal_key_results
    ADD CONSTRAINT xp_goal_key_results_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goal_milestones
    ADD CONSTRAINT xp_goal_milestones_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_leaderboard_snapshots
    ADD CONSTRAINT xp_leaderboard_snapshots_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_levels
    ADD CONSTRAINT xp_levels_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_levels
    ADD CONSTRAINT xp_levels_institute_id_recipient_type_code_level_number_key UNIQUE (institute_id, recipient_type_code, level_number);

ALTER TABLE ONLY public.xp_module_settings
    ADD CONSTRAINT xp_module_settings_pkey PRIMARY KEY (institute_id);

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_rewards
    ADD CONSTRAINT xp_rewards_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_rules
    ADD CONSTRAINT xp_rules_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.xp_rules
    ADD CONSTRAINT xp_rules_institute_id_rule_code_key UNIQUE (institute_id, rule_code);

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_pkey PRIMARY KEY (id);

ALTER TABLE ONLY public.academic_classes
    ADD CONSTRAINT academic_classes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_classes
    ADD CONSTRAINT academic_classes_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_classes
    ADD CONSTRAINT academic_classes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.academic_classes
    ADD CONSTRAINT academic_classes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_rooms
    ADD CONSTRAINT academic_rooms_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_rooms
    ADD CONSTRAINT academic_rooms_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_rooms
    ADD CONSTRAINT academic_rooms_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.academic_rooms
    ADD CONSTRAINT academic_rooms_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.academic_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.academic_sections
    ADD CONSTRAINT academic_sections_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_subjects
    ADD CONSTRAINT academic_subjects_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_subjects
    ADD CONSTRAINT academic_subjects_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.academic_subjects
    ADD CONSTRAINT academic_subjects_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.academic_subjects
    ADD CONSTRAINT academic_subjects_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.achievements
    ADD CONSTRAINT achievements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.achievements
    ADD CONSTRAINT achievements_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.achievements
    ADD CONSTRAINT achievements_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.agreement_acceptances
    ADD CONSTRAINT agreement_acceptances_agreement_id_fkey FOREIGN KEY (agreement_id) REFERENCES public.institute_agreements(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.agreement_acceptances
    ADD CONSTRAINT agreement_acceptances_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.agreement_acceptances
    ADD CONSTRAINT agreement_acceptances_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.agreement_versions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.agreement_versions
    ADD CONSTRAINT agreement_versions_agreement_id_fkey FOREIGN KEY (agreement_id) REFERENCES public.institute_agreements(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.agreement_versions
    ADD CONSTRAINT agreement_versions_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_attachments
    ADD CONSTRAINT ai_attachments_message_id_fkey FOREIGN KEY (message_id) REFERENCES public.ai_chat_history(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_attachments
    ADD CONSTRAINT ai_attachments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_attachments
    ADD CONSTRAINT ai_attachments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_parent_message_id_fkey FOREIGN KEY (parent_message_id) REFERENCES public.ai_chat_history(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_chat_history
    ADD CONSTRAINT ai_chat_history_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_conversations
    ADD CONSTRAINT ai_conversations_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_feedback
    ADD CONSTRAINT ai_feedback_message_id_fkey FOREIGN KEY (message_id) REFERENCES public.ai_chat_history(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_feedback
    ADD CONSTRAINT ai_feedback_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_feedback
    ADD CONSTRAINT ai_feedback_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_insights
    ADD CONSTRAINT ai_insights_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_insights
    ADD CONSTRAINT ai_insights_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_insights
    ADD CONSTRAINT ai_insights_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_predictions
    ADD CONSTRAINT ai_predictions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_predictions
    ADD CONSTRAINT ai_predictions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_predictions
    ADD CONSTRAINT ai_predictions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_provider_configs
    ADD CONSTRAINT ai_provider_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_recommendations
    ADD CONSTRAINT ai_recommendations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_recommendations
    ADD CONSTRAINT ai_recommendations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_recommendations
    ADD CONSTRAINT ai_recommendations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_tool_executions
    ADD CONSTRAINT ai_tool_executions_confirmed_by_fkey FOREIGN KEY (confirmed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_tool_executions
    ADD CONSTRAINT ai_tool_executions_message_id_fkey FOREIGN KEY (message_id) REFERENCES public.ai_chat_history(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ai_tool_executions
    ADD CONSTRAINT ai_tool_executions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_tool_executions
    ADD CONSTRAINT ai_tool_executions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_usage_logs
    ADD CONSTRAINT ai_usage_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ai_usage_logs
    ADD CONSTRAINT ai_usage_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.api_gateway_configs
    ADD CONSTRAINT api_gateway_configs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.api_gateway_configs
    ADD CONSTRAINT api_gateway_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.api_request_logs
    ADD CONSTRAINT api_request_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.api_request_logs
    ADD CONSTRAINT api_request_logs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_parent_role_id_fkey FOREIGN KEY (parent_role_id) REFERENCES public.app_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.app_roles
    ADD CONSTRAINT app_roles_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_audit_logs
    ADD CONSTRAINT attendance_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_audit_logs
    ADD CONSTRAINT attendance_audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_corrected_by_fkey FOREIGN KEY (corrected_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_correction_requests
    ADD CONSTRAINT attendance_correction_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_locked_by_fkey FOREIGN KEY (locked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_daily_records
    ADD CONSTRAINT attendance_daily_records_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_marked_by_fkey FOREIGN KEY (marked_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_daily_record_id_fkey FOREIGN KEY (daily_record_id) REFERENCES public.attendance_daily_records(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_overridden_by_fkey FOREIGN KEY (overridden_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.academic_subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_period_records
    ADD CONSTRAINT attendance_period_records_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.attendance_settings
    ADD CONSTRAINT attendance_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_employee_id_fkey FOREIGN KEY (employee_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance_staff_records
    ADD CONSTRAINT attendance_staff_records_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.attendance
    ADD CONSTRAINT attendance_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.audit_logs
    ADD CONSTRAINT audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.backup_records
    ADD CONSTRAINT backup_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.backup_records
    ADD CONSTRAINT backup_records_triggered_by_fkey FOREIGN KEY (triggered_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.backup_records
    ADD CONSTRAINT backup_records_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_blocked_id_fkey FOREIGN KEY (blocked_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_blocker_id_fkey FOREIGN KEY (blocker_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.blocked_users
    ADD CONSTRAINT blocked_users_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.broadcast_analytics_snapshots
    ADD CONSTRAINT broadcast_analytics_snapshots_broadcast_id_fkey FOREIGN KEY (broadcast_id) REFERENCES public.live_broadcasts(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.broadcast_destinations
    ADD CONSTRAINT broadcast_destinations_broadcast_id_fkey FOREIGN KEY (broadcast_id) REFERENCES public.live_broadcasts(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.broadcast_health_snapshots
    ADD CONSTRAINT broadcast_health_snapshots_broadcast_id_fkey FOREIGN KEY (broadcast_id) REFERENCES public.live_broadcasts(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.broadcast_platform_accounts
    ADD CONSTRAINT broadcast_platform_accounts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.broadcast_settings
    ADD CONSTRAINT broadcast_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_documents
    ADD CONSTRAINT building_documents_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_documents
    ADD CONSTRAINT building_documents_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_documents
    ADD CONSTRAINT building_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_documents
    ADD CONSTRAINT building_documents_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_floors
    ADD CONSTRAINT building_floors_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_inspections
    ADD CONSTRAINT building_inspections_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.building_inspections
    ADD CONSTRAINT building_inspections_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.building_inspections
    ADD CONSTRAINT building_inspections_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_manager_user_id_fkey FOREIGN KEY (manager_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.buildings
    ADD CONSTRAINT buildings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.bulk_operation_audit_logs
    ADD CONSTRAINT bulk_operation_audit_logs_operation_id_fkey FOREIGN KEY (operation_id) REFERENCES public.bulk_operations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operation_audit_logs
    ADD CONSTRAINT bulk_operation_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operation_devices
    ADD CONSTRAINT bulk_operation_devices_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operation_devices
    ADD CONSTRAINT bulk_operation_devices_operation_id_fkey FOREIGN KEY (operation_id) REFERENCES public.bulk_operations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operation_schedules
    ADD CONSTRAINT bulk_operation_schedules_operation_id_fkey FOREIGN KEY (operation_id) REFERENCES public.bulk_operations(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.bulk_operation_schedules
    ADD CONSTRAINT bulk_operation_schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operation_schedules
    ADD CONSTRAINT bulk_operation_schedules_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.bulk_operation_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.bulk_operation_templates
    ADD CONSTRAINT bulk_operation_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.bulk_operations
    ADD CONSTRAINT bulk_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.calendar_members
    ADD CONSTRAINT calendar_members_calendar_id_fkey FOREIGN KEY (calendar_id) REFERENCES public.calendars(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.calendar_members
    ADD CONSTRAINT calendar_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.calendar_resources
    ADD CONSTRAINT calendar_resources_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.calendars
    ADD CONSTRAINT calendars_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.calendars
    ADD CONSTRAINT calendars_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_callee_id_fkey FOREIGN KEY (callee_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_caller_id_fkey FOREIGN KEY (caller_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.call_sessions
    ADD CONSTRAINT call_sessions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_access_delegations
    ADD CONSTRAINT campus_device_access_delegations_delegatee_id_fkey FOREIGN KEY (delegatee_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campus_device_access_delegations
    ADD CONSTRAINT campus_device_access_delegations_delegator_id_fkey FOREIGN KEY (delegator_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_access_delegations
    ADD CONSTRAINT campus_device_access_delegations_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_access_requests
    ADD CONSTRAINT campus_device_access_requests_requested_role_id_fkey FOREIGN KEY (requested_role_id) REFERENCES public.app_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_access_requests
    ADD CONSTRAINT campus_device_access_requests_requester_id_fkey FOREIGN KEY (requester_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campus_device_access_requests
    ADD CONSTRAINT campus_device_access_requests_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_audit_logs
    ADD CONSTRAINT campus_device_audit_logs_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_role_permissions
    ADD CONSTRAINT campus_device_role_permissions_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_device_user_access
    ADD CONSTRAINT campus_device_user_access_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campus_facilities
    ADD CONSTRAINT campus_facilities_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_facilities
    ADD CONSTRAINT campus_facilities_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT campus_iot_gateways_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT campus_iot_gateways_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT campus_iot_gateways_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campus_iot_gateways
    ADD CONSTRAINT campus_iot_gateways_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.campuses
    ADD CONSTRAINT campuses_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_reentry_requests
    ADD CONSTRAINT candidate_reentry_requests_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.exam_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.candidate_time_adjustments
    ADD CONSTRAINT candidate_time_adjustments_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.exam_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.categories
    ADD CONSTRAINT categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_subject_assignments
    ADD CONSTRAINT class_subject_assignments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_subject_assignments
    ADD CONSTRAINT class_subject_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_subject_assignments
    ADD CONSTRAINT class_subject_assignments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_subject_assignments
    ADD CONSTRAINT class_subject_assignments_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.academic_subjects(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_teacher_assignments
    ADD CONSTRAINT class_teacher_assignments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_teacher_assignments
    ADD CONSTRAINT class_teacher_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_teacher_assignments
    ADD CONSTRAINT class_teacher_assignments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.class_teacher_assignments
    ADD CONSTRAINT class_teacher_assignments_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_channel_configs
    ADD CONSTRAINT communication_channel_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_channel_configs
    ADD CONSTRAINT communication_channel_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_delivery_events
    ADD CONSTRAINT communication_delivery_events_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_delivery_events
    ADD CONSTRAINT communication_delivery_events_queue_id_fkey FOREIGN KEY (queue_id) REFERENCES public.communication_message_queue(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_delivery_events
    ADD CONSTRAINT communication_delivery_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_delivery_rules
    ADD CONSTRAINT communication_delivery_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_delivery_rules
    ADD CONSTRAINT communication_delivery_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_attempts
    ADD CONSTRAINT communication_message_attempts_queue_id_fkey FOREIGN KEY (queue_id) REFERENCES public.communication_message_queue(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_message_attempts
    ADD CONSTRAINT communication_message_attempts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_batch_id_fkey FOREIGN KEY (batch_id) REFERENCES public.communication_queue_batches(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_recipient_user_id_fkey FOREIGN KEY (recipient_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.communication_schedules(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_message_queue
    ADD CONSTRAINT communication_message_queue_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.communication_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_queue_batches
    ADD CONSTRAINT communication_queue_batches_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_queue_batches
    ADD CONSTRAINT communication_queue_batches_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_queue_batches
    ADD CONSTRAINT communication_queue_batches_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_rate_limit_windows
    ADD CONSTRAINT communication_rate_limit_windows_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT communication_schedules_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT communication_schedules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT communication_schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.communication_schedules
    ADD CONSTRAINT communication_schedules_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.communication_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_templates
    ADD CONSTRAINT communication_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.communication_templates
    ADD CONSTRAINT communication_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.compliance_certificates
    ADD CONSTRAINT compliance_certificates_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.compliance_certificates
    ADD CONSTRAINT compliance_certificates_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.compliance_certificates
    ADD CONSTRAINT compliance_certificates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_new_assigned_to_fkey FOREIGN KEY (new_assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_previous_assigned_to_fkey FOREIGN KEY (previous_assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_query_id_fkey FOREIGN KEY (query_id) REFERENCES public.contact_queries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_assignment_history
    ADD CONSTRAINT contact_assignment_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_automation_rules
    ADD CONSTRAINT contact_automation_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_automation_rules
    ADD CONSTRAINT contact_automation_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_automation_rules
    ADD CONSTRAINT contact_automation_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT contact_department_mappings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT contact_department_mappings_head_profile_id_fkey FOREIGN KEY (head_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT contact_department_mappings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_department_mappings
    ADD CONSTRAINT contact_department_mappings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_attachments
    ADD CONSTRAINT contact_enquiry_attachments_message_id_fkey FOREIGN KEY (message_id) REFERENCES public.contact_enquiry_messages(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_enquiry_attachments
    ADD CONSTRAINT contact_enquiry_attachments_query_id_fkey FOREIGN KEY (query_id) REFERENCES public.contact_queries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_enquiry_attachments
    ADD CONSTRAINT contact_enquiry_attachments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_enquiry_attachments
    ADD CONSTRAINT contact_enquiry_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_mq_message_id_fkey FOREIGN KEY (mq_message_id) REFERENCES public.communication_message_queue(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_query_id_fkey FOREIGN KEY (query_id) REFERENCES public.contact_queries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_sender_profile_id_fkey FOREIGN KEY (sender_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.communication_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_enquiry_messages
    ADD CONSTRAINT contact_enquiry_messages_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_page_configs
    ADD CONSTRAINT contact_page_configs_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_page_configs
    ADD CONSTRAINT contact_page_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_page_configs
    ADD CONSTRAINT contact_page_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_duplicate_of_id_fkey FOREIGN KEY (duplicate_of_id) REFERENCES public.contact_queries(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_queries
    ADD CONSTRAINT contact_queries_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_saved_views
    ADD CONSTRAINT contact_saved_views_owner_profile_id_fkey FOREIGN KEY (owner_profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_saved_views
    ADD CONSTRAINT contact_saved_views_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_escalation_target_profile_id_fkey FOREIGN KEY (escalation_target_profile_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.contact_sla_policies
    ADD CONSTRAINT contact_sla_policies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.contact_tracking_otps
    ADD CONSTRAINT contact_tracking_otps_query_id_fkey FOREIGN KEY (query_id) REFERENCES public.contact_queries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.content_distributions
    ADD CONSTRAINT content_distributions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.content_distributions
    ADD CONSTRAINT content_distributions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.content_distributions
    ADD CONSTRAINT content_distributions_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.content_distributions
    ADD CONSTRAINT content_distributions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_unlock_after_chapter_id_fkey FOREIGN KEY (unlock_after_chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_chapters
    ADD CONSTRAINT course_chapters_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_homework_id_fkey FOREIGN KEY (homework_id) REFERENCES public.homework(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_instructor_id_fkey FOREIGN KEY (instructor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_unlock_after_topic_id_fkey FOREIGN KEY (unlock_after_topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.course_topics
    ADD CONSTRAINT course_topics_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_academic_subject_id_fkey FOREIGN KEY (academic_subject_id) REFERENCES public.academic_subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_certificate_template_id_fkey FOREIGN KEY (certificate_template_id) REFERENCES public.ra_report_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id);

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.courses
    ADD CONSTRAINT courses_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_access_requests
    ADD CONSTRAINT data_access_requests_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_access_requests
    ADD CONSTRAINT data_access_requests_handled_by_fkey FOREIGN KEY (handled_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_access_requests
    ADD CONSTRAINT data_access_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_breach_incidents
    ADD CONSTRAINT data_breach_incidents_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_breach_incidents
    ADD CONSTRAINT data_breach_incidents_reported_by_fkey FOREIGN KEY (reported_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_deletion_requests
    ADD CONSTRAINT data_deletion_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_deletion_requests
    ADD CONSTRAINT data_deletion_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.data_retention_policies
    ADD CONSTRAINT data_retention_policies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_alerts
    ADD CONSTRAINT device_alerts_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_alerts
    ADD CONSTRAINT device_alerts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_automation_rules
    ADD CONSTRAINT device_automation_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_capabilities
    ADD CONSTRAINT device_capabilities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_categories
    ADD CONSTRAINT device_categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_commands
    ADD CONSTRAINT device_commands_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_commands
    ADD CONSTRAINT device_commands_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_diagnostic_results
    ADD CONSTRAINT device_diagnostic_results_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_diagnostic_results
    ADD CONSTRAINT device_diagnostic_results_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.device_diagnostic_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_diagnostic_sessions
    ADD CONSTRAINT device_diagnostic_sessions_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_diagnostic_sessions
    ADD CONSTRAINT device_diagnostic_sessions_gateway_id_fkey FOREIGN KEY (gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_diagnostic_sessions
    ADD CONSTRAINT device_diagnostic_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_audit_logs
    ADD CONSTRAINT device_group_audit_logs_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.device_groups(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_audit_logs
    ADD CONSTRAINT device_group_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_members
    ADD CONSTRAINT device_group_members_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_members
    ADD CONSTRAINT device_group_members_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.device_groups(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_operation_results
    ADD CONSTRAINT device_group_operation_results_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_operation_results
    ADD CONSTRAINT device_group_operation_results_operation_id_fkey FOREIGN KEY (operation_id) REFERENCES public.device_group_operations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_operations
    ADD CONSTRAINT device_group_operations_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.device_groups(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_group_operations
    ADD CONSTRAINT device_group_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.device_profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_groups
    ADD CONSTRAINT device_groups_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_health_rules
    ADD CONSTRAINT device_health_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_health_snapshots
    ADD CONSTRAINT device_health_snapshots_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_profile_deployments
    ADD CONSTRAINT device_profile_deployments_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.device_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_profile_deployments
    ADD CONSTRAINT device_profile_deployments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_profiles
    ADD CONSTRAINT device_profiles_device_type_id_fkey FOREIGN KEY (device_type_id) REFERENCES public.device_types(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_profiles
    ADD CONSTRAINT device_profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_protocol_mappings
    ADD CONSTRAINT device_protocol_mappings_device_type_id_fkey FOREIGN KEY (device_type_id) REFERENCES public.device_types(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_protocol_mappings
    ADD CONSTRAINT device_protocol_mappings_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.device_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_protocol_mappings
    ADD CONSTRAINT device_protocol_mappings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_recovery_operations
    ADD CONSTRAINT device_recovery_operations_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_recovery_operations
    ADD CONSTRAINT device_recovery_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scene_actions
    ADD CONSTRAINT device_scene_actions_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scene_actions
    ADD CONSTRAINT device_scene_actions_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.device_groups(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scene_actions
    ADD CONSTRAINT device_scene_actions_scene_id_fkey FOREIGN KEY (scene_id) REFERENCES public.device_scenes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scene_executions
    ADD CONSTRAINT device_scene_executions_scene_id_fkey FOREIGN KEY (scene_id) REFERENCES public.device_scenes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scene_executions
    ADD CONSTRAINT device_scene_executions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_scenes
    ADD CONSTRAINT device_scenes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_schedule_executions
    ADD CONSTRAINT device_schedule_executions_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.device_schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_schedule_executions
    ADD CONSTRAINT device_schedule_executions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_schedule_timeline_events
    ADD CONSTRAINT device_schedule_timeline_events_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.device_schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_schedules
    ADD CONSTRAINT device_schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_telemetry
    ADD CONSTRAINT device_telemetry_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_telemetry
    ADD CONSTRAINT device_telemetry_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_type_capabilities
    ADD CONSTRAINT device_type_capabilities_capability_id_fkey FOREIGN KEY (capability_id) REFERENCES public.device_capabilities(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_type_capabilities
    ADD CONSTRAINT device_type_capabilities_device_type_id_fkey FOREIGN KEY (device_type_id) REFERENCES public.device_types(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.device_types
    ADD CONSTRAINT device_types_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.device_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.device_types
    ADD CONSTRAINT device_types_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_device_type_id_fkey FOREIGN KEY (device_type_id) REFERENCES public.device_types(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_gateway_id_fkey FOREIGN KEY (gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.device_profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.devices
    ADD CONSTRAINT devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_activity_logs
    ADD CONSTRAINT document_activity_logs_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_activity_logs
    ADD CONSTRAINT document_activity_logs_folder_id_fkey FOREIGN KEY (folder_id) REFERENCES public.document_folders(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_activity_logs
    ADD CONSTRAINT document_activity_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.document_approvals
    ADD CONSTRAINT document_approvals_approver_id_fkey FOREIGN KEY (approver_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.document_approvals
    ADD CONSTRAINT document_approvals_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_approvals
    ADD CONSTRAINT document_approvals_requester_id_fkey FOREIGN KEY (requester_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_favorites
    ADD CONSTRAINT document_favorites_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_favorites
    ADD CONSTRAINT document_favorites_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_folders
    ADD CONSTRAINT document_folders_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.document_folders(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_recent_activity
    ADD CONSTRAINT document_recent_activity_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_recent_activity
    ADD CONSTRAINT document_recent_activity_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_requests
    ADD CONSTRAINT document_requests_assigned_to_id_fkey FOREIGN KEY (assigned_to_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.document_requests
    ADD CONSTRAINT document_requests_fulfilled_document_id_fkey FOREIGN KEY (fulfilled_document_id) REFERENCES public.user_documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.document_requests
    ADD CONSTRAINT document_requests_requester_id_fkey FOREIGN KEY (requester_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_shares
    ADD CONSTRAINT document_shares_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_shares
    ADD CONSTRAINT document_shares_folder_id_fkey FOREIGN KEY (folder_id) REFERENCES public.document_folders(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_shares
    ADD CONSTRAINT document_shares_shared_by_id_fkey FOREIGN KEY (shared_by_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.document_versions
    ADD CONSTRAINT document_versions_uploaded_by_id_fkey FOREIGN KEY (uploaded_by_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.documents
    ADD CONSTRAINT documents_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_documents
    ADD CONSTRAINT driver_documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_documents
    ADD CONSTRAINT driver_documents_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_documents
    ADD CONSTRAINT driver_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_documents
    ADD CONSTRAINT driver_documents_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_performance
    ADD CONSTRAINT driver_performance_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_training
    ADD CONSTRAINT driver_training_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_training
    ADD CONSTRAINT driver_training_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_training
    ADD CONSTRAINT driver_training_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_training
    ADD CONSTRAINT driver_training_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_violations
    ADD CONSTRAINT driver_violations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.driver_violations
    ADD CONSTRAINT driver_violations_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_violations
    ADD CONSTRAINT driver_violations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.driver_violations
    ADD CONSTRAINT driver_violations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.drivers
    ADD CONSTRAINT drivers_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.emergency_alerts
    ADD CONSTRAINT emergency_alerts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.emergency_alerts
    ADD CONSTRAINT emergency_alerts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.emergency_alerts
    ADD CONSTRAINT emergency_alerts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.emergency_alerts
    ADD CONSTRAINT emergency_alerts_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.emergency_contacts
    ADD CONSTRAINT emergency_contacts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.emergency_contacts
    ADD CONSTRAINT emergency_contacts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.emergency_contacts
    ADD CONSTRAINT emergency_contacts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_employee_profile_id_fkey FOREIGN KEY (employee_profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_hr_owner_id_fkey FOREIGN KEY (hr_owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_reporting_manager_id_fkey FOREIGN KEY (reporting_manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.employee_onboarding
    ADD CONSTRAINT employee_onboarding_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.enterprise_audit_dashboard_metrics
    ADD CONSTRAINT enterprise_audit_dashboard_metrics_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_audit_logs
    ADD CONSTRAINT enterprise_audit_logs_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_audit_logs
    ADD CONSTRAINT enterprise_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_audit_reports
    ADD CONSTRAINT enterprise_audit_reports_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_audit_retention_policies
    ADD CONSTRAINT enterprise_audit_retention_policies_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_data_operations
    ADD CONSTRAINT enterprise_data_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.enterprise_data_operations
    ADD CONSTRAINT enterprise_data_operations_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.enterprise_data_templates
    ADD CONSTRAINT enterprise_data_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.enterprise_import_export_metrics
    ADD CONSTRAINT enterprise_import_export_metrics_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.enterprise_mapping_profiles
    ADD CONSTRAINT enterprise_mapping_profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.enterprise_scheduled_exports
    ADD CONSTRAINT enterprise_scheduled_exports_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.event_registrations
    ADD CONSTRAINT event_registrations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.events
    ADD CONSTRAINT events_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_activity_logs
    ADD CONSTRAINT exam_activity_logs_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_activity_logs
    ADD CONSTRAINT exam_activity_logs_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_activity_logs
    ADD CONSTRAINT exam_activity_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_announcement_id_fkey FOREIGN KEY (announcement_id) REFERENCES public.exam_announcements(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcement_recipients
    ADD CONSTRAINT exam_announcement_recipients_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcements
    ADD CONSTRAINT exam_announcements_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcements
    ADD CONSTRAINT exam_announcements_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_announcements
    ADD CONSTRAINT exam_announcements_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_grading_details
    ADD CONSTRAINT exam_grading_details_scheme_id_fkey FOREIGN KEY (scheme_id) REFERENCES public.exam_grading_schemes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_grading_details
    ADD CONSTRAINT exam_grading_details_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_grading_schemes
    ADD CONSTRAINT exam_grading_schemes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_escalated_to_fkey FOREIGN KEY (escalated_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_incidents
    ADD CONSTRAINT exam_incidents_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.exam_sessions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_instructions
    ADD CONSTRAINT exam_instructions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_entered_by_fkey FOREIGN KEY (entered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_marks_entries
    ADD CONSTRAINT exam_marks_entries_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_started_by_fkey FOREIGN KEY (started_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_monitoring_sessions
    ADD CONSTRAINT exam_monitoring_sessions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_paper_blueprints
    ADD CONSTRAINT exam_paper_blueprints_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_paper_blueprints
    ADD CONSTRAINT exam_paper_blueprints_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_paper_versions
    ADD CONSTRAINT exam_paper_versions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_paper_versions
    ADD CONSTRAINT exam_paper_versions_saved_by_fkey FOREIGN KEY (saved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_paper_versions
    ADD CONSTRAINT exam_paper_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_prestart_sessions
    ADD CONSTRAINT exam_prestart_sessions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_prestart_sessions
    ADD CONSTRAINT exam_prestart_sessions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_question_bank_id_fkey FOREIGN KEY (question_bank_id) REFERENCES public.question_bank(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.exam_questions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_submission_id_fkey FOREIGN KEY (submission_id) REFERENCES public.exam_submissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_question_issue_reports
    ADD CONSTRAINT exam_question_issue_reports_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_question_bank_id_fkey FOREIGN KEY (question_bank_id) REFERENCES public.question_bank(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.exam_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_questions
    ADD CONSTRAINT exam_questions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_sections
    ADD CONSTRAINT exam_sections_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_sections
    ADD CONSTRAINT exam_sections_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_active_question_fkey FOREIGN KEY (active_question) REFERENCES public.exam_questions(id);

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id);

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.exam_sessions
    ADD CONSTRAINT exam_sessions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_student_grants
    ADD CONSTRAINT exam_student_grants_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id);

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.exam_submissions
    ADD CONSTRAINT exam_submissions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.exams
    ADD CONSTRAINT exams_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.fees
    ADD CONSTRAINT fees_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.fees
    ADD CONSTRAINT fees_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.fees
    ADD CONSTRAINT fees_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.fees
    ADD CONSTRAINT fees_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.finance_budgets
    ADD CONSTRAINT finance_budgets_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.finance_budgets
    ADD CONSTRAINT finance_budgets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.finance_budgets
    ADD CONSTRAINT finance_budgets_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.finance_manual_entries
    ADD CONSTRAINT finance_manual_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.finance_manual_entries
    ADD CONSTRAINT finance_manual_entries_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.finance_manual_entries
    ADD CONSTRAINT finance_manual_entries_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_assets
    ADD CONSTRAINT floor_plan_assets_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_floor_plan_id_fkey FOREIGN KEY (floor_plan_id) REFERENCES public.floor_plan_assets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.floor_plan_markers
    ADD CONSTRAINT floor_plan_markers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.gps_devices
    ADD CONSTRAINT gps_devices_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id);

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.grading_policies
    ADD CONSTRAINT grading_policies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.groups(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.group_members
    ADD CONSTRAINT group_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.groups
    ADD CONSTRAINT groups_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.groups
    ADD CONSTRAINT groups_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.groups
    ADD CONSTRAINT groups_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id);

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_graded_by_fkey FOREIGN KEY (graded_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_homework_id_fkey FOREIGN KEY (homework_id) REFERENCES public.homework(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.homework_submissions
    ADD CONSTRAINT homework_submissions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.homework
    ADD CONSTRAINT homework_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_admissions
    ADD CONSTRAINT hostel_admissions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_allocation_id_fkey FOREIGN KEY (allocation_id) REFERENCES public.hostel_allocations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_from_bed_id_fkey FOREIGN KEY (from_bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_from_room_id_fkey FOREIGN KEY (from_room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_to_bed_id_fkey FOREIGN KEY (to_bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocation_events
    ADD CONSTRAINT hostel_allocation_events_to_room_id_fkey FOREIGN KEY (to_room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_allocations
    ADD CONSTRAINT hostel_allocations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_conducted_by_staff_id_fkey FOREIGN KEY (conducted_by_staff_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_asset_audits
    ADD CONSTRAINT hostel_asset_audits_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_beds
    ADD CONSTRAINT hostel_beds_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_billing_schedules
    ADD CONSTRAINT hostel_billing_schedules_fee_plan_id_fkey FOREIGN KEY (fee_plan_id) REFERENCES public.hostel_fee_plans(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_billing_schedules
    ADD CONSTRAINT hostel_billing_schedules_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_billing_schedules
    ADD CONSTRAINT hostel_billing_schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.hostel_campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_buildings
    ADD CONSTRAINT hostel_buildings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_campuses
    ADD CONSTRAINT hostel_campuses_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_campuses
    ADD CONSTRAINT hostel_campuses_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_campuses
    ADD CONSTRAINT hostel_campuses_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_campuses
    ADD CONSTRAINT hostel_campuses_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaint_assignments
    ADD CONSTRAINT hostel_complaint_assignments_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaint_assignments
    ADD CONSTRAINT hostel_complaint_assignments_assigned_user_id_fkey FOREIGN KEY (assigned_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_assignments
    ADD CONSTRAINT hostel_complaint_assignments_complaint_id_fkey FOREIGN KEY (complaint_id) REFERENCES public.hostel_complaints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_assignments
    ADD CONSTRAINT hostel_complaint_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_comments
    ADD CONSTRAINT hostel_complaint_comments_author_user_id_fkey FOREIGN KEY (author_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_comments
    ADD CONSTRAINT hostel_complaint_comments_complaint_id_fkey FOREIGN KEY (complaint_id) REFERENCES public.hostel_complaints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_comments
    ADD CONSTRAINT hostel_complaint_comments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_feedback
    ADD CONSTRAINT hostel_complaint_feedback_complaint_id_fkey FOREIGN KEY (complaint_id) REFERENCES public.hostel_complaints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_feedback
    ADD CONSTRAINT hostel_complaint_feedback_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_feedback
    ADD CONSTRAINT hostel_complaint_feedback_submitted_by_user_id_fkey FOREIGN KEY (submitted_by_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_sla_rules
    ADD CONSTRAINT hostel_complaint_sla_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_status_history
    ADD CONSTRAINT hostel_complaint_status_history_actor_user_id_fkey FOREIGN KEY (actor_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaint_status_history
    ADD CONSTRAINT hostel_complaint_status_history_complaint_id_fkey FOREIGN KEY (complaint_id) REFERENCES public.hostel_complaints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaint_status_history
    ADD CONSTRAINT hostel_complaint_status_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_category_lookup_value_id_fkey FOREIGN KEY (category_lookup_value_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_equipment_id_fkey FOREIGN KEY (equipment_id) REFERENCES public.hostel_room_equipment(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_primary_assignee_user_id_fkey FOREIGN KEY (primary_assignee_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_reported_by_user_id_fkey FOREIGN KEY (reported_by_user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_subcategory_lookup_value_id_fkey FOREIGN KEY (subcategory_lookup_value_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_complaints
    ADD CONSTRAINT hostel_complaints_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_concessions
    ADD CONSTRAINT hostel_concessions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_concessions
    ADD CONSTRAINT hostel_concessions_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.hostel_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_concessions
    ADD CONSTRAINT hostel_concessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_concessions
    ADD CONSTRAINT hostel_concessions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_fee_ledger
    ADD CONSTRAINT hostel_fee_ledger_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_fee_ledger
    ADD CONSTRAINT hostel_fee_ledger_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_fee_ledger
    ADD CONSTRAINT hostel_fee_ledger_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_fee_plan_heads
    ADD CONSTRAINT hostel_fee_plan_heads_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.hostel_fee_plans(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_fee_plans
    ADD CONSTRAINT hostel_fee_plans_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_floors
    ADD CONSTRAINT hostel_floors_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_gate_passes
    ADD CONSTRAINT hostel_gate_passes_generated_by_fkey FOREIGN KEY (generated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_gate_passes
    ADD CONSTRAINT hostel_gate_passes_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.hostel_leave_outing_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_gate_passes
    ADD CONSTRAINT hostel_gate_passes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_gate_passes
    ADD CONSTRAINT hostel_gate_passes_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_booked_by_user_id_fkey FOREIGN KEY (booked_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_guest_room_bookings
    ADD CONSTRAINT hostel_guest_room_bookings_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.hostel_visitors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_invoice_items
    ADD CONSTRAINT hostel_invoice_items_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.hostel_invoices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_fee_plan_id_fkey FOREIGN KEY (fee_plan_id) REFERENCES public.hostel_fee_plans(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_invoices
    ADD CONSTRAINT hostel_invoices_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_approvals
    ADD CONSTRAINT hostel_leave_outing_approvals_approver_user_id_fkey FOREIGN KEY (approver_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_approvals
    ADD CONSTRAINT hostel_leave_outing_approvals_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.hostel_leave_outing_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_approvals
    ADD CONSTRAINT hostel_leave_outing_approvals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_exit_verified_by_fkey FOREIGN KEY (exit_verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_return_verified_by_fkey FOREIGN KEY (return_verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_requests
    ADD CONSTRAINT hostel_leave_outing_requests_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_leave_outing_settings
    ADD CONSTRAINT hostel_leave_outing_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_leave_outing_settings
    ADD CONSTRAINT hostel_leave_outing_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_equipment_id_fkey FOREIGN KEY (equipment_id) REFERENCES public.hostel_room_equipment(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_reported_by_fkey FOREIGN KEY (reported_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_maintenance_tickets
    ADD CONSTRAINT hostel_maintenance_tickets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_attendance
    ADD CONSTRAINT hostel_mess_attendance_scanned_by_staff_id_fkey FOREIGN KEY (scanned_by_staff_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_mess_attendance
    ADD CONSTRAINT hostel_mess_attendance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_attendance
    ADD CONSTRAINT hostel_mess_attendance_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_dietary_profiles
    ADD CONSTRAINT hostel_mess_dietary_profiles_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_dietary_profiles
    ADD CONSTRAINT hostel_mess_dietary_profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_dietary_profiles
    ADD CONSTRAINT hostel_mess_dietary_profiles_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_menus
    ADD CONSTRAINT hostel_mess_menus_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_menus
    ADD CONSTRAINT hostel_mess_menus_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_rebates
    ADD CONSTRAINT hostel_mess_rebates_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_mess_rebates
    ADD CONSTRAINT hostel_mess_rebates_leave_request_id_fkey FOREIGN KEY (leave_request_id) REFERENCES public.hostel_leave_outing_requests(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_mess_rebates
    ADD CONSTRAINT hostel_mess_rebates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_mess_rebates
    ADD CONSTRAINT hostel_mess_rebates_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_gate_pass_id_fkey FOREIGN KEY (gate_pass_id) REFERENCES public.hostel_gate_passes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.hostel_leave_outing_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_movement_logs
    ADD CONSTRAINT hostel_movement_logs_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_bed_id_fkey FOREIGN KEY (bed_id) REFERENCES public.hostel_beds(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.hostel_night_attendance_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_night_attendance_records
    ADD CONSTRAINT hostel_night_attendance_records_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_night_attendance_sessions
    ADD CONSTRAINT hostel_night_attendance_sessions_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_sessions
    ADD CONSTRAINT hostel_night_attendance_sessions_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_night_attendance_sessions
    ADD CONSTRAINT hostel_night_attendance_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_night_attendance_sessions
    ADD CONSTRAINT hostel_night_attendance_sessions_taken_by_staff_id_fkey FOREIGN KEY (taken_by_staff_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_collected_by_fkey FOREIGN KEY (collected_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.hostel_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_reversed_by_fkey FOREIGN KEY (reversed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_payments
    ADD CONSTRAINT hostel_payments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_penalties
    ADD CONSTRAINT hostel_penalties_added_by_fkey FOREIGN KEY (added_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_penalties
    ADD CONSTRAINT hostel_penalties_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.hostel_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_penalties
    ADD CONSTRAINT hostel_penalties_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_penalties
    ADD CONSTRAINT hostel_penalties_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_deposit_id_fkey FOREIGN KEY (deposit_id) REFERENCES public.hostel_security_deposits(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.hostel_payments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_refund_requests
    ADD CONSTRAINT hostel_refund_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_equipment_type_id_fkey FOREIGN KEY (equipment_type_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.hostel_rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_room_equipment
    ADD CONSTRAINT hostel_room_equipment_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_room_type_id_fkey FOREIGN KEY (room_type_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_rooms
    ADD CONSTRAINT hostel_rooms_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_security_deposits
    ADD CONSTRAINT hostel_security_deposits_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_security_deposits
    ADD CONSTRAINT hostel_security_deposits_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_security_deposits
    ADD CONSTRAINT hostel_security_deposits_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_activities
    ADD CONSTRAINT hostel_staff_activities_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.hostel_staff_assignments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_activities
    ADD CONSTRAINT hostel_staff_activities_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_activities
    ADD CONSTRAINT hostel_staff_activities_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_activities
    ADD CONSTRAINT hostel_staff_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_assignment_areas
    ADD CONSTRAINT hostel_staff_assignment_areas_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.hostel_staff_assignments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.hostel_buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.hostel_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_hostel_id_fkey FOREIGN KEY (hostel_id) REFERENCES public.hostel_buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_supervisor_id_fkey FOREIGN KEY (supervisor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_assignments
    ADD CONSTRAINT hostel_staff_assignments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.hostel_staff_assignments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_documents
    ADD CONSTRAINT hostel_staff_documents_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_assignment_id_fkey FOREIGN KEY (assignment_id) REFERENCES public.hostel_staff_assignments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_substitute_staff_id_fkey FOREIGN KEY (substitute_staff_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_staff_leaves
    ADD CONSTRAINT hostel_staff_leaves_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_accounts
    ADD CONSTRAINT hostel_student_accounts_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_accounts
    ADD CONSTRAINT hostel_student_accounts_fee_plan_id_fkey FOREIGN KEY (fee_plan_id) REFERENCES public.hostel_fee_plans(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_accounts
    ADD CONSTRAINT hostel_student_accounts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_accounts
    ADD CONSTRAINT hostel_student_accounts_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_activities
    ADD CONSTRAINT hostel_student_activities_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_activities
    ADD CONSTRAINT hostel_student_activities_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_activities
    ADD CONSTRAINT hostel_student_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_activities
    ADD CONSTRAINT hostel_student_activities_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_documents
    ADD CONSTRAINT hostel_student_documents_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_fee_heads
    ADD CONSTRAINT hostel_student_fee_heads_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_student_fee_heads
    ADD CONSTRAINT hostel_student_fee_heads_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_student_fee_heads
    ADD CONSTRAINT hostel_student_fee_heads_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_visitors
    ADD CONSTRAINT hostel_visitors_admission_id_fkey FOREIGN KEY (admission_id) REFERENCES public.hostel_admissions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_visitors
    ADD CONSTRAINT hostel_visitors_allowed_by_staff_id_fkey FOREIGN KEY (allowed_by_staff_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hostel_visitors
    ADD CONSTRAINT hostel_visitors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hostel_visitors
    ADD CONSTRAINT hostel_visitors_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_access
    ADD CONSTRAINT hr_document_access_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.hr_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_access
    ADD CONSTRAINT hr_document_access_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_access
    ADD CONSTRAINT hr_document_access_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_activity
    ADD CONSTRAINT hr_document_activity_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_activity
    ADD CONSTRAINT hr_document_activity_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_categories
    ADD CONSTRAINT hr_document_categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT hr_document_templates_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.hr_document_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT hr_document_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT hr_document_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_templates
    ADD CONSTRAINT hr_document_templates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_document_versions
    ADD CONSTRAINT hr_document_versions_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.hr_documents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_versions
    ADD CONSTRAINT hr_document_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_document_versions
    ADD CONSTRAINT hr_document_versions_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.hr_document_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_linked_employee_id_fkey FOREIGN KEY (linked_employee_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_linked_policy_id_fkey FOREIGN KEY (linked_policy_id) REFERENCES public.hr_policies(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_documents
    ADD CONSTRAINT hr_documents_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.hr_document_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_policy_owner_id_fkey FOREIGN KEY (policy_owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policies
    ADD CONSTRAINT hr_policies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policy_acknowledgements
    ADD CONSTRAINT hr_policy_acknowledgements_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.hr_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_acknowledgements
    ADD CONSTRAINT hr_policy_acknowledgements_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_acknowledgements
    ADD CONSTRAINT hr_policy_acknowledgements_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_approvals
    ADD CONSTRAINT hr_policy_approvals_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policy_approvals
    ADD CONSTRAINT hr_policy_approvals_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.hr_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_approvals
    ADD CONSTRAINT hr_policy_approvals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_attachments
    ADD CONSTRAINT hr_policy_attachments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policy_attachments
    ADD CONSTRAINT hr_policy_attachments_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.hr_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_attachments
    ADD CONSTRAINT hr_policy_attachments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_attachments
    ADD CONSTRAINT hr_policy_attachments_version_id_fkey FOREIGN KEY (version_id) REFERENCES public.hr_policy_versions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_audience
    ADD CONSTRAINT hr_policy_audience_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.hr_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_audience
    ADD CONSTRAINT hr_policy_audience_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_versions
    ADD CONSTRAINT hr_policy_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_policy_versions
    ADD CONSTRAINT hr_policy_versions_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.hr_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_policy_versions
    ADD CONSTRAINT hr_policy_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_activity
    ADD CONSTRAINT hr_training_activity_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_attendance
    ADD CONSTRAINT hr_training_attendance_enrollment_id_fkey FOREIGN KEY (enrollment_id) REFERENCES public.hr_training_enrollments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_attendance
    ADD CONSTRAINT hr_training_attendance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_attendance
    ADD CONSTRAINT hr_training_attendance_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.hr_training_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_categories
    ADD CONSTRAINT hr_training_categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_certificates
    ADD CONSTRAINT hr_training_certificates_enrollment_id_fkey FOREIGN KEY (enrollment_id) REFERENCES public.hr_training_enrollments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_training_certificates
    ADD CONSTRAINT hr_training_certificates_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_certificates
    ADD CONSTRAINT hr_training_certificates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_enrollments
    ADD CONSTRAINT hr_training_enrollments_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_enrollments
    ADD CONSTRAINT hr_training_enrollments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_feedback
    ADD CONSTRAINT hr_training_feedback_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_feedback
    ADD CONSTRAINT hr_training_feedback_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_learning_path_courses
    ADD CONSTRAINT hr_training_learning_path_courses_learning_path_id_fkey FOREIGN KEY (learning_path_id) REFERENCES public.hr_training_learning_paths(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_learning_path_courses
    ADD CONSTRAINT hr_training_learning_path_courses_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_learning_paths
    ADD CONSTRAINT hr_training_learning_paths_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_materials
    ADD CONSTRAINT hr_training_materials_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_materials
    ADD CONSTRAINT hr_training_materials_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_programs
    ADD CONSTRAINT hr_training_programs_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.hr_training_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.hr_training_programs
    ADD CONSTRAINT hr_training_programs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_sessions
    ADD CONSTRAINT hr_training_sessions_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.hr_training_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_sessions
    ADD CONSTRAINT hr_training_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.hr_training_skill_gaps
    ADD CONSTRAINT hr_training_skill_gaps_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.infra_alerts
    ADD CONSTRAINT infra_alerts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_alerts
    ADD CONSTRAINT infra_alerts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.infra_alerts
    ADD CONSTRAINT infra_alerts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_institute_metrics
    ADD CONSTRAINT infra_institute_metrics_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_institute_metrics
    ADD CONSTRAINT infra_institute_metrics_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.infra_institute_metrics
    ADD CONSTRAINT infra_institute_metrics_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_servers
    ADD CONSTRAINT infra_servers_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_servers
    ADD CONSTRAINT infra_servers_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_services
    ADD CONSTRAINT infra_services_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.infra_services
    ADD CONSTRAINT infra_services_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institution_payment_settings
    ADD CONSTRAINT institution_payment_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institution_xp_wallets
    ADD CONSTRAINT institution_xp_wallets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_po_id_fkey FOREIGN KEY (po_id) REFERENCES public.inventory_purchase_orders(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_received_by_fkey FOREIGN KEY (received_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_goods_receipts
    ADD CONSTRAINT inventory_goods_receipts_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.inventory_suppliers(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_items
    ADD CONSTRAINT inventory_items_preferred_store_id_fkey FOREIGN KEY (preferred_store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_items
    ADD CONSTRAINT inventory_items_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_purchase_order_items
    ADD CONSTRAINT inventory_purchase_order_items_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.inventory_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_purchase_order_items
    ADD CONSTRAINT inventory_purchase_order_items_po_id_fkey FOREIGN KEY (po_id) REFERENCES public.inventory_purchase_orders(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_purchase_order_items
    ADD CONSTRAINT inventory_purchase_order_items_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_purchase_orders
    ADD CONSTRAINT inventory_purchase_orders_supplier_id_fkey FOREIGN KEY (supplier_id) REFERENCES public.inventory_suppliers(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_sales_order_items
    ADD CONSTRAINT inventory_sales_order_items_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.inventory_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_sales_order_items
    ADD CONSTRAINT inventory_sales_order_items_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_sales_order_items
    ADD CONSTRAINT inventory_sales_order_items_so_id_fkey FOREIGN KEY (so_id) REFERENCES public.inventory_sales_orders(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT inventory_sales_orders_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT inventory_sales_orders_customer_id_fkey FOREIGN KEY (customer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT inventory_sales_orders_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_sales_orders
    ADD CONSTRAINT inventory_sales_orders_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_stock_balances
    ADD CONSTRAINT inventory_stock_balances_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.inventory_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_stock_balances
    ADD CONSTRAINT inventory_stock_balances_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_stock_balances
    ADD CONSTRAINT inventory_stock_balances_store_id_fkey FOREIGN KEY (store_id) REFERENCES public.inventory_stores(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_destination_store_id_fkey FOREIGN KEY (destination_store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.inventory_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_stock_movements
    ADD CONSTRAINT inventory_stock_movements_source_store_id_fkey FOREIGN KEY (source_store_id) REFERENCES public.inventory_stores(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_stores
    ADD CONSTRAINT inventory_stores_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.inventory_stores
    ADD CONSTRAINT inventory_stores_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.inventory_suppliers
    ADD CONSTRAINT inventory_suppliers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.invigilator_actions
    ADD CONSTRAINT invigilator_actions_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.exam_sessions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_certificates
    ADD CONSTRAINT iot_certificates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_control_log
    ADD CONSTRAINT iot_control_log_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_control_log
    ADD CONSTRAINT iot_control_log_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.iot_control_log
    ADD CONSTRAINT iot_control_log_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_device_states
    ADD CONSTRAINT iot_device_states_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_device_states
    ADD CONSTRAINT iot_device_states_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.iot_device_states
    ADD CONSTRAINT iot_device_states_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_devices
    ADD CONSTRAINT iot_devices_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_devices
    ADD CONSTRAINT iot_devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.iot_devices
    ADD CONSTRAINT iot_devices_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_discovered_devices
    ADD CONSTRAINT iot_discovered_devices_gateway_id_fkey FOREIGN KEY (gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_discovered_devices
    ADD CONSTRAINT iot_discovered_devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_gateway_operations
    ADD CONSTRAINT iot_gateway_operations_gateway_id_fkey FOREIGN KEY (gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_gateway_operations
    ADD CONSTRAINT iot_gateway_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_integration_logs
    ADD CONSTRAINT iot_integration_logs_gateway_id_fkey FOREIGN KEY (gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_integration_logs
    ADD CONSTRAINT iot_integration_logs_integration_id_fkey FOREIGN KEY (integration_id) REFERENCES public.iot_integrations(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_integration_logs
    ADD CONSTRAINT iot_integration_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_integrations
    ADD CONSTRAINT iot_integrations_assigned_gateway_id_fkey FOREIGN KEY (assigned_gateway_id) REFERENCES public.campus_iot_gateways(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_integrations
    ADD CONSTRAINT iot_integrations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_protocols
    ADD CONSTRAINT iot_protocols_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.iot_scheduled_actions
    ADD CONSTRAINT iot_scheduled_actions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_scheduled_actions
    ADD CONSTRAINT iot_scheduled_actions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.iot_scheduled_actions
    ADD CONSTRAINT iot_scheduled_actions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.iot_webhooks
    ADD CONSTRAINT iot_webhooks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.it_support_ticket_attachments
    ADD CONSTRAINT it_support_ticket_attachments_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.it_support_tickets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.it_support_ticket_messages
    ADD CONSTRAINT it_support_ticket_messages_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.it_support_tickets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_escalated_to_platform_user_id_fkey FOREIGN KEY (escalated_to_platform_user_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.it_support_tickets
    ADD CONSTRAINT it_support_tickets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.knowledge_base
    ADD CONSTRAINT knowledge_base_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.knowledge_base
    ADD CONSTRAINT knowledge_base_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.knowledge_base
    ADD CONSTRAINT knowledge_base_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_applicant_id_fkey FOREIGN KEY (applicant_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_leave_type_id_fkey FOREIGN KEY (leave_type_id) REFERENCES public.leave_types(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.leave_applications
    ADD CONSTRAINT leave_applications_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.leave_audit_logs
    ADD CONSTRAINT leave_audit_logs_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.leave_audit_logs
    ADD CONSTRAINT leave_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.leave_audit_logs
    ADD CONSTRAINT leave_audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.leave_balances
    ADD CONSTRAINT leave_balances_leave_type_id_fkey FOREIGN KEY (leave_type_id) REFERENCES public.leave_types(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.leave_balances
    ADD CONSTRAINT leave_balances_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.leave_balances
    ADD CONSTRAINT leave_balances_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.leave_types
    ADD CONSTRAINT leave_types_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_current_borrower_id_fkey FOREIGN KEY (current_borrower_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_copies
    ADD CONSTRAINT library_book_copies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_book_interactions
    ADD CONSTRAINT library_book_interactions_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_interactions
    ADD CONSTRAINT library_book_interactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_interactions
    ADD CONSTRAINT library_book_interactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_reviews
    ADD CONSTRAINT library_book_reviews_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_reviews
    ADD CONSTRAINT library_book_reviews_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_book_reviews
    ADD CONSTRAINT library_book_reviews_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_book_type_id_fkey FOREIGN KEY (book_type_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_language_id_fkey FOREIGN KEY (language_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.library_books
    ADD CONSTRAINT library_books_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_copy_id_fkey FOREIGN KEY (copy_id) REFERENCES public.library_book_copies(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_issued_by_fkey FOREIGN KEY (issued_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_received_by_fkey FOREIGN KEY (received_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_borrows
    ADD CONSTRAINT library_borrows_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_borrow_id_fkey FOREIGN KEY (borrow_id) REFERENCES public.library_borrows(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_copy_id_fkey FOREIGN KEY (copy_id) REFERENCES public.library_book_copies(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_circulation_activities
    ADD CONSTRAINT library_circulation_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.library_requests(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_digital_access_permissions
    ADD CONSTRAINT library_digital_access_permissions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_digital_files
    ADD CONSTRAINT library_digital_files_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_digital_files
    ADD CONSTRAINT library_digital_files_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_digital_files
    ADD CONSTRAINT library_digital_files_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_borrow_id_fkey FOREIGN KEY (borrow_id) REFERENCES public.library_borrows(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_collected_by_fkey FOREIGN KEY (collected_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_fine_id_fkey FOREIGN KEY (fine_id) REFERENCES public.library_fines(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_fine_payments
    ADD CONSTRAINT library_fine_payments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_fines
    ADD CONSTRAINT library_fines_borrow_id_fkey FOREIGN KEY (borrow_id) REFERENCES public.library_borrows(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_fines
    ADD CONSTRAINT library_fines_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_fines
    ADD CONSTRAINT library_fines_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_fines
    ADD CONSTRAINT library_fines_waived_by_fkey FOREIGN KEY (waived_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_member_audits
    ADD CONSTRAINT library_member_audits_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_member_audits
    ADD CONSTRAINT library_member_audits_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_member_audits
    ADD CONSTRAINT library_member_audits_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_membership_type_id_fkey FOREIGN KEY (membership_type_id) REFERENCES public.lookup_values(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_suspended_by_fkey FOREIGN KEY (suspended_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_members
    ADD CONSTRAINT library_members_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.library_reading_progress
    ADD CONSTRAINT library_reading_progress_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_reading_progress
    ADD CONSTRAINT library_reading_progress_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_reading_progress
    ADD CONSTRAINT library_reading_progress_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_attachments
    ADD CONSTRAINT library_request_attachments_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.library_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_attachments
    ADD CONSTRAINT library_request_attachments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_attachments
    ADD CONSTRAINT library_request_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_request_comments
    ADD CONSTRAINT library_request_comments_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_request_comments
    ADD CONSTRAINT library_request_comments_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.library_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_comments
    ADD CONSTRAINT library_request_comments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_status_history
    ADD CONSTRAINT library_request_status_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_request_status_history
    ADD CONSTRAINT library_request_status_history_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.library_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_request_status_history
    ADD CONSTRAINT library_request_status_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_book_id_fkey FOREIGN KEY (book_id) REFERENCES public.library_books(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_borrow_id_fkey FOREIGN KEY (borrow_id) REFERENCES public.library_borrows(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_canceled_by_fkey FOREIGN KEY (canceled_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_completed_by_fkey FOREIGN KEY (completed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_copy_id_fkey FOREIGN KEY (copy_id) REFERENCES public.library_book_copies(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_member_id_fkey FOREIGN KEY (member_id) REFERENCES public.library_members(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_processed_by_fkey FOREIGN KEY (processed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_requester_user_id_fkey FOREIGN KEY (requester_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.library_requests
    ADD CONSTRAINT library_requests_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_broadcasts
    ADD CONSTRAINT live_broadcasts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_broadcasts
    ADD CONSTRAINT live_broadcasts_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_agent_profiles
    ADD CONSTRAINT live_chat_agent_profiles_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_agent_profiles
    ADD CONSTRAINT live_chat_agent_profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.live_chat_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_new_agent_id_fkey FOREIGN KEY (new_agent_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_new_team_id_fkey FOREIGN KEY (new_team_id) REFERENCES public.live_chat_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_previous_agent_id_fkey FOREIGN KEY (previous_agent_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_previous_team_id_fkey FOREIGN KEY (previous_team_id) REFERENCES public.live_chat_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_assignment_history
    ADD CONSTRAINT live_chat_assignment_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_attachments
    ADD CONSTRAINT live_chat_attachments_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.live_chat_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_attachments
    ADD CONSTRAINT live_chat_attachments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_attachments
    ADD CONSTRAINT live_chat_attachments_uploaded_by_agent_id_fkey FOREIGN KEY (uploaded_by_agent_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_attachments
    ADD CONSTRAINT live_chat_attachments_uploaded_by_visitor_id_fkey FOREIGN KEY (uploaded_by_visitor_id) REFERENCES public.live_chat_visitors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_automation_logs
    ADD CONSTRAINT live_chat_automation_logs_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.live_chat_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_automation_logs
    ADD CONSTRAINT live_chat_automation_logs_rule_id_fkey FOREIGN KEY (rule_id) REFERENCES public.live_chat_automation_rules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_automation_logs
    ADD CONSTRAINT live_chat_automation_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_automation_rules
    ADD CONSTRAINT live_chat_automation_rules_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_automation_rules
    ADD CONSTRAINT live_chat_automation_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_automation_rules
    ADD CONSTRAINT live_chat_automation_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_automation_rules
    ADD CONSTRAINT live_chat_automation_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_configs
    ADD CONSTRAINT live_chat_configs_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_configs
    ADD CONSTRAINT live_chat_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_configs
    ADD CONSTRAINT live_chat_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_assigned_agent_id_fkey FOREIGN KEY (assigned_agent_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_assigned_team_id_fkey FOREIGN KEY (assigned_team_id) REFERENCES public.live_chat_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_linked_contact_query_id_fkey FOREIGN KEY (linked_contact_query_id) REFERENCES public.contact_queries(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_conversations
    ADD CONSTRAINT live_chat_conversations_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.live_chat_visitors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_messages
    ADD CONSTRAINT live_chat_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.live_chat_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_messages
    ADD CONSTRAINT live_chat_messages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_messages
    ADD CONSTRAINT live_chat_messages_sender_agent_id_fkey FOREIGN KEY (sender_agent_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_team_members
    ADD CONSTRAINT live_chat_team_members_profile_id_fkey FOREIGN KEY (profile_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_team_members
    ADD CONSTRAINT live_chat_team_members_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.live_chat_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_teams
    ADD CONSTRAINT live_chat_teams_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_teams
    ADD CONSTRAINT live_chat_teams_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_chat_teams
    ADD CONSTRAINT live_chat_teams_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_chat_visitors
    ADD CONSTRAINT live_chat_visitors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_daily_record_id_fkey FOREIGN KEY (daily_record_id) REFERENCES public.attendance_daily_records(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_period_record_id_fkey FOREIGN KEY (period_record_id) REFERENCES public.attendance_period_records(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_attendance
    ADD CONSTRAINT live_class_attendance_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_breakout_participants
    ADD CONSTRAINT live_class_breakout_participants_breakout_room_id_fkey FOREIGN KEY (breakout_room_id) REFERENCES public.live_class_breakout_rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_breakout_participants
    ADD CONSTRAINT live_class_breakout_participants_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_breakout_rooms
    ADD CONSTRAINT live_class_breakout_rooms_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_breakout_rooms
    ADD CONSTRAINT live_class_breakout_rooms_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chapters
    ADD CONSTRAINT live_class_chapters_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_chapters
    ADD CONSTRAINT live_class_chapters_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chapters
    ADD CONSTRAINT live_class_chapters_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chapters
    ADD CONSTRAINT live_class_chapters_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_chats
    ADD CONSTRAINT live_class_chats_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.live_class_comments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_comments
    ADD CONSTRAINT live_class_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_connection_segments
    ADD CONSTRAINT live_class_connection_segments_participant_id_fkey FOREIGN KEY (participant_id) REFERENCES public.live_class_participants(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_connection_segments
    ADD CONSTRAINT live_class_connection_segments_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_connection_segments
    ADD CONSTRAINT live_class_connection_segments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_invitations
    ADD CONSTRAINT live_class_guest_invitations_invited_by_fkey FOREIGN KEY (invited_by) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_invitations
    ADD CONSTRAINT live_class_guest_invitations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_invitations
    ADD CONSTRAINT live_class_guest_invitations_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_participants
    ADD CONSTRAINT live_class_guest_participants_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_participants
    ADD CONSTRAINT live_class_guest_participants_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_requests
    ADD CONSTRAINT live_class_guest_requests_guest_id_fkey FOREIGN KEY (guest_id) REFERENCES public.live_class_guest_participants(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_requests
    ADD CONSTRAINT live_class_guest_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_guest_requests
    ADD CONSTRAINT live_class_guest_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_guest_requests
    ADD CONSTRAINT live_class_guest_requests_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_likes
    ADD CONSTRAINT live_class_likes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_notes
    ADD CONSTRAINT live_class_notes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_participants
    ADD CONSTRAINT live_class_participants_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_poll_responses
    ADD CONSTRAINT live_class_poll_responses_poll_id_fkey FOREIGN KEY (poll_id) REFERENCES public.live_class_polls(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_poll_responses
    ADD CONSTRAINT live_class_poll_responses_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_poll_responses
    ADD CONSTRAINT live_class_poll_responses_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_polls
    ADD CONSTRAINT live_class_polls_creator_id_fkey FOREIGN KEY (creator_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_polls
    ADD CONSTRAINT live_class_polls_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_polls
    ADD CONSTRAINT live_class_polls_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_question_votes
    ADD CONSTRAINT live_class_question_votes_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.live_class_questions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_question_votes
    ADD CONSTRAINT live_class_question_votes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_questions
    ADD CONSTRAINT live_class_questions_answered_by_fkey FOREIGN KEY (answered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_questions
    ADD CONSTRAINT live_class_questions_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_questions
    ADD CONSTRAINT live_class_questions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_questions
    ADD CONSTRAINT live_class_questions_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_ratings
    ADD CONSTRAINT live_class_ratings_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recent_codes
    ADD CONSTRAINT live_class_recent_codes_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recent_codes
    ADD CONSTRAINT live_class_recent_codes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_events
    ADD CONSTRAINT live_class_recording_events_recording_id_fkey FOREIGN KEY (recording_id) REFERENCES public.live_class_recordings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_events
    ADD CONSTRAINT live_class_recording_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_events
    ADD CONSTRAINT live_class_recording_events_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recording_settings
    ADD CONSTRAINT live_class_recording_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_settings
    ADD CONSTRAINT live_class_recording_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recording_shares
    ADD CONSTRAINT live_class_recording_shares_recording_id_fkey FOREIGN KEY (recording_id) REFERENCES public.live_class_recordings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_shares
    ADD CONSTRAINT live_class_recording_shares_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recording_shares
    ADD CONSTRAINT live_class_recording_shares_shared_by_fkey FOREIGN KEY (shared_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_recordings
    ADD CONSTRAINT live_class_recordings_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_resources
    ADD CONSTRAINT live_class_resources_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_resources
    ADD CONSTRAINT live_class_resources_live_class_id_fkey FOREIGN KEY (live_class_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_resources
    ADD CONSTRAINT live_class_resources_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_resources
    ADD CONSTRAINT live_class_resources_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_settings
    ADD CONSTRAINT live_class_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_last_saved_by_fkey FOREIGN KEY (last_saved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_owner_user_id_fkey FOREIGN KEY (owner_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_class_whiteboards
    ADD CONSTRAINT live_class_whiteboards_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.live_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_co_host_id_fkey FOREIGN KEY (co_host_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.live_classes
    ADD CONSTRAINT live_classes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_enrollment_id_fkey FOREIGN KEY (enrollment_id) REFERENCES public.lms_course_enrollments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_issued_by_fkey FOREIGN KEY (issued_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_certificates
    ADD CONSTRAINT lms_certificates_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_resource_id_fkey FOREIGN KEY (resource_id) REFERENCES public.lms_course_resources(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_health_issues
    ADD CONSTRAINT lms_content_health_issues_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_reporter_id_fkey FOREIGN KEY (reporter_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_content_issue_reports
    ADD CONSTRAINT lms_content_issue_reports_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_last_topic_id_fkey FOREIGN KEY (last_topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_enrollments
    ADD CONSTRAINT lms_course_enrollments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_linked_by_fkey FOREIGN KEY (linked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_resource_id_fkey FOREIGN KEY (resource_id) REFERENCES public.lms_course_resources(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_resource_links
    ADD CONSTRAINT lms_course_resource_links_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_archived_by_fkey FOREIGN KEY (archived_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_study_material_id_fkey FOREIGN KEY (study_material_id) REFERENCES public.study_materials(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_resources
    ADD CONSTRAINT lms_course_resources_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_versions
    ADD CONSTRAINT lms_course_versions_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_course_versions
    ADD CONSTRAINT lms_course_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_course_versions
    ADD CONSTRAINT lms_course_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussion_reactions
    ADD CONSTRAINT lms_discussion_reactions_discussion_id_fkey FOREIGN KEY (discussion_id) REFERENCES public.lms_discussions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussion_reactions
    ADD CONSTRAINT lms_discussion_reactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussion_reactions
    ADD CONSTRAINT lms_discussion_reactions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.lms_discussions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_discussions
    ADD CONSTRAINT lms_discussions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_health_validation_rules
    ADD CONSTRAINT lms_health_validation_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.user_documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_resource_id_fkey FOREIGN KEY (resource_id) REFERENCES public.lms_course_resources(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_resource_versions
    ADD CONSTRAINT lms_resource_versions_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_student_preferences
    ADD CONSTRAINT lms_student_preferences_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_student_preferences
    ADD CONSTRAINT lms_student_preferences_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_studio_settings
    ADD CONSTRAINT lms_studio_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_studio_settings
    ADD CONSTRAINT lms_studio_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_resource_id_fkey FOREIGN KEY (resource_id) REFERENCES public.lms_course_resources(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_study_material_id_fkey FOREIGN KEY (study_material_id) REFERENCES public.study_materials(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lms_teacher_assignments
    ADD CONSTRAINT lms_teacher_assignments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_from_building_id_fkey FOREIGN KEY (from_building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_from_floor_id_fkey FOREIGN KEY (from_floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_from_room_id_fkey FOREIGN KEY (from_room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_to_building_id_fkey FOREIGN KEY (to_building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_to_floor_id_fkey FOREIGN KEY (to_floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignment_history
    ADD CONSTRAINT location_device_assignment_history_to_room_id_fkey FOREIGN KEY (to_room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_mapped_by_fkey FOREIGN KEY (mapped_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.location_device_assignments
    ADD CONSTRAINT location_device_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_keys
    ADD CONSTRAINT lookup_keys_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.lookup_keys
    ADD CONSTRAINT lookup_keys_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.lookup_keys
    ADD CONSTRAINT lookup_keys_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_keys
    ADD CONSTRAINT lookup_keys_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.lookup_usage_registry
    ADD CONSTRAINT lookup_usage_registry_lookup_key_id_fkey FOREIGN KEY (lookup_key_id) REFERENCES public.lookup_keys(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_usage_registry
    ADD CONSTRAINT lookup_usage_registry_lookup_value_id_fkey FOREIGN KEY (lookup_value_id) REFERENCES public.lookup_values(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_usage_registry
    ADD CONSTRAINT lookup_usage_registry_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_lookup_key_id_fkey FOREIGN KEY (lookup_key_id) REFERENCES public.lookup_keys(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.lookup_values
    ADD CONSTRAINT lookup_values_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.maintenance_parts_consumed
    ADD CONSTRAINT maintenance_parts_consumed_item_id_fkey FOREIGN KEY (item_id) REFERENCES public.inventory_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_parts_consumed
    ADD CONSTRAINT maintenance_parts_consumed_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.maintenance_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_parts_consumed
    ADD CONSTRAINT maintenance_parts_consumed_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_assigned_technician_id_fkey FOREIGN KEY (assigned_technician_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_equipment_id_fkey FOREIGN KEY (equipment_id) REFERENCES public.room_equipment(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_plans
    ADD CONSTRAINT maintenance_plans_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_asset_id_fkey FOREIGN KEY (asset_id) REFERENCES public.inventory_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_assigned_to_user_id_fkey FOREIGN KEY (assigned_to_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_device_id_fkey FOREIGN KEY (device_id) REFERENCES public.devices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_equipment_id_fkey FOREIGN KEY (equipment_id) REFERENCES public.room_equipment(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_reported_by_user_id_fkey FOREIGN KEY (reported_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_requests
    ADD CONSTRAINT maintenance_requests_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_status_history
    ADD CONSTRAINT maintenance_status_history_changed_by_user_id_fkey FOREIGN KEY (changed_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.maintenance_status_history
    ADD CONSTRAINT maintenance_status_history_request_id_fkey FOREIGN KEY (request_id) REFERENCES public.maintenance_requests(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_status_history
    ADD CONSTRAINT maintenance_status_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.maintenance_vendors
    ADD CONSTRAINT maintenance_vendors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_group_id_fkey FOREIGN KEY (group_id) REFERENCES public.groups(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_receiver_id_fkey FOREIGN KEY (receiver_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_reply_to_id_fkey FOREIGN KEY (reply_to_id) REFERENCES public.messages(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.messages
    ADD CONSTRAINT messages_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.module_categories
    ADD CONSTRAINT module_categories_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.module_categories
    ADD CONSTRAINT module_categories_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.module_requests
    ADD CONSTRAINT module_requests_module_id_fkey FOREIGN KEY (module_id) REFERENCES public.modules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.module_requests
    ADD CONSTRAINT module_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.modules
    ADD CONSTRAINT modules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.modules
    ADD CONSTRAINT modules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notice_audit_logs
    ADD CONSTRAINT notice_audit_logs_notice_id_fkey FOREIGN KEY (notice_id) REFERENCES public.notices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_audit_logs
    ADD CONSTRAINT notice_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_audit_logs
    ADD CONSTRAINT notice_audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notice_categories
    ADD CONSTRAINT notice_categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_recipients
    ADD CONSTRAINT notice_recipients_notice_id_fkey FOREIGN KEY (notice_id) REFERENCES public.notices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_recipients
    ADD CONSTRAINT notice_recipients_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_recipients
    ADD CONSTRAINT notice_recipients_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_notice_id_fkey FOREIGN KEY (notice_id) REFERENCES public.notices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.notice_registrations
    ADD CONSTRAINT notice_registrations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.notices
    ADD CONSTRAINT notices_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.notifications
    ADD CONSTRAINT notifications_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_activities
    ADD CONSTRAINT onboarding_activities_onboarding_id_fkey FOREIGN KEY (onboarding_id) REFERENCES public.employee_onboarding(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_activities
    ADD CONSTRAINT onboarding_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_activities
    ADD CONSTRAINT onboarding_activities_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.onboarding_documents
    ADD CONSTRAINT onboarding_documents_onboarding_id_fkey FOREIGN KEY (onboarding_id) REFERENCES public.employee_onboarding(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_documents
    ADD CONSTRAINT onboarding_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_documents
    ADD CONSTRAINT onboarding_documents_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.onboarding_tasks
    ADD CONSTRAINT onboarding_tasks_assigned_to_id_fkey FOREIGN KEY (assigned_to_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.onboarding_tasks
    ADD CONSTRAINT onboarding_tasks_completed_by_fkey FOREIGN KEY (completed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.onboarding_tasks
    ADD CONSTRAINT onboarding_tasks_onboarding_id_fkey FOREIGN KEY (onboarding_id) REFERENCES public.employee_onboarding(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_tasks
    ADD CONSTRAINT onboarding_tasks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.onboarding_templates
    ADD CONSTRAINT onboarding_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.password_resets
    ADD CONSTRAINT password_resets_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.password_resets
    ADD CONSTRAINT password_resets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.password_resets
    ADD CONSTRAINT password_resets_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.password_resets
    ADD CONSTRAINT password_resets_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_audit_logs
    ADD CONSTRAINT payment_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bank_transactions
    ADD CONSTRAINT payment_bank_transactions_imported_by_fkey FOREIGN KEY (imported_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_bank_transactions
    ADD CONSTRAINT payment_bank_transactions_reconciled_transaction_id_fkey FOREIGN KEY (reconciled_transaction_id) REFERENCES public.payment_transactions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_bank_transactions
    ADD CONSTRAINT payment_bank_transactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_custom_parsers
    ADD CONSTRAINT payment_bridge_custom_parsers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_device_credentials
    ADD CONSTRAINT payment_bridge_device_credentials_device_pk_fkey FOREIGN KEY (device_pk) REFERENCES public.payment_bridge_devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_device_heartbeats
    ADD CONSTRAINT payment_bridge_device_heartbeats_device_pk_fkey FOREIGN KEY (device_pk) REFERENCES public.payment_bridge_devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_devices
    ADD CONSTRAINT payment_bridge_devices_registered_by_fkey FOREIGN KEY (registered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_bridge_devices
    ADD CONSTRAINT payment_bridge_devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_monitored_apps
    ADD CONSTRAINT payment_bridge_monitored_apps_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_bridge_settings
    ADD CONSTRAINT payment_bridge_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_candidate_matches
    ADD CONSTRAINT payment_candidate_matches_notification_event_id_fkey FOREIGN KEY (notification_event_id) REFERENCES public.payment_notification_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_candidate_matches
    ADD CONSTRAINT payment_candidate_matches_payment_intent_id_fkey FOREIGN KEY (payment_intent_id) REFERENCES public.payment_intents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_candidate_matches
    ADD CONSTRAINT payment_candidate_matches_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_intents
    ADD CONSTRAINT payment_intents_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_intents
    ADD CONSTRAINT payment_intents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_intents
    ADD CONSTRAINT payment_intents_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_assigned_to_fkey FOREIGN KEY (assigned_to) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_intent_id_fkey FOREIGN KEY (intent_id) REFERENCES public.payment_intents(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_notification_event_id_fkey FOREIGN KEY (notification_event_id) REFERENCES public.payment_notification_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_manual_reviews
    ADD CONSTRAINT payment_manual_reviews_transaction_id_fkey FOREIGN KEY (transaction_id) REFERENCES public.payment_transactions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_notification_duplicates
    ADD CONSTRAINT payment_notification_duplicates_original_event_id_fkey FOREIGN KEY (original_event_id) REFERENCES public.payment_notification_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_device_pk_fkey FOREIGN KEY (device_pk) REFERENCES public.payment_bridge_devices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_duplicate_of_event_id_fkey FOREIGN KEY (duplicate_of_event_id) REFERENCES public.payment_notification_events(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_matched_intent_id_fkey FOREIGN KEY (matched_intent_id) REFERENCES public.payment_intents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_notification_events
    ADD CONSTRAINT payment_notification_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_notification_processing_logs
    ADD CONSTRAINT payment_notification_processing_logs_notification_event_id_fkey FOREIGN KEY (notification_event_id) REFERENCES public.payment_notification_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_reconciliation_matches
    ADD CONSTRAINT payment_reconciliation_matches_bank_transaction_id_fkey FOREIGN KEY (bank_transaction_id) REFERENCES public.payment_bank_transactions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_reconciliation_matches
    ADD CONSTRAINT payment_reconciliation_matches_reconciliation_run_id_fkey FOREIGN KEY (reconciliation_run_id) REFERENCES public.payment_reconciliation_runs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_reconciliation_matches
    ADD CONSTRAINT payment_reconciliation_matches_transaction_id_fkey FOREIGN KEY (transaction_id) REFERENCES public.payment_transactions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_reconciliation_runs
    ADD CONSTRAINT payment_reconciliation_runs_run_by_fkey FOREIGN KEY (run_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_reconciliation_runs
    ADD CONSTRAINT payment_reconciliation_runs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_initiated_by_fkey FOREIGN KEY (initiated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_refunds
    ADD CONSTRAINT payment_refunds_transaction_id_fkey FOREIGN KEY (transaction_id) REFERENCES public.payment_transactions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_sync_logs
    ADD CONSTRAINT payment_sync_logs_device_pk_fkey FOREIGN KEY (device_pk) REFERENCES public.payment_bridge_devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_sync_logs
    ADD CONSTRAINT payment_sync_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_notification_event_id_fkey FOREIGN KEY (notification_event_id) REFERENCES public.payment_notification_events(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_payment_intent_id_fkey FOREIGN KEY (payment_intent_id) REFERENCES public.payment_intents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_transactions
    ADD CONSTRAINT payment_transactions_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_unmatched_transactions
    ADD CONSTRAINT payment_unmatched_transactions_notification_event_id_fkey FOREIGN KEY (notification_event_id) REFERENCES public.payment_notification_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payment_unmatched_transactions
    ADD CONSTRAINT payment_unmatched_transactions_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payment_unmatched_transactions
    ADD CONSTRAINT payment_unmatched_transactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_fee_id_fkey FOREIGN KEY (fee_id) REFERENCES public.fees(id);

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_initiated_by_fkey FOREIGN KEY (initiated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.payments
    ADD CONSTRAINT payments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.permission_requests
    ADD CONSTRAINT permission_requests_applicant_id_fkey FOREIGN KEY (applicant_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.permission_requests
    ADD CONSTRAINT permission_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.permission_requests
    ADD CONSTRAINT permission_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_admin_sessions
    ADD CONSTRAINT platform_admin_sessions_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_admin_sessions
    ADD CONSTRAINT platform_admin_sessions_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_ai_conversations
    ADD CONSTRAINT platform_ai_conversations_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_ai_messages
    ADD CONSTRAINT platform_ai_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.platform_ai_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_announcements
    ADD CONSTRAINT platform_announcements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_backup_policies
    ADD CONSTRAINT platform_backup_policies_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_calendar_comments
    ADD CONSTRAINT platform_calendar_comments_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_calendar_comments
    ADD CONSTRAINT platform_calendar_comments_event_id_fkey FOREIGN KEY (event_id) REFERENCES public.platform_calendar_events(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_calendar_id_fkey FOREIGN KEY (calendar_id) REFERENCES public.platform_calendars(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_organizer_id_fkey FOREIGN KEY (organizer_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_calendar_events
    ADD CONSTRAINT platform_calendar_events_target_institute_id_fkey FOREIGN KEY (target_institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_calendars
    ADD CONSTRAINT platform_calendars_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_compliance_reminders
    ADD CONSTRAINT platform_compliance_reminders_agreement_id_fkey FOREIGN KEY (agreement_id) REFERENCES public.institute_agreements(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_compliance_reminders
    ADD CONSTRAINT platform_compliance_reminders_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_compliance_reminders
    ADD CONSTRAINT platform_compliance_reminders_sent_by_fkey FOREIGN KEY (sent_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_compliance_ropa
    ADD CONSTRAINT platform_compliance_ropa_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_compliance_settings
    ADD CONSTRAINT platform_compliance_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_compliance_subprocessors
    ADD CONSTRAINT platform_compliance_subprocessors_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_login_history
    ADD CONSTRAINT platform_login_history_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_lookup_keys
    ADD CONSTRAINT platform_lookup_keys_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_lookup_values
    ADD CONSTRAINT platform_lookup_values_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_lookup_values
    ADD CONSTRAINT platform_lookup_values_lookup_key_id_fkey FOREIGN KEY (lookup_key_id) REFERENCES public.platform_lookup_keys(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_message_participants
    ADD CONSTRAINT platform_message_participants_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_message_participants
    ADD CONSTRAINT platform_message_participants_thread_id_fkey FOREIGN KEY (thread_id) REFERENCES public.platform_message_threads(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_message_threads
    ADD CONSTRAINT platform_message_threads_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_messages
    ADD CONSTRAINT platform_messages_sender_id_fkey FOREIGN KEY (sender_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_messages
    ADD CONSTRAINT platform_messages_thread_id_fkey FOREIGN KEY (thread_id) REFERENCES public.platform_message_threads(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_notification_deliveries
    ADD CONSTRAINT platform_notification_deliveries_notification_id_fkey FOREIGN KEY (notification_id) REFERENCES public.platform_notifications(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_notification_deliveries
    ADD CONSTRAINT platform_notification_deliveries_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_notification_templates
    ADD CONSTRAINT platform_notification_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_notification_templates
    ADD CONSTRAINT platform_notification_templates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_notifications
    ADD CONSTRAINT platform_notifications_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_retention_executions
    ADD CONSTRAINT platform_retention_executions_executed_by_fkey FOREIGN KEY (executed_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_retention_executions
    ADD CONSTRAINT platform_retention_executions_policy_id_fkey FOREIGN KEY (policy_id) REFERENCES public.data_retention_policies(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_change_history
    ADD CONSTRAINT platform_role_change_history_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_role_change_history
    ADD CONSTRAINT platform_role_change_history_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_role_permission_drafts
    ADD CONSTRAINT platform_role_permission_drafts_permission_key_fkey FOREIGN KEY (permission_key) REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_permission_drafts
    ADD CONSTRAINT platform_role_permission_drafts_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_permission_drafts
    ADD CONSTRAINT platform_role_permission_drafts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_role_permissions
    ADD CONSTRAINT platform_role_permissions_permission_id_fkey FOREIGN KEY (permission_id) REFERENCES public.platform_permissions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_permissions
    ADD CONSTRAINT platform_role_permissions_permission_key_fkey FOREIGN KEY (permission_key) REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_permissions
    ADD CONSTRAINT platform_role_permissions_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_role_versions
    ADD CONSTRAINT platform_role_versions_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_role_versions
    ADD CONSTRAINT platform_role_versions_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_roles
    ADD CONSTRAINT platform_roles_parent_role_id_fkey FOREIGN KEY (parent_role_id) REFERENCES public.platform_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_setting_versions
    ADD CONSTRAINT platform_setting_versions_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_setting_versions
    ADD CONSTRAINT platform_setting_versions_setting_id_fkey FOREIGN KEY (setting_id) REFERENCES public.platform_settings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_settings
    ADD CONSTRAINT platform_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_system_alerts
    ADD CONSTRAINT platform_system_alerts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_system_alerts
    ADD CONSTRAINT platform_system_alerts_target_institute_id_fkey FOREIGN KEY (target_institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_system_alerts
    ADD CONSTRAINT platform_system_alerts_target_user_id_fkey FOREIGN KEY (target_user_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_ticket_internal_notes
    ADD CONSTRAINT platform_ticket_internal_notes_author_platform_user_id_fkey FOREIGN KEY (author_platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_ticket_internal_notes
    ADD CONSTRAINT platform_ticket_internal_notes_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.it_support_tickets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_documents
    ADD CONSTRAINT platform_user_documents_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_permission_overrides
    ADD CONSTRAINT platform_user_permission_overrides_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_user_permission_overrides
    ADD CONSTRAINT platform_user_permission_overrides_permission_key_fkey FOREIGN KEY (permission_key) REFERENCES public.platform_permissions(permission_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_permission_overrides
    ADD CONSTRAINT platform_user_permission_overrides_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_roles
    ADD CONSTRAINT platform_user_roles_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_user_roles
    ADD CONSTRAINT platform_user_roles_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_roles
    ADD CONSTRAINT platform_user_roles_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.platform_roles(id) ON DELETE RESTRICT;

ALTER TABLE ONLY public.platform_user_institute_scopes
    ADD CONSTRAINT platform_user_institute_scopes_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_user_institute_scopes
    ADD CONSTRAINT platform_user_institute_scopes_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_user_institute_scopes
    ADD CONSTRAINT platform_user_institute_scopes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_users
    ADD CONSTRAINT platform_users_id_fkey FOREIGN KEY (id) REFERENCES auth.users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_vault_secrets
    ADD CONSTRAINT platform_vault_secrets_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_vault_secrets
    ADD CONSTRAINT platform_vault_secrets_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_vault_versions
    ADD CONSTRAINT platform_vault_versions_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_vault_versions
    ADD CONSTRAINT platform_vault_versions_secret_id_fkey FOREIGN KEY (secret_id) REFERENCES public.platform_vault_secrets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_work_checklists
    ADD CONSTRAINT platform_work_checklists_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.platform_work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_work_comments
    ADD CONSTRAINT platform_work_comments_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_comments
    ADD CONSTRAINT platform_work_comments_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.platform_work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_board_id_fkey FOREIGN KEY (board_id) REFERENCES public.platform_work_boards(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.platform_work_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_reporter_id_fkey FOREIGN KEY (reporter_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.platform_work_sprints(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_target_institute_id_fkey FOREIGN KEY (target_institute_id) REFERENCES public.institutes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_items
    ADD CONSTRAINT platform_work_items_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.platform_work_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_sprints
    ADD CONSTRAINT platform_work_sprints_board_id_fkey FOREIGN KEY (board_id) REFERENCES public.platform_work_boards(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_sprints
    ADD CONSTRAINT platform_work_sprints_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.platform_work_team_members
    ADD CONSTRAINT platform_work_team_members_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_work_team_members
    ADD CONSTRAINT platform_work_team_members_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.platform_work_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.platform_work_teams
    ADD CONSTRAINT platform_work_teams_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_manager_id_fkey FOREIGN KEY (manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.profiles
    ADD CONSTRAINT profiles_ward_student_id_fkey FOREIGN KEY (ward_student_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank_history
    ADD CONSTRAINT question_bank_history_performed_by_fkey FOREIGN KEY (performed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank_history
    ADD CONSTRAINT question_bank_history_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.question_bank(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_history
    ADD CONSTRAINT question_bank_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_import_jobs
    ADD CONSTRAINT question_bank_import_jobs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_import_jobs
    ADD CONSTRAINT question_bank_import_jobs_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank
    ADD CONSTRAINT question_bank_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank_usage
    ADD CONSTRAINT question_bank_usage_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_usage
    ADD CONSTRAINT question_bank_usage_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.question_bank(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_usage
    ADD CONSTRAINT question_bank_usage_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_versions
    ADD CONSTRAINT question_bank_versions_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.question_bank_versions
    ADD CONSTRAINT question_bank_versions_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.question_bank(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.question_bank_versions
    ADD CONSTRAINT question_bank_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_approval_actions
    ADD CONSTRAINT ra_approval_actions_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_approval_actions
    ADD CONSTRAINT ra_approval_actions_delegated_to_id_fkey FOREIGN KEY (delegated_to_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_approval_actions
    ADD CONSTRAINT ra_approval_actions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_assessment_type_configs
    ADD CONSTRAINT ra_assessment_type_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_assigned_evaluator_id_fkey FOREIGN KEY (assigned_evaluator_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_assessments
    ADD CONSTRAINT ra_assessments_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_document_id_fkey FOREIGN KEY (document_id) REFERENCES public.ra_generated_documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.ra_document_jobs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_result_id_fkey FOREIGN KEY (result_id) REFERENCES public.ra_student_results(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_document_job_items
    ADD CONSTRAINT ra_document_job_items_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_document_jobs
    ADD CONSTRAINT ra_document_jobs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_document_jobs
    ADD CONSTRAINT ra_document_jobs_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_document_jobs
    ADD CONSTRAINT ra_document_jobs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_document_jobs
    ADD CONSTRAINT ra_document_jobs_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_assessment_id_fkey FOREIGN KEY (assessment_id) REFERENCES public.ra_assessments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_assigned_by_fkey FOREIGN KEY (assigned_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_evaluator_id_fkey FOREIGN KEY (evaluator_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_evaluator_assignments
    ADD CONSTRAINT ra_evaluator_assignments_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_generated_by_fkey FOREIGN KEY (generated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_result_id_fkey FOREIGN KEY (result_id) REFERENCES public.ra_student_results(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_generated_documents
    ADD CONSTRAINT ra_generated_documents_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_assessment_id_fkey FOREIGN KEY (assessment_id) REFERENCES public.ra_assessments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_mark_id_fkey FOREIGN KEY (mark_id) REFERENCES public.ra_student_marks(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_mark_change_history
    ADD CONSTRAINT ra_mark_change_history_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_moderation_workflows
    ADD CONSTRAINT ra_moderation_workflows_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_moderation_workflows
    ADD CONSTRAINT ra_moderation_workflows_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_module_settings
    ADD CONSTRAINT ra_module_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_module_settings
    ADD CONSTRAINT ra_module_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_notification_rules
    ADD CONSTRAINT ra_notification_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_notification_rules
    ADD CONSTRAINT ra_notification_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_publication_batches
    ADD CONSTRAINT ra_publication_batches_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_publication_batches
    ADD CONSTRAINT ra_publication_batches_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_publication_batches
    ADD CONSTRAINT ra_publication_batches_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_improvement_assessment_id_fkey FOREIGN KEY (improvement_assessment_id) REFERENCES public.ra_assessments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_program_id_fkey FOREIGN KEY (program_id) REFERENCES public.ra_remedial_programs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_remedial_assignments
    ADD CONSTRAINT ra_remedial_assignments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_remedial_programs
    ADD CONSTRAINT ra_remedial_programs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_remedial_programs
    ADD CONSTRAINT ra_remedial_programs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_remedial_programs
    ADD CONSTRAINT ra_remedial_programs_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_template_versions
    ADD CONSTRAINT ra_report_template_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_template_versions
    ADD CONSTRAINT ra_report_template_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_report_template_versions
    ADD CONSTRAINT ra_report_template_versions_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_theme_id_fkey FOREIGN KEY (theme_id) REFERENCES public.ra_template_themes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_report_templates
    ADD CONSTRAINT ra_report_templates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_assessment_id_fkey FOREIGN KEY (assessment_id) REFERENCES public.ra_assessments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_assigned_reviewer_id_fkey FOREIGN KEY (assigned_reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_fee_invoice_id_fkey FOREIGN KEY (fee_invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_result_id_fkey FOREIGN KEY (result_id) REFERENCES public.ra_student_results(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_revaluation_requests
    ADD CONSTRAINT ra_revaluation_requests_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_role_scopes
    ADD CONSTRAINT ra_role_scopes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_role_scopes
    ADD CONSTRAINT ra_role_scopes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_assessment_id_fkey FOREIGN KEY (assessment_id) REFERENCES public.ra_assessments(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_entered_by_fkey FOREIGN KEY (entered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_marks
    ADD CONSTRAINT ra_student_marks_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_result_id_fkey FOREIGN KEY (result_id) REFERENCES public.ra_student_results(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_result_versions
    ADD CONSTRAINT ra_student_result_versions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_grading_scheme_id_fkey FOREIGN KEY (grading_scheme_id) REFERENCES public.exam_grading_schemes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_student_results
    ADD CONSTRAINT ra_student_results_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_approvals
    ADD CONSTRAINT ra_template_approvals_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_approvals
    ADD CONSTRAINT ra_template_approvals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_approvals
    ADD CONSTRAINT ra_template_approvals_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.ra_report_templates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_assignments
    ADD CONSTRAINT ra_template_assignments_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_reusable_blocks
    ADD CONSTRAINT ra_template_reusable_blocks_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_reusable_blocks
    ADD CONSTRAINT ra_template_reusable_blocks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_theme_versions
    ADD CONSTRAINT ra_template_theme_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_theme_versions
    ADD CONSTRAINT ra_template_theme_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_theme_versions
    ADD CONSTRAINT ra_template_theme_versions_theme_id_fkey FOREIGN KEY (theme_id) REFERENCES public.ra_template_themes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_themes
    ADD CONSTRAINT ra_template_themes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_template_themes
    ADD CONSTRAINT ra_template_themes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_template_themes
    ADD CONSTRAINT ra_template_themes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.ra_weightage_rules
    ADD CONSTRAINT ra_weightage_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.ra_weightage_rules
    ADD CONSTRAINT ra_weightage_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rbac_role_permissions
    ADD CONSTRAINT rbac_role_permissions_permission_key_fkey FOREIGN KEY (permission_key) REFERENCES public.rbac_permission_catalog(permission_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_role_permissions
    ADD CONSTRAINT rbac_role_permissions_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_role_permissions
    ADD CONSTRAINT rbac_role_permissions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rbac_role_versions
    ADD CONSTRAINT rbac_role_versions_published_by_fkey FOREIGN KEY (published_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rbac_role_versions
    ADD CONSTRAINT rbac_role_versions_role_id_fkey FOREIGN KEY (role_id) REFERENCES public.app_roles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_role_versions
    ADD CONSTRAINT rbac_role_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_permission_key_fkey FOREIGN KEY (permission_key) REFERENCES public.rbac_permission_catalog(permission_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rbac_user_overrides
    ADD CONSTRAINT rbac_user_overrides_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recipient_xp_wallets
    ADD CONSTRAINT recipient_xp_wallets_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recipient_xp_wallets
    ADD CONSTRAINT recipient_xp_wallets_recipient_id_fkey FOREIGN KEY (recipient_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recipient_xp_wallets
    ADD CONSTRAINT recipient_xp_wallets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_activities
    ADD CONSTRAINT recruitment_activities_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_activities
    ADD CONSTRAINT recruitment_activities_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.recruitment_jobs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_activities
    ADD CONSTRAINT recruitment_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_activities
    ADD CONSTRAINT recruitment_activities_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_applications
    ADD CONSTRAINT recruitment_applications_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_applications
    ADD CONSTRAINT recruitment_applications_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.recruitment_jobs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_applications
    ADD CONSTRAINT recruitment_applications_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_assessments
    ADD CONSTRAINT recruitment_assessments_application_id_fkey FOREIGN KEY (application_id) REFERENCES public.recruitment_applications(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_assessments
    ADD CONSTRAINT recruitment_assessments_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_assessments
    ADD CONSTRAINT recruitment_assessments_evaluator_id_fkey FOREIGN KEY (evaluator_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_assessments
    ADD CONSTRAINT recruitment_assessments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_candidate_documents
    ADD CONSTRAINT recruitment_candidate_documents_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_candidate_documents
    ADD CONSTRAINT recruitment_candidate_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_candidates
    ADD CONSTRAINT recruitment_candidates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_candidates
    ADD CONSTRAINT recruitment_candidates_recruiter_id_fkey FOREIGN KEY (recruiter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_candidates
    ADD CONSTRAINT recruitment_candidates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interview_feedback
    ADD CONSTRAINT recruitment_interview_feedback_interview_id_fkey FOREIGN KEY (interview_id) REFERENCES public.recruitment_interviews(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interview_feedback
    ADD CONSTRAINT recruitment_interview_feedback_interviewer_id_fkey FOREIGN KEY (interviewer_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interview_feedback
    ADD CONSTRAINT recruitment_interview_feedback_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interview_panel
    ADD CONSTRAINT recruitment_interview_panel_interview_id_fkey FOREIGN KEY (interview_id) REFERENCES public.recruitment_interviews(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interview_panel
    ADD CONSTRAINT recruitment_interview_panel_interviewer_id_fkey FOREIGN KEY (interviewer_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_application_id_fkey FOREIGN KEY (application_id) REFERENCES public.recruitment_applications(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.recruitment_jobs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_interviews
    ADD CONSTRAINT recruitment_interviews_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT recruitment_jobs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT recruitment_jobs_hiring_manager_id_fkey FOREIGN KEY (hiring_manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT recruitment_jobs_recruiter_id_fkey FOREIGN KEY (recruiter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_jobs
    ADD CONSTRAINT recruitment_jobs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_notes
    ADD CONSTRAINT recruitment_notes_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_notes
    ADD CONSTRAINT recruitment_notes_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_notes
    ADD CONSTRAINT recruitment_notes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_application_id_fkey FOREIGN KEY (application_id) REFERENCES public.recruitment_applications(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_job_id_fkey FOREIGN KEY (job_id) REFERENCES public.recruitment_jobs(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_reporting_manager_id_fkey FOREIGN KEY (reporting_manager_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_offers
    ADD CONSTRAINT recruitment_offers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_stage_history
    ADD CONSTRAINT recruitment_stage_history_application_id_fkey FOREIGN KEY (application_id) REFERENCES public.recruitment_applications(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_stage_history
    ADD CONSTRAINT recruitment_stage_history_candidate_id_fkey FOREIGN KEY (candidate_id) REFERENCES public.recruitment_candidates(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.recruitment_stage_history
    ADD CONSTRAINT recruitment_stage_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.recruitment_stage_history
    ADD CONSTRAINT recruitment_stage_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.resource_bookings
    ADD CONSTRAINT resource_bookings_resource_id_fkey FOREIGN KEY (resource_id) REFERENCES public.calendar_resources(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.resource_bookings
    ADD CONSTRAINT resource_bookings_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id);

ALTER TABLE ONLY public.results
    ADD CONSTRAINT results_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.room_assignments
    ADD CONSTRAINT room_assignments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.room_assignments
    ADD CONSTRAINT room_assignments_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_assignments
    ADD CONSTRAINT room_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.room_equipment
    ADD CONSTRAINT room_equipment_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_responsible_person_user_id_fkey FOREIGN KEY (responsible_person_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.rooms
    ADD CONSTRAINT rooms_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_drills
    ADD CONSTRAINT safety_drills_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_drills
    ADD CONSTRAINT safety_drills_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_drills
    ADD CONSTRAINT safety_drills_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_reported_by_user_id_fkey FOREIGN KEY (reported_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_resolved_by_user_id_fkey FOREIGN KEY (resolved_by_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_incidents
    ADD CONSTRAINT safety_incidents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_deleted_by_fkey FOREIGN KEY (deleted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_inspector_user_id_fkey FOREIGN KEY (inspector_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.safety_inspections
    ADD CONSTRAINT safety_inspections_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.salary_advances
    ADD CONSTRAINT salary_advances_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.salary
    ADD CONSTRAINT salary_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedule_attachments
    ADD CONSTRAINT schedule_attachments_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_attachments
    ADD CONSTRAINT schedule_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedule_comments
    ADD CONSTRAINT schedule_comments_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_comments
    ADD CONSTRAINT schedule_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_event_types
    ADD CONSTRAINT schedule_event_types_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_participants
    ADD CONSTRAINT schedule_participants_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_participants
    ADD CONSTRAINT schedule_participants_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_recurrence
    ADD CONSTRAINT schedule_recurrence_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_reminders
    ADD CONSTRAINT schedule_reminders_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_reminders
    ADD CONSTRAINT schedule_reminders_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedule_revisions
    ADD CONSTRAINT schedule_revisions_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedule_revisions
    ADD CONSTRAINT schedule_revisions_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_calendar_id_fkey FOREIGN KEY (calendar_id) REFERENCES public.calendars(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_cancelled_by_fkey FOREIGN KEY (cancelled_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_organizer_id_fkey FOREIGN KEY (organizer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_parent_schedule_id_fkey FOREIGN KEY (parent_schedule_id) REFERENCES public.schedules(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_recurring_parent_id_fkey FOREIGN KEY (recurring_parent_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.transport_routes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.schedules
    ADD CONSTRAINT schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_admin_invitations
    ADD CONSTRAINT institute_admin_invitations_activated_user_id_fkey FOREIGN KEY (activated_user_id) REFERENCES auth.users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_admin_invitations
    ADD CONSTRAINT institute_admin_invitations_invited_by_fkey FOREIGN KEY (invited_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_admin_invitations
    ADD CONSTRAINT institute_admin_invitations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_agreements
    ADD CONSTRAINT institute_agreements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_restored_by_fkey FOREIGN KEY (restored_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_backup_archives
    ADD CONSTRAINT institute_backup_archives_verified_by_fkey FOREIGN KEY (verified_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_backup_schedules
    ADD CONSTRAINT institute_backup_schedules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_backup_schedules
    ADD CONSTRAINT institute_backup_schedules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_bank_accounts
    ADD CONSTRAINT institute_bank_accounts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_domains
    ADD CONSTRAINT institute_domains_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_feature_overrides
    ADD CONSTRAINT institute_feature_overrides_feature_key_fkey FOREIGN KEY (feature_key) REFERENCES public.subscription_features(feature_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_feature_overrides
    ADD CONSTRAINT institute_feature_overrides_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_feature_overrides
    ADD CONSTRAINT institute_feature_overrides_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_integration_connectors
    ADD CONSTRAINT institute_integration_connectors_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_integration_connectors
    ADD CONSTRAINT institute_integration_connectors_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_mail_subscriptions
    ADD CONSTRAINT institute_mail_subscriptions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_mail_subscriptions
    ADD CONSTRAINT institute_mail_subscriptions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_mail_subscriptions
    ADD CONSTRAINT institute_mail_subscriptions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_payment_configs
    ADD CONSTRAINT institute_payment_configs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_payment_configs
    ADD CONSTRAINT institute_payment_configs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_payment_configs
    ADD CONSTRAINT institute_payment_configs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_storage_usage
    ADD CONSTRAINT institute_storage_usage_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_subscriptions
    ADD CONSTRAINT institute_subscriptions_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.subscription_plans(id) ON DELETE RESTRICT;

ALTER TABLE ONLY public.institute_subscriptions
    ADD CONSTRAINT institute_subscriptions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_upi_accounts
    ADD CONSTRAINT institute_upi_accounts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_usage_metrics
    ADD CONSTRAINT institute_usage_metrics_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_webhook_deliveries
    ADD CONSTRAINT institute_webhook_deliveries_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_webhook_deliveries
    ADD CONSTRAINT institute_webhook_deliveries_webhook_id_fkey FOREIGN KEY (webhook_id) REFERENCES public.institute_webhook_endpoints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institute_webhook_endpoints
    ADD CONSTRAINT institute_webhook_endpoints_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institute_webhook_endpoints
    ADD CONSTRAINT institute_webhook_endpoints_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.institutes
    ADD CONSTRAINT institutes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institutes
    ADD CONSTRAINT institutes_suspended_by_fkey FOREIGN KEY (suspended_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.institutes
    ADD CONSTRAINT institutes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.academic_subjects(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.section_subject_teachers
    ADD CONSTRAINT section_subject_teachers_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_automation_rules
    ADD CONSTRAINT sms_gateway_automation_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_automation_rules
    ADD CONSTRAINT sms_gateway_automation_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_automation_rules
    ADD CONSTRAINT sms_gateway_automation_rules_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.sms_gateway_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_device_heartbeats
    ADD CONSTRAINT sms_gateway_device_heartbeats_device_pk_fkey FOREIGN KEY (device_pk) REFERENCES public.sms_gateway_devices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_device_heartbeats
    ADD CONSTRAINT sms_gateway_device_heartbeats_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_devices
    ADD CONSTRAINT sms_gateway_devices_registered_by_fkey FOREIGN KEY (registered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_devices
    ADD CONSTRAINT sms_gateway_devices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_events
    ADD CONSTRAINT sms_gateway_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_messages
    ADD CONSTRAINT sms_gateway_messages_automation_rule_id_fkey FOREIGN KEY (automation_rule_id) REFERENCES public.sms_gateway_automation_rules(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_messages
    ADD CONSTRAINT sms_gateway_messages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_messages
    ADD CONSTRAINT sms_gateway_messages_template_id_fkey FOREIGN KEY (template_id) REFERENCES public.sms_gateway_templates(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_rule_executions
    ADD CONSTRAINT sms_gateway_rule_executions_rule_id_fkey FOREIGN KEY (rule_id) REFERENCES public.sms_gateway_automation_rules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_rule_executions
    ADD CONSTRAINT sms_gateway_rule_executions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_settings
    ADD CONSTRAINT sms_gateway_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_sims
    ADD CONSTRAINT sms_gateway_sims_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sms_gateway_templates
    ADD CONSTRAINT sms_gateway_templates_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sms_gateway_templates
    ADD CONSTRAINT sms_gateway_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_approvals
    ADD CONSTRAINT space_booking_approvals_approver_user_id_fkey FOREIGN KEY (approver_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_booking_approvals
    ADD CONSTRAINT space_booking_approvals_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.space_bookings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_approvals
    ADD CONSTRAINT space_booking_approvals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_blackout_dates
    ADD CONSTRAINT space_booking_blackout_dates_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_blackout_dates
    ADD CONSTRAINT space_booking_blackout_dates_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_blackout_dates
    ADD CONSTRAINT space_booking_blackout_dates_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_blackout_dates
    ADD CONSTRAINT space_booking_blackout_dates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_recurring_series
    ADD CONSTRAINT space_booking_recurring_series_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_booking_recurring_series
    ADD CONSTRAINT space_booking_recurring_series_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_settings
    ADD CONSTRAINT space_booking_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_status_history
    ADD CONSTRAINT space_booking_status_history_booking_id_fkey FOREIGN KEY (booking_id) REFERENCES public.space_bookings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_booking_status_history
    ADD CONSTRAINT space_booking_status_history_changed_by_fkey FOREIGN KEY (changed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_booking_status_history
    ADD CONSTRAINT space_booking_status_history_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_building_id_fkey FOREIGN KEY (building_id) REFERENCES public.buildings(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_cancelled_by_fkey FOREIGN KEY (cancelled_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_checked_in_by_fkey FOREIGN KEY (checked_in_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_checked_out_by_fkey FOREIGN KEY (checked_out_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_facility_id_fkey FOREIGN KEY (facility_id) REFERENCES public.campus_facilities(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_floor_id_fkey FOREIGN KEY (floor_id) REFERENCES public.building_floors(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_recurring_series_id_fkey FOREIGN KEY (recurring_series_id) REFERENCES public.space_booking_recurring_series(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_room_id_fkey FOREIGN KEY (room_id) REFERENCES public.rooms(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.space_bookings
    ADD CONSTRAINT space_bookings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_linked_work_item_id_fkey FOREIGN KEY (linked_work_item_id) REFERENCES public.work_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_retrospective_id_fkey FOREIGN KEY (retrospective_id) REFERENCES public.sprint_retrospectives(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_source_entry_id_fkey FOREIGN KEY (source_entry_id) REFERENCES public.sprint_retrospective_entries(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_action_items
    ADD CONSTRAINT sprint_action_items_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_reporter_id_fkey FOREIGN KEY (reporter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_blockers
    ADD CONSTRAINT sprint_blockers_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_daily_capacities
    ADD CONSTRAINT sprint_daily_capacities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_daily_capacities
    ADD CONSTRAINT sprint_daily_capacities_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_availability
    ADD CONSTRAINT sprint_member_availability_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_availability
    ADD CONSTRAINT sprint_member_availability_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_availability
    ADD CONSTRAINT sprint_member_availability_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT sprint_member_capacities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT sprint_member_capacities_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT sprint_member_capacities_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_member_capacities
    ADD CONSTRAINT sprint_member_capacities_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_members
    ADD CONSTRAINT sprint_members_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_members
    ADD CONSTRAINT sprint_members_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_members
    ADD CONSTRAINT sprint_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_comments
    ADD CONSTRAINT sprint_retrospective_comments_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospective_comments
    ADD CONSTRAINT sprint_retrospective_comments_entry_id_fkey FOREIGN KEY (entry_id) REFERENCES public.sprint_retrospective_entries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_comments
    ADD CONSTRAINT sprint_retrospective_comments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_entries
    ADD CONSTRAINT sprint_retrospective_entries_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospective_entries
    ADD CONSTRAINT sprint_retrospective_entries_retrospective_id_fkey FOREIGN KEY (retrospective_id) REFERENCES public.sprint_retrospectives(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_entries
    ADD CONSTRAINT sprint_retrospective_entries_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospective_entry_votes
    ADD CONSTRAINT sprint_retrospective_entry_votes_entry_id_fkey FOREIGN KEY (entry_id) REFERENCES public.sprint_retrospective_entries(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_entry_votes
    ADD CONSTRAINT sprint_retrospective_entry_votes_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_feedback
    ADD CONSTRAINT sprint_retrospective_feedback_retrospective_id_fkey FOREIGN KEY (retrospective_id) REFERENCES public.sprint_retrospectives(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_feedback
    ADD CONSTRAINT sprint_retrospective_feedback_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospective_history
    ADD CONSTRAINT sprint_retrospective_history_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospective_history
    ADD CONSTRAINT sprint_retrospective_history_retrospective_id_fkey FOREIGN KEY (retrospective_id) REFERENCES public.sprint_retrospectives(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_participants
    ADD CONSTRAINT sprint_retrospective_participants_retrospective_id_fkey FOREIGN KEY (retrospective_id) REFERENCES public.sprint_retrospectives(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_participants
    ADD CONSTRAINT sprint_retrospective_participants_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospective_templates
    ADD CONSTRAINT sprint_retrospective_templates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospectives
    ADD CONSTRAINT sprint_retrospectives_facilitator_id_fkey FOREIGN KEY (facilitator_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_retrospectives
    ADD CONSTRAINT sprint_retrospectives_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_retrospectives
    ADD CONSTRAINT sprint_retrospectives_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_team_capacities
    ADD CONSTRAINT sprint_team_capacities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_team_capacities
    ADD CONSTRAINT sprint_team_capacities_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_from_user_id_fkey FOREIGN KEY (from_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_to_user_id_fkey FOREIGN KEY (to_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.sprint_workload_reassignments
    ADD CONSTRAINT sprint_workload_reassignments_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_advances
    ADD CONSTRAINT staff_salary_advances_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.staff_salary_advances
    ADD CONSTRAINT staff_salary_advances_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_advances
    ADD CONSTRAINT staff_salary_advances_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_payouts
    ADD CONSTRAINT staff_salary_payouts_processed_by_fkey FOREIGN KEY (processed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.staff_salary_payouts
    ADD CONSTRAINT staff_salary_payouts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_payouts
    ADD CONSTRAINT staff_salary_payouts_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_structures
    ADD CONSTRAINT staff_salary_structures_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.staff_salary_structures
    ADD CONSTRAINT staff_salary_structures_staff_id_fkey FOREIGN KEY (staff_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_achievement_id_fkey FOREIGN KEY (achievement_id) REFERENCES public.achievements(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_awarded_by_fkey FOREIGN KEY (awarded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_nominated_by_fkey FOREIGN KEY (nominated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_revoked_by_fkey FOREIGN KEY (revoked_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_achievements
    ADD CONSTRAINT student_achievements_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_class_assignments
    ADD CONSTRAINT student_class_assignments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_class_assignments
    ADD CONSTRAINT student_class_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_class_assignments
    ADD CONSTRAINT student_class_assignments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_class_assignments
    ADD CONSTRAINT student_class_assignments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_audit_logs
    ADD CONSTRAINT student_fee_audit_logs_performed_by_id_fkey FOREIGN KEY (performed_by_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_audit_logs
    ADD CONSTRAINT student_fee_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_audit_logs
    ADD CONSTRAINT student_fee_audit_logs_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_concessions
    ADD CONSTRAINT student_fee_concessions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_concessions
    ADD CONSTRAINT student_fee_concessions_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_concessions
    ADD CONSTRAINT student_fee_concessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_concessions
    ADD CONSTRAINT student_fee_concessions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_fee_structure_id_fkey FOREIGN KEY (fee_structure_id) REFERENCES public.student_fee_structures(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_schedule_rule_id_fkey FOREIGN KEY (schedule_rule_id) REFERENCES public.student_fee_schedule_rules(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_invoices
    ADD CONSTRAINT student_fee_invoices_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_status_updated_by_fkey FOREIGN KEY (status_updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_payments
    ADD CONSTRAINT student_fee_payments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_penalties
    ADD CONSTRAINT student_fee_penalties_applied_by_fkey FOREIGN KEY (applied_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_penalties
    ADD CONSTRAINT student_fee_penalties_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_penalties
    ADD CONSTRAINT student_fee_penalties_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_penalties
    ADD CONSTRAINT student_fee_penalties_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.student_fee_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_payment_id_fkey FOREIGN KEY (payment_id) REFERENCES public.student_fee_payments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_refunded_by_fkey FOREIGN KEY (refunded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_refunds
    ADD CONSTRAINT student_fee_refunds_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_schedule_rules
    ADD CONSTRAINT student_fee_schedule_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_schedule_rules
    ADD CONSTRAINT student_fee_schedule_rules_fee_structure_id_fkey FOREIGN KEY (fee_structure_id) REFERENCES public.student_fee_structures(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_schedule_rules
    ADD CONSTRAINT student_fee_schedule_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_schedule_runs
    ADD CONSTRAINT student_fee_schedule_runs_fee_structure_id_fkey FOREIGN KEY (fee_structure_id) REFERENCES public.student_fee_structures(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_schedule_runs
    ADD CONSTRAINT student_fee_schedule_runs_rule_id_fkey FOREIGN KEY (rule_id) REFERENCES public.student_fee_schedule_rules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_schedule_runs
    ADD CONSTRAINT student_fee_schedule_runs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_fee_schedule_runs
    ADD CONSTRAINT student_fee_schedule_runs_triggered_by_fkey FOREIGN KEY (triggered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_fee_structures
    ADD CONSTRAINT student_fee_structures_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_bookmarks
    ADD CONSTRAINT student_learning_bookmarks_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_question_id_fkey FOREIGN KEY (question_id) REFERENCES public.exam_questions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_learning_notes
    ADD CONSTRAINT student_learning_notes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_resource_progress
    ADD CONSTRAINT student_resource_progress_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_resource_progress
    ADD CONSTRAINT student_resource_progress_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_resource_progress
    ADD CONSTRAINT student_resource_progress_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_resource_progress
    ADD CONSTRAINT student_resource_progress_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.student_study_plans(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plan_tasks
    ADD CONSTRAINT student_study_plan_tasks_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_study_plans
    ADD CONSTRAINT student_study_plans_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_class_id_fkey FOREIGN KEY (class_id) REFERENCES public.academic_classes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_section_id_fkey FOREIGN KEY (section_id) REFERENCES public.academic_sections(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_subject_enrollments
    ADD CONSTRAINT student_subject_enrollments_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.academic_subjects(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_source_exam_id_fkey FOREIGN KEY (source_exam_id) REFERENCES public.exams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_practice_attempts
    ADD CONSTRAINT student_topic_practice_attempts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_topic_progress
    ADD CONSTRAINT student_topic_progress_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_alert_preferences
    ADD CONSTRAINT student_transport_alert_preferences_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_alert_preferences
    ADD CONSTRAINT student_transport_alert_preferences_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.transport_routes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_stop_id_fkey FOREIGN KEY (stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_availability
    ADD CONSTRAINT student_transport_availability_trip_id_fkey FOREIGN KEY (trip_id) REFERENCES public.vehicle_trips(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_current_route_id_fkey FOREIGN KEY (current_route_id) REFERENCES public.transport_routes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_current_stop_id_fkey FOREIGN KEY (current_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_requested_drop_stop_id_fkey FOREIGN KEY (requested_drop_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_requested_route_id_fkey FOREIGN KEY (requested_route_id) REFERENCES public.transport_routes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_requested_stop_id_fkey FOREIGN KEY (requested_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport_change_requests
    ADD CONSTRAINT student_transport_change_requests_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_drop_stop_id_fkey FOREIGN KEY (drop_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_transport_route_id_fkey FOREIGN KEY (transport_route_id) REFERENCES public.transport_routes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_transport_stop_id_fkey FOREIGN KEY (transport_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_transport
    ADD CONSTRAINT student_transport_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_drop_stop_id_fkey FOREIGN KEY (drop_stop_id) REFERENCES public.transport_route_stops(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_stop_id_fkey FOREIGN KEY (stop_id) REFERENCES public.transport_route_stops(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_trip_id_fkey FOREIGN KEY (trip_id) REFERENCES public.vehicle_trips(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.student_trip_logs
    ADD CONSTRAINT student_trip_logs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_exam_id_fkey FOREIGN KEY (exam_id) REFERENCES public.exams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_assistant_conversations
    ADD CONSTRAINT study_assistant_conversations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.study_assistant_messages
    ADD CONSTRAINT study_assistant_messages_conversation_id_fkey FOREIGN KEY (conversation_id) REFERENCES public.study_assistant_conversations(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_assistant_messages
    ADD CONSTRAINT study_assistant_messages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_assistant_messages
    ADD CONSTRAINT study_assistant_messages_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.study_materials
    ADD CONSTRAINT study_materials_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subjects
    ADD CONSTRAINT subjects_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subjects
    ADD CONSTRAINT subjects_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.subjects
    ADD CONSTRAINT subjects_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.subjects
    ADD CONSTRAINT subjects_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_events
    ADD CONSTRAINT subscription_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.subscription_events
    ADD CONSTRAINT subscription_events_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.institute_subscriptions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_invoices
    ADD CONSTRAINT subscription_invoices_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.subscription_plans(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_invoices
    ADD CONSTRAINT subscription_invoices_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.subscription_invoices
    ADD CONSTRAINT subscription_invoices_subscription_id_fkey FOREIGN KEY (subscription_id) REFERENCES public.institute_subscriptions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_payments
    ADD CONSTRAINT subscription_payments_invoice_id_fkey FOREIGN KEY (invoice_id) REFERENCES public.subscription_invoices(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_payments
    ADD CONSTRAINT subscription_payments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.subscription_plan_features
    ADD CONSTRAINT subscription_plan_features_feature_key_fkey FOREIGN KEY (feature_key) REFERENCES public.subscription_features(feature_key) ON DELETE CASCADE;

ALTER TABLE ONLY public.subscription_plan_features
    ADD CONSTRAINT subscription_plan_features_plan_id_fkey FOREIGN KEY (plan_id) REFERENCES public.subscription_plans(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.subscription_plans
    ADD CONSTRAINT subscription_plans_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.subscription_plans
    ADD CONSTRAINT subscription_plans_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.support_access_approvals
    ADD CONSTRAINT support_access_approvals_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.support_access_approvals
    ADD CONSTRAINT support_access_approvals_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_access_approvals
    ADD CONSTRAINT support_access_approvals_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.support_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_session_events
    ADD CONSTRAINT support_session_events_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_session_events
    ADD CONSTRAINT support_session_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_session_events
    ADD CONSTRAINT support_session_events_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.support_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_session_permissions
    ADD CONSTRAINT support_session_permissions_session_id_fkey FOREIGN KEY (session_id) REFERENCES public.support_sessions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_ended_by_fkey FOREIGN KEY (ended_by) REFERENCES public.platform_users(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_platform_user_id_fkey FOREIGN KEY (platform_user_id) REFERENCES public.platform_users(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_target_user_id_fkey FOREIGN KEY (target_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.support_sessions
    ADD CONSTRAINT support_sessions_ticket_id_fkey FOREIGN KEY (ticket_id) REFERENCES public.it_support_tickets(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.system_configurations
    ADD CONSTRAINT system_configurations_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.system_configurations
    ADD CONSTRAINT system_configurations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.system_configurations
    ADD CONSTRAINT system_configurations_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_subject_id_fkey FOREIGN KEY (subject_id) REFERENCES public.subjects(id);

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_teacher_id_fkey FOREIGN KEY (teacher_id) REFERENCES public.profiles(id);

ALTER TABLE ONLY public.timetable
    ADD CONSTRAINT timetable_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.transport_route_stops
    ADD CONSTRAINT transport_route_stops_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.transport_routes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.transport_route_stops
    ADD CONSTRAINT transport_route_stops_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.transport_route_stops
    ADD CONSTRAINT transport_route_stops_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.transport_routes
    ADD CONSTRAINT transport_routes_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_stop_id_fkey FOREIGN KEY (stop_id) REFERENCES public.transport_route_stops(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_trip_id_fkey FOREIGN KEY (trip_id) REFERENCES public.vehicle_trips(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.trip_stop_logs
    ADD CONSTRAINT trip_stop_logs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_active_sessions
    ADD CONSTRAINT user_active_sessions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_active_sessions
    ADD CONSTRAINT user_active_sessions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_active_sessions
    ADD CONSTRAINT user_active_sessions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_deleted_by_id_fkey FOREIGN KEY (deleted_by_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_folder_id_fkey FOREIGN KEY (folder_id) REFERENCES public.document_folders(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_responsible_person_id_fkey FOREIGN KEY (responsible_person_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_shared_by_id_fkey FOREIGN KEY (shared_by_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_shared_with_id_fkey FOREIGN KEY (shared_with_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_documents
    ADD CONSTRAINT user_documents_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.user_settings
    ADD CONSTRAINT user_settings_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vault_secret_metadata
    ADD CONSTRAINT vault_secret_metadata_secret_id_fkey FOREIGN KEY (secret_id) REFERENCES vault.secrets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vault_secret_metadata
    ADD CONSTRAINT vault_secret_metadata_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vault_secret_metadata
    ADD CONSTRAINT vault_secret_metadata_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vault_secret_versions
    ADD CONSTRAINT vault_secret_versions_secret_id_fkey FOREIGN KEY (secret_id) REFERENCES vault.secrets(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vault_secret_versions
    ADD CONSTRAINT vault_secret_versions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_categories
    ADD CONSTRAINT vehicle_categories_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_documents
    ADD CONSTRAINT vehicle_documents_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_documents
    ADD CONSTRAINT vehicle_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_documents
    ADD CONSTRAINT vehicle_documents_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_documents
    ADD CONSTRAINT vehicle_documents_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_fuel_logs
    ADD CONSTRAINT vehicle_fuel_logs_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_fuel_logs
    ADD CONSTRAINT vehicle_fuel_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_fuel_logs
    ADD CONSTRAINT vehicle_fuel_logs_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_fuel_logs
    ADD CONSTRAINT vehicle_fuel_logs_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_insurance_fitness
    ADD CONSTRAINT vehicle_insurance_fitness_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_insurance_fitness
    ADD CONSTRAINT vehicle_insurance_fitness_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_insurance_fitness
    ADD CONSTRAINT vehicle_insurance_fitness_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_insurance_fitness
    ADD CONSTRAINT vehicle_insurance_fitness_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_live_alerts
    ADD CONSTRAINT vehicle_live_alerts_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_live_alerts
    ADD CONSTRAINT vehicle_live_alerts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.vehicle_live_alerts
    ADD CONSTRAINT vehicle_live_alerts_trip_id_fkey FOREIGN KEY (trip_id) REFERENCES public.vehicle_trips(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_live_alerts
    ADD CONSTRAINT vehicle_live_alerts_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_location_logs
    ADD CONSTRAINT vehicle_location_logs_route_id_fkey FOREIGN KEY (route_id) REFERENCES public.transport_routes(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_location_logs
    ADD CONSTRAINT vehicle_location_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_location_logs
    ADD CONSTRAINT vehicle_location_logs_trip_id_fkey FOREIGN KEY (trip_id) REFERENCES public.vehicle_trips(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_location_logs
    ADD CONSTRAINT vehicle_location_logs_vehicle_id_fkey FOREIGN KEY (vehicle_id) REFERENCES public.vehicles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_maintenance
    ADD CONSTRAINT vehicle_maintenance_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_maintenance
    ADD CONSTRAINT vehicle_maintenance_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_maintenance
    ADD CONSTRAINT vehicle_maintenance_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_trips
    ADD CONSTRAINT vehicle_trips_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicle_trips
    ADD CONSTRAINT vehicle_trips_schedule_id_fkey FOREIGN KEY (schedule_id) REFERENCES public.schedules(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicle_trips
    ADD CONSTRAINT vehicle_trips_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id);

ALTER TABLE ONLY public.vehicle_trips
    ADD CONSTRAINT vehicle_trips_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_category_id_fkey FOREIGN KEY (category_id) REFERENCES public.vehicle_categories(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_driver_id_fkey FOREIGN KEY (driver_id) REFERENCES public.drivers(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.vehicles
    ADD CONSTRAINT vehicles_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_access_attempts
    ADD CONSTRAINT visitor_access_attempts_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.visitor_appointments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_access_attempts
    ADD CONSTRAINT visitor_access_attempts_restriction_id_fkey FOREIGN KEY (restriction_id) REFERENCES public.visitor_restrictions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_access_attempts
    ADD CONSTRAINT visitor_access_attempts_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_access_attempts
    ADD CONSTRAINT visitor_access_attempts_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.visitor_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_access_events
    ADD CONSTRAINT visitor_access_events_recorded_by_fkey FOREIGN KEY (recorded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_access_events
    ADD CONSTRAINT visitor_access_events_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_access_events
    ADD CONSTRAINT visitor_access_events_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES public.visitor_visits(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_access_locations
    ADD CONSTRAINT visitor_access_locations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_activity_logs
    ADD CONSTRAINT visitor_activity_logs_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_activity_logs
    ADD CONSTRAINT visitor_activity_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_host_user_id_fkey FOREIGN KEY (host_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_appointments
    ADD CONSTRAINT visitor_appointments_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.visitor_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_documents
    ADD CONSTRAINT visitor_documents_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_documents
    ADD CONSTRAINT visitor_documents_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES public.visitor_visits(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_documents
    ADD CONSTRAINT visitor_documents_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.visitor_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_gate_passes
    ADD CONSTRAINT visitor_gate_passes_issued_by_fkey FOREIGN KEY (issued_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_gate_passes
    ADD CONSTRAINT visitor_gate_passes_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_gate_passes
    ADD CONSTRAINT visitor_gate_passes_visit_id_fkey FOREIGN KEY (visit_id) REFERENCES public.visitor_visits(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_profiles
    ADD CONSTRAINT visitor_profiles_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_profiles
    ADD CONSTRAINT visitor_profiles_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_profiles
    ADD CONSTRAINT visitor_profiles_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_lifted_by_fkey FOREIGN KEY (lifted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_restrictions
    ADD CONSTRAINT visitor_restrictions_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.visitor_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_appointment_id_fkey FOREIGN KEY (appointment_id) REFERENCES public.visitor_appointments(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_checked_in_by_fkey FOREIGN KEY (checked_in_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_checked_out_by_fkey FOREIGN KEY (checked_out_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_host_user_id_fkey FOREIGN KEY (host_user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.visitor_visits
    ADD CONSTRAINT visitor_visits_visitor_id_fkey FOREIGN KEY (visitor_id) REFERENCES public.visitor_profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_assets
    ADD CONSTRAINT whiteboard_assets_page_id_fkey FOREIGN KEY (page_id) REFERENCES public.whiteboard_pages(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_assets
    ADD CONSTRAINT whiteboard_assets_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_assets
    ADD CONSTRAINT whiteboard_assets_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_assets
    ADD CONSTRAINT whiteboard_assets_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_audit_logs
    ADD CONSTRAINT whiteboard_audit_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_audit_logs
    ADD CONSTRAINT whiteboard_audit_logs_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_audit_logs
    ADD CONSTRAINT whiteboard_audit_logs_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_exports
    ADD CONSTRAINT whiteboard_exports_requested_by_fkey FOREIGN KEY (requested_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_exports
    ADD CONSTRAINT whiteboard_exports_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_exports
    ADD CONSTRAINT whiteboard_exports_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT whiteboard_objects_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT whiteboard_objects_page_id_fkey FOREIGN KEY (page_id) REFERENCES public.whiteboard_pages(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT whiteboard_objects_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_objects
    ADD CONSTRAINT whiteboard_objects_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT whiteboard_operations_page_id_fkey FOREIGN KEY (page_id) REFERENCES public.whiteboard_pages(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT whiteboard_operations_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT whiteboard_operations_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_operations
    ADD CONSTRAINT whiteboard_operations_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_pages
    ADD CONSTRAINT whiteboard_pages_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_pages
    ADD CONSTRAINT whiteboard_pages_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_pages
    ADD CONSTRAINT whiteboard_pages_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_permissions
    ADD CONSTRAINT whiteboard_permissions_granted_by_fkey FOREIGN KEY (granted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_permissions
    ADD CONSTRAINT whiteboard_permissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_permissions
    ADD CONSTRAINT whiteboard_permissions_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_permissions
    ADD CONSTRAINT whiteboard_permissions_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_shares
    ADD CONSTRAINT whiteboard_shares_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_shares
    ADD CONSTRAINT whiteboard_shares_shared_by_fkey FOREIGN KEY (shared_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_shares
    ADD CONSTRAINT whiteboard_shares_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_snapshots
    ADD CONSTRAINT whiteboard_snapshots_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_snapshots
    ADD CONSTRAINT whiteboard_snapshots_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_snapshots
    ADD CONSTRAINT whiteboard_snapshots_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_versions
    ADD CONSTRAINT whiteboard_versions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.whiteboard_versions
    ADD CONSTRAINT whiteboard_versions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_versions
    ADD CONSTRAINT whiteboard_versions_snapshot_id_fkey FOREIGN KEY (snapshot_id) REFERENCES public.whiteboard_snapshots(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.whiteboard_versions
    ADD CONSTRAINT whiteboard_versions_whiteboard_id_fkey FOREIGN KEY (whiteboard_id) REFERENCES public.live_class_whiteboards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_board_members
    ADD CONSTRAINT work_board_members_board_id_fkey FOREIGN KEY (board_id) REFERENCES public.work_boards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_board_members
    ADD CONSTRAINT work_board_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_boards
    ADD CONSTRAINT work_boards_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_boards
    ADD CONSTRAINT work_boards_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_homework_submissions
    ADD CONSTRAINT work_homework_submissions_evaluated_by_fkey FOREIGN KEY (evaluated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_homework_submissions
    ADD CONSTRAINT work_homework_submissions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_homework_submissions
    ADD CONSTRAINT work_homework_submissions_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_activity_logs
    ADD CONSTRAINT work_item_activity_logs_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_item_activity_logs
    ADD CONSTRAINT work_item_activity_logs_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_activity_logs
    ADD CONSTRAINT work_item_activity_logs_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_assignees
    ADD CONSTRAINT work_item_assignees_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_assignees
    ADD CONSTRAINT work_item_assignees_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_attachments
    ADD CONSTRAINT work_item_attachments_uploaded_by_fkey FOREIGN KEY (uploaded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_item_attachments
    ADD CONSTRAINT work_item_attachments_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_checklists
    ADD CONSTRAINT work_item_checklists_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_comments
    ADD CONSTRAINT work_item_comments_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_comments
    ADD CONSTRAINT work_item_comments_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_dependencies
    ADD CONSTRAINT work_item_dependencies_depends_on_item_id_fkey FOREIGN KEY (depends_on_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_dependencies
    ADD CONSTRAINT work_item_dependencies_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_item_labels
    ADD CONSTRAINT work_item_labels_work_item_id_fkey FOREIGN KEY (work_item_id) REFERENCES public.work_items(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_approver_id_fkey FOREIGN KEY (approver_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_board_id_fkey FOREIGN KEY (board_id) REFERENCES public.work_boards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_chapter_id_fkey FOREIGN KEY (chapter_id) REFERENCES public.course_chapters(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_course_id_fkey FOREIGN KEY (course_id) REFERENCES public.courses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_parent_id_fkey FOREIGN KEY (parent_id) REFERENCES public.work_items(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_reporter_id_fkey FOREIGN KEY (reporter_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_topic_id_fkey FOREIGN KEY (topic_id) REFERENCES public.course_topics(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_items
    ADD CONSTRAINT work_items_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_saved_views
    ADD CONSTRAINT work_saved_views_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_saved_views
    ADD CONSTRAINT work_saved_views_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_sprint_daily_snapshots
    ADD CONSTRAINT work_sprint_daily_snapshots_sprint_id_fkey FOREIGN KEY (sprint_id) REFERENCES public.work_sprints(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_sprints
    ADD CONSTRAINT work_sprints_board_id_fkey FOREIGN KEY (board_id) REFERENCES public.work_boards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_sprints
    ADD CONSTRAINT work_sprints_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_sprints
    ADD CONSTRAINT work_sprints_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_team_activities
    ADD CONSTRAINT work_team_activities_actor_id_fkey FOREIGN KEY (actor_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_team_activities
    ADD CONSTRAINT work_team_activities_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_team_activities
    ADD CONSTRAINT work_team_activities_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_team_members
    ADD CONSTRAINT work_team_members_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_team_members
    ADD CONSTRAINT work_team_members_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.work_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_team_members
    ADD CONSTRAINT work_team_members_user_id_fkey FOREIGN KEY (user_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.work_teams
    ADD CONSTRAINT work_teams_lead_id_fkey FOREIGN KEY (lead_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.work_teams
    ADD CONSTRAINT work_teams_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_appeals
    ADD CONSTRAINT xp_appeals_appellant_id_fkey FOREIGN KEY (appellant_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_appeals
    ADD CONSTRAINT xp_appeals_resolved_by_fkey FOREIGN KEY (resolved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_appeals
    ADD CONSTRAINT xp_appeals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_approval_records
    ADD CONSTRAINT xp_approval_records_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_approval_records
    ADD CONSTRAINT xp_approval_records_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES public.xp_competitions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_institution_id_fkey FOREIGN KEY (institution_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_participant_id_fkey FOREIGN KEY (participant_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_participants
    ADD CONSTRAINT xp_competition_participants_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.xp_competition_teams(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES public.xp_competitions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_evidence_document_id_fkey FOREIGN KEY (evidence_document_id) REFERENCES public.documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_participant_record_id_fkey FOREIGN KEY (participant_record_id) REFERENCES public.xp_competition_participants(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_submissions
    ADD CONSTRAINT xp_competition_submissions_submitted_by_fkey FOREIGN KEY (submitted_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competition_team_members
    ADD CONSTRAINT xp_competition_team_members_participant_id_fkey FOREIGN KEY (participant_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_team_members
    ADD CONSTRAINT xp_competition_team_members_team_id_fkey FOREIGN KEY (team_id) REFERENCES public.xp_competition_teams(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_teams
    ADD CONSTRAINT xp_competition_teams_competition_id_fkey FOREIGN KEY (competition_id) REFERENCES public.xp_competitions(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competition_teams
    ADD CONSTRAINT xp_competition_teams_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competition_teams
    ADD CONSTRAINT xp_competition_teams_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competitions
    ADD CONSTRAINT xp_competitions_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competitions
    ADD CONSTRAINT xp_competitions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_competitions
    ADD CONSTRAINT xp_competitions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_competitions
    ADD CONSTRAINT xp_competitions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_assignments
    ADD CONSTRAINT xp_goal_assignments_assignee_id_fkey FOREIGN KEY (assignee_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_assignments
    ADD CONSTRAINT xp_goal_assignments_goal_id_fkey FOREIGN KEY (goal_id) REFERENCES public.xp_goals(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_assignments
    ADD CONSTRAINT xp_goal_assignments_institution_id_fkey FOREIGN KEY (institution_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_assignments
    ADD CONSTRAINT xp_goal_assignments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_comments
    ADD CONSTRAINT xp_goal_comments_author_id_fkey FOREIGN KEY (author_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_comments
    ADD CONSTRAINT xp_goal_comments_goal_id_fkey FOREIGN KEY (goal_id) REFERENCES public.xp_goals(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_comments
    ADD CONSTRAINT xp_goal_comments_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_key_results
    ADD CONSTRAINT xp_goal_key_results_goal_id_fkey FOREIGN KEY (goal_id) REFERENCES public.xp_goals(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_key_results
    ADD CONSTRAINT xp_goal_key_results_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_milestones
    ADD CONSTRAINT xp_goal_milestones_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_milestones
    ADD CONSTRAINT xp_goal_milestones_goal_id_fkey FOREIGN KEY (goal_id) REFERENCES public.xp_goals(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_milestones
    ADD CONSTRAINT xp_goal_milestones_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_evidence_document_id_fkey FOREIGN KEY (evidence_document_id) REFERENCES public.documents(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_goal_id_fkey FOREIGN KEY (goal_id) REFERENCES public.xp_goals(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_key_result_id_fkey FOREIGN KEY (key_result_id) REFERENCES public.xp_goal_key_results(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_reviewed_by_fkey FOREIGN KEY (reviewed_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goal_progress_updates
    ADD CONSTRAINT xp_goal_progress_updates_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_owner_id_fkey FOREIGN KEY (owner_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_reviewer_id_fkey FOREIGN KEY (reviewer_id) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_goals
    ADD CONSTRAINT xp_goals_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_leaderboard_snapshots
    ADD CONSTRAINT xp_leaderboard_snapshots_institution_id_fkey FOREIGN KEY (institution_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_leaderboard_snapshots
    ADD CONSTRAINT xp_leaderboard_snapshots_recipient_id_fkey FOREIGN KEY (recipient_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_leaderboard_snapshots
    ADD CONSTRAINT xp_leaderboard_snapshots_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_levels
    ADD CONSTRAINT xp_levels_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_module_settings
    ADD CONSTRAINT xp_module_settings_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_module_settings
    ADD CONSTRAINT xp_module_settings_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_delivered_by_fkey FOREIGN KEY (delivered_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_institution_id_fkey FOREIGN KEY (institution_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_recipient_id_fkey FOREIGN KEY (recipient_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_reward_id_fkey FOREIGN KEY (reward_id) REFERENCES public.xp_rewards(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_reward_redemptions
    ADD CONSTRAINT xp_reward_redemptions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_rewards
    ADD CONSTRAINT xp_rewards_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_rewards
    ADD CONSTRAINT xp_rewards_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_rewards
    ADD CONSTRAINT xp_rewards_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_rewards
    ADD CONSTRAINT xp_rewards_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_rules
    ADD CONSTRAINT xp_rules_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_rules
    ADD CONSTRAINT xp_rules_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_rules
    ADD CONSTRAINT xp_rules_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_approved_by_fkey FOREIGN KEY (approved_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_awarded_by_fkey FOREIGN KEY (awarded_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_campus_id_fkey FOREIGN KEY (campus_id) REFERENCES public.campuses(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_created_by_fkey FOREIGN KEY (created_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_reversal_of_id_fkey FOREIGN KEY (reversal_of_id) REFERENCES public.xp_transactions(id) ON DELETE SET NULL;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_institute_id_fkey FOREIGN KEY (institute_id) REFERENCES public.institutes(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_student_id_fkey FOREIGN KEY (student_id) REFERENCES public.profiles(id) ON DELETE CASCADE;

ALTER TABLE ONLY public.xp_transactions
    ADD CONSTRAINT xp_transactions_updated_by_fkey FOREIGN KEY (updated_by) REFERENCES public.profiles(id) ON DELETE SET NULL;

CREATE INDEX idx_academic_classes_institute_status ON public.academic_classes USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_academic_rooms_building_floor ON public.academic_rooms USING btree (institute_id, building, floor) WHERE (deleted_at IS NULL);

CREATE INDEX idx_academic_rooms_institute_status ON public.academic_rooms USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_academic_sections_class ON public.academic_sections USING btree (class_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_academic_sections_room_id ON public.academic_sections USING btree (room_id);

CREATE INDEX idx_academic_subjects_institute ON public.academic_subjects USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_achievements_created_by ON public.achievements USING btree (created_by);

CREATE INDEX idx_achievements_institute ON public.achievements USING btree (institute_id);

CREATE INDEX idx_achievements_updated_by ON public.achievements USING btree (updated_by);

CREATE INDEX idx_agreement_acceptances_institute ON public.agreement_acceptances USING btree (institute_id, accepted_at DESC);

CREATE INDEX idx_ai_attachments_session ON public.ai_attachments USING btree (session_id);

CREATE INDEX idx_ai_attachments_user ON public.ai_attachments USING btree (user_id);

CREATE INDEX idx_ai_chat_created ON public.ai_chat_history USING btree (institute_id, created_at DESC);

CREATE INDEX idx_ai_chat_hist_institute ON public.ai_chat_history USING btree (institute_id);

CREATE INDEX idx_ai_chat_hist_user ON public.ai_chat_history USING btree (user_id);

CREATE INDEX idx_ai_chat_history_created_by ON public.ai_chat_history USING btree (created_by);

CREATE INDEX idx_ai_chat_history_session_created ON public.ai_chat_history USING btree (session_id, created_at);

CREATE INDEX idx_ai_chat_history_updated_by ON public.ai_chat_history USING btree (updated_by);

CREATE INDEX idx_ai_chat_history_user ON public.ai_chat_history USING btree (user_id);

CREATE INDEX idx_ai_chat_history_user_role ON public.ai_chat_history USING btree (user_id, role, created_at DESC);

CREATE INDEX idx_ai_chat_institute ON public.ai_chat_history USING btree (institute_id);

CREATE INDEX idx_ai_chat_session ON public.ai_chat_history USING btree (user_id, session_id, created_at DESC);

CREATE INDEX idx_ai_chat_user ON public.ai_chat_history USING btree (user_id);

CREATE INDEX idx_ai_conversations_archived ON public.ai_conversations USING btree (user_id, is_archived) WHERE (is_archived = true);

CREATE INDEX idx_ai_conversations_pinned ON public.ai_conversations USING btree (user_id, is_pinned) WHERE (is_pinned = true);

CREATE INDEX idx_ai_conversations_institute ON public.ai_conversations USING btree (institute_id);

CREATE INDEX idx_ai_conversations_institute_user ON public.ai_conversations USING btree (institute_id, user_id, updated_at DESC);

CREATE INDEX idx_ai_conversations_user ON public.ai_conversations USING btree (user_id, updated_at DESC);

CREATE INDEX idx_ai_conversations_user_archived ON public.ai_conversations USING btree (user_id, is_archived, updated_at DESC);

CREATE INDEX idx_ai_conversations_user_pinned ON public.ai_conversations USING btree (user_id, is_pinned, pinned_at DESC);

CREATE INDEX idx_ai_feedback_message ON public.ai_feedback USING btree (message_id);

CREATE INDEX idx_ai_insights_created_by ON public.ai_insights USING btree (created_by);

CREATE INDEX idx_ai_insights_institute ON public.ai_insights USING btree (institute_id);

CREATE INDEX idx_ai_insights_updated_by ON public.ai_insights USING btree (updated_by);

CREATE INDEX idx_ai_predictions_created_by ON public.ai_predictions USING btree (created_by);

CREATE INDEX idx_ai_predictions_institute ON public.ai_predictions USING btree (institute_id);

CREATE INDEX idx_ai_predictions_updated_by ON public.ai_predictions USING btree (updated_by);

CREATE INDEX idx_ai_recommendations_created_by ON public.ai_recommendations USING btree (created_by);

CREATE INDEX idx_ai_recommendations_institute ON public.ai_recommendations USING btree (institute_id);

CREATE INDEX idx_ai_recommendations_updated_by ON public.ai_recommendations USING btree (updated_by);

CREATE INDEX idx_ai_tool_executions_session ON public.ai_tool_executions USING btree (session_id);

CREATE INDEX idx_ai_tool_executions_tool ON public.ai_tool_executions USING btree (tool_name, created_at DESC);

CREATE INDEX idx_ai_tool_executions_user ON public.ai_tool_executions USING btree (user_id);

CREATE INDEX idx_ai_usage_logs_institute ON public.ai_usage_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_ai_usage_logs_user ON public.ai_usage_logs USING btree (user_id, created_at DESC);

CREATE INDEX idx_api_gateway_configs_created_by ON public.api_gateway_configs USING btree (created_by);

CREATE INDEX idx_api_gateway_configs_updated_by ON public.api_gateway_configs USING btree (updated_by);

CREATE INDEX idx_api_request_logs_created_at ON public.api_request_logs USING btree (created_at);

CREATE INDEX idx_api_request_logs_created_by ON public.api_request_logs USING btree (created_by);

CREATE INDEX idx_api_request_logs_path ON public.api_request_logs USING btree (path);

CREATE INDEX idx_api_request_logs_status_code ON public.api_request_logs USING btree (status_code);

CREATE INDEX idx_api_request_logs_updated_by ON public.api_request_logs USING btree (updated_by);

CREATE INDEX idx_app_roles_created_by ON public.app_roles USING btree (created_by);

CREATE INDEX idx_app_roles_level ON public.app_roles USING btree (level);

CREATE INDEX idx_app_roles_parent ON public.app_roles USING btree (parent_role_id);

CREATE INDEX idx_app_roles_role_type ON public.app_roles USING btree (role_type);

CREATE INDEX idx_app_roles_institute_id ON public.app_roles USING btree (institute_id);

CREATE INDEX idx_app_roles_updated_by ON public.app_roles USING btree (updated_by);

CREATE INDEX idx_att_audit_institute_date ON public.attendance_audit_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_att_corr_admin_status ON public.attendance_correction_requests USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_att_corr_student_date ON public.attendance_correction_requests USING btree (institute_id, student_id, attendance_date DESC);

CREATE INDEX idx_att_daily_institute_date_class ON public.attendance_daily_records USING btree (institute_id, attendance_date, class_id, section_id);

CREATE INDEX idx_att_daily_status ON public.attendance_daily_records USING btree (institute_id, attendance_date, status);

CREATE INDEX idx_att_daily_student_date ON public.attendance_daily_records USING btree (student_id, attendance_date);

CREATE INDEX idx_att_period_sched_date ON public.attendance_period_records USING btree (institute_id, attendance_date, class_id, section_id, schedule_id);

CREATE INDEX idx_att_period_institute_date ON public.attendance_period_records USING btree (institute_id, attendance_date, class_id, section_id, period_number);

CREATE INDEX idx_att_period_student ON public.attendance_period_records USING btree (student_id, attendance_date);

CREATE INDEX idx_att_period_subj_date ON public.attendance_period_records USING btree (institute_id, attendance_date, class_id, section_id, subject_id);

CREATE INDEX idx_att_staff_employee ON public.attendance_staff_records USING btree (employee_id, attendance_date);

CREATE INDEX idx_att_staff_institute_date ON public.attendance_staff_records USING btree (institute_id, attendance_date, status);

CREATE INDEX idx_attendance_absent_only ON public.attendance USING btree (institute_id, date DESC) WHERE (lower(status) = 'absent'::text);

CREATE INDEX idx_attendance_created_by ON public.attendance USING btree (created_by);

CREATE INDEX idx_attendance_date ON public.attendance USING btree (institute_id, date);

CREATE INDEX idx_attendance_institute ON public.attendance USING btree (institute_id);

CREATE INDEX idx_attendance_institute_date ON public.attendance USING btree (institute_id, date DESC);

CREATE INDEX idx_attendance_student ON public.attendance USING btree (student_id);

CREATE INDEX idx_attendance_student_date ON public.attendance USING btree (student_id, date);

CREATE INDEX idx_attendance_teacher_id ON public.attendance USING btree (teacher_id);

CREATE INDEX idx_attendance_updated_by ON public.attendance USING btree (updated_by);

CREATE INDEX idx_audit_actor_name ON public.enterprise_audit_logs USING btree (actor_name);

CREATE INDEX idx_audit_category ON public.enterprise_audit_logs USING btree (event_category);

CREATE INDEX idx_audit_event_type ON public.enterprise_audit_logs USING btree (event_type);

CREATE INDEX idx_audit_logs_created_at_desc ON public.audit_logs USING btree (created_at DESC);

CREATE INDEX idx_audit_logs_created_by ON public.audit_logs USING btree (created_by);

CREATE INDEX idx_audit_logs_event_module ON public.audit_logs USING btree (event_type, module);

CREATE INDEX idx_audit_logs_institute ON public.audit_logs USING btree (institute_id);

CREATE INDEX idx_audit_logs_institute_history ON public.audit_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_audit_logs_updated_by ON public.audit_logs USING btree (updated_by);

CREATE INDEX idx_audit_logs_user ON public.audit_logs USING btree (user_id);

CREATE INDEX idx_audit_logs_user_history ON public.audit_logs USING btree (user_id, created_at DESC);

CREATE INDEX idx_audit_logs_user_id ON public.audit_logs USING btree (user_id);

CREATE INDEX idx_audit_occurred_at ON public.enterprise_audit_logs USING btree (occurred_at DESC);

CREATE INDEX idx_audit_result ON public.enterprise_audit_logs USING btree (result);

CREATE INDEX idx_audit_institute_occurred ON public.enterprise_audit_logs USING btree (institute_id, occurred_at DESC);

CREATE INDEX idx_audit_source ON public.enterprise_audit_logs USING btree (source);

CREATE INDEX idx_audit_target_name ON public.enterprise_audit_logs USING btree (target_name);

CREATE INDEX idx_block_users_blocked ON public.blocked_users USING btree (blocked_id);

CREATE INDEX idx_block_users_blocker ON public.blocked_users USING btree (blocker_id);

CREATE INDEX idx_blocked_users_blocked ON public.blocked_users USING btree (blocked_id);

CREATE INDEX idx_blocked_users_blocker ON public.blocked_users USING btree (blocker_id);

CREATE INDEX idx_blocked_users_created_by ON public.blocked_users USING btree (created_by);

CREATE INDEX idx_blocked_users_institute ON public.blocked_users USING btree (institute_id);

CREATE INDEX idx_blocked_users_updated_by ON public.blocked_users USING btree (updated_by);

CREATE INDEX idx_breakout_participants_room ON public.live_class_breakout_participants USING btree (breakout_room_id);

CREATE INDEX idx_breakout_rooms_session ON public.live_class_breakout_rooms USING btree (session_id);

CREATE INDEX idx_broadcast_analytics_bid ON public.broadcast_analytics_snapshots USING btree (broadcast_id);

CREATE INDEX idx_broadcast_dest_bid ON public.broadcast_destinations USING btree (broadcast_id);

CREATE INDEX idx_broadcast_platform_accounts_institute ON public.broadcast_platform_accounts USING btree (institute_id);

CREATE INDEX idx_building_documents_building ON public.building_documents USING btree (building_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_building_floors_order ON public.building_floors USING btree (building_id, floor_level, floor_order) WHERE (deleted_at IS NULL);

CREATE INDEX idx_building_inspections_building ON public.building_inspections USING btree (building_id, inspection_date DESC);

CREATE INDEX idx_buildings_institute_status ON public.buildings USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_buildings_type ON public.buildings USING btree (institute_id, building_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_bulk_op_audit_op ON public.bulk_operation_audit_logs USING btree (operation_id);

CREATE INDEX idx_bulk_op_dev_device_id ON public.bulk_operation_devices USING btree (device_id);

CREATE INDEX idx_bulk_op_dev_op_id ON public.bulk_operation_devices USING btree (operation_id);

CREATE INDEX idx_bulk_op_dev_status ON public.bulk_operation_devices USING btree (execution_status);

CREATE INDEX idx_bulk_op_sched_institute ON public.bulk_operation_schedules USING btree (institute_id, is_active);

CREATE INDEX idx_bulk_op_tmpl_institute ON public.bulk_operation_templates USING btree (institute_id, is_active);

CREATE INDEX idx_bulk_operations_code ON public.bulk_operations USING btree (institute_id, operation_code);

CREATE INDEX idx_bulk_operations_created_at ON public.bulk_operations USING btree (created_at DESC);

CREATE INDEX idx_bulk_operations_institute_status ON public.bulk_operations USING btree (institute_id, status);

CREATE INDEX idx_c_chap_course ON public.course_chapters USING btree (course_id);

CREATE INDEX idx_c_chap_institute ON public.course_chapters USING btree (institute_id);

CREATE INDEX idx_c_top_chapter ON public.course_topics USING btree (chapter_id);

CREATE INDEX idx_c_top_institute ON public.course_topics USING btree (institute_id);

CREATE INDEX idx_calendar_members_user ON public.calendar_members USING btree (user_id, calendar_id);

CREATE INDEX idx_calendars_institute_owner ON public.calendars USING btree (institute_id, owner_id);

CREATE INDEX idx_calendars_type ON public.calendars USING btree (type);

CREATE INDEX idx_call_sess_caller ON public.call_sessions USING btree (caller_id);

CREATE INDEX idx_call_sessions_callee ON public.call_sessions USING btree (callee_id, started_at DESC);

CREATE INDEX idx_call_sessions_created_by ON public.call_sessions USING btree (created_by);

CREATE INDEX idx_call_sessions_institute ON public.call_sessions USING btree (institute_id, started_at DESC);

CREATE INDEX idx_call_sessions_updated_by ON public.call_sessions USING btree (updated_by);

CREATE INDEX idx_campus_dev_role_perms_res ON public.campus_device_role_permissions USING btree (resource);

CREATE INDEX idx_campus_dev_role_perms_role ON public.campus_device_role_permissions USING btree (role_id);

CREATE INDEX idx_campus_dev_user_access_role ON public.campus_device_user_access USING btree (role_id);

CREATE INDEX idx_campus_dev_user_access_status ON public.campus_device_user_access USING btree (status);

CREATE INDEX idx_campus_dev_user_access_user ON public.campus_device_user_access USING btree (user_id);

CREATE INDEX idx_campus_energy_daily_institute_date ON public.campus_energy_daily_aggregates USING btree (institute_id, metric_date DESC);

CREATE INDEX idx_campus_energy_meters_location ON public.campus_energy_meters USING btree (location_path);

CREATE INDEX idx_campus_energy_meters_institute ON public.campus_energy_meters USING btree (institute_id);

CREATE INDEX idx_campus_facilities_category ON public.campus_facilities USING btree (category);

CREATE INDEX idx_campus_facilities_institute ON public.campus_facilities USING btree (institute_id);

CREATE INDEX idx_campus_facilities_institute_building ON public.campus_facilities USING btree (institute_id, building_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_facilities_institute_category ON public.campus_facilities USING btree (institute_id, category) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_facilities_institute_created ON public.campus_facilities USING btree (institute_id, created_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_facilities_institute_floor ON public.campus_facilities USING btree (institute_id, floor_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_facilities_institute_status ON public.campus_facilities USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_facilities_status ON public.campus_facilities USING btree (status);

CREATE INDEX idx_campus_gateways_institute_status ON public.campus_iot_gateways USING btree (institute_id, status);

CREATE INDEX idx_campus_utility_readings_institute ON public.campus_utility_readings USING btree (institute_id);

CREATE INDEX idx_campus_utility_readings_institute_recorded ON public.campus_utility_readings USING btree (institute_id, recorded_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_utility_readings_institute_type ON public.campus_utility_readings USING btree (institute_id, utility_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_campus_utility_readings_type ON public.campus_utility_readings USING btree (utility_type);

CREATE INDEX idx_campuses_institute_status ON public.campuses USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_categories_institute ON public.categories USING btree (institute_id);

CREATE UNIQUE INDEX idx_categories_unique_type_name ON public.categories USING btree (type, lower((name)::text));

CREATE INDEX idx_circ_activities_institute ON public.library_circulation_activities USING btree (institute_id, created_at DESC);

CREATE INDEX idx_class_subject_class ON public.class_subject_assignments USING btree (class_id);

CREATE INDEX idx_class_subject_section ON public.class_subject_assignments USING btree (section_id);

CREATE INDEX idx_class_teacher_class ON public.class_teacher_assignments USING btree (class_id);

CREATE INDEX idx_class_teacher_teacher ON public.class_teacher_assignments USING btree (teacher_id);

CREATE INDEX idx_comm_attempts_queue ON public.communication_message_attempts USING btree (queue_id, attempt_number DESC);

CREATE INDEX idx_comm_channel_cfg_institute ON public.communication_channel_configs USING btree (institute_id, channel, is_enabled);

CREATE INDEX idx_comm_delivery_rules_lookup ON public.communication_delivery_rules USING btree (institute_id, message_type, channel, is_active);

CREATE INDEX idx_comm_events_queue ON public.communication_delivery_events USING btree (queue_id, created_at);

CREATE INDEX idx_comm_mq_provider_msg ON public.communication_message_queue USING btree (provider_message_id) WHERE (provider_message_id IS NOT NULL);

CREATE INDEX idx_comm_mq_institute_status_channel ON public.communication_message_queue USING btree (institute_id, status, channel, created_at DESC);

CREATE INDEX idx_comm_mq_source ON public.communication_message_queue USING btree (institute_id, source_module, source_entity_id);

CREATE INDEX idx_comm_mq_worker_claim ON public.communication_message_queue USING btree (status, next_attempt_at, scheduled_at, priority) WHERE ((status)::text = ANY ((ARRAY['QUEUED'::character varying, 'SCHEDULED'::character varying, 'RETRY_PENDING'::character varying, 'PROCESSING'::character varying])::text[]));

CREATE INDEX idx_comm_schedules_due ON public.communication_schedules USING btree (status, next_run_at) WHERE ((status)::text = 'ACTIVE'::text);

CREATE INDEX idx_compliance_certificates_status ON public.compliance_certificates USING btree (institute_id, status, expiry_date) WHERE (deleted_at IS NULL);

CREATE INDEX idx_contact_assign_history_query ON public.contact_assignment_history USING btree (query_id, created_at DESC);

CREATE INDEX idx_contact_attachments_query ON public.contact_enquiry_attachments USING btree (query_id, created_at);

CREATE INDEX idx_contact_messages_public_filter ON public.contact_enquiry_messages USING btree (query_id, is_internal, is_draft, created_at);

CREATE INDEX idx_contact_messages_query_time ON public.contact_enquiry_messages USING btree (query_id, created_at);

CREATE INDEX idx_contact_queries_assigned_to ON public.contact_queries USING btree (assigned_to, status) WHERE (assigned_to IS NOT NULL);

CREATE INDEX idx_contact_queries_category_dept ON public.contact_queries USING btree (institute_id, category_code, department_code);

CREATE INDEX idx_contact_queries_created_by ON public.contact_queries USING btree (created_by);

CREATE INDEX idx_contact_queries_institute_status ON public.contact_queries USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_contact_queries_sla_due ON public.contact_queries USING btree (institute_id, sla_status, resolution_due_at);

CREATE INDEX idx_contact_queries_updated_by ON public.contact_queries USING btree (updated_by);

CREATE INDEX idx_contact_sla_institute_active ON public.contact_sla_policies USING btree (institute_id, is_active, is_default);

CREATE INDEX idx_contact_tracking_otps_ref ON public.contact_tracking_otps USING btree (reference_number, created_at DESC);

CREATE INDEX idx_content_dist_content_id ON public.content_distributions USING btree (content_id);

CREATE INDEX idx_content_dist_institute ON public.content_distributions USING btree (institute_id);

CREATE INDEX idx_content_dist_sender ON public.content_distributions USING btree (sender_id);

CREATE INDEX idx_content_dist_type ON public.content_distributions USING btree (content_type, institute_id);

CREATE INDEX idx_content_distributions_created_by ON public.content_distributions USING btree (created_by);

CREATE INDEX idx_content_distributions_updated_by ON public.content_distributions USING btree (updated_by);

CREATE INDEX idx_course_chapters_created_by ON public.course_chapters USING btree (created_by);

CREATE INDEX idx_course_chapters_order ON public.course_chapters USING btree (course_id, chapter_order) WHERE (deleted_at IS NULL);

CREATE INDEX idx_course_chapters_updated_by ON public.course_chapters USING btree (updated_by);

CREATE INDEX idx_course_topics_course_order ON public.course_topics USING btree (course_id, chapter_id, topic_order) WHERE (deleted_at IS NULL);

CREATE INDEX idx_course_topics_created_by ON public.course_topics USING btree (created_by);

CREATE INDEX idx_course_topics_updated_by ON public.course_topics USING btree (updated_by);

CREATE INDEX idx_courses_created_by ON public.courses USING btree (created_by);

CREATE INDEX idx_courses_featured ON public.courses USING btree (institute_id, is_featured) WHERE (deleted_at IS NULL);

CREATE INDEX idx_courses_lms_discovery ON public.courses USING btree (institute_id, publication_status, learning_mode, class_id, section_id, subject_id, difficulty_level) WHERE (deleted_at IS NULL);

CREATE INDEX idx_courses_institute ON public.courses USING btree (institute_id);

CREATE INDEX idx_courses_updated_by ON public.courses USING btree (updated_by);

CREATE INDEX idx_data_ops_module ON public.enterprise_data_operations USING btree (module_name);

CREATE INDEX idx_data_ops_institute_started ON public.enterprise_data_operations USING btree (institute_id, started_at DESC);

CREATE INDEX idx_data_ops_status ON public.enterprise_data_operations USING btree (status);

CREATE INDEX idx_data_ops_type ON public.enterprise_data_operations USING btree (operation_type);

CREATE INDEX idx_data_templates_institute ON public.enterprise_data_templates USING btree (institute_id, template_type);

CREATE INDEX idx_dev_grp_audit_institute_grp ON public.device_group_audit_logs USING btree (institute_id, group_id);

CREATE INDEX idx_dev_grp_op_res_dev ON public.device_group_operation_results USING btree (device_id);

CREATE INDEX idx_dev_grp_op_res_op ON public.device_group_operation_results USING btree (operation_id);

CREATE INDEX idx_dev_grp_ops_op_id ON public.device_group_operations USING btree (operation_id);

CREATE INDEX idx_dev_grp_ops_institute_grp ON public.device_group_operations USING btree (institute_id, group_id);

CREATE INDEX idx_dev_proto_map_institute ON public.device_protocol_mappings USING btree (institute_id, device_type_id);

CREATE INDEX idx_device_alerts_category_status ON public.device_alerts USING btree (institute_id, alert_category, status);

CREATE INDEX idx_device_alerts_institute ON public.device_alerts USING btree (institute_id, is_resolved, created_at DESC);

CREATE INDEX idx_device_commands_device ON public.device_commands USING btree (device_id, created_at DESC);

CREATE INDEX idx_device_energy_location ON public.campus_device_energy_metrics USING btree (location_path);

CREATE INDEX idx_device_energy_institute_date ON public.campus_device_energy_metrics USING btree (institute_id, metric_date DESC);

CREATE INDEX idx_device_energy_type ON public.campus_device_energy_metrics USING btree (device_type);

CREATE INDEX idx_device_groups_location ON public.device_groups USING btree (institute_id, location_scope);

CREATE INDEX idx_device_groups_institute_type ON public.device_groups USING btree (institute_id, group_type);

CREATE INDEX idx_device_groups_status ON public.device_groups USING btree (institute_id, status);

CREATE INDEX idx_device_profiles_institute_type ON public.device_profiles USING btree (institute_id, device_type_id);

CREATE INDEX idx_device_profiles_status ON public.device_profiles USING btree (institute_id, status);

CREATE INDEX idx_device_scenes_code ON public.device_scenes USING btree (scene_code);

CREATE INDEX idx_device_scenes_institute_type_status ON public.device_scenes USING btree (institute_id, scene_type, status);

CREATE INDEX idx_device_schedules_next_run ON public.device_schedules USING btree (next_run_at);

CREATE INDEX idx_device_schedules_institute_status ON public.device_schedules USING btree (institute_id, status);

CREATE INDEX idx_device_telemetry_device_metric ON public.device_telemetry USING btree (device_id, metric_name, recorded_at DESC);

CREATE INDEX idx_devices_building_floor_room ON public.devices USING btree (building_id, floor_id, room_id);

CREATE INDEX idx_devices_gateway_id ON public.devices USING btree (gateway_id);

CREATE INDEX idx_devices_health_status ON public.devices USING btree (institute_id, health_status);

CREATE INDEX idx_devices_profile_id ON public.devices USING btree (profile_id);

CREATE INDEX idx_devices_institute_id ON public.devices USING btree (institute_id);

CREATE INDEX idx_devices_status ON public.devices USING btree (is_online, operational_status);

CREATE INDEX idx_devices_type ON public.devices USING btree (device_type_id);

CREATE INDEX idx_diagnostic_results_device ON public.device_diagnostic_results USING btree (device_id, test_code);

CREATE INDEX idx_diagnostic_results_session ON public.device_diagnostic_results USING btree (session_id);

CREATE INDEX idx_diagnostic_sessions_device ON public.device_diagnostic_sessions USING btree (device_id, started_at DESC);

CREATE INDEX idx_diagnostic_sessions_institute ON public.device_diagnostic_sessions USING btree (institute_id, status);

CREATE INDEX idx_doc_approvals_institute_status ON public.document_approvals USING btree (institute_id, status, submitted_at DESC);

CREATE INDEX idx_doc_recent_user_accessed ON public.document_recent_activity USING btree (user_id, accessed_at DESC);

CREATE INDEX idx_doc_requests_institute_status ON public.document_requests USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_doc_shares_doc_target ON public.document_shares USING btree (document_id, target_id);

CREATE INDEX idx_doc_shares_institute_target ON public.document_shares USING btree (institute_id, target_id);

CREATE INDEX idx_document_activity_logs_doc ON public.document_activity_logs USING btree (document_id, created_at DESC);

CREATE INDEX idx_document_activity_logs_institute ON public.document_activity_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_document_approvals_institute ON public.document_approvals USING btree (institute_id, status);

CREATE INDEX idx_document_favorites_user ON public.document_favorites USING btree (user_id, institute_id);

CREATE INDEX idx_document_folders_is_deleted ON public.document_folders USING btree (institute_id, is_deleted);

CREATE INDEX idx_document_folders_owner ON public.document_folders USING btree (institute_id, owner_id) WHERE (COALESCE(is_deleted, false) = false);

CREATE INDEX idx_document_folders_institute_parent ON public.document_folders USING btree (institute_id, parent_id);

CREATE INDEX idx_document_recent_user ON public.document_recent_activity USING btree (user_id, accessed_at DESC);

CREATE INDEX idx_document_requests_institute ON public.document_requests USING btree (institute_id, status);

CREATE INDEX idx_document_shares_doc ON public.document_shares USING btree (document_id);

CREATE INDEX idx_document_shares_folder_target ON public.document_shares USING btree (folder_id, institute_id, share_type, target_id) WHERE (folder_id IS NOT NULL);

CREATE INDEX idx_document_shares_target ON public.document_shares USING btree (institute_id, share_type, target_id);

CREATE INDEX idx_document_versions_doc ON public.document_versions USING btree (document_id, version_number DESC);

CREATE INDEX idx_documents_created_by ON public.documents USING btree (created_by);

CREATE INDEX idx_documents_institute_user ON public.documents USING btree (institute_id, user_id);

CREATE INDEX idx_documents_updated_by ON public.documents USING btree (updated_by);

CREATE INDEX idx_documents_user ON public.documents USING btree (user_id);

CREATE INDEX idx_documents_user_id ON public.documents USING btree (user_id);

CREATE INDEX idx_driver_docs_driver ON public.driver_documents USING btree (driver_id);

CREATE INDEX idx_driver_docs_institute ON public.driver_documents USING btree (institute_id);

CREATE INDEX idx_driver_documents_created_by ON public.driver_documents USING btree (created_by);

CREATE INDEX idx_driver_documents_updated_by ON public.driver_documents USING btree (updated_by);

CREATE INDEX idx_driver_perf_driver ON public.driver_performance USING btree (driver_id);

CREATE INDEX idx_driver_perf_institute ON public.driver_performance USING btree (institute_id);

CREATE INDEX idx_driver_performance_created_by ON public.driver_performance USING btree (created_by);

CREATE INDEX idx_driver_performance_updated_by ON public.driver_performance USING btree (updated_by);

CREATE INDEX idx_driver_train_driver ON public.driver_training USING btree (driver_id);

CREATE INDEX idx_driver_train_institute ON public.driver_training USING btree (institute_id);

CREATE INDEX idx_driver_training_created_by ON public.driver_training USING btree (created_by);

CREATE INDEX idx_driver_training_updated_by ON public.driver_training USING btree (updated_by);

CREATE INDEX idx_driver_viol_driver ON public.driver_violations USING btree (driver_id);

CREATE INDEX idx_driver_viol_institute ON public.driver_violations USING btree (institute_id);

CREATE INDEX idx_driver_violations_created_by ON public.driver_violations USING btree (created_by);

CREATE INDEX idx_driver_violations_updated_by ON public.driver_violations USING btree (updated_by);

CREATE INDEX idx_drivers_created_by ON public.drivers USING btree (created_by);

CREATE INDEX idx_drivers_profile_id ON public.drivers USING btree (profile_id);

CREATE INDEX idx_drivers_institute ON public.drivers USING btree (institute_id);

CREATE INDEX idx_drivers_updated_by ON public.drivers USING btree (updated_by);

CREATE INDEX idx_drivers_vehicle ON public.drivers USING btree (assigned_vehicle_id);

CREATE INDEX idx_drv_viol_veh ON public.driver_violations USING btree (vehicle_id);

CREATE INDEX idx_emergency_alerts_created_by ON public.emergency_alerts USING btree (created_by);

CREATE INDEX idx_emergency_alerts_updated_by ON public.emergency_alerts USING btree (updated_by);

CREATE INDEX idx_emergency_contacts_created_by ON public.emergency_contacts USING btree (created_by);

CREATE INDEX idx_emergency_contacts_updated_by ON public.emergency_contacts USING btree (updated_by);

CREATE INDEX idx_emg_alerts_institute ON public.emergency_alerts USING btree (institute_id);

CREATE INDEX idx_emg_alerts_user ON public.emergency_alerts USING btree (user_id);

CREATE INDEX idx_emg_contacts_institute ON public.emergency_contacts USING btree (institute_id);

CREATE INDEX idx_emp_onb_candidate ON public.employee_onboarding USING btree (institute_id, candidate_id);

CREATE INDEX idx_emp_onb_dept ON public.employee_onboarding USING btree (institute_id, department);

CREATE INDEX idx_emp_onb_institute_stage ON public.employee_onboarding USING btree (institute_id, stage) WHERE (is_deleted = false);

CREATE INDEX idx_emp_onb_institute_status ON public.employee_onboarding USING btree (institute_id, status) WHERE (is_deleted = false);

CREATE INDEX idx_employee_onboarding_joining ON public.employee_onboarding USING btree (institute_id, expected_joining_date, joining_status) WHERE (is_deleted = false);

CREATE INDEX idx_energy_reports_institute ON public.campus_energy_reports USING btree (institute_id, created_at DESC);

CREATE INDEX idx_energy_tariffs_institute ON public.campus_energy_tariffs USING btree (institute_id);

CREATE INDEX idx_eq_exam_order ON public.exam_questions USING btree (exam_id, order_number, created_at);

CREATE INDEX idx_eq_issue_reports_institute_exam ON public.exam_question_issue_reports USING btree (institute_id, exam_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_eq_issue_reports_student ON public.exam_question_issue_reports USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_eq_qb_id ON public.exam_questions USING btree (question_bank_id) WHERE (question_bank_id IS NOT NULL);

CREATE INDEX idx_es_exam_student_sub ON public.exam_submissions USING btree (institute_id, exam_id, student_id, submitted_at DESC);

CREATE INDEX idx_event_reg_event ON public.event_registrations USING btree (event_id);

CREATE INDEX idx_event_reg_student ON public.event_registrations USING btree (student_id);

CREATE INDEX idx_event_registrations_created_by ON public.event_registrations USING btree (created_by);

CREATE INDEX idx_event_registrations_updated_by ON public.event_registrations USING btree (updated_by);

CREATE INDEX idx_event_regs_institute ON public.event_registrations USING btree (institute_id);

CREATE INDEX idx_events_created_by ON public.events USING btree (created_by);

CREATE INDEX idx_events_institute ON public.events USING btree (institute_id);

CREATE INDEX idx_events_updated_by ON public.events USING btree (updated_by);

CREATE INDEX idx_exam_activity_institute ON public.exam_activity_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_exam_announcement_recipients_candidate ON public.exam_announcement_recipients USING btree (exam_id, candidate_id, acknowledged_at);

CREATE INDEX idx_exam_announcements_exam_created ON public.exam_announcements USING btree (institute_id, exam_id, created_at DESC);

CREATE INDEX idx_exam_incidents_candidate_status ON public.exam_incidents USING btree (exam_id, candidate_id, status);

CREATE INDEX idx_exam_incidents_exam_occurred ON public.exam_incidents USING btree (institute_id, exam_id, occurred_at DESC);

CREATE INDEX idx_exam_incidents_severity_type ON public.exam_incidents USING btree (exam_id, severity, violation_type);

CREATE INDEX idx_exam_marks_exam_student ON public.exam_marks_entries USING btree (exam_id, student_id);

CREATE INDEX idx_exam_monitoring_sessions_institute_exam ON public.exam_monitoring_sessions USING btree (institute_id, exam_id);

CREATE INDEX idx_exam_paper_versions_exam ON public.exam_paper_versions USING btree (exam_id, version_number);

CREATE INDEX idx_exam_questions_created_by ON public.exam_questions USING btree (created_by);

CREATE INDEX idx_exam_questions_exam ON public.exam_questions USING btree (exam_id);

CREATE INDEX idx_exam_questions_exam_order ON public.exam_questions USING btree (exam_id, order_number);

CREATE INDEX idx_exam_questions_institute ON public.exam_questions USING btree (institute_id);

CREATE INDEX idx_exam_questions_section ON public.exam_questions USING btree (section_id, order_number);

CREATE INDEX idx_exam_questions_updated_by ON public.exam_questions USING btree (updated_by);

CREATE INDEX idx_exam_sections_exam_seq ON public.exam_sections USING btree (exam_id, sequence_number);

CREATE INDEX idx_exam_sessions_active_status ON public.exam_sessions USING btree (exam_id, status) WHERE (status = ANY (ARRAY['in_progress'::text, 'active'::text, 'paused'::text]));

CREATE INDEX idx_exam_sessions_created_by ON public.exam_sessions USING btree (created_by);

CREATE INDEX idx_exam_sessions_exam ON public.exam_sessions USING btree (exam_id);

CREATE INDEX idx_exam_sessions_exam_student_started ON public.exam_sessions USING btree (exam_id, student_id, started_at DESC);

CREATE INDEX idx_exam_sessions_monitoring_lookup ON public.exam_sessions USING btree (institute_id, exam_id, monitoring_status);

CREATE INDEX idx_exam_sessions_ping ON public.exam_sessions USING btree (last_ping);

CREATE INDEX idx_exam_sessions_institute ON public.exam_sessions USING btree (institute_id);

CREATE INDEX idx_exam_sessions_student ON public.exam_sessions USING btree (student_id);

CREATE INDEX idx_exam_sessions_updated_by ON public.exam_sessions USING btree (updated_by);

CREATE INDEX idx_exam_student_grants_lookup ON public.exam_student_grants USING btree (exam_id, student_id, is_active);

CREATE INDEX idx_exam_submissions_created_by ON public.exam_submissions USING btree (created_by);

CREATE INDEX idx_exam_submissions_exam ON public.exam_submissions USING btree (exam_id);

CREATE INDEX idx_exam_submissions_exam_score ON public.exam_submissions USING btree (exam_id, score DESC NULLS LAST);

CREATE INDEX idx_exam_submissions_institute ON public.exam_submissions USING btree (institute_id);

CREATE INDEX idx_exam_submissions_student ON public.exam_submissions USING btree (student_id);

CREATE INDEX idx_exam_submissions_updated_by ON public.exam_submissions USING btree (updated_by);

CREATE INDEX idx_exams_created_by ON public.exams USING btree (created_by);

CREATE INDEX idx_exams_exam_date ON public.exams USING btree (exam_date);

CREATE INDEX idx_exams_exam_type ON public.exams USING btree (exam_type);

CREATE INDEX idx_exams_lms_paper_builder ON public.exams USING btree (institute_id, exam_type, paper_status, course_id, subject_id, is_archived) WHERE (deleted_at IS NULL);

CREATE INDEX idx_exams_results_published_at ON public.exams USING btree (results_published_at) WHERE (results_published_at IS NOT NULL);

CREATE INDEX idx_exams_institute ON public.exams USING btree (institute_id);

CREATE INDEX idx_exams_institute_class_subject ON public.exams USING btree (institute_id, subject_id);

CREATE INDEX idx_exams_status ON public.exams USING btree (institute_id, status);

CREATE INDEX idx_exams_teacher_id ON public.exams USING btree (teacher_id);

CREATE INDEX idx_exams_updated_by ON public.exams USING btree (updated_by);

CREATE INDEX idx_fee_rules_institute_active ON public.student_fee_schedule_rules USING btree (institute_id, is_active, next_run_at);

CREATE INDEX idx_fee_schedule_runs_rule ON public.student_fee_schedule_runs USING btree (rule_id, executed_at DESC);

CREATE INDEX idx_fee_schedule_runs_institute ON public.student_fee_schedule_runs USING btree (institute_id, executed_at DESC);

CREATE INDEX idx_fees_created_by ON public.fees USING btree (created_by);

CREATE INDEX idx_fees_due ON public.fees USING btree (institute_id, due_date);

CREATE INDEX idx_fees_institute ON public.fees USING btree (institute_id);

CREATE INDEX idx_fees_status ON public.fees USING btree (institute_id, status);

CREATE INDEX idx_fees_student ON public.fees USING btree (student_id);

CREATE INDEX idx_fees_updated_by ON public.fees USING btree (updated_by);

CREATE INDEX idx_finance_budgets_institute_ay ON public.finance_budgets USING btree (institute_id, academic_year);

CREATE INDEX idx_finance_manual_institute_ay ON public.finance_manual_entries USING btree (institute_id, academic_year);

CREATE INDEX idx_finance_manual_institute_date ON public.finance_manual_entries USING btree (institute_id, entry_date DESC);

CREATE INDEX idx_finance_manual_institute_type ON public.finance_manual_entries USING btree (institute_id, entry_type, status);

CREATE INDEX idx_fine_payments_institute ON public.library_fine_payments USING btree (institute_id, member_id);

CREATE INDEX idx_floor_plan_assets_building ON public.floor_plan_assets USING btree (building_id);

CREATE INDEX idx_floor_plan_assets_institute_floor ON public.floor_plan_assets USING btree (institute_id, floor_id) WHERE (is_active = true);

CREATE INDEX idx_floor_plan_markers_device ON public.floor_plan_markers USING btree (device_id);

CREATE INDEX idx_floor_plan_markers_floor ON public.floor_plan_markers USING btree (floor_id);

CREATE INDEX idx_floor_plan_markers_room ON public.floor_plan_markers USING btree (room_id);

CREATE INDEX idx_fts_courses_search ON public.courses USING gin (to_tsvector('english'::regconfig, ((COALESCE(title, ''::text) || ' '::text) || COALESCE(description, ''::text))));

CREATE INDEX idx_fts_knowledge_base_search ON public.knowledge_base USING gin (to_tsvector('english'::regconfig, ((((((COALESCE(subject, ''::text) || ' '::text) || COALESCE(grade, ''::text)) || ' '::text) || COALESCE(source, ''::text)) || ' '::text) || COALESCE(content, ''::text))));

CREATE INDEX idx_fts_library_books_search ON public.library_books USING gin (to_tsvector('english'::regconfig, ((((COALESCE(title, ''::text) || ' '::text) || COALESCE(author, ''::text)) || ' '::text) || COALESCE(isbn, ''::text))));

CREATE INDEX idx_fts_notices_search ON public.notices USING gin (to_tsvector('english'::regconfig, ((COALESCE(title, ''::text) || ' '::text) || COALESCE(content, ''::text))));

CREATE INDEX idx_fts_profiles_search ON public.profiles USING gin (to_tsvector('english'::regconfig, ((((COALESCE(full_name, ''::text) || ' '::text) || COALESCE(email, ''::text)) || ' '::text) || COALESCE(role, ''::text))));

CREATE INDEX idx_gps_dev_institute ON public.gps_devices USING btree (institute_id);

CREATE INDEX idx_gps_devices_created_by ON public.gps_devices USING btree (created_by);

CREATE INDEX idx_gps_devices_status ON public.gps_devices USING btree (status);

CREATE INDEX idx_gps_devices_updated_by ON public.gps_devices USING btree (updated_by);

CREATE INDEX idx_gps_devices_vehicle ON public.gps_devices USING btree (vehicle_id);

CREATE INDEX idx_grading_policies_created_by ON public.grading_policies USING btree (created_by);

CREATE INDEX idx_grading_policies_updated_by ON public.grading_policies USING btree (updated_by);

CREATE INDEX idx_grading_institute ON public.grading_policies USING btree (institute_id);

CREATE INDEX idx_grading_teacher ON public.grading_policies USING btree (teacher_id);

CREATE INDEX idx_group_mem_institute ON public.group_members USING btree (institute_id);

CREATE INDEX idx_group_members_created_by ON public.group_members USING btree (created_by);

CREATE INDEX idx_group_members_group ON public.group_members USING btree (group_id);

CREATE INDEX idx_group_members_group_member_lookup ON public.group_members USING btree (group_id, member_id);

CREATE INDEX idx_group_members_group_role ON public.group_members USING btree (group_id, role);

CREATE INDEX idx_group_members_member ON public.group_members USING btree (member_id);

CREATE INDEX idx_group_members_member_institute ON public.group_members USING btree (member_id, institute_id);

CREATE INDEX idx_group_members_institute ON public.group_members USING btree (institute_id);

CREATE INDEX idx_group_members_updated_by ON public.group_members USING btree (updated_by);

CREATE INDEX idx_groups_created_by ON public.groups USING btree (created_by);

CREATE INDEX idx_groups_institute_id ON public.groups USING btree (institute_id);

CREATE INDEX idx_groups_updated_by ON public.groups USING btree (updated_by);

CREATE INDEX idx_grp_mem_group_id ON public.group_members USING btree (group_id);

CREATE INDEX idx_grp_mem_member_id ON public.group_members USING btree (member_id);

CREATE INDEX idx_grp_mem_user_id ON public.group_members USING btree (user_id);

CREATE INDEX idx_guest_invitations_code ON public.live_class_guest_invitations USING btree (invitation_code, invitation_status);

CREATE INDEX idx_guest_participants_ref ON public.live_class_guest_participants USING btree (guest_reference);

CREATE INDEX idx_guest_participants_session ON public.live_class_guest_participants USING btree (session_id, approval_status);

CREATE INDEX idx_guest_requests_sess_status ON public.live_class_guest_requests USING btree (session_id, request_status);

CREATE INDEX idx_health_rules_institute_active ON public.device_health_rules USING btree (institute_id, is_active);

CREATE INDEX idx_health_snapshots_date ON public.device_health_snapshots USING btree (institute_id, snapshot_date DESC);

CREATE INDEX idx_homework_active ON public.homework USING btree (institute_id, created_at DESC) WHERE (lower(status) = 'active'::text);

CREATE INDEX idx_homework_class ON public.homework USING btree (institute_id, class);

CREATE INDEX idx_homework_created_by ON public.homework USING btree (created_by);

CREATE INDEX idx_homework_due ON public.homework USING btree (institute_id, due_date);

CREATE INDEX idx_homework_institute ON public.homework USING btree (institute_id);

CREATE INDEX idx_homework_institute_status ON public.homework USING btree (institute_id, status);

CREATE INDEX idx_homework_sub_hw ON public.homework_submissions USING btree (homework_id);

CREATE INDEX idx_homework_sub_hw_student ON public.homework_submissions USING btree (homework_id, student_id);

CREATE INDEX idx_homework_sub_status ON public.homework_submissions USING btree (institute_id, status);

CREATE INDEX idx_homework_sub_student ON public.homework_submissions USING btree (student_id);

CREATE INDEX idx_homework_sub_student_time ON public.homework_submissions USING btree (student_id, submitted_at DESC);

CREATE INDEX idx_homework_submissions_created_by ON public.homework_submissions USING btree (created_by);

CREATE INDEX idx_homework_submissions_updated_by ON public.homework_submissions USING btree (updated_by);

CREATE INDEX idx_homework_teacher ON public.homework USING btree (teacher_id);

CREATE INDEX idx_homework_updated_by ON public.homework USING btree (updated_by);

CREATE INDEX idx_hostel_activities_student ON public.hostel_student_activities USING btree (institute_id, student_id, created_at DESC);

CREATE INDEX idx_hostel_admissions_hostel ON public.hostel_admissions USING btree (institute_id, hostel_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_admissions_institute_year ON public.hostel_admissions USING btree (institute_id, academic_year, admission_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_admissions_student ON public.hostel_admissions USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_alloc_institute_std_act ON public.hostel_allocations USING btree (institute_id, student_id, allocation_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_allocations_admission ON public.hostel_allocations USING btree (admission_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_allocations_room ON public.hostel_allocations USING btree (institute_id, room_id, allocation_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_allocations_student ON public.hostel_allocations USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_asset_audits_student ON public.hostel_asset_audits USING btree (student_id, audit_type);

CREATE INDEX idx_hostel_beds_room_status ON public.hostel_beds USING btree (institute_id, room_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_beds_institute_rm_status ON public.hostel_beds USING btree (institute_id, room_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_billing_schedules_institute ON public.hostel_billing_schedules USING btree (institute_id, is_active, next_run_date);

CREATE INDEX idx_hostel_buildings_institute_opt ON public.hostel_buildings USING btree (institute_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_buildings_institute_status ON public.hostel_buildings USING btree (institute_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_campuses_institute ON public.hostel_campuses USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaint_assignments_complaint ON public.hostel_complaint_assignments USING btree (complaint_id, institute_id);

CREATE INDEX idx_hostel_complaint_assignments_user ON public.hostel_complaint_assignments USING btree (institute_id, assigned_user_id, status);

CREATE INDEX idx_hostel_complaint_comments_complaint ON public.hostel_complaint_comments USING btree (complaint_id, institute_id, created_at);

CREATE INDEX idx_hostel_complaint_history_complaint ON public.hostel_complaint_status_history USING btree (complaint_id, institute_id, created_at);

CREATE INDEX idx_hostel_complaints_assignee ON public.hostel_complaints USING btree (institute_id, primary_assignee_user_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_category ON public.hostel_complaints USING btree (institute_id, category) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_created_at ON public.hostel_complaints USING btree (institute_id, created_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_hostel ON public.hostel_complaints USING btree (institute_id, hostel_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_priority ON public.hostel_complaints USING btree (institute_id, priority) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_reporter ON public.hostel_complaints USING btree (institute_id, reported_by_user_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_resolution_due ON public.hostel_complaints USING btree (institute_id, resolution_due_at) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_room ON public.hostel_complaints USING btree (institute_id, room_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_institute_prio ON public.hostel_complaints USING btree (institute_id, status, priority, created_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_complaints_institute_status ON public.hostel_complaints USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_concessions_student ON public.hostel_concessions USING btree (institute_id, student_id);

CREATE INDEX idx_hostel_equipment_room ON public.hostel_room_equipment USING btree (institute_id, room_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_events_alloc ON public.hostel_allocation_events USING btree (institute_id, allocation_id, created_at DESC);

CREATE INDEX idx_hostel_events_student ON public.hostel_allocation_events USING btree (institute_id, student_id, created_at DESC);

CREATE INDEX idx_hostel_fee_ledger_student ON public.hostel_fee_ledger USING btree (institute_id, student_id, transaction_date);

CREATE INDEX idx_hostel_fee_plan_heads_plan ON public.hostel_fee_plan_heads USING btree (plan_id, sort_order);

CREATE INDEX idx_hostel_fee_plans_institute_year ON public.hostel_fee_plans USING btree (institute_id, academic_year, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_floors_building ON public.hostel_floors USING btree (institute_id, building_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_floors_institute_bldg ON public.hostel_floors USING btree (institute_id, building_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_gate_passes_request ON public.hostel_gate_passes USING btree (request_id, status);

CREATE INDEX idx_hostel_gate_passes_student ON public.hostel_gate_passes USING btree (institute_id, student_id, status);

CREATE INDEX idx_hostel_invoice_items_invoice ON public.hostel_invoice_items USING btree (invoice_id);

CREATE INDEX idx_hostel_invoices_due ON public.hostel_invoices USING btree (institute_id, due_date, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_invoices_institute_due ON public.hostel_invoices USING btree (institute_id, student_id, status, due_date);

CREATE INDEX idx_hostel_invoices_student ON public.hostel_invoices USING btree (institute_id, student_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_leave_approvals_req ON public.hostel_leave_outing_approvals USING btree (request_id, approval_step);

CREATE INDEX idx_hostel_leave_req_institute_std ON public.hostel_leave_outing_requests USING btree (institute_id, student_id, status, start_at);

CREATE INDEX idx_hostel_leave_requests_dates ON public.hostel_leave_outing_requests USING btree (institute_id, start_at, expected_return_at) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_leave_requests_hostel ON public.hostel_leave_outing_requests USING btree (institute_id, hostel_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_leave_requests_institute_status ON public.hostel_leave_outing_requests USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_leave_requests_student ON public.hostel_leave_outing_requests USING btree (institute_id, student_id, start_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_leave_requests_type ON public.hostel_leave_outing_requests USING btree (institute_id, request_type, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_mess_att_date ON public.hostel_mess_attendance USING btree (institute_id, meal_date, meal_type);

CREATE INDEX idx_hostel_movement_logs_institute_req ON public.hostel_movement_logs USING btree (institute_id, request_id, movement_type);

CREATE INDEX idx_hostel_movement_logs_student_time ON public.hostel_movement_logs USING btree (institute_id, student_id, movement_time DESC);

CREATE INDEX idx_hostel_night_att_rec_student ON public.hostel_night_attendance_records USING btree (student_id, status);

CREATE INDEX idx_hostel_night_att_sess_institute_date ON public.hostel_night_attendance_sessions USING btree (institute_id, attendance_date);

CREATE INDEX idx_hostel_payments_invoice ON public.hostel_payments USING btree (invoice_id);

CREATE INDEX idx_hostel_payments_student ON public.hostel_payments USING btree (institute_id, student_id, paid_at DESC);

CREATE INDEX idx_hostel_penalties_student ON public.hostel_penalties USING btree (institute_id, student_id);

CREATE INDEX idx_hostel_refund_requests_student ON public.hostel_refund_requests USING btree (institute_id, student_id, status);

CREATE INDEX idx_hostel_rooms_lookup ON public.hostel_rooms USING btree (institute_id, building_id, floor_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_rooms_institute_flr_bldg ON public.hostel_rooms USING btree (institute_id, building_id, floor_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_rooms_type ON public.hostel_rooms USING btree (institute_id, is_residential, room_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_security_deposits_student ON public.hostel_security_deposits USING btree (institute_id, student_id);

CREATE INDEX idx_hostel_staff_activities_profile ON public.hostel_staff_activities USING btree (institute_id, profile_id, created_at DESC);

CREATE INDEX idx_hostel_staff_areas_assignment ON public.hostel_staff_assignment_areas USING btree (assignment_id);

CREATE INDEX idx_hostel_staff_assignments_hostel ON public.hostel_staff_assignments USING btree (institute_id, hostel_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_assignments_profile ON public.hostel_staff_assignments USING btree (institute_id, profile_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_assignments_institute_year ON public.hostel_staff_assignments USING btree (institute_id, academic_year, assignment_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_docs_assignment ON public.hostel_staff_documents USING btree (institute_id, assignment_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_docs_profile ON public.hostel_staff_documents USING btree (institute_id, profile_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_leaves_assignment ON public.hostel_staff_leaves USING btree (institute_id, assignment_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_staff_leaves_profile ON public.hostel_staff_leaves USING btree (institute_id, profile_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_student_accounts_institute_status ON public.hostel_student_accounts USING btree (institute_id, academic_year, payment_status);

CREATE INDEX idx_hostel_student_docs_admission ON public.hostel_student_documents USING btree (institute_id, admission_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_student_docs_student ON public.hostel_student_documents USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_student_fee_heads_adm ON public.hostel_student_fee_heads USING btree (admission_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_student_fee_heads_std ON public.hostel_student_fee_heads USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_tickets_room ON public.hostel_maintenance_tickets USING btree (institute_id, room_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_hostel_visitors_institute_status ON public.hostel_visitors USING btree (institute_id, status);

CREATE INDEX idx_hr_acks_deadline ON public.hr_policy_acknowledgements USING btree (deadline, status);

CREATE INDEX idx_hr_acks_policy_ver ON public.hr_policy_acknowledgements USING btree (policy_id, version_number);

CREATE INDEX idx_hr_acks_user_status ON public.hr_policy_acknowledgements USING btree (institute_id, user_id, status);

CREATE INDEX idx_hr_act_created ON public.hr_document_activity USING btree (created_at DESC);

CREATE INDEX idx_hr_act_entity ON public.hr_document_activity USING btree (institute_id, entity_type, entity_id);

CREATE INDEX idx_hr_docs_access ON public.hr_documents USING btree (institute_id, access_level);

CREATE INDEX idx_hr_docs_category ON public.hr_documents USING btree (institute_id, category_id);

CREATE INDEX idx_hr_docs_dates ON public.hr_documents USING btree (expiry_date, review_date);

CREATE INDEX idx_hr_docs_employee ON public.hr_documents USING btree (institute_id, linked_employee_id);

CREATE INDEX idx_hr_docs_institute_status ON public.hr_documents USING btree (institute_id, status);

CREATE INDEX idx_hr_documents_institute_expiring ON public.hr_documents USING btree (institute_id, expiry_date, is_archived) WHERE (expiry_date IS NOT NULL);

CREATE INDEX idx_hr_policies_category ON public.hr_policies USING btree (institute_id, category_id);

CREATE INDEX idx_hr_policies_dates ON public.hr_policies USING btree (effective_date, review_date, expiry_date);

CREATE INDEX idx_hr_policies_owner ON public.hr_policies USING btree (institute_id, policy_owner_id);

CREATE INDEX idx_hr_policies_institute_status ON public.hr_policies USING btree (institute_id, status);

CREATE INDEX idx_hr_policies_visibility ON public.hr_policies USING btree (institute_id, status, created_by, reviewer_id);

CREATE INDEX idx_hr_training_activity_entity ON public.hr_training_activity USING btree (entity_id);

CREATE INDEX idx_hr_training_activity_institute ON public.hr_training_activity USING btree (institute_id, created_at DESC);

CREATE INDEX idx_hr_training_att_emp ON public.hr_training_attendance USING btree (employee_id);

CREATE INDEX idx_hr_training_att_session ON public.hr_training_attendance USING btree (session_id);

CREATE INDEX idx_hr_training_categories_institute ON public.hr_training_categories USING btree (institute_id);

CREATE INDEX idx_hr_training_certs_emp ON public.hr_training_certificates USING btree (employee_id);

CREATE INDEX idx_hr_training_certs_institute ON public.hr_training_certificates USING btree (institute_id);

CREATE INDEX idx_hr_training_enroll_emp ON public.hr_training_enrollments USING btree (employee_id);

CREATE INDEX idx_hr_training_enroll_prog ON public.hr_training_enrollments USING btree (program_id);

CREATE INDEX idx_hr_training_enroll_institute ON public.hr_training_enrollments USING btree (institute_id);

CREATE INDEX idx_hr_training_feedback_prog ON public.hr_training_feedback USING btree (program_id);

CREATE INDEX idx_hr_training_gaps_institute ON public.hr_training_skill_gaps USING btree (institute_id);

CREATE INDEX idx_hr_training_materials_prog ON public.hr_training_materials USING btree (program_id);

CREATE INDEX idx_hr_training_paths_institute ON public.hr_training_learning_paths USING btree (institute_id);

CREATE INDEX idx_hr_training_programs_category ON public.hr_training_programs USING btree (institute_id, category_name);

CREATE INDEX idx_hr_training_programs_dates ON public.hr_training_programs USING btree (institute_id, start_date, end_date);

CREATE INDEX idx_hr_training_programs_institute ON public.hr_training_programs USING btree (institute_id);

CREATE INDEX idx_hr_training_programs_institute_status ON public.hr_training_programs USING btree (institute_id, status);

CREATE INDEX idx_hr_training_programs_status ON public.hr_training_programs USING btree (institute_id, status);

CREATE INDEX idx_hr_training_sessions_prog ON public.hr_training_sessions USING btree (program_id);

CREATE INDEX idx_hr_training_sessions_institute_date ON public.hr_training_sessions USING btree (institute_id, session_date);

CREATE INDEX idx_hw_subs_graded_by ON public.homework_submissions USING btree (graded_by);

CREATE INDEX idx_infra_alerts_created_by ON public.infra_alerts USING btree (created_by);

CREATE INDEX idx_infra_alerts_institute_id ON public.infra_alerts USING btree (institute_id);

CREATE INDEX idx_infra_alerts_updated_by ON public.infra_alerts USING btree (updated_by);

CREATE INDEX idx_infra_institute_metrics_created_by ON public.infra_institute_metrics USING btree (created_by);

CREATE INDEX idx_infra_institute_metrics_institute_date ON public.infra_institute_metrics USING btree (institute_id, log_date);

CREATE INDEX idx_infra_institute_metrics_updated_by ON public.infra_institute_metrics USING btree (updated_by);

CREATE INDEX idx_infra_servers_created_by ON public.infra_servers USING btree (created_by);

CREATE INDEX idx_infra_servers_updated_by ON public.infra_servers USING btree (updated_by);

CREATE INDEX idx_infra_services_created_by ON public.infra_services USING btree (created_by);

CREATE INDEX idx_infra_services_updated_by ON public.infra_services USING btree (updated_by);

CREATE INDEX idx_instructions_exam_cat ON public.exam_instructions USING btree (exam_id, category);

CREATE INDEX idx_instructions_institute_cat ON public.exam_instructions USING btree (institute_id, category);

CREATE INDEX idx_inventory_balances_store ON public.inventory_stock_balances USING btree (institute_id, store_id);

CREATE INDEX idx_inventory_items_institute_cat ON public.inventory_items USING btree (institute_id, category, status);

CREATE INDEX idx_inventory_items_sku ON public.inventory_items USING btree (institute_id, sku);

CREATE INDEX idx_inventory_movements_item ON public.inventory_stock_movements USING btree (institute_id, item_id);

CREATE INDEX idx_inventory_movements_institute_created ON public.inventory_stock_movements USING btree (institute_id, created_at DESC);

CREATE INDEX idx_inventory_movements_type ON public.inventory_stock_movements USING btree (institute_id, transaction_type);

CREATE INDEX idx_inventory_po_items ON public.inventory_purchase_order_items USING btree (po_id);

CREATE INDEX idx_inventory_po_institute_status ON public.inventory_purchase_orders USING btree (institute_id, status, order_date DESC);

CREATE INDEX idx_inventory_so_items ON public.inventory_sales_order_items USING btree (so_id);

CREATE INDEX idx_inventory_so_institute_status ON public.inventory_sales_orders USING btree (institute_id, status, order_date DESC);

CREATE INDEX idx_inventory_stores_institute ON public.inventory_stores USING btree (institute_id, is_active);

CREATE INDEX idx_inventory_suppliers_institute ON public.inventory_suppliers USING btree (institute_id, is_active);

CREATE INDEX idx_invigilator_actions_candidate ON public.invigilator_actions USING btree (exam_id, candidate_id, created_at DESC);

CREATE INDEX idx_invigilator_actions_exam_created ON public.invigilator_actions USING btree (institute_id, exam_id, created_at DESC);

CREATE INDEX idx_iot_control_log_created_by ON public.iot_control_log USING btree (created_by);

CREATE INDEX idx_iot_control_log_updated_by ON public.iot_control_log USING btree (updated_by);

CREATE INDEX idx_iot_device_states_created_by ON public.iot_device_states USING btree (created_by);

CREATE INDEX idx_iot_device_states_institute ON public.iot_device_states USING btree (institute_id);

CREATE INDEX idx_iot_device_states_updated_by ON public.iot_device_states USING btree (updated_by);

CREATE INDEX idx_iot_devices_created_by ON public.iot_devices USING btree (created_by);

CREATE INDEX idx_iot_devices_institute ON public.iot_devices USING btree (institute_id);

CREATE INDEX idx_iot_devices_updated_by ON public.iot_devices USING btree (updated_by);

CREATE INDEX idx_iot_integrations_institute ON public.iot_integrations USING btree (institute_id, status);

CREATE INDEX idx_iot_log_institute ON public.iot_control_log USING btree (institute_id);

CREATE INDEX idx_iot_scheduled_actions_created_by ON public.iot_scheduled_actions USING btree (created_by);

CREATE INDEX idx_iot_scheduled_actions_updated_by ON public.iot_scheduled_actions USING btree (updated_by);

CREATE INDEX idx_iot_scheduled_institute ON public.iot_scheduled_actions USING btree (institute_id);

CREATE INDEX idx_it_att_ticket ON public.it_support_ticket_attachments USING btree (ticket_id);

CREATE INDEX idx_it_att_uploader ON public.it_support_ticket_attachments USING btree (uploaded_by);

CREATE INDEX idx_it_msg_sender ON public.it_support_ticket_messages USING btree (sender_id);

CREATE INDEX idx_it_msg_ticket ON public.it_support_ticket_messages USING btree (ticket_id);

CREATE INDEX idx_it_support_ticket_attachments_created_by ON public.it_support_ticket_attachments USING btree (created_by);

CREATE INDEX idx_it_support_ticket_attachments_updated_by ON public.it_support_ticket_attachments USING btree (updated_by);

CREATE INDEX idx_it_support_ticket_messages_created_by ON public.it_support_ticket_messages USING btree (created_by);

CREATE INDEX idx_it_support_ticket_messages_updated_by ON public.it_support_ticket_messages USING btree (updated_by);

CREATE INDEX idx_it_support_tickets_created_by ON public.it_support_tickets USING btree (created_by);

CREATE INDEX idx_it_support_tickets_updated_by ON public.it_support_tickets USING btree (updated_by);

CREATE INDEX idx_it_tickets_assign ON public.it_support_tickets USING btree (assigned_to_id);

CREATE INDEX idx_it_tickets_req ON public.it_support_tickets USING btree (requested_by_id);

CREATE INDEX idx_it_tickets_institute ON public.it_support_tickets USING btree (institute_id);

CREATE INDEX idx_kb_embedding_hnsw ON public.knowledge_base USING hnsw (embedding public.vector_cosine_ops);

CREATE INDEX idx_kb_grade ON public.knowledge_base USING btree (grade);

CREATE INDEX idx_kb_public_published ON public.knowledge_base USING btree (institute_id, is_public, status) WHERE ((is_public = true) AND ((status)::text = 'PUBLISHED'::text));

CREATE INDEX idx_kb_institute ON public.knowledge_base USING btree (institute_id);

CREATE INDEX idx_kb_subject ON public.knowledge_base USING btree (subject);

CREATE INDEX idx_knowledge_base_created_by ON public.knowledge_base USING btree (created_by);

CREATE INDEX idx_knowledge_base_updated_by ON public.knowledge_base USING btree (updated_by);

CREATE INDEX idx_lc_att_lc_id ON public.live_class_attendance USING btree (live_class_id);

CREATE INDEX idx_lc_att_institute ON public.live_class_attendance USING btree (institute_id);

CREATE INDEX idx_lc_att_student_id ON public.live_class_attendance USING btree (student_id);

CREATE INDEX idx_lc_breakout_session ON public.live_class_breakout_rooms USING btree (session_id);

CREATE INDEX idx_lc_chap_lc_id ON public.live_class_chapters USING btree (live_class_id);

CREATE INDEX idx_lc_chap_institute ON public.live_class_chapters USING btree (institute_id);

CREATE INDEX idx_lc_chats_lc_id ON public.live_class_chats USING btree (live_class_id);

CREATE INDEX idx_lc_chats_institute ON public.live_class_chats USING btree (institute_id);

CREATE INDEX idx_lc_chats_sender_id ON public.live_class_chats USING btree (sender_id);

CREATE INDEX idx_lc_conv_agent ON public.live_chat_conversations USING btree (assigned_agent_id, status) WHERE (assigned_agent_id IS NOT NULL);

CREATE INDEX idx_lc_conv_ring_active ON public.live_chat_conversations USING btree (institute_id, ring_status, ring_expires_at) WHERE ((ring_status)::text = 'RINGING'::text);

CREATE INDEX idx_lc_conv_institute_status ON public.live_chat_conversations USING btree (institute_id, status, last_activity_at DESC);

CREATE INDEX idx_lc_conv_visitor ON public.live_chat_conversations USING btree (visitor_id, last_activity_at DESC);

CREATE INDEX idx_lc_likes_lc_id ON public.live_class_likes USING btree (live_class_id);

CREATE INDEX idx_lc_likes_institute ON public.live_class_likes USING btree (institute_id);

CREATE INDEX idx_lc_likes_user_id ON public.live_class_likes USING btree (user_id);

CREATE INDEX idx_lc_msgs_conv_time ON public.live_chat_messages USING btree (conversation_id, created_at);

CREATE INDEX idx_lc_notes_lc_id ON public.live_class_notes USING btree (live_class_id);

CREATE INDEX idx_lc_notes_institute ON public.live_class_notes USING btree (institute_id);

CREATE INDEX idx_lc_notes_user_id ON public.live_class_notes USING btree (user_id);

CREATE INDEX idx_lc_part_lc_id ON public.live_class_participants USING btree (live_class_id);

CREATE INDEX idx_lc_part_institute ON public.live_class_participants USING btree (institute_id);

CREATE INDEX idx_lc_part_user_id ON public.live_class_participants USING btree (user_id);

CREATE INDEX idx_lc_polls_session ON public.live_class_polls USING btree (session_id, status);

CREATE INDEX idx_lc_questions_session ON public.live_class_questions USING btree (session_id, status);

CREATE INDEX idx_lc_ratings_lc_id ON public.live_class_ratings USING btree (live_class_id);

CREATE INDEX idx_lc_ratings_institute ON public.live_class_ratings USING btree (institute_id);

CREATE INDEX idx_lc_ratings_user_id ON public.live_class_ratings USING btree (user_id);

CREATE INDEX idx_lc_rec_events_institute_date ON public.live_class_recording_events USING btree (institute_id, created_at DESC);

CREATE INDEX idx_lc_rec_lc_id ON public.live_class_recordings USING btree (live_class_id);

CREATE INDEX idx_lc_rec_institute ON public.live_class_recordings USING btree (institute_id);

CREATE INDEX idx_lc_rec_shares_recording ON public.live_class_recording_shares USING btree (recording_id);

CREATE INDEX idx_lc_rec_shares_target ON public.live_class_recording_shares USING btree (target_type, target_id);

CREATE INDEX idx_lc_res_lc_id ON public.live_class_resources USING btree (live_class_id);

CREATE INDEX idx_lc_res_institute ON public.live_class_resources USING btree (institute_id);

CREATE INDEX idx_lc_visitors_institute_online ON public.live_chat_visitors USING btree (institute_id, is_online, last_seen_at DESC);

CREATE INDEX idx_lc_whiteboards_institute_session ON public.live_class_whiteboards USING btree (institute_id, session_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lce_institute_course_status ON public.lms_course_enrollments USING btree (institute_id, course_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_ld_parent_created ON public.lms_discussions USING btree (institute_id, parent_id, created_at) WHERE ((deleted_at IS NULL) AND (parent_id IS NOT NULL));

CREATE INDEX idx_leave_applicant ON public.leave_applications USING btree (applicant_id);

CREATE INDEX idx_leave_applicant_id ON public.leave_applications USING btree (applicant_id);

CREATE INDEX idx_leave_applications_created_by ON public.leave_applications USING btree (created_by);

CREATE INDEX idx_leave_applications_status ON public.leave_applications USING btree (status);

CREATE INDEX idx_leave_applications_updated_by ON public.leave_applications USING btree (updated_by);

CREATE INDEX idx_leave_apps_approved_by ON public.leave_applications USING btree (approved_by);

CREATE INDEX idx_leave_audit_institute ON public.leave_audit_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_leave_balances_composite ON public.leave_balances USING btree (institute_id, academic_year, user_id, leave_type_id);

CREATE INDEX idx_leave_balances_user ON public.leave_balances USING btree (institute_id, user_id, academic_year);

CREATE INDEX idx_leave_institute ON public.leave_applications USING btree (institute_id);

CREATE INDEX idx_leave_institute_id ON public.leave_applications USING btree (institute_id);

CREATE INDEX idx_leave_types_perf_active ON public.leave_types USING btree (institute_id, is_active, name, id);

CREATE INDEX idx_leave_types_institute ON public.leave_types USING btree (institute_id, is_active);

CREATE INDEX idx_lib_borrows_book ON public.library_borrows USING btree (book_id);

CREATE INDEX idx_lib_borrows_member_status ON public.library_borrows USING btree (member_id, status);

CREATE INDEX idx_lib_borrows_institute ON public.library_borrows USING btree (institute_id);

CREATE INDEX idx_lib_digital_files_sort ON public.library_digital_files USING btree (book_id, sort_order);

CREATE INDEX idx_lib_digital_perm_book_user ON public.library_digital_access_permissions USING btree (book_id, user_id);

CREATE INDEX idx_lib_digital_perm_institute ON public.library_digital_access_permissions USING btree (institute_id);

CREATE INDEX idx_lib_fines_member_status ON public.library_fines USING btree (member_id, status);

CREATE INDEX idx_lib_interactions_book_user ON public.library_book_interactions USING btree (book_id, user_id);

CREATE INDEX idx_lib_members_member_code ON public.library_members USING btree (institute_id, member_code);

CREATE INDEX idx_lib_members_profile_id ON public.library_members USING btree (profile_id);

CREATE INDEX idx_lib_members_institute_status ON public.library_members USING btree (institute_id, status);

CREATE INDEX idx_lib_progress_user_book ON public.library_reading_progress USING btree (user_id, book_id);

CREATE INDEX idx_lib_req_assigned ON public.library_requests USING btree (assigned_to);

CREATE INDEX idx_lib_req_attach_req ON public.library_request_attachments USING btree (request_id);

CREATE INDEX idx_lib_req_comments_req ON public.library_request_comments USING btree (request_id, created_at);

CREATE INDEX idx_lib_req_created ON public.library_requests USING btree (institute_id, created_at DESC);

CREATE INDEX idx_lib_req_history_req ON public.library_request_status_history USING btree (request_id, created_at);

CREATE INDEX idx_lib_req_number ON public.library_requests USING btree (institute_id, request_number);

CREATE INDEX idx_lib_req_requester ON public.library_requests USING btree (requester_user_id);

CREATE INDEX idx_lib_req_institute ON public.library_requests USING btree (institute_id);

CREATE INDEX idx_lib_req_institute_status ON public.library_requests USING btree (institute_id, status);

CREATE INDEX idx_lib_req_student ON public.library_requests USING btree (student_id);

CREATE INDEX idx_lib_reviews_book ON public.library_book_reviews USING btree (book_id);

CREATE INDEX idx_library_book_copies_book ON public.library_book_copies USING btree (book_id, status) WHERE (archived_at IS NULL);

CREATE INDEX idx_library_book_copies_institute ON public.library_book_copies USING btree (institute_id, status) WHERE (archived_at IS NULL);

CREATE INDEX idx_library_books_author ON public.library_books USING btree (institute_id, author) WHERE (archived_at IS NULL);

CREATE INDEX idx_library_books_category ON public.library_books USING btree (institute_id, category_name) WHERE (archived_at IS NULL);

CREATE INDEX idx_library_books_created_at ON public.library_books USING btree (institute_id, created_at DESC);

CREATE INDEX idx_library_books_created_by ON public.library_books USING btree (created_by);

CREATE INDEX idx_library_books_institute ON public.library_books USING btree (institute_id);

CREATE INDEX idx_library_books_institute_status ON public.library_books USING btree (institute_id, status) WHERE (archived_at IS NULL);

CREATE INDEX idx_library_books_title ON public.library_books USING btree (institute_id, title);

CREATE INDEX idx_library_books_updated_by ON public.library_books USING btree (updated_by);

CREATE INDEX idx_library_borrows_created_by ON public.library_borrows USING btree (created_by);

CREATE INDEX idx_library_borrows_due_date ON public.library_borrows USING btree (institute_id, due_date);

CREATE INDEX idx_library_borrows_member ON public.library_borrows USING btree (institute_id, member_id);

CREATE INDEX idx_library_borrows_institute_status ON public.library_borrows USING btree (institute_id, status);

CREATE INDEX idx_library_borrows_status ON public.library_borrows USING btree (institute_id, status);

CREATE INDEX idx_library_borrows_student ON public.library_borrows USING btree (student_id);

CREATE INDEX idx_library_borrows_txn_code ON public.library_borrows USING btree (institute_id, transaction_code);

CREATE INDEX idx_library_borrows_updated_by ON public.library_borrows USING btree (updated_by);

CREATE INDEX idx_library_digital_files_book_id ON public.library_digital_files USING btree (book_id);

CREATE INDEX idx_library_digital_files_institute_id ON public.library_digital_files USING btree (institute_id);

CREATE INDEX idx_library_requests_created_by ON public.library_requests USING btree (created_by);

CREATE INDEX idx_library_requests_updated_by ON public.library_requests USING btree (updated_by);

CREATE INDEX idx_live_broadcasts_inst ON public.live_broadcasts USING btree (institute_id);

CREATE INDEX idx_live_broadcasts_institute_status ON public.live_broadcasts USING btree (institute_id, status, id DESC);

CREATE INDEX idx_live_broadcasts_status ON public.live_broadcasts USING btree (status);

CREATE INDEX idx_live_class_attendance_created_by ON public.live_class_attendance USING btree (created_by);

CREATE INDEX idx_live_class_attendance_session ON public.live_class_attendance USING btree (live_class_id);

CREATE INDEX idx_live_class_attendance_student ON public.live_class_attendance USING btree (student_id);

CREATE INDEX idx_live_class_attendance_updated_by ON public.live_class_attendance USING btree (updated_by);

CREATE INDEX idx_live_class_chapters_created_by ON public.live_class_chapters USING btree (created_by);

CREATE INDEX idx_live_class_chapters_updated_by ON public.live_class_chapters USING btree (updated_by);

CREATE INDEX idx_live_class_chats_created_by ON public.live_class_chats USING btree (created_by);

CREATE INDEX idx_live_class_chats_updated_by ON public.live_class_chats USING btree (updated_by);

CREATE INDEX idx_live_class_comments_created_by ON public.live_class_comments USING btree (created_by);

CREATE INDEX idx_live_class_comments_updated_by ON public.live_class_comments USING btree (updated_by);

CREATE INDEX idx_live_class_likes_created_by ON public.live_class_likes USING btree (created_by);

CREATE INDEX idx_live_class_likes_updated_by ON public.live_class_likes USING btree (updated_by);

CREATE INDEX idx_live_class_notes_created_by ON public.live_class_notes USING btree (created_by);

CREATE INDEX idx_live_class_notes_updated_by ON public.live_class_notes USING btree (updated_by);

CREATE INDEX idx_live_class_participants_created_by ON public.live_class_participants USING btree (created_by);

CREATE INDEX idx_live_class_participants_session ON public.live_class_participants USING btree (live_class_id);

CREATE INDEX idx_live_class_participants_updated_by ON public.live_class_participants USING btree (updated_by);

CREATE INDEX idx_live_class_participants_user ON public.live_class_participants USING btree (user_id);

CREATE INDEX idx_live_class_ratings_created_by ON public.live_class_ratings USING btree (created_by);

CREATE INDEX idx_live_class_ratings_updated_by ON public.live_class_ratings USING btree (updated_by);

CREATE INDEX idx_live_class_recordings_created_by ON public.live_class_recordings USING btree (created_by);

CREATE INDEX idx_live_class_recordings_session ON public.live_class_recordings USING btree (live_class_id);

CREATE INDEX idx_live_class_recordings_updated_by ON public.live_class_recordings USING btree (updated_by);

CREATE INDEX idx_live_class_resources_created_by ON public.live_class_resources USING btree (created_by);

CREATE INDEX idx_live_class_resources_updated_by ON public.live_class_resources USING btree (updated_by);

CREATE INDEX idx_live_class_segments_session ON public.live_class_connection_segments USING btree (session_id);

CREATE INDEX idx_live_class_segments_user ON public.live_class_connection_segments USING btree (user_id);

CREATE INDEX idx_live_classes_class_id ON public.live_classes USING btree (class_id);

CREATE INDEX idx_live_classes_class_section ON public.live_classes USING btree (class_id, section_id);

CREATE INDEX idx_live_classes_created_by ON public.live_classes USING btree (created_by);

CREATE INDEX idx_live_classes_schedule_id ON public.live_classes USING btree (schedule_id);

CREATE INDEX idx_live_classes_scheduled_at ON public.live_classes USING btree (scheduled_at);

CREATE INDEX idx_live_classes_institute ON public.live_classes USING btree (institute_id);

CREATE INDEX idx_live_classes_institute_status_time ON public.live_classes USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_live_classes_section_id ON public.live_classes USING btree (section_id);

CREATE INDEX idx_live_classes_status ON public.live_classes USING btree (institute_id, status);

CREATE INDEX idx_live_classes_subject ON public.live_classes USING btree (subject_id);

CREATE INDEX idx_live_classes_subject_id ON public.live_classes USING btree (subject_id);

CREATE INDEX idx_live_classes_teacher ON public.live_classes USING btree (teacher_id);

CREATE INDEX idx_live_classes_updated_by ON public.live_classes USING btree (updated_by);

CREATE INDEX idx_live_comments_class ON public.live_class_comments USING btree (live_class_id);

CREATE INDEX idx_live_comments_institute ON public.live_class_comments USING btree (institute_id);

CREATE INDEX idx_lms_assignments_class ON public.lms_teacher_assignments USING btree (institute_id, class_id, section_id, publication_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_certificates_institute_course ON public.lms_certificates USING btree (institute_id, course_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_certificates_student ON public.lms_certificates USING btree (institute_id, student_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_course_versions_lookup ON public.lms_course_versions USING btree (institute_id, course_id, version_number DESC);

CREATE INDEX idx_lms_discussions_course ON public.lms_discussions USING btree (institute_id, course_id, post_kind, parent_id, created_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_enrollments_student ON public.lms_course_enrollments USING btree (institute_id, student_id, status);

CREATE INDEX idx_lms_health_issues_filter ON public.lms_content_health_issues USING btree (institute_id, status, severity, entity_type, course_id);

CREATE INDEX idx_lms_resource_links_course ON public.lms_course_resource_links USING btree (institute_id, course_id, topic_id) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX idx_lms_resource_links_unique ON public.lms_course_resource_links USING btree (resource_id, course_id, COALESCE(chapter_id, '00000000-0000-0000-0000-000000000000'::uuid), COALESCE(topic_id, '00000000-0000-0000-0000-000000000000'::uuid)) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_resource_versions_lookup ON public.lms_resource_versions USING btree (resource_id, version_number DESC);

CREATE INDEX idx_lms_resources_checksum ON public.lms_course_resources USING btree (institute_id, checksum_sha256) WHERE ((deleted_at IS NULL) AND (checksum_sha256 IS NOT NULL));

CREATE INDEX idx_lms_resources_course ON public.lms_course_resources USING btree (institute_id, course_id, topic_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lms_resources_library_filter ON public.lms_course_resources USING btree (institute_id, resource_type, publication_status, review_status, is_archived) WHERE (deleted_at IS NULL);

CREATE INDEX idx_loc_history_device ON public.location_device_assignment_history USING btree (device_id, created_at DESC);

CREATE INDEX idx_location_assignments_loc ON public.location_device_assignments USING btree (building_id, floor_id, room_id);

CREATE INDEX idx_location_assignments_institute_device ON public.location_device_assignments USING btree (institute_id, device_id);

CREATE INDEX idx_lookup_keys_created_by ON public.lookup_keys USING btree (institute_id, created_by) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lookup_keys_key_type ON public.lookup_keys USING btree (institute_id, key_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lookup_keys_institute_status ON public.lookup_keys USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lookup_usage_key ON public.lookup_usage_registry USING btree (lookup_key_id);

CREATE INDEX idx_lookup_usage_value ON public.lookup_usage_registry USING btree (lookup_value_id);

CREATE INDEX idx_lookup_values_key_sort ON public.lookup_values USING btree (lookup_key_id, sort_order, created_at) WHERE (deleted_at IS NULL);

CREATE INDEX idx_lookup_values_institute_status ON public.lookup_values USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_mail_sub_institute ON public.institute_mail_subscriptions USING btree (institute_id);

CREATE INDEX idx_maintenance_parts_request ON public.maintenance_parts_consumed USING btree (request_id);

CREATE INDEX idx_maintenance_requests_assigned ON public.maintenance_requests USING btree (assigned_to_user_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_building ON public.maintenance_requests USING btree (building_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_device_id ON public.maintenance_requests USING btree (device_id);

CREATE INDEX idx_maintenance_requests_priority ON public.maintenance_requests USING btree (institute_id, priority) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_reported_at ON public.maintenance_requests USING btree (institute_id, reported_at DESC) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_room ON public.maintenance_requests USING btree (room_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_institute_status ON public.maintenance_requests USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_requests_type ON public.maintenance_requests USING btree (institute_id, request_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_maintenance_status_history_request ON public.maintenance_status_history USING btree (request_id, created_at);

CREATE INDEX idx_materials_class ON public.study_materials USING btree (institute_id, target_class);

CREATE INDEX idx_materials_institute ON public.study_materials USING btree (institute_id);

CREATE INDEX idx_materials_teacher ON public.study_materials USING btree (teacher_id);

CREATE INDEX idx_messages_created ON public.messages USING btree (institute_id, created_at DESC);

CREATE INDEX idx_messages_created_by ON public.messages USING btree (created_by);

CREATE INDEX idx_messages_direct_conversation ON public.messages USING btree (institute_id, sender_id, receiver_id, created_at DESC);

CREATE INDEX idx_messages_direct_timeline ON public.messages USING btree (institute_id, sender_id, receiver_id, created_at DESC) WHERE (group_id IS NULL);

CREATE INDEX idx_messages_group_created ON public.messages USING btree (group_id, created_at DESC) WHERE (group_id IS NOT NULL);

CREATE INDEX idx_messages_group_timeline ON public.messages USING btree (group_id, created_at DESC) WHERE (group_id IS NOT NULL);

CREATE INDEX idx_messages_pinned ON public.messages USING btree (institute_id, is_pinned) WHERE (is_pinned = true);

CREATE INDEX idx_messages_receiver ON public.messages USING btree (receiver_id);

CREATE INDEX idx_messages_receiver_filtered ON public.messages USING btree (receiver_id, is_read, created_at DESC);

CREATE INDEX idx_messages_reply_to_id ON public.messages USING btree (reply_to_id);

CREATE INDEX idx_messages_institute ON public.messages USING btree (institute_id);

CREATE INDEX idx_messages_sender ON public.messages USING btree (sender_id);

CREATE INDEX idx_messages_updated_by ON public.messages USING btree (updated_by);

CREATE INDEX idx_mod_req_mod ON public.module_requests USING btree (module_id);

CREATE INDEX idx_mod_req_institute ON public.module_requests USING btree (institute_id);

CREATE INDEX idx_module_categories_created_by ON public.module_categories USING btree (created_by);

CREATE INDEX idx_module_categories_updated_by ON public.module_categories USING btree (updated_by);

CREATE INDEX idx_module_requests_created_by ON public.module_requests USING btree (created_by);

CREATE INDEX idx_module_requests_updated_by ON public.module_requests USING btree (updated_by);

CREATE INDEX idx_modules_created_by ON public.modules USING btree (created_by);

CREATE INDEX idx_modules_updated_by ON public.modules USING btree (updated_by);

CREATE INDEX idx_notice_audit_notice ON public.notice_audit_logs USING btree (notice_id, created_at DESC);

CREATE INDEX idx_notice_categories_institute ON public.notice_categories USING btree (institute_id, is_active);

CREATE INDEX idx_notice_recipients_notice ON public.notice_recipients USING btree (notice_id, delivery_status);

CREATE INDEX idx_notice_recipients_user ON public.notice_recipients USING btree (user_id, is_read, is_acknowledged);

CREATE INDEX idx_notice_registrations_created_by ON public.notice_registrations USING btree (created_by);

CREATE INDEX idx_notice_registrations_updated_by ON public.notice_registrations USING btree (updated_by);

CREATE INDEX idx_notice_regs_notice ON public.notice_registrations USING btree (notice_id);

CREATE INDEX idx_notice_regs_institute ON public.notice_registrations USING btree (institute_id);

CREATE INDEX idx_notice_regs_student ON public.notice_registrations USING btree (student_id);

CREATE INDEX idx_notices_author ON public.notices USING btree (author_id);

CREATE INDEX idx_notices_category ON public.notices USING btree (institute_id, category);

CREATE INDEX idx_notices_created_by ON public.notices USING btree (created_by);

CREATE INDEX idx_notices_published ON public.notices USING btree (institute_id, published_at DESC);

CREATE INDEX idx_notices_institute ON public.notices USING btree (institute_id);

CREATE INDEX idx_notices_institute_published ON public.notices USING btree (institute_id, published_at DESC);

CREATE INDEX idx_notices_institute_status ON public.notices USING btree (institute_id, status, deleted_at);

CREATE INDEX idx_notices_status ON public.notices USING btree (institute_id, status);

CREATE INDEX idx_notices_updated_by ON public.notices USING btree (updated_by);

CREATE INDEX idx_notifications_created ON public.notifications USING btree (institute_id, created_at DESC);

CREATE INDEX idx_notifications_created_by ON public.notifications USING btree (created_by);

CREATE INDEX idx_notifications_read ON public.notifications USING btree (institute_id, is_read);

CREATE INDEX idx_notifications_institute ON public.notifications USING btree (institute_id);

CREATE INDEX idx_notifications_status ON public.notifications USING btree (status);

CREATE INDEX idx_notifications_unread ON public.notifications USING btree (user_id, created_at DESC) WHERE (is_read = false);

CREATE INDEX idx_notifications_updated_by ON public.notifications USING btree (updated_by);

CREATE INDEX idx_notifications_user ON public.notifications USING btree (user_id);

CREATE INDEX idx_notifications_user_filtered ON public.notifications USING btree (user_id, is_read, created_at DESC);

CREATE INDEX idx_onb_act_onb ON public.onboarding_activities USING btree (onboarding_id, created_at DESC);

CREATE INDEX idx_onb_docs_onb ON public.onboarding_documents USING btree (onboarding_id, status);

CREATE INDEX idx_onb_tasks_onb ON public.onboarding_tasks USING btree (onboarding_id, status);

CREATE INDEX idx_onboarding_docs_status ON public.onboarding_documents USING btree (institute_id, status, is_mandatory);

CREATE INDEX idx_onboarding_tasks_pending ON public.onboarding_tasks USING btree (institute_id, status, is_mandatory);

CREATE INDEX idx_password_resets_created_by ON public.password_resets USING btree (created_by);

CREATE INDEX idx_password_resets_institute ON public.password_resets USING btree (institute_id);

CREATE INDEX idx_password_resets_updated_by ON public.password_resets USING btree (updated_by);

CREATE INDEX idx_password_resets_user ON public.password_resets USING btree (user_id);

CREATE INDEX idx_payment_intents_unique_window ON public.payment_intents USING btree (institute_id, total_amount_paise, created_at DESC) WHERE ((status)::text = ANY ((ARRAY['PENDING'::character varying, 'AWAITING_VERIFICATION'::character varying, 'COMPLETED'::character varying, 'VERIFIED_SUCCESS'::character varying])::text[]));

CREATE INDEX idx_payments_created_by ON public.payments USING btree (created_by);

CREATE INDEX idx_payments_fee ON public.payments USING btree (fee_id);

CREATE INDEX idx_payments_fee_id ON public.payments USING btree (fee_id);

CREATE INDEX idx_payments_gateway_ref ON public.payments USING btree (gateway_ref_id);

CREATE INDEX idx_payments_paid_at ON public.payments USING btree (paid_at);

CREATE INDEX idx_payments_pending ON public.payments USING btree (institute_id, student_id) WHERE (lower(status) = 'pending'::text);

CREATE INDEX idx_payments_institute ON public.payments USING btree (institute_id);

CREATE INDEX idx_payments_institute_id ON public.payments USING btree (institute_id);

CREATE INDEX idx_payments_institute_status ON public.payments USING btree (institute_id, status);

CREATE INDEX idx_payments_status ON public.payments USING btree (status);

CREATE INDEX idx_payments_student ON public.payments USING btree (student_id);

CREATE INDEX idx_payments_student_id ON public.payments USING btree (student_id);

CREATE INDEX idx_payments_student_status ON public.payments USING btree (student_id, status);

CREATE INDEX idx_payments_transaction_id ON public.payments USING btree (transaction_id);

CREATE INDEX idx_payments_updated_by ON public.payments USING btree (updated_by);

CREATE INDEX idx_payments_upi_txn ON public.payments USING btree (upi_transaction_id);

CREATE INDEX idx_pb_audit_entity ON public.payment_audit_logs USING btree (entity_type, entity_id);

CREATE INDEX idx_pb_audit_institute_ts ON public.payment_audit_logs USING btree (institute_id, "timestamp" DESC);

CREATE INDEX idx_pb_bank_tx_lookup ON public.payment_bank_transactions USING btree (institute_id, utr_number, is_reconciled);

CREATE INDEX idx_pb_candidates_intent ON public.payment_candidate_matches USING btree (payment_intent_id);

CREATE INDEX idx_pb_custom_parsers_institute_pkg ON public.payment_bridge_custom_parsers USING btree (institute_id, package_name);

CREATE INDEX idx_pb_device_cred_active ON public.payment_bridge_device_credentials USING btree (device_pk, is_active);

CREATE INDEX idx_pb_devices_last_sync ON public.payment_bridge_devices USING btree (last_sync_at);

CREATE INDEX idx_pb_devices_institute_status ON public.payment_bridge_devices USING btree (institute_id, status);

CREATE INDEX idx_pb_events_amount ON public.payment_notification_events USING btree (institute_id, amount_paise);

CREATE INDEX idx_pb_events_ref ON public.payment_notification_events USING btree (transaction_reference);

CREATE INDEX idx_pb_events_institute_status ON public.payment_notification_events USING btree (institute_id, candidate_match_status);

CREATE INDEX idx_pb_events_ts ON public.payment_notification_events USING btree (institute_id, notification_timestamp DESC);

CREATE INDEX idx_pb_heartbeats_device_ts ON public.payment_bridge_device_heartbeats USING btree (device_pk, heartbeat_timestamp DESC);

CREATE INDEX idx_pb_intents_invoice ON public.payment_intents USING btree (institute_id, invoice_id);

CREATE INDEX idx_pb_intents_lookup ON public.payment_intents USING btree (institute_id, status, total_amount_paise);

CREATE INDEX idx_pb_intents_student ON public.payment_intents USING btree (institute_id, student_id);

CREATE INDEX idx_pb_monitored_apps_enabled ON public.payment_bridge_monitored_apps USING btree (institute_id, is_enabled);

CREATE INDEX idx_pb_proc_logs_event ON public.payment_notification_processing_logs USING btree (notification_event_id);

CREATE INDEX idx_pb_refunds_institute_status ON public.payment_refunds USING btree (institute_id, status);

CREATE INDEX idx_pb_reviews_institute_status ON public.payment_manual_reviews USING btree (institute_id, status);

CREATE INDEX idx_pb_sync_logs_device ON public.payment_sync_logs USING btree (device_pk, created_at DESC);

CREATE INDEX idx_pb_tx_invoice ON public.payment_transactions USING btree (institute_id, invoice_id);

CREATE INDEX idx_pb_tx_received_at ON public.payment_transactions USING btree (institute_id, received_at DESC);

CREATE INDEX idx_pb_tx_institute_status ON public.payment_transactions USING btree (institute_id, payment_status);

CREATE INDEX idx_pb_tx_student ON public.payment_transactions USING btree (institute_id, student_id);

CREATE INDEX idx_pb_unmatched_institute_status ON public.payment_unmatched_transactions USING btree (institute_id, status);

CREATE INDEX idx_permission_requests_institute ON public.permission_requests USING btree (institute_id, permission_date, status);

CREATE INDEX idx_plat_cal_range ON public.platform_calendar_events USING btree (start_at, end_at);

CREATE INDEX idx_plat_msgs_thread ON public.platform_messages USING btree (thread_id, created_at);

CREATE INDEX idx_plat_sys_alerts_created ON public.platform_system_alerts USING btree (created_at DESC);

CREATE INDEX idx_plat_sys_alerts_status ON public.platform_system_alerts USING btree (status, priority, is_read);

CREATE INDEX idx_plat_work_assignee ON public.platform_work_items USING btree (assignee_id);

CREATE INDEX idx_plat_work_status ON public.platform_work_items USING btree (status, priority, updated_at DESC);

CREATE INDEX idx_platform_admin_sessions_user_active ON public.platform_admin_sessions USING btree (platform_user_id, is_active, expires_at DESC);

CREATE INDEX idx_platform_audit_actor ON public.platform_audit_logs USING btree (actor_id, created_at DESC);

CREATE INDEX idx_platform_audit_created ON public.platform_audit_logs USING btree (created_at DESC);

CREATE INDEX idx_platform_audit_institute ON public.platform_audit_logs USING btree (target_institute_id, created_at DESC);

CREATE INDEX idx_platform_audit_session ON public.platform_audit_logs USING btree (support_session_id) WHERE (support_session_id IS NOT NULL);

CREATE INDEX idx_platform_health_checked ON public.platform_system_health USING btree (service_name, checked_at DESC);

CREATE INDEX idx_platform_login_history_created ON public.platform_login_history USING btree (created_at DESC);

CREATE INDEX idx_platform_login_history_user ON public.platform_login_history USING btree (platform_user_id, created_at DESC);

CREATE INDEX idx_platform_lookup_values_key ON public.platform_lookup_values USING btree (lookup_key_id, status, sort_order);

CREATE INDEX idx_platform_notif_deliveries_notif ON public.platform_notification_deliveries USING btree (notification_id, delivery_status);

CREATE INDEX idx_platform_permissions_module ON public.platform_permissions USING btree (module_key, display_order);

CREATE INDEX idx_platform_role_change_history_role ON public.platform_role_change_history USING btree (role_id, created_at DESC);

CREATE INDEX idx_platform_role_perms_role ON public.platform_role_permissions USING btree (role_id, effect);

CREATE INDEX idx_platform_setting_versions_key ON public.platform_setting_versions USING btree (setting_key, version DESC);

CREATE INDEX idx_platform_ticket_notes_ticket ON public.platform_ticket_internal_notes USING btree (ticket_id, created_at);

CREATE INDEX idx_platform_user_roles_user ON public.platform_user_roles USING btree (platform_user_id, is_active);

CREATE INDEX idx_platform_user_institute_scopes_institute ON public.platform_user_institute_scopes USING btree (institute_id);

CREATE INDEX idx_platform_users_status ON public.platform_users USING btree (status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_pne_institute_status_timestamp ON public.payment_notification_events USING btree (institute_id, candidate_match_status, notification_timestamp DESC);

CREATE INDEX idx_prestart_exam_student ON public.exam_prestart_sessions USING btree (exam_id, student_id);

CREATE INDEX idx_profiles_class ON public.profiles USING btree (institute_id, class);

CREATE INDEX idx_profiles_created_at_desc ON public.profiles USING btree (created_at DESC);

CREATE INDEX idx_profiles_created_by ON public.profiles USING btree (created_by);

CREATE INDEX idx_profiles_id_institute ON public.profiles USING btree (id, institute_id);

CREATE INDEX idx_profiles_manager_id ON public.profiles USING btree (manager_id) WHERE (manager_id IS NOT NULL);

CREATE INDEX idx_profiles_perf_dept_role ON public.profiles USING btree (institute_id, department, role);

CREATE INDEX idx_profiles_perf_name_id ON public.profiles USING btree (institute_id, full_name, id);

CREATE INDEX idx_profiles_role ON public.profiles USING btree (institute_id, role);

CREATE INDEX idx_profiles_role_id ON public.profiles USING btree (role_id);

CREATE INDEX idx_profiles_institute ON public.profiles USING btree (institute_id);

CREATE INDEX idx_profiles_institute_class ON public.profiles USING btree (institute_id, class);

CREATE INDEX idx_profiles_institute_dept ON public.profiles USING btree (institute_id, department);

CREATE INDEX idx_profiles_institute_role ON public.profiles USING btree (institute_id, role);

CREATE INDEX idx_profiles_institute_role_status ON public.profiles USING btree (institute_id, role, status);

CREATE INDEX idx_profiles_status ON public.profiles USING btree (status);

CREATE INDEX idx_profiles_updated_by ON public.profiles USING btree (updated_by);

CREATE INDEX idx_profiles_ward_student ON public.profiles USING btree (ward_student_id) WHERE (ward_student_id IS NOT NULL);

CREATE INDEX idx_profiles_xp ON public.profiles USING btree (institute_id, xp_points DESC);

CREATE INDEX idx_pt_institute_app_status ON public.payment_transactions USING btree (institute_id, upi_app, payment_status);

CREATE INDEX idx_pt_institute_status_received ON public.payment_transactions USING btree (institute_id, payment_status, received_at DESC);

CREATE INDEX idx_qb_active_questions ON public.question_bank USING btree (institute_id, is_active) WHERE ((is_active = true) AND (deleted_at IS NULL));

CREATE INDEX idx_qb_class_name ON public.question_bank USING btree (class_name);

CREATE INDEX idx_qb_history_qid ON public.question_bank_history USING btree (question_id);

CREATE INDEX idx_qb_lms_filter ON public.question_bank USING btree (institute_id, course_id, chapter_id, subject_id, question_type, difficulty, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_qb_institute ON public.question_bank USING btree (institute_id);

CREATE INDEX idx_qb_institute_status ON public.question_bank USING btree (institute_id, status);

CREATE INDEX idx_qb_institute_type ON public.question_bank USING btree (institute_id, question_type);

CREATE INDEX idx_qb_subject ON public.question_bank USING btree (subject_id);

CREATE INDEX idx_qb_subject_diff ON public.question_bank USING btree (subject_id, difficulty);

CREATE INDEX idx_qb_teacher ON public.question_bank USING btree (teacher_id);

CREATE INDEX idx_qb_usage_qid ON public.question_bank_usage USING btree (question_id);

CREATE INDEX idx_qb_versions_qid ON public.question_bank_versions USING btree (question_id, version_number);

CREATE INDEX idx_question_bank_created_by ON public.question_bank USING btree (created_by);

CREATE INDEX idx_question_bank_updated_by ON public.question_bank USING btree (updated_by);

CREATE INDEX idx_ra_approval_entity ON public.ra_approval_actions USING btree (institute_id, entity_type, entity_id, created_at DESC);

CREATE INDEX idx_ra_assessments_filter ON public.ra_assessments USING btree (institute_id, academic_year, term_code, class_name, section_name, subject_name) WHERE (is_archived = false);

CREATE INDEX idx_ra_blocks_institute ON public.ra_template_reusable_blocks USING btree (institute_id, category);

CREATE INDEX idx_ra_gen_docs_lookup ON public.ra_generated_documents USING btree (institute_id, student_id, result_id, generated_at DESC);

CREATE INDEX idx_ra_mark_history_mark ON public.ra_mark_change_history USING btree (mark_id, changed_at DESC);

CREATE INDEX idx_ra_results_query ON public.ra_student_results USING btree (institute_id, academic_year, term_code, class_name, section_name, is_published);

CREATE INDEX idx_ra_reval_institute_status ON public.ra_revaluation_requests USING btree (institute_id, academic_year, status);

CREATE INDEX idx_ra_student_marks_lookup ON public.ra_student_marks USING btree (institute_id, assessment_id, student_id);

CREATE INDEX idx_ra_tpl_approvals_tpl ON public.ra_template_approvals USING btree (template_id, created_at DESC);

CREATE INDEX idx_ra_tpl_assign_resolve ON public.ra_template_assignments USING btree (institute_id, academic_year, is_active, priority_score DESC);

CREATE INDEX idx_ra_weightage_scope ON public.ra_weightage_rules USING btree (institute_id, academic_year, class_name, section_name, subject_name, assessment_type_code);

CREATE INDEX idx_rbac_catalog_parent ON public.rbac_permission_catalog USING btree (parent_key);

CREATE INDEX idx_rbac_catalog_portal_module ON public.rbac_permission_catalog USING btree (portal, pillar, module_id, display_order);

CREATE INDEX idx_rbac_catalog_screen ON public.rbac_permission_catalog USING btree (screen_key, resource_type);

CREATE INDEX idx_rbac_role_perms_key ON public.rbac_role_permissions USING btree (permission_key);

CREATE INDEX idx_rbac_role_perms_lookup ON public.rbac_role_permissions USING btree (role_id, is_draft);

CREATE INDEX idx_rbac_role_versions_role ON public.rbac_role_versions USING btree (role_id, version_num DESC);

CREATE INDEX idx_rbac_user_overrides_user ON public.rbac_user_overrides USING btree (user_id, expires_at);

CREATE INDEX idx_rec_activities_candidate ON public.recruitment_activities USING btree (candidate_id, created_at DESC);

CREATE INDEX idx_rec_app_job ON public.recruitment_applications USING btree (institute_id, job_id);

CREATE INDEX idx_rec_app_stage ON public.recruitment_applications USING btree (institute_id, current_stage) WHERE (is_deleted = false);

CREATE INDEX idx_rec_candidates_email ON public.recruitment_candidates USING btree (institute_id, email);

CREATE INDEX idx_rec_candidates_phone ON public.recruitment_candidates USING btree (institute_id, phone);

CREATE INDEX idx_rec_candidates_institute ON public.recruitment_candidates USING btree (institute_id) WHERE (is_deleted = false);

CREATE INDEX idx_rec_interviews_date ON public.recruitment_interviews USING btree (institute_id, scheduled_date, status);

CREATE INDEX idx_rec_jobs_dept ON public.recruitment_jobs USING btree (institute_id, department);

CREATE INDEX idx_rec_jobs_institute_status ON public.recruitment_jobs USING btree (institute_id, publishing_status) WHERE (is_deleted = false);

CREATE INDEX idx_rec_stage_history_app ON public.recruitment_stage_history USING btree (application_id);

CREATE INDEX idx_recent_codes_user ON public.live_class_recent_codes USING btree (user_id, is_starred, last_joined_at DESC);

CREATE INDEX idx_recipient_xp_wallets_institute_type ON public.recipient_xp_wallets USING btree (institute_id, recipient_type_code, lifetime_xp DESC);

CREATE INDEX idx_recovery_operations_device ON public.device_recovery_operations USING btree (device_id, initiated_at DESC);

CREATE INDEX idx_recruitment_apps_institute_stage ON public.recruitment_applications USING btree (institute_id, current_stage) WHERE (is_deleted = false);

CREATE INDEX idx_recruitment_interviews_date_status ON public.recruitment_interviews USING btree (institute_id, scheduled_date, status) WHERE (is_deleted = false);

CREATE INDEX idx_recruitment_jobs_public_discovery ON public.recruitment_jobs USING btree (institute_id, is_public, publishing_status, application_deadline) WHERE (is_deleted = false);

CREATE INDEX idx_recruitment_jobs_institute_status ON public.recruitment_jobs USING btree (institute_id, publishing_status) WHERE (is_deleted = false);

CREATE INDEX idx_reentry_requests_exam_status ON public.candidate_reentry_requests USING btree (institute_id, exam_id, status, requested_at DESC);

CREATE INDEX idx_resource_bookings_resource_timerange ON public.resource_bookings USING btree (resource_id, start_time, end_time);

CREATE INDEX idx_resource_bookings_schedule ON public.resource_bookings USING btree (schedule_id);

CREATE INDEX idx_results_created_by ON public.results USING btree (created_by);

CREATE INDEX idx_results_institute ON public.results USING btree (institute_id);

CREATE INDEX idx_results_student ON public.results USING btree (student_id);

CREATE INDEX idx_results_subject ON public.results USING btree (subject_id);

CREATE INDEX idx_results_updated_by ON public.results USING btree (updated_by);

CREATE INDEX idx_retro_comments_entry ON public.sprint_retrospective_comments USING btree (entry_id);

CREATE INDEX idx_retro_feedback_retro ON public.sprint_retrospective_feedback USING btree (retrospective_id);

CREATE INDEX idx_retro_history_retro ON public.sprint_retrospective_history USING btree (retrospective_id);

CREATE INDEX idx_retro_participants_retro ON public.sprint_retrospective_participants USING btree (retrospective_id);

CREATE INDEX idx_retro_votes_entry ON public.sprint_retrospective_entry_votes USING btree (entry_id);

CREATE INDEX idx_retro_votes_user ON public.sprint_retrospective_entry_votes USING btree (user_id);

CREATE INDEX idx_room_assignments_module_entity ON public.room_assignments USING btree (reference_module, reference_entity_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_room_assignments_room ON public.room_assignments USING btree (room_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_room_equipment_room ON public.room_equipment USING btree (room_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_room_equipment_status ON public.room_equipment USING btree (institute_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_rooms_building_status ON public.rooms USING btree (building_id, operational_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_rooms_floor ON public.rooms USING btree (floor_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_rooms_type ON public.rooms USING btree (institute_id, room_type) WHERE (deleted_at IS NULL);

CREATE INDEX idx_safety_incidents_severity ON public.safety_incidents USING btree (institute_id, severity, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_safety_inspections_category ON public.safety_inspections USING btree (institute_id, category, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_salary_advances_created_by ON public.salary_advances USING btree (created_by);

CREATE INDEX idx_salary_advances_institute ON public.salary_advances USING btree (institute_id);

CREATE INDEX idx_salary_advances_teacher ON public.salary_advances USING btree (teacher_id);

CREATE INDEX idx_salary_advances_updated_by ON public.salary_advances USING btree (updated_by);

CREATE INDEX idx_salary_created_by ON public.salary USING btree (created_by);

CREATE INDEX idx_salary_month ON public.salary USING btree (institute_id, month);

CREATE INDEX idx_salary_month_str ON public.salary USING btree (month_str, institute_id);

CREATE INDEX idx_salary_institute ON public.salary USING btree (institute_id);

CREATE INDEX idx_salary_teacher ON public.salary USING btree (teacher_id);

CREATE INDEX idx_salary_updated_by ON public.salary USING btree (updated_by);

CREATE INDEX idx_scene_exec_scene ON public.device_scene_executions USING btree (scene_id);

CREATE INDEX idx_scene_exec_institute_time ON public.device_scene_executions USING btree (institute_id, executed_at DESC);

CREATE INDEX idx_sched_exec_schedule ON public.device_schedule_executions USING btree (schedule_id);

CREATE INDEX idx_sched_exec_institute_time ON public.device_schedule_executions USING btree (institute_id, trigger_time DESC);

CREATE INDEX idx_sched_part_class_sec_subj ON public.schedule_participants USING btree (class_id, section_id, target_subject_id);

CREATE INDEX idx_sched_part_target_role ON public.schedule_participants USING btree (target_role);

CREATE UNIQUE INDEX idx_sched_part_unique_user ON public.schedule_participants USING btree (schedule_id, user_id) WHERE (user_id IS NOT NULL);

CREATE INDEX idx_sched_timeline_schedule ON public.device_schedule_timeline_events USING btree (schedule_id);

CREATE INDEX idx_schedule_comments_schedule ON public.schedule_comments USING btree (schedule_id);

CREATE INDEX idx_schedule_participants_perm ON public.schedule_participants USING btree (schedule_id, user_id, permission);

CREATE INDEX idx_schedule_participants_role_dept ON public.schedule_participants USING btree (target_role, target_department);

CREATE INDEX idx_schedule_participants_user_schedule ON public.schedule_participants USING btree (user_id, schedule_id);

CREATE INDEX idx_schedule_recurrence_exceptions ON public.schedule_recurrence USING gin (exceptions);

CREATE INDEX idx_schedule_recurrence_schedule ON public.schedule_recurrence USING btree (schedule_id);

CREATE UNIQUE INDEX idx_schedule_recurrence_schedule_id ON public.schedule_recurrence USING btree (schedule_id);

CREATE INDEX idx_schedule_reminders_user ON public.schedule_reminders USING btree (user_id, is_sent);

CREATE INDEX idx_schedule_revisions_schedule ON public.schedule_revisions USING btree (schedule_id, version);

CREATE INDEX idx_schedules_calendar_timerange ON public.schedules USING btree (calendar_id, start_time, end_time);

CREATE INDEX idx_schedules_created_by ON public.schedules USING btree (created_by);

CREATE INDEX idx_schedules_deleted_at ON public.schedules USING btree (deleted_at);

CREATE INDEX idx_schedules_organizer ON public.schedules USING btree (organizer_id);

CREATE INDEX idx_schedules_orig_instance_date ON public.schedules USING btree (original_instance_date) WHERE (original_instance_date IS NOT NULL);

CREATE INDEX idx_schedules_recurring_parent ON public.schedules USING btree (recurring_parent_id) WHERE (recurring_parent_id IS NOT NULL);

CREATE INDEX idx_schedules_route ON public.schedules USING btree (route_id);

CREATE INDEX idx_schedules_schedule_type ON public.schedules USING btree (schedule_type);

CREATE INDEX idx_schedules_institute_timerange ON public.schedules USING btree (institute_id, start_time, end_time);

CREATE INDEX idx_schedules_status ON public.schedules USING btree (status);

CREATE INDEX idx_institute_admin_invitations_institute ON public.institute_admin_invitations USING btree (institute_id, status);

CREATE INDEX idx_institute_bank_accounts_lookup ON public.institute_bank_accounts USING btree (institute_id, is_active, is_default);

CREATE INDEX idx_institute_bkp_arch_institute ON public.institute_backup_archives USING btree (institute_id, created_at DESC);

CREATE INDEX idx_institute_domains_institute ON public.institute_domains USING btree (institute_id, portal_type, is_primary);

CREATE INDEX idx_institute_int_conn_institute ON public.institute_integration_connectors USING btree (institute_id);

CREATE INDEX idx_institute_mail_subscriptions_created_by ON public.institute_mail_subscriptions USING btree (created_by);

CREATE INDEX idx_institute_mail_subscriptions_updated_by ON public.institute_mail_subscriptions USING btree (updated_by);

CREATE INDEX idx_institute_pay_configs_institute ON public.institute_payment_configs USING btree (institute_id);

CREATE INDEX idx_institute_payment_configs_created_by ON public.institute_payment_configs USING btree (created_by);

CREATE INDEX idx_institute_payment_configs_updated_by ON public.institute_payment_configs USING btree (updated_by);

CREATE INDEX idx_institute_subscriptions_status_end ON public.institute_subscriptions USING btree (status, current_period_end);

CREATE INDEX idx_institute_upi_accounts_device_id ON public.institute_upi_accounts USING btree (institute_id, device_id);

CREATE INDEX idx_institute_upi_accounts_lookup ON public.institute_upi_accounts USING btree (institute_id, is_active, is_default);

CREATE INDEX idx_institute_wh_deliv_institute ON public.institute_webhook_deliveries USING btree (institute_id, created_at DESC);

CREATE INDEX idx_institute_wh_institute ON public.institute_webhook_endpoints USING btree (institute_id, is_active);

CREATE INDEX idx_institutes_created_by ON public.institutes USING btree (created_by);

CREATE INDEX idx_institutes_name ON public.institutes USING btree (name);

CREATE INDEX idx_institutes_updated_by ON public.institutes USING btree (updated_by);

CREATE INDEX idx_sec_sub_teacher_class ON public.section_subject_teachers USING btree (class_id);

CREATE INDEX idx_sec_sub_teacher_section ON public.section_subject_teachers USING btree (section_id);

CREATE INDEX idx_sec_sub_teacher_subject ON public.section_subject_teachers USING btree (subject_id);

CREATE INDEX idx_sec_sub_teacher_teacher ON public.section_subject_teachers USING btree (teacher_id);

CREATE INDEX idx_smc_sprint_team ON public.sprint_member_capacities USING btree (sprint_id, team_id);

CREATE INDEX idx_smc_user ON public.sprint_member_capacities USING btree (user_id);

CREATE INDEX idx_sms_devices_last_heartbeat ON public.sms_gateway_devices USING btree (last_heartbeat_at DESC);

CREATE INDEX idx_sms_devices_institute_status ON public.sms_gateway_devices USING btree (institute_id, status);

CREATE INDEX idx_sms_events_msg ON public.sms_gateway_events USING btree (message_uuid);

CREATE INDEX idx_sms_events_institute_ts ON public.sms_gateway_events USING btree (institute_id, event_timestamp DESC);

CREATE INDEX idx_sms_heartbeats_device_ts ON public.sms_gateway_device_heartbeats USING btree (device_pk, heartbeat_timestamp DESC);

CREATE INDEX idx_sms_messages_lease ON public.sms_gateway_messages USING btree (status, scheduled_at, leased_until);

CREATE INDEX idx_sms_messages_ref ON public.sms_gateway_messages USING btree (institute_id, reference_id);

CREATE INDEX idx_sms_messages_institute_dir_created ON public.sms_gateway_messages USING btree (institute_id, direction, created_at DESC);

CREATE INDEX idx_sms_messages_institute_status_created ON public.sms_gateway_messages USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_sms_rule_exec_rule_ts ON public.sms_gateway_rule_executions USING btree (rule_id, executed_at DESC);

CREATE INDEX idx_sms_rules_institute_app_trigger ON public.sms_gateway_automation_rules USING btree (institute_id, application_name, trigger_event, is_active);

CREATE INDEX idx_sms_sims_institute_device ON public.sms_gateway_sims USING btree (institute_id, device_id, sim_slot_index);

CREATE INDEX idx_sms_templates_institute_active ON public.sms_gateway_templates USING btree (institute_id, is_active);

CREATE INDEX idx_space_booking_approvals_booking ON public.space_booking_approvals USING btree (booking_id, status);

CREATE INDEX idx_space_booking_history_booking ON public.space_booking_status_history USING btree (booking_id, created_at DESC);

CREATE INDEX idx_space_bookings_buffer_range ON public.space_bookings USING btree (room_id, buffer_start_datetime, buffer_end_datetime) WHERE (deleted_at IS NULL);

CREATE INDEX idx_space_bookings_building_date ON public.space_bookings USING btree (building_id, booking_date) WHERE (deleted_at IS NULL);

CREATE INDEX idx_space_bookings_facility_buffer ON public.space_bookings USING btree (facility_id, buffer_start_datetime, buffer_end_datetime) WHERE ((deleted_at IS NULL) AND (facility_id IS NOT NULL));

CREATE INDEX idx_space_bookings_facility_id ON public.space_bookings USING btree (facility_id) WHERE ((deleted_at IS NULL) AND (facility_id IS NOT NULL));

CREATE INDEX idx_space_bookings_requested_by ON public.space_bookings USING btree (requested_by, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_space_bookings_room_dates ON public.space_bookings USING btree (room_id, booking_date) WHERE (deleted_at IS NULL);

CREATE INDEX idx_space_bookings_institute_status ON public.space_bookings USING btree (institute_id, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_sprint_action_items ON public.sprint_action_items USING btree (retrospective_id, status);

CREATE INDEX idx_sprint_action_items_key ON public.sprint_action_items USING btree (item_key);

CREATE INDEX idx_sprint_blockers_sprint ON public.sprint_blockers USING btree (sprint_id);

CREATE INDEX idx_sprint_blockers_status ON public.sprint_blockers USING btree (sprint_id, status);

CREATE INDEX idx_sprint_daily_capacities ON public.sprint_daily_capacities USING btree (sprint_id, team_name, full_date);

CREATE INDEX idx_sprint_member_avail ON public.sprint_member_availability USING btree (sprint_id, user_id);

CREATE INDEX idx_sprint_members_sprint ON public.sprint_members USING btree (sprint_id);

CREATE INDEX idx_sprint_members_user ON public.sprint_members USING btree (user_id);

CREATE INDEX idx_sprint_retro_entries ON public.sprint_retrospective_entries USING btree (retrospective_id, category);

CREATE INDEX idx_sprint_team_capacities ON public.sprint_team_capacities USING btree (sprint_id, team_name);

CREATE INDEX idx_sprint_workload_reassignments ON public.sprint_workload_reassignments USING btree (sprint_id);

CREATE INDEX idx_st_avail_route_date ON public.student_transport_availability USING btree (institute_id, route_id, service_date);

CREATE INDEX idx_st_change_req_institute_student ON public.student_transport_change_requests USING btree (institute_id, student_id, created_at DESC);

CREATE INDEX idx_st_change_req_status ON public.student_transport_change_requests USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_staff_advances_active ON public.staff_salary_advances USING btree (institute_id, staff_id, status) WHERE ((status)::text = 'Approved'::text);

CREATE INDEX idx_staff_payouts_institute_month ON public.staff_salary_payouts USING btree (institute_id, month_str, payment_status);

CREATE INDEX idx_staff_payouts_institute_status ON public.staff_salary_payouts USING btree (institute_id, month_str, payment_status);

CREATE INDEX idx_staff_salary_struct_institute ON public.staff_salary_structures USING btree (institute_id, status);

CREATE INDEX idx_stp_institute ON public.student_topic_progress USING btree (institute_id);

CREATE INDEX idx_stp_institute_course_student ON public.student_topic_progress USING btree (institute_id, course_id, student_id, completed);

CREATE INDEX idx_stp_student ON public.student_topic_progress USING btree (student_id);

CREATE INDEX idx_stp_topic ON public.student_topic_progress USING btree (topic_id);

CREATE INDEX idx_stu_sub_enr_section ON public.student_subject_enrollments USING btree (section_id, subject_id);

CREATE INDEX idx_stu_sub_enr_student ON public.student_subject_enrollments USING btree (student_id);

CREATE INDEX idx_stu_trip_log_institute ON public.student_trip_logs USING btree (institute_id);

CREATE INDEX idx_stu_trip_log_stop ON public.student_trip_logs USING btree (stop_id);

CREATE INDEX idx_stud_invoices_institute_status ON public.student_fee_invoices USING btree (institute_id, status);

CREATE INDEX idx_stud_invoices_student_due ON public.student_fee_invoices USING btree (institute_id, student_id, due_date DESC);

CREATE INDEX idx_stud_payments_institute_date ON public.student_fee_payments USING btree (institute_id, payment_date DESC);

CREATE INDEX idx_student_ach_student ON public.student_achievements USING btree (student_id);

CREATE INDEX idx_student_achieve_achieve_id ON public.student_achievements USING btree (achievement_id);

CREATE INDEX idx_student_achievements_created_by ON public.student_achievements USING btree (created_by);

CREATE INDEX idx_student_achievements_institute ON public.student_achievements USING btree (institute_id);

CREATE INDEX idx_student_achievements_updated_by ON public.student_achievements USING btree (updated_by);

CREATE INDEX idx_student_class_class ON public.student_class_assignments USING btree (class_id);

CREATE INDEX idx_student_class_section ON public.student_class_assignments USING btree (section_id);

CREATE INDEX idx_student_class_student ON public.student_class_assignments USING btree (student_id);

CREATE INDEX idx_student_fee_audit_logs_action ON public.student_fee_audit_logs USING btree (institute_id, action, created_at DESC);

CREATE INDEX idx_student_fee_audit_logs_performer ON public.student_fee_audit_logs USING btree (performed_by_id);

CREATE INDEX idx_student_fee_audit_logs_student ON public.student_fee_audit_logs USING btree (institute_id, student_id, created_at DESC);

CREATE INDEX idx_student_fee_invoices_due ON public.student_fee_invoices USING btree (institute_id, due_date, status);

CREATE INDEX idx_student_fee_invoices_fee_structure_id ON public.student_fee_invoices USING btree (fee_structure_id);

CREATE INDEX idx_student_fee_invoices_payment_token ON public.student_fee_invoices USING btree (payment_token);

CREATE INDEX idx_student_fee_invoices_schedule_rule ON public.student_fee_invoices USING btree (schedule_rule_id);

CREATE INDEX idx_student_fee_invoices_student ON public.student_fee_invoices USING btree (institute_id, student_id, status);

CREATE INDEX idx_student_fee_payments_student ON public.student_fee_payments USING btree (institute_id, student_id);

CREATE INDEX idx_student_fee_refunds_student ON public.student_fee_refunds USING btree (institute_id, student_id, created_at DESC);

CREATE INDEX idx_student_fee_struct_cohort ON public.student_fee_structures USING btree (institute_id, class_grade, section_name, status);

CREATE INDEX idx_student_fee_struct_institute ON public.student_fee_structures USING btree (institute_id, status);

CREATE INDEX idx_student_learning_notes_lms ON public.student_learning_notes USING btree (institute_id, student_id, course_id, topic_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_student_learning_notes_student ON public.student_learning_notes USING btree (institute_id, student_id, exam_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_student_topic_progress_created_by ON public.student_topic_progress USING btree (created_by);

CREATE INDEX idx_student_topic_progress_lookup ON public.student_topic_progress USING btree (student_id, course_id, topic_id, completed);

CREATE INDEX idx_student_topic_progress_updated_by ON public.student_topic_progress USING btree (updated_by);

CREATE INDEX idx_student_trans_institute ON public.student_transport USING btree (institute_id);

CREATE INDEX idx_student_transport_created_by ON public.student_transport USING btree (created_by);

CREATE INDEX idx_student_transport_route ON public.student_transport USING btree (route_id);

CREATE INDEX idx_student_transport_student ON public.student_transport USING btree (student_id);

CREATE INDEX idx_student_transport_updated_by ON public.student_transport USING btree (updated_by);

CREATE INDEX idx_student_trip_logs_created_by ON public.student_trip_logs USING btree (created_by);

CREATE INDEX idx_student_trip_logs_student ON public.student_trip_logs USING btree (student_id);

CREATE INDEX idx_student_trip_logs_trip ON public.student_trip_logs USING btree (trip_id);

CREATE INDEX idx_student_trip_logs_updated_by ON public.student_trip_logs USING btree (updated_by);

CREATE INDEX idx_study_ai_conv_student_exam ON public.study_assistant_conversations USING btree (institute_id, student_id, exam_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_study_ai_msgs_conv ON public.study_assistant_messages USING btree (conversation_id, created_at);

CREATE INDEX idx_study_materials_created_by ON public.study_materials USING btree (created_by);

CREATE INDEX idx_study_materials_subject ON public.study_materials USING btree (subject_id);

CREATE INDEX idx_study_materials_updated_by ON public.study_materials USING btree (updated_by);

CREATE INDEX idx_study_plan_tasks_plan ON public.student_study_plan_tasks USING btree (plan_id, sort_order) WHERE (deleted_at IS NULL);

CREATE INDEX idx_subjects_class ON public.subjects USING btree (institute_id, class);

CREATE INDEX idx_subjects_created_by ON public.subjects USING btree (created_by);

CREATE INDEX idx_subjects_institute ON public.subjects USING btree (institute_id);

CREATE INDEX idx_subjects_teacher ON public.subjects USING btree (teacher_id);

CREATE INDEX idx_subjects_updated_by ON public.subjects USING btree (updated_by);

CREATE INDEX idx_subscription_events_institute ON public.subscription_events USING btree (institute_id, created_at DESC);

CREATE INDEX idx_subscription_invoices_institute ON public.subscription_invoices USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_subscription_payments_institute ON public.subscription_payments USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_subscription_plans_created_by ON public.subscription_plans USING btree (created_by);

CREATE INDEX idx_subscription_plans_updated_by ON public.subscription_plans USING btree (updated_by);

CREATE INDEX idx_support_session_events_session ON public.support_session_events USING btree (session_id, created_at DESC);

CREATE INDEX idx_support_session_perms_session ON public.support_session_permissions USING btree (session_id, granted);

CREATE INDEX idx_support_sessions_active_expiry ON public.support_sessions USING btree (status, expires_at) WHERE (status = 'active'::text);

CREATE INDEX idx_support_sessions_actor ON public.support_sessions USING btree (platform_user_id, status, created_at DESC);

CREATE INDEX idx_support_sessions_institute ON public.support_sessions USING btree (institute_id, status, created_at DESC);

CREATE INDEX idx_system_configurations_created_by ON public.system_configurations USING btree (created_by);

CREATE INDEX idx_system_configurations_updated_by ON public.system_configurations USING btree (updated_by);

CREATE INDEX idx_time_adjustments_session ON public.candidate_time_adjustments USING btree (institute_id, exam_id, session_id, created_at DESC);

CREATE INDEX idx_timetable_created_by ON public.timetable USING btree (created_by);

CREATE INDEX idx_timetable_day ON public.timetable USING btree (institute_id, day_of_week);

CREATE INDEX idx_timetable_institute_class ON public.timetable USING btree (institute_id, class);

CREATE INDEX idx_timetable_teacher ON public.timetable USING btree (teacher_id);

CREATE INDEX idx_timetable_updated_by ON public.timetable USING btree (updated_by);

CREATE INDEX idx_topic_practice_student_topic ON public.student_topic_practice_attempts USING btree (institute_id, student_id, topic_name, created_at DESC);

CREATE INDEX idx_trans_routes_driver ON public.transport_routes USING btree (driver_id);

CREATE INDEX idx_trans_routes_institute ON public.transport_routes USING btree (institute_id);

CREATE INDEX idx_trans_routes_vehicle ON public.transport_routes USING btree (vehicle_id);

CREATE INDEX idx_trans_stops_route ON public.transport_route_stops USING btree (route_id);

CREATE INDEX idx_trans_stops_institute ON public.transport_route_stops USING btree (institute_id);

CREATE INDEX idx_transport_route_stops_created_by ON public.transport_route_stops USING btree (created_by);

CREATE INDEX idx_transport_route_stops_route_order ON public.transport_route_stops USING btree (route_id, stop_order);

CREATE INDEX idx_transport_route_stops_updated_by ON public.transport_route_stops USING btree (updated_by);

CREATE INDEX idx_transport_routes_created_by ON public.transport_routes USING btree (created_by);

CREATE INDEX idx_transport_routes_live_status ON public.transport_routes USING btree (live_status);

CREATE INDEX idx_transport_routes_updated_by ON public.transport_routes USING btree (updated_by);

CREATE INDEX idx_trip_stop_log_institute ON public.trip_stop_logs USING btree (institute_id);

CREATE INDEX idx_trip_stop_log_stop ON public.trip_stop_logs USING btree (stop_id);

CREATE INDEX idx_trip_stop_logs_created_by ON public.trip_stop_logs USING btree (created_by);

CREATE INDEX idx_trip_stop_logs_trip ON public.trip_stop_logs USING btree (trip_id);

CREATE INDEX idx_trip_stop_logs_updated_by ON public.trip_stop_logs USING btree (updated_by);

CREATE UNIQUE INDEX idx_unique_active_visitor_restriction ON public.visitor_restrictions USING btree (institute_id, visitor_id) WHERE ((status)::text = 'ACTIVE'::text);

CREATE INDEX idx_user_active_sessions_created_by ON public.user_active_sessions USING btree (created_by);

CREATE INDEX idx_user_active_sessions_token ON public.user_active_sessions USING btree (token);

CREATE INDEX idx_user_active_sessions_token_expires ON public.user_active_sessions USING btree (token, expires_at);

CREATE INDEX idx_user_active_sessions_updated_by ON public.user_active_sessions USING btree (updated_by);

CREATE INDEX idx_user_active_sessions_user ON public.user_active_sessions USING btree (user_id);

CREATE INDEX idx_user_active_sessions_user_id ON public.user_active_sessions USING btree (user_id);

CREATE UNIQUE INDEX idx_user_docs_entity_sync ON public.user_documents USING btree (institute_id, entity_type, entity_id) WHERE ((entity_id IS NOT NULL) AND (is_deleted = false));

CREATE INDEX idx_user_docs_institute_approval ON public.user_documents USING btree (institute_id, approval_status) WHERE (is_deleted = false);

CREATE INDEX idx_user_docs_institute_deleted_created ON public.user_documents USING btree (institute_id, is_deleted, created_at DESC);

CREATE INDEX idx_user_docs_institute_folder ON public.user_documents USING btree (institute_id, folder_id) WHERE (is_deleted = false);

CREATE INDEX idx_user_docs_institute_owner ON public.user_documents USING btree (institute_id, owner_id) WHERE (is_deleted = false);

CREATE INDEX idx_user_docs_institute_starred ON public.user_documents USING btree (institute_id, is_starred) WHERE (is_deleted = false);

CREATE INDEX idx_user_docs_shared_by ON public.user_documents USING btree (shared_by_id);

CREATE INDEX idx_user_documents_created ON public.user_documents USING btree (created_at DESC);

CREATE INDEX idx_user_documents_created_by ON public.user_documents USING btree (created_by);

CREATE INDEX idx_user_documents_folder ON public.user_documents USING btree (institute_id, folder_id) WHERE (COALESCE(is_deleted, false) = false);

CREATE INDEX idx_user_documents_owner ON public.user_documents USING btree (institute_id, owner_id, category);

CREATE INDEX idx_user_documents_owner_created ON public.user_documents USING btree (institute_id, owner_id, created_by) WHERE (COALESCE(is_deleted, false) = false);

CREATE INDEX idx_user_documents_institute_approval ON public.user_documents USING btree (institute_id, approval_status);

CREATE INDEX idx_user_documents_institute_category ON public.user_documents USING btree (institute_id, category);

CREATE INDEX idx_user_documents_institute_deleted ON public.user_documents USING btree (institute_id, is_deleted);

CREATE INDEX idx_user_documents_institute_folder ON public.user_documents USING btree (institute_id, folder_id);

CREATE INDEX idx_user_documents_shared ON public.user_documents USING btree (institute_id, shared_with_id, category);

CREATE INDEX idx_user_documents_updated_by ON public.user_documents USING btree (updated_by);

CREATE INDEX idx_user_settings_created_by ON public.user_settings USING btree (created_by);

CREATE INDEX idx_user_settings_updated_by ON public.user_settings USING btree (updated_by);

CREATE INDEX idx_utility_bills_institute ON public.campus_utility_bills USING btree (institute_id, billing_period_end DESC);

CREATE INDEX idx_vault_meta_secret ON public.vault_secret_metadata USING btree (secret_id);

CREATE INDEX idx_vault_metadata_user_scope ON public.vault_secret_metadata USING btree (user_id, scope, secret_key_name);

CREATE INDEX idx_vault_secret_metadata_created_by ON public.vault_secret_metadata USING btree (created_by);

CREATE INDEX idx_vault_secret_metadata_updated_by ON public.vault_secret_metadata USING btree (updated_by);

CREATE INDEX idx_vault_secret_versions_created_by ON public.vault_secret_versions USING btree (created_by);

CREATE INDEX idx_vault_secret_versions_updated_by ON public.vault_secret_versions USING btree (updated_by);

CREATE INDEX idx_vault_ver_secret ON public.vault_secret_versions USING btree (secret_id);

CREATE INDEX idx_veh_alerts_trip ON public.vehicle_live_alerts USING btree (trip_id);

CREATE INDEX idx_veh_docs_institute ON public.vehicle_documents USING btree (institute_id);

CREATE INDEX idx_veh_fuel_logs_institute_date ON public.vehicle_fuel_logs USING btree (institute_id, filled_at DESC);

CREATE INDEX idx_veh_ins_institute ON public.vehicle_insurance_fitness USING btree (institute_id);

CREATE INDEX idx_veh_loc_logs_institute ON public.vehicle_location_logs USING btree (institute_id, recorded_at DESC);

CREATE INDEX idx_veh_loc_logs_trip_time ON public.vehicle_location_logs USING btree (trip_id, recorded_at DESC);

CREATE INDEX idx_veh_loc_logs_vehicle_time ON public.vehicle_location_logs USING btree (vehicle_id, recorded_at DESC);

CREATE INDEX idx_vehicle_alerts_created_at ON public.vehicle_live_alerts USING btree (created_at DESC);

CREATE INDEX idx_vehicle_alerts_route_id ON public.vehicle_live_alerts USING btree (route_id);

CREATE INDEX idx_vehicle_alerts_institute_id ON public.vehicle_live_alerts USING btree (institute_id);

CREATE INDEX idx_vehicle_alerts_severity ON public.vehicle_live_alerts USING btree (severity);

CREATE INDEX idx_vehicle_categories_created_by ON public.vehicle_categories USING btree (created_by);

CREATE INDEX idx_vehicle_categories_updated_by ON public.vehicle_categories USING btree (updated_by);

CREATE INDEX idx_vehicle_cats_institute ON public.vehicle_categories USING btree (institute_id);

CREATE INDEX idx_vehicle_docs_vehicle ON public.vehicle_documents USING btree (vehicle_id);

CREATE INDEX idx_vehicle_documents_created_by ON public.vehicle_documents USING btree (created_by);

CREATE INDEX idx_vehicle_documents_updated_by ON public.vehicle_documents USING btree (updated_by);

CREATE INDEX idx_vehicle_insurance_fitness_created_by ON public.vehicle_insurance_fitness USING btree (created_by);

CREATE INDEX idx_vehicle_insurance_fitness_updated_by ON public.vehicle_insurance_fitness USING btree (updated_by);

CREATE INDEX idx_vehicle_insurance_vehicle ON public.vehicle_insurance_fitness USING btree (vehicle_id);

CREATE INDEX idx_vehicle_live_alerts_created_by ON public.vehicle_live_alerts USING btree (created_by);

CREATE INDEX idx_vehicle_live_alerts_updated_by ON public.vehicle_live_alerts USING btree (updated_by);

CREATE INDEX idx_vehicle_maintenance_created_by ON public.vehicle_maintenance USING btree (created_by);

CREATE INDEX idx_vehicle_maintenance_institute_id ON public.vehicle_maintenance USING btree (institute_id);

CREATE INDEX idx_vehicle_maintenance_updated_by ON public.vehicle_maintenance USING btree (updated_by);

CREATE INDEX idx_vehicle_maintenance_vehicle_id ON public.vehicle_maintenance USING btree (vehicle_id);

CREATE INDEX idx_vehicle_trips_created_at ON public.vehicle_trips USING btree (created_at DESC);

CREATE INDEX idx_vehicle_trips_created_by ON public.vehicle_trips USING btree (created_by);

CREATE INDEX idx_vehicle_trips_route_date ON public.vehicle_trips USING btree (route_id, start_date);

CREATE INDEX idx_vehicle_trips_route_id ON public.vehicle_trips USING btree (route_id);

CREATE INDEX idx_vehicle_trips_route_status ON public.vehicle_trips USING btree (route_id, status);

CREATE INDEX idx_vehicle_trips_schedule_date ON public.vehicle_trips USING btree (schedule_id, start_date);

CREATE INDEX idx_vehicle_trips_schedule_id ON public.vehicle_trips USING btree (schedule_id);

CREATE INDEX idx_vehicle_trips_institute_id ON public.vehicle_trips USING btree (institute_id);

CREATE INDEX idx_vehicle_trips_status ON public.vehicle_trips USING btree (status);

CREATE INDEX idx_vehicle_trips_updated_by ON public.vehicle_trips USING btree (updated_by);

CREATE INDEX idx_vehicle_trips_vehicle_date ON public.vehicle_trips USING btree (vehicle_id, created_at DESC);

CREATE INDEX idx_vehicles_category ON public.vehicles USING btree (category_id);

CREATE INDEX idx_vehicles_created_by ON public.vehicles USING btree (created_by);

CREATE INDEX idx_vehicles_institute ON public.vehicles USING btree (institute_id);

CREATE INDEX idx_vehicles_institute_status ON public.vehicles USING btree (institute_id, status);

CREATE INDEX idx_vehicles_status ON public.vehicles USING btree (status);

CREATE INDEX idx_vehicles_updated_by ON public.vehicles USING btree (updated_by);

CREATE INDEX idx_visitor_access_attempts_restriction ON public.visitor_access_attempts USING btree (restriction_id);

CREATE INDEX idx_visitor_access_attempts_institute ON public.visitor_access_attempts USING btree (institute_id, attempted_at DESC);

CREATE INDEX idx_visitor_access_events_visit ON public.visitor_access_events USING btree (visit_id, occurred_at);

CREATE INDEX idx_visitor_activity_logs_entity ON public.visitor_activity_logs USING btree (entity_id, "timestamp" DESC);

CREATE INDEX idx_visitor_appointments_institute_date ON public.visitor_appointments USING btree (institute_id, scheduled_date);

CREATE INDEX idx_visitor_appointments_status ON public.visitor_appointments USING btree (institute_id, status);

CREATE INDEX idx_visitor_documents_visitor ON public.visitor_documents USING btree (visitor_id);

CREATE INDEX idx_visitor_gate_passes_num_lower ON public.visitor_gate_passes USING btree (institute_id, lower((pass_number)::text));

CREATE INDEX idx_visitor_gate_passes_token ON public.visitor_gate_passes USING btree (token_hash);

CREATE INDEX idx_visitor_gate_passes_token_hash ON public.visitor_gate_passes USING btree (token_hash);

CREATE INDEX idx_visitor_profiles_institute_name ON public.visitor_profiles USING btree (institute_id, lower((full_name)::text)) WHERE (archived_at IS NULL);

CREATE INDEX idx_visitor_profiles_institute_type ON public.visitor_profiles USING btree (institute_id, visitor_type) WHERE (archived_at IS NULL);

CREATE INDEX idx_visitor_restrictions_institute_status ON public.visitor_restrictions USING btree (institute_id, status);

CREATE INDEX idx_visitor_restrictions_visitor_id ON public.visitor_restrictions USING btree (visitor_id);

CREATE INDEX idx_visitor_visits_number_lower ON public.visitor_visits USING btree (institute_id, lower((visit_number)::text));

CREATE INDEX idx_visitor_visits_pass_ref_lower ON public.visitor_visits USING btree (institute_id, lower((pass_reference)::text));

CREATE INDEX idx_visitor_visits_institute_check_in ON public.visitor_visits USING btree (institute_id, check_in_at DESC);

CREATE INDEX idx_visitor_visits_institute_status ON public.visitor_visits USING btree (institute_id, status);

CREATE INDEX idx_visitor_visits_visitor_id ON public.visitor_visits USING btree (visitor_id);

CREATE INDEX idx_wb_assets_board ON public.whiteboard_assets USING btree (whiteboard_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_wb_audit_board_time ON public.whiteboard_audit_logs USING btree (whiteboard_id, created_at DESC);

CREATE INDEX idx_wb_objects_board ON public.whiteboard_objects USING btree (whiteboard_id, updated_at);

CREATE INDEX idx_wb_objects_page_active ON public.whiteboard_objects USING btree (page_id, z_index) WHERE (deleted_at IS NULL);

CREATE INDEX idx_wb_ops_board_rev ON public.whiteboard_operations USING btree (whiteboard_id, revision);

CREATE INDEX idx_wb_pages_board_order ON public.whiteboard_pages USING btree (whiteboard_id, page_order) WHERE (deleted_at IS NULL);

CREATE INDEX idx_wb_shares_board ON public.whiteboard_shares USING btree (whiteboard_id) WHERE (revoked_at IS NULL);

CREATE INDEX idx_wb_snapshots_board_rev ON public.whiteboard_snapshots USING btree (whiteboard_id, revision DESC);

CREATE INDEX idx_wb_versions_board ON public.whiteboard_versions USING btree (whiteboard_id, created_at DESC);

CREATE INDEX idx_work_board_members_board ON public.work_board_members USING btree (board_id);

CREATE INDEX idx_work_board_members_user ON public.work_board_members USING btree (user_id);

CREATE INDEX idx_work_boards_active ON public.work_boards USING btree (institute_id, is_active);

CREATE INDEX idx_work_boards_institute ON public.work_boards USING btree (institute_id);

CREATE INDEX idx_work_hw_sub_item ON public.work_homework_submissions USING btree (work_item_id);

CREATE INDEX idx_work_hw_sub_student ON public.work_homework_submissions USING btree (student_id);

CREATE INDEX idx_work_item_activity_item ON public.work_item_activity_logs USING btree (work_item_id, created_at DESC);

CREATE INDEX idx_work_item_activity_institute ON public.work_item_activity_logs USING btree (institute_id, created_at DESC);

CREATE INDEX idx_work_item_assignees_item ON public.work_item_assignees USING btree (work_item_id);

CREATE INDEX idx_work_item_assignees_user ON public.work_item_assignees USING btree (user_id);

CREATE INDEX idx_work_item_attachments_item ON public.work_item_attachments USING btree (work_item_id);

CREATE INDEX idx_work_item_checklists_item ON public.work_item_checklists USING btree (work_item_id, sort_order);

CREATE INDEX idx_work_item_comments_item ON public.work_item_comments USING btree (work_item_id, created_at);

CREATE INDEX idx_work_item_dep_item ON public.work_item_dependencies USING btree (work_item_id);

CREATE INDEX idx_work_item_dep_target ON public.work_item_dependencies USING btree (depends_on_item_id);

CREATE INDEX idx_work_item_labels_item ON public.work_item_labels USING btree (work_item_id);

CREATE INDEX idx_work_item_labels_label ON public.work_item_labels USING btree (label);

CREATE INDEX idx_work_items_due_date ON public.work_items USING btree (institute_id, due_date);

CREATE INDEX idx_work_items_lms_course ON public.work_items USING btree (institute_id, course_id) WHERE (deleted_at IS NULL);

CREATE INDEX idx_work_items_lms_type ON public.work_items USING btree (institute_id, work_type, publication_status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_work_items_parent ON public.work_items USING btree (parent_id);

CREATE INDEX idx_work_items_rank ON public.work_items USING btree (board_id, rank);

CREATE INDEX idx_work_items_institute_board ON public.work_items USING btree (institute_id, board_id);

CREATE INDEX idx_work_items_institute_priority ON public.work_items USING btree (institute_id, priority);

CREATE INDEX idx_work_items_institute_status ON public.work_items USING btree (institute_id, status);

CREATE INDEX idx_work_items_institute_type ON public.work_items USING btree (institute_id, work_type);

CREATE INDEX idx_work_items_institute_type_ay ON public.work_items USING btree (institute_id, work_type, academic_session) WHERE (is_archived = false);

CREATE INDEX idx_work_items_sprint ON public.work_items USING btree (sprint_id);

CREATE INDEX idx_work_items_team_id ON public.work_items USING btree (team_id);

CREATE INDEX idx_work_sprint_daily_sprint ON public.work_sprint_daily_snapshots USING btree (sprint_id, snapshot_date);

CREATE INDEX idx_work_sprints_dates ON public.work_sprints USING btree (institute_id, start_date, end_date);

CREATE INDEX idx_work_sprints_institute_board ON public.work_sprints USING btree (institute_id, board_id);

CREATE INDEX idx_work_sprints_status ON public.work_sprints USING btree (institute_id, status);

CREATE INDEX idx_work_team_activities_team ON public.work_team_activities USING btree (team_id, created_at DESC);

CREATE INDEX idx_work_team_members_team ON public.work_team_members USING btree (team_id);

CREATE INDEX idx_work_team_members_user ON public.work_team_members USING btree (user_id);

CREATE INDEX idx_work_teams_institute ON public.work_teams USING btree (institute_id);

CREATE INDEX idx_xp_approvals_entity ON public.xp_approval_records USING btree (institute_id, entity_type, entity_id, created_at DESC);

CREATE INDEX idx_xp_competitions_institute_status ON public.xp_competitions USING btree (institute_id, recipient_type_code, status) WHERE (deleted_at IS NULL);

CREATE INDEX idx_xp_snapshots_lookup ON public.xp_leaderboard_snapshots USING btree (institute_id, recipient_type_code, period_code, snapshot_date DESC);

CREATE INDEX idx_xp_trans_institute ON public.xp_transactions USING btree (institute_id);

CREATE INDEX idx_xp_transactions_category ON public.xp_transactions USING btree (institute_id, category_code, academic_year, term_code);

CREATE INDEX idx_xp_transactions_created_by ON public.xp_transactions USING btree (created_by);

CREATE INDEX idx_xp_transactions_recipient_status ON public.xp_transactions USING btree (institute_id, student_id, recipient_type, approval_status, created_at DESC);

CREATE INDEX idx_xp_transactions_student_time ON public.xp_transactions USING btree (student_id, created_at DESC);

CREATE INDEX idx_xp_transactions_updated_by ON public.xp_transactions USING btree (updated_by);

CREATE UNIQUE INDEX unique_attendance_student_date_subject ON public.attendance USING btree (institute_id, student_id, date, COALESCE(subject_id, '00000000-0000-0000-0000-000000000000'::uuid));

CREATE UNIQUE INDEX unique_global_configuration ON public.system_configurations USING btree (((institute_id IS NULL))) WHERE (institute_id IS NULL);

CREATE UNIQUE INDEX unique_institute_configuration ON public.system_configurations USING btree (institute_id) WHERE (institute_id IS NOT NULL);

CREATE UNIQUE INDEX uq_academic_classes_institute_code ON public.academic_classes USING btree (institute_id, academic_year, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_classes_institute_name ON public.academic_classes USING btree (institute_id, academic_year, upper((name)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_rooms_institute_code ON public.academic_rooms USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_rooms_institute_name ON public.academic_rooms USING btree (institute_id, upper((name)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_sections_code ON public.academic_sections USING btree (institute_id, class_id, academic_year, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_sections_name ON public.academic_sections USING btree (institute_id, class_id, academic_year, upper((name)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_sections_institute_class_code ON public.academic_sections USING btree (institute_id, class_id, academic_year, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_subjects_code ON public.academic_subjects USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_academic_subjects_institute_code ON public.academic_subjects USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_app_roles_tenant_code ON public.app_roles USING btree (COALESCE(institute_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(TRIM(BOTH FROM code)));

CREATE UNIQUE INDEX uq_app_roles_tenant_name ON public.app_roles USING btree (COALESCE(institute_id, '00000000-0000-0000-0000-000000000000'::uuid), lower(TRIM(BOTH FROM name)));

CREATE UNIQUE INDEX uq_broadcast_settings_institute ON public.broadcast_settings USING btree (institute_id) WHERE (institute_id IS NOT NULL);

CREATE UNIQUE INDEX uq_building_floors_code ON public.building_floors USING btree (building_id, upper((floor_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_building_floors_level ON public.building_floors USING btree (building_id, floor_level) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_buildings_institute_code ON public.buildings USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_campus_facilities_institute_code ON public.campus_facilities USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_campuses_institute_code ON public.campuses USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_class_section_subject_offering ON public.class_subject_assignments USING btree (institute_id, academic_year, class_id, COALESCE(section_id, '00000000-0000-0000-0000-000000000000'::uuid), subject_id);

CREATE UNIQUE INDEX uq_class_subject_assignment ON public.class_subject_assignments USING btree (institute_id, class_id, COALESCE(section_id, '00000000-0000-0000-0000-000000000000'::uuid), subject_id, academic_year);

CREATE UNIQUE INDEX uq_class_teacher_assignment ON public.class_teacher_assignments USING btree (institute_id, class_id, COALESCE(section_id, '00000000-0000-0000-0000-000000000000'::uuid), teacher_id, academic_year);

CREATE UNIQUE INDEX uq_comm_channel_cfg_global ON public.communication_channel_configs USING btree (channel) WHERE (institute_id IS NULL);

CREATE UNIQUE INDEX uq_comm_channel_cfg_institute ON public.communication_channel_configs USING btree (institute_id, channel) WHERE (institute_id IS NOT NULL);

CREATE UNIQUE INDEX uq_comm_mq_idempotency ON public.communication_message_queue USING btree (institute_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

CREATE UNIQUE INDEX uq_compliance_certificates_institute_code ON public.compliance_certificates USING btree (institute_id, certificate_code);

CREATE UNIQUE INDEX uq_contact_queries_reference_number ON public.contact_queries USING btree (reference_number) WHERE (reference_number IS NOT NULL);

CREATE UNIQUE INDEX uq_drivers_institute_driver_code ON public.drivers USING btree (institute_id, upper(driver_code)) WHERE (institute_id IS NOT NULL);

CREATE UNIQUE INDEX uq_drivers_institute_license_no ON public.drivers USING btree (institute_id, upper(license_no)) WHERE (institute_id IS NOT NULL);

CREATE UNIQUE INDEX uq_finance_budgets_institute_ay_dept ON public.finance_budgets USING btree (institute_id, academic_year, lower(department), budget_type);

CREATE UNIQUE INDEX uq_hostel_active_bed_allocation ON public.hostel_allocations USING btree (bed_id) WHERE ((bed_id IS NOT NULL) AND (deleted_at IS NULL) AND ((allocation_status)::text = ANY ((ARRAY['RESERVED'::character varying, 'CONFIRMED'::character varying, 'CHECKED_IN'::character varying, 'TEMPORARILY_RELOCATED'::character varying])::text[])));

CREATE UNIQUE INDEX uq_hostel_active_student_allocation ON public.hostel_allocations USING btree (institute_id, student_id, academic_year) WHERE ((deleted_at IS NULL) AND ((allocation_status)::text = ANY ((ARRAY['RESERVED'::character varying, 'CONFIRMED'::character varying, 'CHECKED_IN'::character varying, 'TEMPORARILY_RELOCATED'::character varying])::text[])));

CREATE UNIQUE INDEX uq_hostel_admissions_student_active ON public.hostel_admissions USING btree (institute_id, student_id, academic_year) WHERE ((deleted_at IS NULL) AND ((admission_status)::text = ANY ((ARRAY['ACTIVE'::character varying, 'AWAITING_ALLOCATION'::character varying, 'ON_LEAVE'::character varying])::text[])));

CREATE UNIQUE INDEX uq_hostel_beds_room_code ON public.hostel_beds USING btree (room_id, upper((bed_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_buildings_institute_code ON public.hostel_buildings USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_buildings_institute_name ON public.hostel_buildings USING btree (institute_id, upper((name)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_campuses_institute_code ON public.hostel_campuses USING btree (institute_id, upper((code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_complaint_feedback_complaint ON public.hostel_complaint_feedback USING btree (complaint_id);

CREATE UNIQUE INDEX uq_hostel_complaint_sla_priority_cat ON public.hostel_complaint_sla_rules USING btree (institute_id, priority, COALESCE(category, 'ALL'::character varying));

CREATE UNIQUE INDEX uq_hostel_complaints_institute_number ON public.hostel_complaints USING btree (institute_id, upper((complaint_number)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_fee_plans_institute_code ON public.hostel_fee_plans USING btree (institute_id, academic_year, code) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_floors_building_code ON public.hostel_floors USING btree (building_id, upper((floor_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_floors_building_number ON public.hostel_floors USING btree (building_id, floor_number) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_gate_passes_institute_number ON public.hostel_gate_passes USING btree (institute_id, upper((pass_number)::text));

CREATE UNIQUE INDEX uq_hostel_gate_passes_token ON public.hostel_gate_passes USING btree (verification_token);

CREATE UNIQUE INDEX uq_hostel_invoices_number ON public.hostel_invoices USING btree (institute_id, invoice_number) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_invoices_student_period ON public.hostel_invoices USING btree (institute_id, student_id, billing_period) WHERE ((deleted_at IS NULL) AND ((status)::text <> ALL ((ARRAY['CANCELLED'::character varying, 'VOID'::character varying])::text[])));

CREATE UNIQUE INDEX uq_hostel_leave_requests_institute_number ON public.hostel_leave_outing_requests USING btree (institute_id, upper((request_number)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_payments_receipt ON public.hostel_payments USING btree (institute_id, receipt_number);

CREATE UNIQUE INDEX uq_hostel_refund_requests_number ON public.hostel_refund_requests USING btree (institute_id, refund_number);

CREATE UNIQUE INDEX uq_hostel_rooms_building_floor_number ON public.hostel_rooms USING btree (building_id, floor_id, upper((room_number)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_rooms_institute_code ON public.hostel_rooms USING btree (institute_id, upper((room_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_hostel_student_accounts_student ON public.hostel_student_accounts USING btree (institute_id, academic_year, student_id);

CREATE UNIQUE INDEX uq_hr_training_cert_program_employee ON public.hr_training_certificates USING btree (program_id, employee_id);

CREATE UNIQUE INDEX uq_hr_training_session_enrollment ON public.hr_training_attendance USING btree (session_id, enrollment_id);

CREATE UNIQUE INDEX uq_invigilator_actions_idempotency ON public.invigilator_actions USING btree (exam_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

CREATE UNIQUE INDEX uq_lc_msgs_client_id ON public.live_chat_messages USING btree (conversation_id, client_msg_id) WHERE (client_msg_id IS NOT NULL);

CREATE UNIQUE INDEX uq_lc_rec_shares_entry ON public.live_class_recording_shares USING btree (recording_id, target_type, COALESCE(target_id, '00000000-0000-0000-0000-000000000000'::uuid), target_label);

CREATE UNIQUE INDEX uq_library_book_copies_institute_accession ON public.library_book_copies USING btree (institute_id, accession_number) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_library_book_copies_institute_barcode ON public.library_book_copies USING btree (institute_id, barcode) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_library_book_copies_institute_qr ON public.library_book_copies USING btree (institute_id, qr_code) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_library_books_institute_isbn13 ON public.library_books USING btree (institute_id, isbn13) WHERE ((archived_at IS NULL) AND (isbn13 IS NOT NULL) AND ((isbn13)::text <> ''::text));

CREATE UNIQUE INDEX uq_library_members_institute_code_active ON public.library_members USING btree (institute_id, member_code) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_library_members_institute_profile_active ON public.library_members USING btree (institute_id, profile_id) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_live_classes_schedule_id ON public.live_classes USING btree (schedule_id) WHERE (schedule_id IS NOT NULL);

CREATE UNIQUE INDEX uq_lms_cert_active_course_student ON public.lms_certificates USING btree (institute_id, course_id, student_id) WHERE ((deleted_at IS NULL) AND (status = ANY (ARRAY['active'::text, 'issued'::text])));

CREATE UNIQUE INDEX uq_lookup_keys_institute_code ON public.lookup_keys USING btree (institute_id, key_code) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_lookup_values_dept_canonical ON public.lookup_values USING btree (lookup_key_id, institute_id, upper(TRIM(BOTH FROM value_name))) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_lookup_values_key_code ON public.lookup_values USING btree (lookup_key_id, value_code) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_maintenance_plans_institute_code ON public.maintenance_plans USING btree (institute_id, upper((plan_code)::text));

CREATE UNIQUE INDEX uq_maintenance_requests_institute_code ON public.maintenance_requests USING btree (institute_id, upper((request_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_profiles_lower_email ON public.profiles USING btree (lower(TRIM(BOTH FROM email)));

CREATE UNIQUE INDEX uq_profiles_user_id ON public.profiles USING btree (user_id) WHERE (user_id IS NOT NULL);

CREATE UNIQUE INDEX uq_ra_assessments_exam ON public.ra_assessments USING btree (institute_id, exam_id) WHERE ((exam_id IS NOT NULL) AND (is_archived = false));

CREATE UNIQUE INDEX uq_ra_assessments_work ON public.ra_assessments USING btree (institute_id, work_item_id) WHERE ((work_item_id IS NOT NULL) AND (is_archived = false));

CREATE UNIQUE INDEX uq_ra_pub_idempotency ON public.ra_publication_batches USING btree (institute_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

CREATE UNIQUE INDEX uq_ra_report_templates_institute_code ON public.ra_report_templates USING btree (institute_id, template_code) WHERE (template_code IS NOT NULL);

CREATE UNIQUE INDEX uq_ra_template_themes_code ON public.ra_template_themes USING btree (institute_id, theme_code) WHERE ((theme_code IS NOT NULL) AND (is_archived = false));

CREATE UNIQUE INDEX uq_recruitment_applications_ref ON public.recruitment_applications USING btree (application_reference) WHERE (application_reference IS NOT NULL);

CREATE UNIQUE INDEX uq_recruitment_jobs_slug ON public.recruitment_jobs USING btree (institute_id, slug) WHERE (is_deleted = false);

CREATE UNIQUE INDEX uq_rooms_building_number ON public.rooms USING btree (building_id, upper((room_number)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_rooms_institute_code ON public.rooms USING btree (institute_id, upper((room_code)::text)) WHERE (deleted_at IS NULL);

CREATE UNIQUE INDEX uq_safety_drills_institute_code ON public.safety_drills USING btree (institute_id, drill_code);

CREATE UNIQUE INDEX uq_safety_incidents_institute_code ON public.safety_incidents USING btree (institute_id, incident_code);

CREATE UNIQUE INDEX uq_safety_inspections_institute_code ON public.safety_inspections USING btree (institute_id, inspection_code);

CREATE UNIQUE INDEX uq_institute_domains_lower_domain ON public.institute_domains USING btree (lower(TRIM(BOTH FROM domain)));

CREATE UNIQUE INDEX uq_institutes_lower_name ON public.institutes USING btree (lower(TRIM(BOTH FROM name)));

CREATE UNIQUE INDEX uq_institutes_institute_code ON public.institutes USING btree (upper(TRIM(BOTH FROM institute_code))) WHERE ((institute_code IS NOT NULL) AND (deleted_at IS NULL));

CREATE UNIQUE INDEX uq_sec_sub_teacher_composite ON public.section_subject_teachers USING btree (institute_id, academic_year, class_id, COALESCE(section_id, '00000000-0000-0000-0000-000000000000'::uuid), subject_id, teacher_id);

CREATE UNIQUE INDEX uq_section_subject_faculty_assignment ON public.section_subject_teachers USING btree (institute_id, academic_year, section_id, subject_id, teacher_id);

CREATE UNIQUE INDEX uq_section_subject_teacher ON public.section_subject_teachers USING btree (institute_id, academic_year, section_id, subject_id, teacher_id);

CREATE UNIQUE INDEX uq_staff_salary_payouts_institute_staff_month ON public.staff_salary_payouts USING btree (institute_id, staff_id, month_str);

CREATE UNIQUE INDEX uq_stu_sub_enr_composite ON public.student_subject_enrollments USING btree (institute_id, academic_year, class_id, COALESCE(section_id, '00000000-0000-0000-0000-000000000000'::uuid), subject_id, student_id);

CREATE UNIQUE INDEX uq_student_academic_assignment ON public.student_class_assignments USING btree (institute_id, student_id, academic_year);

CREATE UNIQUE INDEX uq_student_fee_refund_number ON public.student_fee_refunds USING btree (institute_id, refund_number);

CREATE UNIQUE INDEX uq_student_invoice_num ON public.student_fee_invoices USING btree (institute_id, invoice_number);

CREATE UNIQUE INDEX uq_student_learning_bookmarks ON public.student_learning_bookmarks USING btree (institute_id, student_id, item_type, item_id);

CREATE UNIQUE INDEX uq_student_payment_receipt ON public.student_fee_payments USING btree (institute_id, receipt_number);

CREATE UNIQUE INDEX uq_student_resource_progress ON public.student_resource_progress USING btree (institute_id, student_id, resource_source, resource_id);

CREATE UNIQUE INDEX uq_student_section_subject_enrollment ON public.student_subject_enrollments USING btree (institute_id, academic_year, section_id, subject_id, student_id);

CREATE UNIQUE INDEX uq_student_study_plan_exam ON public.student_study_plans USING btree (institute_id, student_id, exam_id) WHERE ((deleted_at IS NULL) AND (exam_id IS NOT NULL));

CREATE UNIQUE INDEX uq_student_subject_enrollment ON public.student_subject_enrollments USING btree (institute_id, academic_year, section_id, subject_id, student_id);

CREATE UNIQUE INDEX uq_visitor_appointments_number ON public.visitor_appointments USING btree (institute_id, upper((appointment_number)::text));

CREATE UNIQUE INDEX uq_visitor_gate_passes_number ON public.visitor_gate_passes USING btree (institute_id, upper((pass_number)::text));

CREATE UNIQUE INDEX uq_visitor_locations_institute_code ON public.visitor_access_locations USING btree (institute_id, upper((location_code)::text));

CREATE UNIQUE INDEX uq_visitor_profiles_institute_phone ON public.visitor_profiles USING btree (institute_id, phone) WHERE (archived_at IS NULL);

CREATE UNIQUE INDEX uq_visitor_visits_institute_number ON public.visitor_visits USING btree (institute_id, upper((visit_number)::text));

CREATE UNIQUE INDEX uq_wb_perm_role ON public.whiteboard_permissions USING btree (whiteboard_id, role_ref) WHERE ((role_ref IS NOT NULL) AND (user_id IS NULL));

CREATE UNIQUE INDEX uq_wb_perm_user ON public.whiteboard_permissions USING btree (whiteboard_id, user_id) WHERE (user_id IS NOT NULL);

CREATE UNIQUE INDEX uq_xp_comp_participant_inst ON public.xp_competition_participants USING btree (competition_id, institution_id) WHERE ((institution_id IS NOT NULL) AND (participant_id IS NULL));

CREATE UNIQUE INDEX uq_xp_comp_participant_profile ON public.xp_competition_participants USING btree (competition_id, participant_id) WHERE (participant_id IS NOT NULL);

CREATE UNIQUE INDEX uq_xp_goal_assign_profile ON public.xp_goal_assignments USING btree (goal_id, assignee_id) WHERE (assignee_id IS NOT NULL);

CREATE UNIQUE INDEX uq_xp_redemptions_idempotency ON public.xp_reward_redemptions USING btree (institute_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

CREATE UNIQUE INDEX uq_xp_transactions_idempotency ON public.xp_transactions USING btree (institute_id, idempotency_key) WHERE (idempotency_key IS NOT NULL);

COMMIT;
